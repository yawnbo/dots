"""Test installer dispatch without Nix, network access, or home changes."""

import os
from pathlib import Path
import shutil
import subprocess
import tempfile
import unittest


ROOT = Path(__file__).resolve().parents[1]


class InstallerTests(unittest.TestCase):
    def setUp(self):
        self.temp = tempfile.TemporaryDirectory()
        self.addCleanup(self.temp.cleanup)
        self.work = Path(self.temp.name)
        self.bin = self.work / "bin"
        self.bin.mkdir()
        self.capture = self.work / "nix-args"
        self.env = {
            **os.environ,
            "PATH": f"{self.bin}:{os.environ['PATH']}",
            "HOME": str(self.work),
            "CAPTURE": str(self.capture),
            "MOCK_SYSTEM": "Darwin",
            "MOCK_ARCH": "arm64",
            "MOCK_GIT_STATUS": "0",
            "MOCK_USERNAME": "yawnbo",
            "MOCK_UID": "501",
            "NIX_CONFIG": "warn-dirty = false",
        }
        self.stub("uname", 'case "$1" in -s) echo "$MOCK_SYSTEM";; -m) echo "$MOCK_ARCH";; esac')
        self.stub("id", 'case "$1" in -u) echo "$MOCK_UID";; -un) echo "$MOCK_USERNAME";; *) exit 1;; esac')
        self.stub("git", 'exit "$MOCK_GIT_STATUS"')
        self.stub("nix", '''if [ "$1" = eval ]; then printf '%s\\n' "$MOCK_NIX_TARGET"; exit 0; fi
printf "%s\\n" "$@" > "$CAPTURE"
printf "%s\\n" "$*" >> "$CAPTURE.commands"
printf "%s\\n" "$NIX_CONFIG" > "$CAPTURE.config"
printf "%s\\n" "$DOTS_NIXOS" > "$CAPTURE.nixos"
printf "%s\\n" "$DOTS_USERNAME" "$DOTS_HOME" "$DOTS_CHECKOUT" > "$CAPTURE.identity"''')
        # Exercise installer orchestration separately from the real Linux
        # transition helper (covered by test_linux_nix.py). Never inspect or
        # modify the host's system profile or systemd service.
        target = self.work / "release-nix-2.35.4"
        (target / "bin").mkdir(parents=True)
        shutil.copy2(self.bin / "nix", target / "bin/nix")
        self.env["MOCK_NIX_TARGET"] = str(target)
        self.stub("nix-store", 'printf "%s\\n" "$@" > "$CAPTURE.realise"')
        startup = self.work / "linux-stubs"
        startup.write_text('''test() {
    case "$*" in
        '-e /etc/NIXOS'|'-e /run/current-system') [[ "$2" == "${MOCK_NIXOS_MARKER:-}" ]] ;;
        *) builtin test "$@" ;;
    esac
}
source() {
    if [[ "$1" == /nix/* ]]; then return 0; fi
    builtin source "$@"
    if [[ "$1" == */scripts/linux-nix.sh ]]; then
        check_linux_nix() { echo check >> "$CAPTURE.linux-check"; return "${MOCK_CHECK_STATUS:-0}"; }
        nix_version() {
            if [[ "$1" == /nix/var/nix/profiles/default/bin/nix && ! -f "$CAPTURE.upgrade" ]]; then
                echo "${MOCK_ROOT_VERSION:-2.35.4}"
            else echo 2.35.4; fi
        }
        nix_daemon_version() {
            if [[ -f "$CAPTURE.upgrade" ]]; then echo 2.35.4
            else echo "${MOCK_DAEMON_VERSION:-2.35.4}"; fi
        }
    fi
}
''')
        self.env["BASH_ENV"] = str(startup)
        self.login_shell = self.work / ".nix-profile/bin/zsh"
        self.login_shell.parent.mkdir(parents=True)
        self.login_shell.write_text('''#!/bin/sh
printf '%s\\n' "$@" > "$CAPTURE.zsh-check"
exit "${MOCK_ZSH_STATUS:-0}"
''')
        self.login_shell.chmod(0o755)
        self.stub("getent", '''test "$1" = passwd
printf '%s:x:1000:1000::%s:%s\\n' "$2" "$HOME" "${MOCK_LOGIN_SHELL:-/bin/sh}"''')
        self.stub("dscl", '''test "$1" = .
test "$2" = -read
test "$3" = "/Users/$MOCK_USERNAME"
test "$4" = UserShell
printf 'UserShell: %s\\n' "${MOCK_LOGIN_SHELL:-/bin/sh}"''')
        self.stub("grep", '''test "$1" = -Fxq
test "$2" = --
test "$4" = /etc/shells
if [ "${MOCK_SHELL_REGISTERED:-0}" = 1 ] || [ -f "$CAPTURE.registered" ]; then exit 0; fi
exit 1''')
        self.stub("sudo", '''printf '%s\\n' "$@" >> "$CAPTURE.sudo"
if [ "${MOCK_SUDO_STATUS:-0}" != 0 ]; then exit "$MOCK_SUDO_STATUS"; fi
if [ "$1" = bash ]; then
    # The daemon transition happens only after a successful non-activating build.
    test "$(sed -n '4p' "$CAPTURE")" = build
    printf 'root-upgrade\\n' >> "$CAPTURE.commands"
    touch "$CAPTURE.upgrade"
    exit 0
fi
# Login-shell operations happen only after activation and shell validation.
test -f "$CAPTURE"
test -f "$CAPTURE.zsh-check"
case "$1" in
    tee)
        test "$2" = -a
        test "$3" = /etc/shells
        IFS= read -r shell
        printf '%s\\n' "$shell" > "$CAPTURE.registered"
        ;;
    chsh)
        test "$2" = -s
        test "$4" = "$MOCK_USERNAME"
        printf '%s\\n' "$@" > "$CAPTURE.chsh"
        ;;
    *) exit 99 ;;
esac''')

    def stub(self, name, body):
        path = self.bin / name
        path.write_text(f"#!/bin/sh\nset -eu\n{body}\n")
        path.chmod(0o755)

    def prepare_bootstrap(self):
        # Hide host executables, including Nix. Never source the host's daemon
        # profile or contact the network when testing a missing installation.
        installed_bin = self.work / "installed-nix/bin"
        installed_bin.mkdir(parents=True)
        shutil.copy2(self.bin / "nix", installed_bin / "nix")
        (self.bin / "nix").unlink()
        for command in ["dirname", "date", "mktemp", "rm", "sh", "cat"]:
            (self.bin / command).symlink_to(shutil.which(command))
        profile = self.work / ".nix-profile/etc/profile.d/nix.sh"
        profile.parent.mkdir(parents=True)
        installer = self.work / "mock-installer"
        installer.write_text('''#!/bin/sh
set -eu
printf '%s\\n' "$@" > "$CAPTURE.installer"
if [ "${MOCK_INSTALL_STATUS:-0}" != 0 ]; then exit "$MOCK_INSTALL_STATUS"; fi
if [ "${MOCK_NO_PROFILE:-0}" = 0 ]; then
    printf 'export PATH="%s:$PATH"\\n' "$MOCK_NIX_BIN" > "$MOCK_NIX_PROFILE"
fi
''')
        self.env.update(
            PATH=str(self.bin), TMPDIR=str(self.work),
            MOCK_INSTALLER=str(installer), MOCK_NIX_BIN=str(installed_bin),
            MOCK_NIX_PROFILE=str(profile),
        )
        self.stub("curl", '''printf '%s\\n' "$@" > "$CAPTURE.curl"
while [ "$#" -gt 0 ]; do
    case "$1" in
        --output) output=$2; shift 2 ;;
        *) shift ;;
    esac
done
/bin/cp "$MOCK_INSTALLER" "$output"
exit "${MOCK_DOWNLOAD_STATUS:-0}"''')
        return profile

    def run_script(self, *args, answer="", script="install.sh"):
        return subprocess.run(
            ["/bin/bash", str(ROOT / script), *args],
            input=answer,
            capture_output=True,
            text=True,
            env=self.env,
            cwd=self.work,
            check=False,
        )

    def test_build_profiles(self):
        for system, arch, profile in [
            ("Darwin", "arm64", "aarch64-darwin"),
            ("Darwin", "x86_64", "x86_64-darwin"),
            ("Linux", "aarch64", "aarch64-linux"),
            ("Linux", "x86_64", "x86_64-linux"),
        ]:
            with self.subTest(system=system, arch=arch):
                self.env.update(MOCK_SYSTEM=system, MOCK_ARCH=arch)
                result = self.run_script("build")
                self.assertEqual(result.returncode, 0, result.stderr)
                self.assertEqual(self.capture.read_text().splitlines(), [
                    "run", f"{ROOT}#home-manager", "--", "build", "--impure", "--flake",
                    f"{ROOT}#{profile}",
                ])

    def test_local_identity_is_not_pinned_to_an_account(self):
        home = self.work / "nonstandard home"
        home.mkdir()
        self.env.update(
            HOME=str(home), MOCK_SYSTEM="Linux", MOCK_ARCH="aarch64",
            USER="wrong-user", DOTS_USERNAME="wrong-user",
            DOTS_HOME="/wrong-home", DOTS_CHECKOUT="/wrong-checkout",
        )
        for username in ["yan", "yan-kovari", "yawnbo"]:
            with self.subTest(username=username):
                self.env["MOCK_USERNAME"] = username
                result = self.run_script("build")
                self.assertEqual(result.returncode, 0, result.stderr)
                identity = Path(f"{self.capture}.identity").read_text().splitlines()
                self.assertEqual(identity, [username, str(home), str(ROOT)])
                self.assertEqual(self.capture.read_text().splitlines()[-1], f"{ROOT}#aarch64-linux")

    def test_checkout_does_not_have_to_be_home_dots(self):
        checkout = self.work / "config repos" / "my dots"
        checkout.mkdir(parents=True)
        script = checkout / "install.sh"
        shutil.copy2(ROOT / "install.sh", script)
        result = self.run_script("build", script=script)
        self.assertEqual(result.returncode, 0, result.stderr)
        identity = Path(f"{self.capture}.identity").read_text().splitlines()
        self.assertEqual(identity[2], str(checkout.resolve()))
        self.assertEqual(self.capture.read_text().splitlines()[-1], f"{checkout.resolve()}#aarch64-darwin")

    def test_root_is_rejected_before_running_nix(self):
        self.env["MOCK_UID"] = "0"
        for action in ["build", "switch"]:
            with self.subTest(action=action):
                result = self.run_script(action, answer="yes\n")
                self.assertNotEqual(result.returncode, 0)
                self.assertIn("not root or sudo", result.stderr)
                self.assertFalse(self.capture.exists())

    def test_invalid_home_is_rejected(self):
        for home in [None, "", "relative/home", "/", str(self.work / "missing")]:
            with self.subTest(home=home):
                if home is None:
                    self.env.pop("HOME", None)
                else:
                    self.env["HOME"] = home
                result = self.run_script("build")
                self.assertNotEqual(result.returncode, 0)
                self.assertIn("HOME must be", result.stderr)
                self.assertFalse(self.capture.exists())

    def test_explicit_profile_is_one_argument(self):
        result = self.run_script("build", "custom-profile")
        self.assertEqual(result.returncode, 0, result.stderr)
        self.assertEqual(self.capture.read_text().splitlines()[-1], f"{ROOT}#custom-profile")

    def test_switch_requires_confirmation_and_adds_backup(self):
        result = self.run_script(answer="yes\n")
        self.assertEqual(result.returncode, 0, result.stderr)
        args = self.capture.read_text().splitlines()
        self.assertEqual(args[3], "switch")
        self.assertEqual(args[-2], "-b")
        self.assertRegex(args[-1], r"^hm-backup-\d{8}T\d{6}Z-\d+$")

    def test_switch_registers_and_selects_profile_zsh_on_both_platforms(self):
        for system in ["Darwin", "Linux"]:
            with self.subTest(system=system):
                for suffix in ["sudo", "registered", "chsh"]:
                    Path(f"{self.capture}.{suffix}").unlink(missing_ok=True)
                self.env.update(MOCK_SYSTEM=system, MOCK_USERNAME="yan", USER="wrong-user")
                result = self.run_script("switch", answer="yes\n")
                self.assertEqual(result.returncode, 0, result.stderr)
                self.assertEqual(Path(f"{self.capture}.registered").read_text().strip(), str(self.login_shell))
                self.assertEqual(Path(f"{self.capture}.chsh").read_text().splitlines(), [
                    "chsh", "-s", str(self.login_shell), "yan",
                ])
                self.assertEqual(Path(f"{self.capture}.zsh-check").read_text().splitlines(), [
                    "-f", "-c", "exit 0",
                ])

    def test_correct_registered_shell_does_not_require_sudo(self):
        self.env.update(MOCK_SHELL_REGISTERED="1", MOCK_LOGIN_SHELL=str(self.login_shell))
        result = self.run_script("switch", answer="yes\n")
        self.assertEqual(result.returncode, 0, result.stderr)
        self.assertFalse(Path(f"{self.capture}.sudo").exists())

    def test_registered_shell_is_not_appended_again(self):
        self.env["MOCK_SHELL_REGISTERED"] = "1"
        result = self.run_script("switch", answer="yes\n")
        self.assertEqual(result.returncode, 0, result.stderr)
        self.assertFalse(Path(f"{self.capture}.registered").exists())
        self.assertEqual(Path(f"{self.capture}.sudo").read_text().splitlines(), [
            "chsh", "-s", str(self.login_shell), "yawnbo",
        ])

    def test_current_shell_is_registered_without_redundant_chsh(self):
        self.env["MOCK_LOGIN_SHELL"] = str(self.login_shell)
        result = self.run_script("switch", answer="yes\n")
        self.assertEqual(result.returncode, 0, result.stderr)
        self.assertTrue(Path(f"{self.capture}.registered").exists())
        self.assertFalse(Path(f"{self.capture}.chsh").exists())

    def test_build_does_not_change_login_shell(self):
        result = self.run_script("build")
        self.assertEqual(result.returncode, 0, result.stderr)
        self.assertFalse(Path(f"{self.capture}.zsh-check").exists())
        self.assertFalse(Path(f"{self.capture}.sudo").exists())

    def test_nixos_uses_home_manager_only(self):
        self.env.update(MOCK_SYSTEM="Linux", MOCK_ARCH="aarch64", MOCK_CHECK_STATUS="31")
        self.login_shell.unlink()
        for action, marker in [("build", "/etc/NIXOS"), ("switch", "/run/current-system")]:
            with self.subTest(action=action):
                self.env["MOCK_NIXOS_MARKER"] = marker
                result = self.run_script(action, answer="yes\n")
                self.assertEqual(result.returncode, 0, result.stderr)
                args = self.capture.read_text().splitlines()
                self.assertEqual(args[:7], [
                    "run", f"{ROOT}#home-manager", "--", action, "--impure", "--flake",
                    f"{ROOT}#aarch64-linux",
                ])
                self.assertEqual(Path(f"{self.capture}.nixos").read_text().strip(), "1")
                if action == "switch":
                    self.assertIn("Home Manager only", result.stdout)
                    self.assertEqual(args[7], "-b")
                    self.assertTrue(args[8].startswith("hm-backup-"))
                for suffix in ["realise", "linux-check", "sudo", "zsh-check"]:
                    self.assertFalse(Path(f"{self.capture}.{suffix}").exists())

    def test_nixos_missing_nix_never_bootstraps(self):
        self.prepare_bootstrap()
        self.env.update(MOCK_SYSTEM="Linux", MOCK_NIXOS_MARKER="/etc/NIXOS")
        result = self.run_script("switch", answer="yes\n")
        self.assertNotEqual(result.returncode, 0)
        self.assertIn("NixOS", result.stderr)
        for suffix in ["curl", "installer", "sudo"]:
            self.assertFalse(Path(f"{self.capture}.{suffix}").exists())

    def test_linux_build_only_realises_and_builds(self):
        self.env["MOCK_SYSTEM"] = "Linux"
        result = self.run_script("build")
        self.assertEqual(result.returncode, 0, result.stderr)
        self.assertEqual(Path(f"{self.capture}.realise").read_text().splitlines(), [
            "--realise", self.env["MOCK_NIX_TARGET"],
        ])
        self.assertFalse(Path(f"{self.capture}.linux-check").exists())
        self.assertFalse(Path(f"{self.capture}.sudo").exists())
        self.assertEqual(len(Path(f"{self.capture}.commands").read_text().splitlines()), 1)

    def test_linux_upgrade_is_after_build_and_before_activation(self):
        self.env.update(MOCK_SYSTEM="Linux", MOCK_ROOT_VERSION="2.28.5", MOCK_DAEMON_VERSION="2.28.5")
        result = self.run_script("switch", answer="yes\n")
        self.assertEqual(result.returncode, 0, result.stderr)
        commands = Path(f"{self.capture}.commands").read_text().splitlines()
        self.assertEqual(len(commands), 3)
        self.assertIn(" -- build ", commands[0])
        self.assertEqual(commands[1], "root-upgrade")
        self.assertIn(" -- switch ", commands[2])
        self.assertTrue(Path(f"{self.capture}.upgrade").exists())

    def test_linux_failed_build_does_not_upgrade_or_activate(self):
        self.env.update(MOCK_SYSTEM="Linux", MOCK_ROOT_VERSION="2.28.5")
        target_nix = Path(self.env["MOCK_NIX_TARGET"]) / "bin/nix"
        target_nix.write_text("#!/bin/sh\nexit 17\n")
        result = self.run_script("switch", answer="yes\n")
        self.assertEqual(result.returncode, 17, result.stderr)
        self.assertFalse(Path(f"{self.capture}.sudo").exists())
        self.assertFalse(Path(f"{self.capture}.zsh-check").exists())

    def test_linux_preflight_failure_does_not_realise_activate_or_use_sudo(self):
        self.env.update(MOCK_SYSTEM="Linux", MOCK_CHECK_STATUS="31")
        result = self.run_script("switch", answer="yes\n")
        self.assertEqual(result.returncode, 31, result.stderr)
        self.assertFalse(self.capture.exists())
        self.assertFalse(Path(f"{self.capture}.realise").exists())
        self.assertFalse(Path(f"{self.capture}.sudo").exists())

    def test_failed_activation_does_not_change_login_shell(self):
        self.stub("nix", "exit 17")
        result = self.run_script("switch", answer="yes\n")
        self.assertEqual(result.returncode, 17)
        self.assertFalse(Path(f"{self.capture}.zsh-check").exists())
        self.assertFalse(Path(f"{self.capture}.sudo").exists())

    def test_missing_zsh_does_not_change_login_shell(self):
        self.login_shell.unlink()
        result = self.run_script("switch", answer="yes\n")
        self.assertNotEqual(result.returncode, 0)
        self.assertIn("Zsh cannot start", result.stderr)
        self.assertFalse(Path(f"{self.capture}.sudo").exists())

    def test_broken_zsh_does_not_change_login_shell(self):
        self.env["MOCK_ZSH_STATUS"] = "127"
        result = self.run_script("switch", answer="yes\n")
        self.assertNotEqual(result.returncode, 0)
        self.assertIn("Zsh cannot start", result.stderr)
        self.assertFalse(Path(f"{self.capture}.sudo").exists())

    def test_failed_registration_does_not_change_login_shell(self):
        self.env["MOCK_SUDO_STATUS"] = "1"
        result = self.run_script("switch", answer="yes\n")
        self.assertNotEqual(result.returncode, 0)
        self.assertFalse(Path(f"{self.capture}.chsh").exists())

    def test_failed_account_lookup_does_not_change_login_shell(self):
        self.env["MOCK_SYSTEM"] = "Linux"
        self.stub("getent", "exit 2")
        result = self.run_script("switch", answer="yes\n")
        self.assertEqual(result.returncode, 2)
        self.assertFalse(Path(f"{self.capture}.sudo").exists())

    def test_switch_cancellation_does_not_run_nix(self):
        result = self.run_script("switch", answer="n\n")
        self.assertEqual(result.returncode, 0)
        self.assertIn("Cancelled", result.stdout)
        self.assertFalse(self.capture.exists())

    def test_switch_eof_does_not_run_nix(self):
        self.assertNotEqual(self.run_script("switch").returncode, 0)
        self.assertFalse(self.capture.exists())

    def test_missing_nix_build_does_not_install_or_request_sudo(self):
        self.prepare_bootstrap()
        result = self.run_script("build")
        self.assertNotEqual(result.returncode, 0)
        self.assertIn("Build does not change the host", result.stderr)
        self.assertFalse(Path(f"{self.capture}.installer").exists())
        self.assertFalse(Path(f"{self.capture}.curl").exists())
        self.assertFalse(Path(f"{self.capture}.sudo").exists())

    def test_existing_nix_does_not_run_installer(self):
        self.stub("curl", 'echo unexpected > "$CAPTURE.curl"; exit 99')
        result = self.run_script("build")
        self.assertEqual(result.returncode, 0, result.stderr)
        self.assertFalse(Path(f"{self.capture}.curl").exists())

    def test_existing_nix_profile_is_loaded_without_reinstalling(self):
        profile = self.prepare_bootstrap()
        profile.write_text(f'export PATH="{self.env["MOCK_NIX_BIN"]}:$PATH"\n')
        result = self.run_script("build")
        self.assertEqual(result.returncode, 0, result.stderr)
        self.assertFalse(Path(f"{self.capture}.curl").exists())
        self.assertTrue(self.capture.exists())

    def test_missing_curl_has_actionable_error(self):
        self.prepare_bootstrap()
        (self.bin / "curl").unlink()
        result = self.run_script("switch", answer="yes\n")
        self.assertNotEqual(result.returncode, 0)
        self.assertIn("Install curl first", result.stderr)
        self.assertFalse(self.capture.exists())

    def test_failed_download_is_not_executed_and_is_cleaned_up(self):
        self.prepare_bootstrap()
        self.env["MOCK_DOWNLOAD_STATUS"] = "22"
        result = self.run_script("switch", answer="yes\n")
        self.assertEqual(result.returncode, 22, result.stderr)
        self.assertFalse(Path(f"{self.capture}.installer").exists())
        self.assertFalse(self.capture.exists())
        self.assertEqual(list(self.work.glob("dots-nix-install.*")), [])

    def test_installer_failure_stops_home_manager_and_is_cleaned_up(self):
        self.prepare_bootstrap()
        self.env["MOCK_INSTALL_STATUS"] = "17"
        result = self.run_script("switch", answer="yes\n")
        self.assertEqual(result.returncode, 17, result.stderr)
        self.assertFalse(self.capture.exists())
        self.assertEqual(list(self.work.glob("dots-nix-install.*")), [])

    def test_installer_without_usable_nix_has_actionable_error(self):
        self.prepare_bootstrap()
        self.env["MOCK_NO_PROFILE"] = "1"
        result = self.run_script("switch", answer="yes\n")
        self.assertNotEqual(result.returncode, 0)
        self.assertIn("nix is still unavailable", result.stderr)
        self.assertFalse(self.capture.exists())

    def test_bootstrap_switch_preserves_activation_backup(self):
        self.prepare_bootstrap()
        result = self.run_script("switch", answer="yes\n")
        self.assertEqual(result.returncode, 0, result.stderr)
        args = self.capture.read_text().splitlines()
        self.assertEqual(args[3], "switch")
        self.assertEqual(args[-2], "-b")
        self.assertTrue(Path(f"{self.capture}.installer").exists())

    def test_cancelled_switch_does_not_install_nix(self):
        self.prepare_bootstrap()
        result = self.run_script("switch", answer="n\n")
        self.assertEqual(result.returncode, 0, result.stderr)
        self.assertFalse(Path(f"{self.capture}.curl").exists())
        self.assertFalse(self.capture.exists())

    def test_invalid_checkout_does_not_install_nix(self):
        self.prepare_bootstrap()
        self.env["MOCK_GIT_STATUS"] = "1"
        result = self.run_script("build")
        self.assertNotEqual(result.returncode, 0)
        self.assertIn("git add flake.nix", result.stderr)
        self.assertFalse(Path(f"{self.capture}.curl").exists())

    def test_untracked_flake_is_rejected(self):
        self.env["MOCK_GIT_STATUS"] = "1"
        result = self.run_script("build")
        self.assertNotEqual(result.returncode, 0)
        self.assertIn("git add flake.nix", result.stderr)
        self.assertFalse(self.capture.exists())

    def test_unsupported_platform_and_architecture(self):
        for system, arch in [("FreeBSD", "x86_64"), ("Linux", "riscv64")]:
            with self.subTest(system=system, arch=arch):
                self.env.update(MOCK_SYSTEM=system, MOCK_ARCH=arch)
                self.assertNotEqual(self.run_script("build").returncode, 0)
                self.assertFalse(self.capture.exists())

    def test_invalid_arguments(self):
        for args in [("remove",), ("build", "profile", "extra")]:
            with self.subTest(args=args):
                self.assertEqual(self.run_script(*args).returncode, 2)
                self.assertFalse(self.capture.exists())

    def test_help_does_not_run_nix(self):
        result = self.run_script("--help")
        self.assertEqual(result.returncode, 0)
        self.assertIn("Usage:", result.stdout)
        self.assertFalse(self.capture.exists())

    def test_existing_nix_config_is_preserved(self):
        result = self.run_script("build")
        self.assertEqual(result.returncode, 0, result.stderr)
        config = Path(f"{self.capture}.config").read_text()
        self.assertIn("warn-dirty = false", config)
        self.assertIn("extra-experimental-features = nix-command flakes", config)

    def test_nix_failure_is_propagated(self):
        self.stub("nix", "exit 17")
        self.assertEqual(self.run_script("build").returncode, 17)

    def test_vtr_is_skipped_on_mac_without_ssh(self):
        self.stub("ssh", 'echo contacted > "$CAPTURE"; exit 99')
        result = self.run_script(script="scripts/install-vtr.sh")
        self.assertEqual(result.returncode, 0, result.stderr)
        self.assertIn("skipped on macOS", result.stdout)
        self.assertFalse(self.capture.exists())

    def test_existing_vtr_is_not_reinstalled(self):
        self.env["MOCK_SYSTEM"] = "Linux"
        self.stub("vtr", "exit 0")
        self.stub("ssh", 'echo contacted > "$CAPTURE"; exit 99')
        result = self.run_script(script="scripts/install-vtr.sh")
        self.assertEqual(result.returncode, 0, result.stderr)
        self.assertIn("already installed", result.stdout)
        self.assertFalse(self.capture.exists())


if __name__ == "__main__":
    unittest.main()
