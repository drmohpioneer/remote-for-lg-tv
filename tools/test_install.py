"""Installer contract tests. All commands and all persistent paths are isolated."""
import argparse
import datetime as dt
import json
import plistlib
import subprocess
import sys
import tempfile
import unittest
from pathlib import Path
from unittest.mock import patch

if __package__:
    from . import install as app
else:
    import install as app


class InstallerTests(unittest.TestCase):
    def setUp(self):
        temp = tempfile.TemporaryDirectory()
        self.addCleanup(temp.cleanup)
        home = Path(temp.name)
        root = home / "source"
        state = home / "state"
        profiles = home / "profiles"
        for directory in (root / "Config", profiles):
            directory.mkdir(parents=True)
        clock = dt.datetime(2030, 1, 1, tzinfo=dt.timezone.utc)
        self.args = argparse.Namespace(team=None, device=None, force=False)
        self.teams = ["sample"]
        self.phones = [self.phone("first")]
        self.broken = set()
        self.build_error = False
        self.installs = []
        self.calls = []
        for mock in (
            patch.multiple(app, HOME=home, ROOT=root, STATE_DIR=state, STATE=state / "state.json",
                           BUILD=state / "build", APP=state / "build/App", PROFILES=profiles,
                           LOCAL=root / "Config/Local.xcconfig", PLIST=home / "job.plist"),
            patch.object(app, "now", return_value=clock),
            patch.object(app, "say"),
            patch.object(subprocess, "run", side_effect=self.command),
            patch.object(subprocess, "Popen", side_effect=AssertionError("Unexpected process")),
        ):
            mock.start()
            self.addCleanup(mock.stop)

    @staticmethod
    def phone(uid):
        return {"hardwareProperties": {"deviceType": "iPhone", "udid": uid},
                "connectionProperties": {"pairingState": "paired", "tunnelState": "connected"},
                "deviceProperties": {"name": uid, "developerModeStatus": "enabled"}}

    def profile(self, device, days, bundle):
        return plistlib.dumps({"ExpirationDate": (app.now() + dt.timedelta(days=days)).replace(tzinfo=None),
                               "ProvisionedDevices": [device],
                               "Entitlements": {"application-identifier": "sample." + bundle}})

    def command(self, argv, **kwargs):
        cmd = list(map(str, argv))
        self.calls.append(cmd)
        out, err, code = "", "", 0
        if cmd[:2] == ["defaults", "export"]:
            teams = [{"teamID": name} for name in self.teams]
            out = plistlib.dumps({"IDEProvisioningTeams": {"account": teams}})
        elif cmd[:2] == ["security", "cms"]:
            path = Path(cmd[-1])
            self.assertIn(app.HOME, path.parents)
            out = path.read_bytes()
        elif cmd == ["xcodebuild", "-version"]:
            out = "Xcode test"
        elif cmd[:2] == ["xcodebuild", "-project"]:
            if self.build_error:
                self.assertFalse(list(app.PROFILES.glob("*.mobileprovision")))
                code, err = 1, "error: simulated build failure"
            else:
                uid = cmd[cmd.index("-destination") + 1].split("id=")[1]
                app.APP.mkdir(parents=True, exist_ok=True)
                (app.APP / "embedded.mobileprovision").write_bytes(
                    self.profile(uid, 7, app.read_local()["APP_BUNDLE_ID"]))
        elif cmd[:4] == ["xcrun", "devicectl", "list", "devices"]:
            Path(cmd[-1]).write_text(json.dumps({"result": {"devices": self.phones}}))
        elif cmd[:5] == ["xcrun", "devicectl", "device", "install", "app"]:
            uid = cmd[cmd.index("--device") + 1]
            self.installs.append(uid)
            if uid in self.broken:
                code, err = 1, "locked"
        else:
            self.fail("Unexpected command " + str(cmd))
        return subprocess.CompletedProcess(cmd, code, out, err)

    def test_check_is_read_only(self):
        with patch.object(sys, "platform", "darwin"), patch.object(sys, "argv", ["install.py", "--check"]):
            self.assertEqual(app.main(), 0)
        self.assertFalse(app.STATE_DIR.exists())
        self.assertFalse(app.LOCAL.exists())

    def test_id_created_once(self):
        first = app.write_local(app.pick_team(None))
        self.assertRegex(first, r"^io\.github\.tvremote\.u[0-9a-f]{8}$")
        self.assertEqual(app.write_local("sample"), first)
        self.assertEqual(app.read_local()["APP_BUNDLE_ID"], first)

    def test_no_team(self):
        self.teams.clear()
        with self.assertRaisesRegex(app.NeedsPerson, "No Apple account"):
            app.pick_team(None)

    def test_team_choice(self):
        self.teams.append("second")
        with self.assertRaisesRegex(app.NeedsPerson, "--team second"):
            app.pick_team(None)
        self.assertEqual(app.pick_team("second"), "second")

    def test_no_phone(self):
        self.phones.clear()
        with self.assertRaisesRegex(app.NeedsPerson, "No iPhone"):
            app.pick_phone(None)

    def test_developer_mode_off(self):
        self.phones[0]["deviceProperties"]["developerModeStatus"] = "disabled"
        with self.assertRaisesRegex(app.NeedsPerson, "Developer Mode"):
            app.pick_phone(None)

    def test_build_failure_restores_profile(self):
        app.STATE_DIR.mkdir()
        bundle = app.write_local("sample")
        old = app.PROFILES / "old.mobileprovision"
        original = self.profile("first", 2, bundle)
        old.write_bytes(original)
        self.build_error = True
        with self.assertRaisesRegex(RuntimeError, "simulated build failure"):
            app.build(bundle, "first")
        self.assertEqual(old.read_bytes(), original)
        self.assertEqual(list(app.STATE_DIR.iterdir()), [])

    def seed(self, **days):
        app.STATE_DIR.mkdir()
        app.save_state({"phones": {uid: {"name": uid, "expires": (app.now() + dt.timedelta(days=d)).isoformat()}
                                   for uid, d in days.items()}})

    def test_renew_at_four_days_only(self):
        self.seed(first=4, later=5)
        self.assertEqual(app.cmd_renew(self.args), 0)
        self.assertEqual(self.installs, ["first"])
        self.calls.clear()
        self.assertEqual(app.cmd_renew(self.args), 0)
        self.assertEqual(self.calls, [])

    def test_failed_phone_stays_due(self):
        self.phones.append(self.phone("second"))
        self.seed(first=3, second=4)
        self.broken.add("first")
        self.assertEqual(app.cmd_renew(self.args), 1)
        phones = app.load_state()["phones"]
        self.assertEqual(app.time_left(phones["first"]), dt.timedelta(days=3))
        self.assertEqual(app.time_left(phones["second"]), dt.timedelta(days=7))
        self.broken.clear()
        self.assertEqual(app.cmd_renew(self.args), 0)
        self.assertEqual(self.installs, ["first", "second", "first"])

    def test_protected_folders_refused_before_scheduling(self):
        self.seed(first=3)
        for name in ("Desktop", "Documents", "Downloads"):
            with self.subTest(name=name), patch.object(app, "ROOT", app.HOME / name / "nested/source"):
                with self.assertRaisesRegex(app.NeedsPerson, name):
                    app.cmd_auto_renew(self.args)
                self.assertFalse(app.PLIST.exists())
                self.assertFalse(self.calls)


if __name__ == "__main__":
    unittest.main()
