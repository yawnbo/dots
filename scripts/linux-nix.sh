#!/usr/bin/env bash
# Sourced by install.sh; executed as root only for the system profile/daemon.

nix_version() {
    local output
    output="$("$1" --version)" || return
    [[ "$output" == *' (Nix) '* ]] || { echo "Not an upstream Nix executable: $1" >&2; return 1; }
    printf '%s\n' "${output##* }"
}

nix_no_downgrade() {
    local installed="$1" wanted="$2" label="$3" newest
    if [[ ! "$installed" =~ ^[0-9]+\.[0-9]+\.[0-9]+$ || ! "$wanted" =~ ^[0-9]+\.[0-9]+\.[0-9]+$ ]]; then
        echo "Cannot safely compare $label Nix $installed with $wanted; refusing switch." >&2
        return 1
    fi
    newest="$(printf '%s\n' "$installed" "$wanted" | sort -V | tail -n 1)"
    if [[ "$newest" != "$wanted" ]]; then
        echo "Refusing to downgrade $label Nix $installed to $wanted." >&2
        return 1
    fi
}

nix_daemon_version() {
    local info
    info="$("$1" --extra-experimental-features nix-command store info --store daemon --json)" || return
    if [[ "$info" =~ \"version\"[[:space:]]*:[[:space:]]*\"([^\"]+)\" ]]; then
        printf '%s\n' "${BASH_REMATCH[1]}"
    else
        echo 'Cannot determine the running multi-user Nix daemon version.' >&2
        return 1
    fi
}

check_linux_nix() {
    local wanted="$1" profile="$2" program version system_version
    for program in "$(command -v nix)" "$HOME/.nix-profile/bin/nix"; do
        if [[ -x "$program" ]]; then
            version="$(nix_version "$program")" || return
            nix_no_downgrade "$version" "$wanted" "$program" || return
        fi
    done
    if [[ -e "$profile/manifest.json" || -e /run/current-system ]]; then
        echo 'Linux switch does not support NixOS or modern Nix profiles.' >&2
        return 1
    fi
    system_version="$(nix_version "$profile/bin/nix")" || return
    nix_no_downgrade "$system_version" "$wanted" "$profile/bin/nix" || return
    version="$(nix_daemon_version nix)" || return
    nix_no_downgrade "$version" "$wanted" daemon || return
    if [[ ! -f "$profile/manifest.nix" ]] &&
       [[ "$(readlink -f "$profile")" != /nix/store/*-nix-"$wanted" ||
          "$system_version" != "$wanted" || "$version" != "$wanted" ]]; then
        echo 'Nix upgrades require a legacy system profile. Direct installs must match the pinned CLI and daemon version.' >&2
        return 1
    fi
    if ! systemctl is-active --quiet nix-daemon.service || ! systemctl is-active --quiet nix-daemon.socket; then
        echo 'Linux switch requires active systemd nix-daemon.service and nix-daemon.socket.' >&2
        return 1
    fi
}

# Conservative: any daemon connection/worker is considered busy, not just a
# known build. KillMode=process ensures a connection racing the check survives.
nix_daemon_idle() {
    local pid="$1" children
    if children="$(pgrep -P "$pid")"; then
        echo "Nix daemon is busy (children: $children). Retry when all Nix clients/builds are idle." >&2
        return 1
    else
        [[ "$?" == 1 ]] || return 1
    fi
}

# Each start must complete before the next job is submitted. A multi-unit start
# can start the service before the socket, which then cannot bind its address.
start_nix_daemon() {
    systemctl start nix-daemon.socket && systemctl start nix-daemon.service
}

upgrade_linux_nix() (
    set -euo pipefail
    local target="$1" profile="$2" dropins="$3" rollback_root="$4"
    local wanted pid old_env rollback dropin changed=0 stopped=0 startup_attempted=0
    wanted="$(nix_version "$target/bin/nix")"
    export PATH="$target/bin:$PATH"
    check_linux_nix "$wanted" "$profile"
    pid="$(systemctl show nix-daemon.service --property=MainPID --value)"
    [[ "$pid" =~ ^[1-9][0-9]*$ ]] || { echo 'Nix daemon has no main PID.' >&2; exit 1; }
    [[ "$(systemctl show nix-daemon.service --property=KillMode --value)" == process ]] || {
        echo 'Refusing to restart Nix: service KillMode must be process to preserve racing workers.' >&2; exit 1;
    }
    nix_daemon_idle "$pid"
    old_env="$(readlink -f "$profile")"
    [[ "$old_env" == /nix/store/*-user-environment ]] || {
        echo 'Unrecognised system Nix profile; refusing to replace it.' >&2; exit 1;
    }
    rollback="$rollback_root/$(date -u +%Y%m%dT%H%M%SZ)-$$"
    mkdir -p "$rollback" "$dropins"
    # A GC root pins the entire previous profile, including non-Nix packages.
    ln -s "$old_env" "$rollback/profile"
    dropin="$dropins/90-dots-nix.conf"
    if [[ -e "$dropin" ]]; then cp -p "$dropin" "$rollback/daemon.conf"; fi
    printf 'Nix rollback: %s\n' "$rollback"
    echo '  When all Nix clients/builds are idle: sudo systemctl stop nix-daemon.socket && sudo systemctl stop nix-daemon.service'
    printf '  sudo %q --profile %q --set %q\n' "$target/bin/nix-env" "$profile" "$rollback/profile"
    echo '  Restore daemon.conf to 90-dots-nix.conf (or remove that drop-in if no backup), then sudo systemctl daemon-reload && sudo systemctl start nix-daemon.socket && sudo systemctl start nix-daemon.service.'

    recover() {
        local status="$?"
        trap - EXIT
        if (( status != 0 )); then
            echo "Nix transition failed; rollback point: $rollback" >&2
            if (( startup_attempted )); then
                echo 'Startup was attempted: retaining the new profile/drop-in; inspect both Nix units before manual recovery.' >&2
            elif (( changed )); then
                NIX_REMOTE=local "$target/bin/nix-env" --profile "$profile" --set "$rollback/profile" || true
                if [[ -e "$rollback/daemon.conf" ]]; then
                    cp -p "$rollback/daemon.conf" "$dropin"
                else
                    rm -f "$dropin"
                fi
                systemctl daemon-reload || true
            fi
        fi
        if (( stopped && ! startup_attempted )); then
            # The failure may have preceded the listener stop. KillMode=process
            # stops only that listener, preserving any racing worker, before
            # recreating the old socket/listener in the required order.
            if ! systemctl stop nix-daemon.service || ! start_nix_daemon; then
                echo 'Could not restore the Nix socket/listener; manual recovery is required.' >&2
            fi
        fi
        exit "$status"
    }
    trap recover EXIT
    # Same exact-path legacy profile operation as nix upgrade-nix, but without
    # its --no-sandbox flag. nix-env preserves unrelated installed packages and
    # creates a normal profile generation; no global Nix settings are changed.
    changed=1
    "$target/bin/nix-env" --profile "$profile" --install "$target"
    nix_daemon_idle "$pid"
    stopped=1
    systemctl stop nix-daemon.socket
    nix_daemon_idle "$pid"
    systemctl stop nix-daemon.service
    # With KillMode=process, racing workers are not killed. Refuse the upgrade
    # if any survived; the EXIT trap restores the profile and starts the daemon.
    if pgrep -x nix-daemon >/dev/null; then
        echo 'A Nix worker raced the idle check; refusing daemon transition.' >&2
        exit 1
    else
        [[ "$?" == 1 ]] || exit 1
    fi
    printf '[Service]\nExecStart=\nExecStart=%s/bin/nix-daemon --daemon\n' "$profile" > "$dropin"
    systemctl daemon-reload
    # Socket startup itself can activate the new daemon, even if systemctl
    # reports failure or the explicit service start subsequently fails. From
    # this point retain the matching profile/drop-in and never auto-rollback
    # or restart: a new client/build may already be using them.
    startup_attempted=1
    start_nix_daemon
    stopped=0
    changed=0
    [[ "$(nix_version "$profile/bin/nix")" == "$wanted" ]]
    [[ "$(nix_daemon_version "$target/bin/nix")" == "$wanted" ]]
    echo "System Nix CLI and running daemon are $wanted. Previous generation retained at $rollback."
)

if [[ "${BASH_SOURCE[0]}" == "$0" ]]; then
    set -euo pipefail
    [[ "$(id -u)" == 0 && "$#" == 1 ]] || { echo 'Called by install.sh switch as root.' >&2; exit 1; }
    exec 9>/run/lock/dots-nix-upgrade.lock
    flock -n 9 || { echo 'Another dots Nix transition is in progress.' >&2; exit 1; }
    upgrade_linux_nix "$1" /nix/var/nix/profiles/default \
        /etc/systemd/system/nix-daemon.service.d /nix/var/nix/gcroots/dots-nix-rollbacks
fi
