"""Behavioral tests of the real shell helper, with isolated profile/service stubs.

No sudo, Nix, network, or host service/profile writes. Run on Linux, not macOS.
"""

import os
from pathlib import Path
import subprocess
import tempfile
import unittest

ROOT = Path(__file__).resolve().parents[1]


@unittest.skipUnless(os.uname().sysname == "Linux", "Linux shell helper")
class LinuxNixTests(unittest.TestCase):
    def setUp(self):
        self.temp = tempfile.TemporaryDirectory()
        self.addCleanup(self.temp.cleanup)
        self.work = Path(self.temp.name)
        self.bin = self.work / "bin"
        self.bin.mkdir()
        self.target = self.work / "target"
        self.profile = self.work / "profile"
        self.dropins = self.work / "dropins"
        self.rollbacks = self.work / "rollbacks"
        for path in [self.target / "bin", self.profile / "bin", self.dropins]:
            path.mkdir(parents=True)
        (self.profile / "manifest.nix").touch()
        self.system_version = self.work / "system-version"
        self.daemon_version = self.work / "daemon-version"
        self.system_version.write_text("2.28.5\n")
        self.daemon_version.write_text("2.28.5\n")
        for unit in ["service", "socket"]:
            (self.work / f"{unit}-active").write_text("1\n")
        self.events = self.work / "events"
        self.env = {
            **os.environ,
            "PATH": f"{self.bin}:/usr/bin:/bin",
            "HOME": str(self.work),
            "FIXTURE": str(self.work),
            "EVENTS": str(self.events),
        }
        self.env.pop("BASH_ENV", None)
        self.stub(self.target / "bin/nix", '''if [ "$1" = --version ]; then
    echo 'nix (Nix) 2.35.4'
else
    printf '{"version":"%s"}\n' "$(cat "$FIXTURE/daemon-version")"
fi''')
        self.stub(self.profile / "bin/nix", 'printf "nix (Nix) %s\\n" "$(cat "$FIXTURE/system-version")"')
        self.stub(self.bin / "nix", 'printf "nix (Nix) %s\\n" "${MOCK_CLI_VERSION:-2.28.5}"')
        self.stub(self.target / "bin/nix-env", '''printf 'profile %s\n' "$*" >> "$EVENTS"
case "$3" in
    --install)
        [ "${MOCK_INSTALL_FAIL:-0}" = 0 ] || exit 17
        echo 2.35.4 > "$FIXTURE/system-version"
        ;;
    --set) echo 2.28.5 > "$FIXTURE/system-version" ;;
    *) exit 98 ;;
esac''')
        self.stub(self.bin / "systemctl", '''printf 'service %s\n' "$*" >> "$EVENTS"
case "$1" in
    is-active) exit "${MOCK_ACTIVE_STATUS:-0}" ;;
    show)
        case "$3" in
            --property=MainPID) echo 123 ;;
            --property=KillMode) echo "${MOCK_KILL_MODE:-process}" ;;
            *) exit 98 ;;
        esac ;;
    start)
        # Model the real socket/listener ordering constraint, not a successful
        # no-op. Require one unit per synchronous invocation.
        [ "$#" = 2 ] || exit 99
        case "$2" in
            nix-daemon.socket)
                [ "${MOCK_SOCKET_START_FAIL:-0}" = 0 ] || exit 23
                if [ "$(cat "$FIXTURE/socket-active")" = 0 ] &&
                   [ "$(cat "$FIXTURE/service-active")" = 1 ]; then
                    echo 'socket cannot bind while listener is active' >&2
                    exit 24
                fi
                echo 1 > "$FIXTURE/socket-active"
                if [ "${MOCK_SOCKET_ACTIVATION:-0}" = 1 ]; then
                    echo 1 > "$FIXTURE/service-active"
                    cp "$FIXTURE/system-version" "$FIXTURE/daemon-version"
                fi
                [ "${MOCK_SOCKET_START_PARTIAL_FAIL:-0}" = 0 ] || exit 23
                ;;
            nix-daemon.service)
                [ "$(cat "$FIXTURE/socket-active")" = 1 ] || exit 25
                echo 1 > "$FIXTURE/service-active"
                cp "$FIXTURE/system-version" "$FIXTURE/daemon-version"
                [ "${MOCK_SERVICE_START_PARTIAL_FAIL:-0}" = 0 ] || exit 23
                ;;
            *) exit 98 ;;
        esac ;;
    stop)
        [ "$#" = 2 ] || exit 99
        case "$2" in
            nix-daemon.socket) echo 0 > "$FIXTURE/socket-active" ;;
            nix-daemon.service) echo 0 > "$FIXTURE/service-active" ;;
            *) exit 98 ;;
        esac ;;
    daemon-reload)
        if [ "${MOCK_RELOAD_FAIL:-0}" = 1 ] && [ ! -f "$FIXTURE/reload-failed" ]; then
            touch "$FIXTURE/reload-failed"
            exit 26
        fi ;;

    *) exit 99 ;;
esac''')
        self.stub(self.bin / "readlink", 'echo /nix/store/old-user-environment')
        self.stub(self.bin / "pgrep", '''count=0
[ ! -f "$FIXTURE/pgrep-count" ] || count=$(cat "$FIXTURE/pgrep-count")
count=$((count + 1))
echo "$count" > "$FIXTURE/pgrep-count"
printf 'idle %s\n' "$*" >> "$EVENTS"
if [ "$count" = "${MOCK_BUSY_AT:-0}" ]; then echo 456; exit 0; fi
exit "${MOCK_PGREP_STATUS:-1}"''')

    def stub(self, path, body):
        path.write_text(f"#!/bin/sh\nset -eu\n{body}\n")
        path.chmod(0o755)

    def run_helper(self, command, *args):
        return subprocess.run(
            ["/bin/bash", "-c", 'set -euo pipefail; source "$1"; shift; ' + command,
             "test", str(ROOT / "scripts/linux-nix.sh"), *map(str, args)],
            env=self.env, text=True, capture_output=True, check=False,
        )

    def upgrade(self):
        return self.run_helper('upgrade_linux_nix "$@"', self.target, self.profile, self.dropins, self.rollbacks)

    def event_lines(self):
        return self.events.read_text().splitlines() if self.events.exists() else []

    def assert_ordered_start(self):
        events = self.event_lines()
        self.assertLess(events.index("service start nix-daemon.socket"), events.index("service start nix-daemon.service"))
        self.assertEqual((self.work / "socket-active").read_text().strip(), "1")
        self.assertEqual((self.work / "service-active").read_text().strip(), "1")

    def test_numeric_versions_refuse_downgrades_and_unknown_formats(self):
        for installed, allowed in [
            ("2.9.9", True), ("2.35.3", True), ("2.35.4", True),
            ("2.35.5", False), ("2.100.0", False), ("3.0.0", False),
            ("2.35.4pre", False), ("garbage", False),
        ]:
            with self.subTest(installed=installed):
                result = self.run_helper('nix_no_downgrade "$1" 2.35.4 fixture', installed)
                self.assertEqual(result.returncode == 0, allowed, result.stderr)

    def test_upgrade_preserves_profile_and_creates_rollback_before_restart(self):
        result = self.upgrade()
        self.assertEqual(result.returncode, 0, result.stderr)
        self.assert_ordered_start()
        self.assertEqual(self.system_version.read_text().strip(), "2.35.4")
        self.assertEqual(self.daemon_version.read_text().strip(), "2.35.4")
        roots = list(self.rollbacks.glob("*/profile"))
        self.assertEqual(len(roots), 1)
        self.assertEqual(os.readlink(roots[0]), "/nix/store/old-user-environment")
        dropin = (self.dropins / "90-dots-nix.conf").read_text()
        self.assertIn(f"ExecStart={self.profile}/bin/nix-daemon --daemon", dropin)
        events = self.event_lines()
        install = f"profile --profile {self.profile} --install {self.target}"
        self.assertIn(install, events)
        self.assertLess(events.index(install), events.index("service stop nix-daemon.socket"))
        self.assertLess(events.index("service stop nix-daemon.socket"), events.index("service stop nix-daemon.service"))
        self.assertFalse(any("--set" in line or "--uninstall" in line or "--no-sandbox" in line for line in events))

    def test_busy_daemon_refuses_before_profile_or_service_changes(self):
        self.env["MOCK_BUSY_AT"] = "1"
        result = self.upgrade()
        self.assertNotEqual(result.returncode, 0)
        self.assertIn("busy", result.stderr)
        self.assertFalse(self.rollbacks.exists())
        self.assertFalse(any(line.startswith(("profile ", "service stop ")) for line in self.event_lines()))

    def test_racing_worker_restores_old_profile_and_dropin_without_killing_worker(self):
        previous = "[Service]\n# existing administrator config\n"
        (self.dropins / "90-dots-nix.conf").write_text(previous)
        self.env["MOCK_BUSY_AT"] = "4"
        result = self.upgrade()
        self.assertNotEqual(result.returncode, 0)
        self.assertIn("raced", result.stderr)
        self.assertEqual(self.system_version.read_text().strip(), "2.28.5")
        self.assertEqual((self.dropins / "90-dots-nix.conf").read_text(), previous)
        self.assert_ordered_start()
        self.assertEqual(self.daemon_version.read_text().strip(), "2.28.5")
        self.assertFalse(any("kill" in line for line in self.event_lines()))

    def test_failed_profile_install_never_stops_service(self):
        self.env["MOCK_INSTALL_FAIL"] = "1"
        result = self.upgrade()
        self.assertEqual(result.returncode, 17, result.stderr)
        self.assertEqual(self.system_version.read_text().strip(), "2.28.5")
        self.assertFalse(any(line.startswith("service stop ") for line in self.event_lines()))

    def test_newer_system_or_daemon_is_never_downgraded(self):
        for version_file in [self.system_version, self.daemon_version]:
            with self.subTest(version_file=version_file):
                self.system_version.write_text("2.28.5\n")
                self.daemon_version.write_text("2.28.5\n")
                version_file.write_text("2.36.0\n")
                result = self.upgrade()
                self.assertNotEqual(result.returncode, 0)
                self.assertIn("Refusing to downgrade", result.stderr)
                self.assertFalse(self.rollbacks.exists())
                self.assertFalse(self.events.exists())

    def test_unsafe_kill_mode_and_pgrep_errors_fail_closed(self):
        for key, value in [("MOCK_KILL_MODE", "control-group"), ("MOCK_PGREP_STATUS", "2")]:
            with self.subTest(key=key):
                self.env[key] = value
                result = self.upgrade()
                self.assertNotEqual(result.returncode, 0)
                self.assertFalse(self.rollbacks.exists())
                self.env.pop(key)

    def test_direct_profile_requires_matching_cli_and_daemon(self):
        (self.profile / "manifest.nix").unlink()
        self.stub(self.bin / "readlink", 'echo /nix/store/provisioned-nix-2.35.4')
        self.env["PATH"] = f"{self.target}/bin:{self.env['PATH']}"
        for cli, daemon, allowed in [
            ("2.35.4", "2.35.4", True),
            ("2.28.5", "2.35.4", False),
            ("2.35.4", "2.28.5", False),
        ]:
            with self.subTest(cli=cli, daemon=daemon):
                self.system_version.write_text(cli)
                self.daemon_version.write_text(daemon)
                result = self.run_helper('check_linux_nix 2.35.4 "$1"', self.profile)
                self.assertEqual(result.returncode == 0, allowed, result.stderr)
        self.assertTrue(all(line.startswith("service is-active ") for line in self.event_lines()))

    def test_modern_profile_is_rejected(self):
        (self.profile / "manifest.json").touch()
        result = self.upgrade()
        self.assertNotEqual(result.returncode, 0)
        self.assertIn("modern Nix profiles", result.stderr)
        self.assertFalse(self.events.exists())

    def test_socket_start_failure_keeps_new_profile_and_dropin_without_retry(self):
        self.env["MOCK_SOCKET_START_FAIL"] = "1"
        result = self.upgrade()
        self.assertEqual(result.returncode, 23, result.stderr)
        self.assertEqual(self.system_version.read_text().strip(), "2.35.4")
        self.assertTrue((self.dropins / "90-dots-nix.conf").exists())
        self.assertEqual(len(list(self.rollbacks.glob("*/profile"))), 1)
        self.assertIn("Startup was attempted", result.stderr)
        self.assertEqual(self.event_lines().count("service start nix-daemon.socket"), 1)
        self.assertNotIn("service start nix-daemon.service", self.event_lines())
        self.assertFalse(any("--set" in line for line in self.event_lines()))

    def test_socket_activation_can_start_daemon_before_explicit_service_start(self):
        self.env["MOCK_SOCKET_ACTIVATION"] = "1"
        result = self.upgrade()
        self.assertEqual(result.returncode, 0, result.stderr)
        self.assert_ordered_start()
        self.assertEqual(self.daemon_version.read_text().strip(), "2.35.4")

    def assert_partial_start_preserved(self, failure, socket_activation="1"):
        self.env.update(MOCK_SOCKET_ACTIVATION=socket_activation, **{failure: "1"})
        result = self.upgrade()
        self.assertEqual(result.returncode, 23, result.stderr)
        self.assertEqual(self.system_version.read_text().strip(), "2.35.4")
        self.assertEqual(self.daemon_version.read_text().strip(), "2.35.4")
        self.assertEqual((self.work / "service-active").read_text().strip(), "1")
        self.assertTrue((self.dropins / "90-dots-nix.conf").exists())
        events = self.event_lines()
        self.assertFalse(any("--set" in line for line in events))
        self.assertEqual(events.count("service start nix-daemon.socket"), 1)
        # No recovery stop/restart after either startup attempt.
        self.assertEqual(events.count("service stop nix-daemon.service"), 1)
        self.assertEqual(events.count("service stop nix-daemon.socket"), 1)

    def test_partial_socket_start_never_rolls_back_running_new_daemon(self):
        self.assert_partial_start_preserved("MOCK_SOCKET_START_PARTIAL_FAIL")
        self.assertNotIn("service start nix-daemon.service", self.event_lines())

    def test_partial_service_start_never_rolls_back_running_new_daemon(self):
        self.assert_partial_start_preserved("MOCK_SERVICE_START_PARTIAL_FAIL", socket_activation="0")

    def test_reload_failure_restores_profile_before_socket_first_recovery(self):
        self.env["MOCK_RELOAD_FAIL"] = "1"
        result = self.upgrade()
        self.assertEqual(result.returncode, 26, result.stderr)
        self.assertEqual(self.system_version.read_text().strip(), "2.28.5")
        self.assertEqual(self.daemon_version.read_text().strip(), "2.28.5")
        self.assertFalse((self.dropins / "90-dots-nix.conf").exists())
        self.assert_ordered_start()

    def test_busy_after_socket_stop_recovers_listener_then_socket_in_order(self):
        self.env["MOCK_BUSY_AT"] = "3"
        result = self.upgrade()
        self.assertNotEqual(result.returncode, 0)
        self.assertEqual(self.system_version.read_text().strip(), "2.28.5")
        self.assertEqual(self.daemon_version.read_text().strip(), "2.28.5")
        self.assert_ordered_start()
        events = self.event_lines()
        self.assertLess(events.index("service stop nix-daemon.service"), events.index("service start nix-daemon.socket"))


if __name__ == "__main__":
    unittest.main()
