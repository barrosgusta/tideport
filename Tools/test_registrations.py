# SPDX-License-Identifier: GPL-2.0-or-later
import plistlib
import tempfile
import unittest
from pathlib import Path

from registrations import HOSTS, check, records


class RegistrationTests(unittest.TestCase):
    def setUp(self):
        folder = tempfile.TemporaryDirectory()
        self.addCleanup(folder.cleanup)
        self.root = Path(folder.name)
        self.build = self.root / "build"

    def make_app(self, base, host=HOSTS[0]):
        app = base / "Tideport.app"
        widget = app / "Contents/PlugIns/TideportActivity.appex"
        for bundle, identifier in [(app, host), (widget, host + ".Activity")]:
            (bundle / "Contents").mkdir(parents=True)
            (bundle / "Contents/Info.plist").write_bytes(plistlib.dumps({"CFBundleIdentifier": identifier}))
        return host + ".Activity", widget

    def test_no_install_and_separate_channels(self):
        self.assertFalse(check([], self.build))
        app = self.make_app(self.root)
        dev = self.make_app(self.build, HOSTS[1])
        self.assertFalse(check([app, app, dev], self.build))

    def test_duplicate_and_unregistered_build(self):
        app = self.make_app(self.root)
        duplicate = self.make_app(self.build / "copied")
        self.assertTrue(check([app], self.build))
        self.assertTrue(check([app, duplicate], self.root / "other"))

    def test_widget_cannot_belong_to_the_other_channel(self):
        identifier, widget = self.make_app(self.root)
        info = widget.parents[2] / "Contents/Info.plist"
        info.write_bytes(plistlib.dumps({"CFBundleIdentifier": HOSTS[1]}))
        self.assertTrue(check([(identifier, widget)], self.build))

    def test_stale_external_volume_and_missing_host(self):
        identifier, widget = self.make_app(self.root / "Old Drive")
        lines = [f"path:  {widget} (0xde80)", "name: test", f"identifier: {identifier}"]
        self.assertEqual(list(records(lines)), [(identifier, widget)])
        (widget.parents[2] / "Contents/Info.plist").unlink()
        self.assertTrue(check(records(lines), self.build))
        self.assertTrue(check([(identifier, self.root / "missing.appex")], self.build))
        with self.assertRaises(ValueError):
            list(records(["unrecognized dump"]))
