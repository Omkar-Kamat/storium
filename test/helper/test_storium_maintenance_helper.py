import importlib.machinery
import importlib.util
import json
import os
import tempfile
import unittest
from pathlib import Path

HELPER_PATH = (
    Path(__file__).resolve().parents[2]
    / "packaging"
    / "helper"
    / "storium-maintenance-helper"
)

_loader = importlib.machinery.SourceFileLoader("storium_maintenance_helper", str(HELPER_PATH))
_spec = importlib.util.spec_from_loader("storium_maintenance_helper", _loader)
assert _spec is not None
helper = importlib.util.module_from_spec(_spec)
import sys
sys.modules[_spec.name] = helper
_loader.exec_module(helper)


class FakeClock:
    def __init__(self, start: float = 1000.0) -> None:
        self.now = start

    def __call__(self) -> float:
        return self.now

    def advance(self, seconds: float) -> None:
        self.now += seconds


class MaintenanceHelperTests(unittest.TestCase):
    def setUp(self) -> None:
        self.clock = FakeClock()
        self.calls: list[list[str]] = []
        self.polkit_calls: list[tuple[str, str]] = []
        self.polkit_allow = True
        self.revoked_events: list[tuple[str, str]] = []
        self.identities = {
            ":1.10": helper.CallerIdentity(
                sender=":1.10",
                uid=1000,
                pid=4242,
                proc_starttime="12345",
                logind_session_id="c1",
            ),
            ":1.20": helper.CallerIdentity(
                sender=":1.20",
                uid=1001,
                pid=9999,
                proc_starttime="67890",
                logind_session_id="c2",
            ),
        }

        def resolve(sender: str) -> helper.CallerIdentity:
            return self.identities[sender]

        def polkit(identity: helper.CallerIdentity, action_id: str) -> tuple[bool, bool]:
            self.polkit_calls.append((identity.sender, action_id))
            return (self.polkit_allow, not self.polkit_allow)

        def runner(cmd: list[str]) -> tuple[int, str, str]:
            self.calls.append(cmd)
            if cmd == ["/usr/bin/snap", "list", "--all"]:
                return (
                    0,
                    "Name    Version  Rev  Tracking  Publisher  Notes\n"
                    "firefox 120.0    100  latest    mozilla    -\n"
                    "firefox 119.0    99   latest    mozilla    disabled\n",
                    "",
                )
            return (0, "ok", "")

        self.svc = helper.MaintenanceService(
            identity_resolver=resolve,
            polkit_authorizer=polkit,
            command_runner=runner,
            clock=self.clock,
            on_session_revoked=lambda sid, reason: self.revoked_events.append((sid, reason)),
        )

    def test_session_reuses_single_polkit_prompt_across_operations(self) -> None:
        sid, _ = self.svc.open_session(
            sender=":1.10",
            mode="per_session",
            inactivity_timeout_minutes=15,
            allowed_operations=["apt.refresh", "apt.upgrade", "snap.refresh", "snap.remove_revision"],
            plan_digest="abc",
            lock_on_screen_lock=True,
        )
        self.assertEqual(len(self.polkit_calls), 1)
        self.assertEqual(self.polkit_calls[0][1], helper.POLKIT_ACTION_SESSION)

        c1, _, _ = self.svc.execute_operation(
            sender=":1.10", session_id=sid, operation_id="apt.refresh", payload_json="{}"
        )
        c2, _, _ = self.svc.execute_operation(
            sender=":1.10",
            session_id=sid,
            operation_id="apt.upgrade",
            payload_json=json.dumps({"packages": ["curl", "vim"]}),
        )
        c3, _, _ = self.svc.execute_operation(
            sender=":1.10",
            session_id=sid,
            operation_id="snap.remove_revision",
            payload_json=json.dumps({"targets": [{"name": "firefox", "revision": "99"}]}),
        )
        self.assertEqual((c1, c2, c3), (0, 0, 0))
        self.assertEqual(len(self.polkit_calls), 1)

    def test_cross_user_and_pid_reuse_rejected(self) -> None:
        sid, _ = self.svc.open_session(
            sender=":1.10",
            mode="per_session",
            inactivity_timeout_minutes=15,
            allowed_operations=["apt.refresh"],
            plan_digest="abc",
            lock_on_screen_lock=True,
        )
        # Cross-user replay
        with self.assertRaises(helper.HelperError) as ctx:
            self.svc.execute_operation(
                sender=":1.20", session_id=sid, operation_id="apt.refresh", payload_json="{}"
            )
        self.assertTrue(ctx.exception.dbus_error.endswith("AccessDenied"))

        # PID reuse on same sender
        self.identities[":1.10"] = helper.CallerIdentity(
            sender=":1.10",
            uid=1000,
            pid=4242,
            proc_starttime="99999",
            logind_session_id="c1",
        )
        with self.assertRaises(helper.HelperError) as ctx2:
            self.svc.execute_operation(
                sender=":1.10", session_id=sid, operation_id="apt.refresh", payload_json="{}"
            )
        self.assertTrue(ctx2.exception.dbus_error.endswith("AccessDenied"))

    def test_argument_injection_and_scope_exceeded_rejected(self) -> None:
        sid, _ = self.svc.open_session(
            sender=":1.10",
            mode="per_session",
            inactivity_timeout_minutes=15,
            allowed_operations=["apt.upgrade", "snap.remove_revision"],
            plan_digest="abc",
            lock_on_screen_lock=True,
        )
        for bad_pkg in ["--option=1", "curl;rm", "../etc/passwd", ""]:
            with self.assertRaises(helper.HelperError):
                self.svc.execute_operation(
                    sender=":1.10",
                    session_id=sid,
                    operation_id="apt.upgrade",
                    payload_json=json.dumps({"packages": [bad_pkg]}),
                )

        # Active (non-disabled) snap revision must be rejected
        with self.assertRaises(helper.HelperError):
            self.svc.execute_operation(
                sender=":1.10",
                session_id=sid,
                operation_id="snap.remove_revision",
                payload_json=json.dumps({"targets": [{"name": "firefox", "revision": "100"}]}),
            )

        # Out-of-scope operation rejected
        with self.assertRaises(helper.HelperError) as ctx:
            self.svc.execute_operation(
                sender=":1.10",
                session_id=sid,
                operation_id="apt.autoremove",
                payload_json="{}",
            )
        self.assertTrue(ctx.exception.dbus_error.endswith("ScopeExceeded"))

    def test_inactivity_expiry_manual_lock_disconnect_and_screen_lock(self) -> None:
        sid1, _ = self.svc.open_session(
            sender=":1.10",
            mode="per_session",
            inactivity_timeout_minutes=5,
            allowed_operations=["apt.refresh"],
            plan_digest="abc",
            lock_on_screen_lock=True,
        )
        self.clock.advance(301)
        with self.assertRaises(helper.HelperError) as ctx:
            self.svc.execute_operation(
                sender=":1.10", session_id=sid1, operation_id="apt.refresh", payload_json="{}"
            )
        self.assertTrue(ctx.exception.dbus_error.endswith("SessionExpired"))

        sid2, _ = self.svc.open_session(
            sender=":1.10",
            mode="per_session",
            inactivity_timeout_minutes=15,
            allowed_operations=["apt.refresh"],
            plan_digest="abc",
            lock_on_screen_lock=True,
        )
        self.assertTrue(self.svc.lock_session(sender=":1.10", session_id=sid2))
        with self.assertRaises(helper.HelperError):
            self.svc.execute_operation(
                sender=":1.10", session_id=sid2, operation_id="apt.refresh", payload_json="{}"
            )

        sid3, _ = self.svc.open_session(
            sender=":1.10",
            mode="per_session",
            inactivity_timeout_minutes=15,
            allowed_operations=["apt.refresh"],
            plan_digest="abc",
            lock_on_screen_lock=True,
        )
        self.svc.revoke_by_logind_session("c1", reason="screen_locked")
        with self.assertRaises(helper.HelperError):
            self.svc.execute_operation(
                sender=":1.10", session_id=sid3, operation_id="apt.refresh", payload_json="{}"
            )

        sid4, _ = self.svc.open_session(
            sender=":1.10",
            mode="per_session",
            inactivity_timeout_minutes=15,
            allowed_operations=["apt.refresh"],
            plan_digest="abc",
            lock_on_screen_lock=True,
        )
        self.svc.revoke_by_sender(":1.10", reason="client_disconnected")
        with self.assertRaises(helper.HelperError):
            self.svc.execute_operation(
                sender=":1.10", session_id=sid4, operation_id="apt.refresh", payload_json="{}"
            )

    def test_safe_prune_directory_ignores_symlinks(self) -> None:
        with tempfile.TemporaryDirectory() as tmp:
            outside = Path(tmp) / "outside.gz"
            outside.write_text("keep me", encoding="utf-8")
            log_dir = Path(tmp) / "logs"
            log_dir.mkdir()
            (log_dir / "syslog.1").write_text("old", encoding="utf-8")
            (log_dir / "syslog.gz").write_text("gz", encoding="utf-8")
            (log_dir / "active.log").write_text("active", encoding="utf-8")
            os.symlink(outside, log_dir / "evil.gz")

            code, msg = helper.safe_prune_directory(
                str(log_dir), max_depth=3, matcher=helper._matches_rotated_log
            )
            self.assertEqual(code, 0)
            self.assertIn("Removed 2 file(s)", msg)
            self.assertTrue(outside.exists())
            self.assertTrue((log_dir / "active.log").exists())
            self.assertFalse((log_dir / "syslog.1").exists())
            self.assertFalse((log_dir / "syslog.gz").exists())

    def test_spoofed_caller_same_uid_different_sender_rejected(self) -> None:
        self.identities[":1.99"] = helper.CallerIdentity(
            sender=":1.99",
            uid=1000,
            pid=4242,
            proc_starttime="12345",
            logind_session_id="c1",
        )
        sid, _ = self.svc.open_session(
            sender=":1.10",
            mode="per_session",
            inactivity_timeout_minutes=15,
            allowed_operations=["apt.refresh"],
            plan_digest="abc",
            lock_on_screen_lock=True,
        )
        with self.assertRaises(helper.HelperError) as ctx:
            self.svc.execute_operation(
                sender=":1.99",
                session_id=sid,
                operation_id="apt.refresh",
                payload_json="{}",
            )
        self.assertTrue(ctx.exception.dbus_error.endswith("AccessDenied"))

    def test_hard_max_lifetime_cannot_be_extended_by_activity(self) -> None:
        sid, _ = self.svc.open_session(
            sender=":1.10",
            mode="per_session",
            inactivity_timeout_minutes=15,
            allowed_operations=["apt.refresh"],
            plan_digest="abc",
            lock_on_screen_lock=True,
        )
        # Keep activity every 10 minutes up to 50 minutes (still valid).
        for _ in range(5):
            self.clock.advance(600)
            code, _, _ = self.svc.execute_operation(
                sender=":1.10",
                session_id=sid,
                operation_id="apt.refresh",
                payload_json="{}",
            )
            self.assertEqual(code, 0)
        # Advance 10 more minutes -> 60 minutes hard cap reached even though
        # inactivity timeout (15 min) has not elapsed since last operation.
        self.clock.advance(600)
        with self.assertRaises(helper.HelperError) as ctx:
            self.svc.execute_operation(
                sender=":1.10",
                session_id=sid,
                operation_id="apt.refresh",
                payload_json="{}",
            )
        self.assertTrue(ctx.exception.dbus_error.endswith("SessionExpired"))

    def test_system_flatpak_operations_and_argument_validation(self) -> None:
        sid, _ = self.svc.open_session(
            sender=":1.10",
            mode="per_session",
            inactivity_timeout_minutes=15,
            allowed_operations=["flatpak.update", "flatpak.uninstall_unused"],
            plan_digest="fp",
            lock_on_screen_lock=True,
        )
        c1, _, _ = self.svc.execute_operation(
            sender=":1.10",
            session_id=sid,
            operation_id="flatpak.update",
            payload_json=json.dumps({"packages": ["org.gimp.GIMP"]}),
        )
        c2, _, _ = self.svc.execute_operation(
            sender=":1.10",
            session_id=sid,
            operation_id="flatpak.uninstall_unused",
            payload_json="{}",
        )
        self.assertEqual((c1, c2), (0, 0))
        self.assertIn(
            ["/usr/bin/flatpak", "update", "--system", "-y", "--noninteractive", "--", "org.gimp.GIMP"],
            self.calls,
        )
        self.assertIn(
            ["/usr/bin/flatpak", "uninstall", "--system", "--unused", "-y", "--noninteractive"],
            self.calls,
        )
        for bad_id in ["--system", "../bad", "org.gimp;rm", ""]:
            with self.assertRaises(helper.HelperError):
                self.svc.execute_operation(
                    sender=":1.10",
                    session_id=sid,
                    operation_id="flatpak.update",
                    payload_json=json.dumps({"packages": [bad_id]}),
                )

    def test_app_removal_operations_validated(self) -> None:
        sid, _ = self.svc.open_session(
            sender=":1.10",
            mode="per_session",
            inactivity_timeout_minutes=15,
            allowed_operations=["apt.remove", "snap.remove", "flatpak.uninstall"],
            plan_digest="remove-plan",
            lock_on_screen_lock=True,
        )
        c1, _, _ = self.svc.execute_operation(
            sender=":1.10",
            session_id=sid,
            operation_id="apt.remove",
            payload_json=json.dumps({"packages": ["vlc"]}),
        )
        c2, _, _ = self.svc.execute_operation(
            sender=":1.10",
            session_id=sid,
            operation_id="snap.remove",
            payload_json=json.dumps({"snaps": ["firefox"]}),
        )
        c3, _, _ = self.svc.execute_operation(
            sender=":1.10",
            session_id=sid,
            operation_id="flatpak.uninstall",
            payload_json=json.dumps({"packages": ["org.gimp.GIMP"]}),
        )
        self.assertEqual((c1, c2, c3), (0, 0, 0))
        self.assertIn(
            ["/usr/bin/apt-get", "remove", "-y", "--", "vlc"],
            self.calls,
        )
        self.assertIn(
            ["/usr/bin/snap", "remove", "--", "firefox"],
            self.calls,
        )
        self.assertIn(
            [
                "/usr/bin/flatpak",
                "uninstall",
                "--system",
                "-y",
                "--noninteractive",
                "--",
                "org.gimp.GIMP",
            ],
            self.calls,
        )

    def test_snap_remove_revision_fails_closed_when_snap_list_fails(self) -> None:
        def failing_runner(cmd: list[str]) -> tuple[int, str, str]:
            return (1, "", "snapd unavailable")

        svc = helper.MaintenanceService(
            identity_resolver=lambda s: self.identities[s],
            polkit_authorizer=lambda _id, _act: (True, False),
            command_runner=failing_runner,
            clock=self.clock,
        )
        sid, _ = svc.open_session(
            sender=":1.10",
            mode="per_session",
            inactivity_timeout_minutes=15,
            allowed_operations=["snap.remove_revision"],
            plan_digest="abc",
            lock_on_screen_lock=True,
        )
        with self.assertRaises(helper.HelperError) as ctx:
            svc.execute_operation(
                sender=":1.10",
                session_id=sid,
                operation_id="snap.remove_revision",
                payload_json=json.dumps(
                    {"targets": [{"name": "firefox", "revision": "1234"}]}
                ),
            )
        self.assertTrue(ctx.exception.dbus_error.endswith("CommandFailed"))


if __name__ == "__main__":
    unittest.main()
