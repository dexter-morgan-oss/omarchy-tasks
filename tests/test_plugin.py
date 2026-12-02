#!/usr/bin/env python3
"""Checks for the Omarchy bar-widget plugin shipped with Tasks."""

import json
import os
import re
import unittest

ROOT = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
PLUGIN_DIR = os.path.join(ROOT, "omarchy-plugin")
MANIFEST = os.path.join(PLUGIN_DIR, "manifest.json")
PANEL = os.path.join(PLUGIN_DIR, "Panel.qml")


def read(path):
    with open(path, encoding="utf-8") as fh:
        return fh.read()


def app_version():
    match = re.search(r'^VERSION = "([^"]+)"', read(os.path.join(ROOT, "tasks.py")),
                      re.MULTILINE)
    return match.group(1) if match else None


class TestManifest(unittest.TestCase):
    def setUp(self):
        self.manifest = json.loads(read(MANIFEST))

    def test_identity(self):
        self.assertEqual(self.manifest["schemaVersion"], 1)
        self.assertEqual(self.manifest["id"], "dexter.tasks")
        self.assertEqual(self.manifest["name"], "Tasks")
        self.assertEqual(self.manifest["author"], "P Ragul")
        self.assertEqual(self.manifest["license"], "MIT")

    def test_version_matches_app(self):
        self.assertEqual(self.manifest["version"], app_version())

    def test_is_a_bar_widget(self):
        self.assertIn("bar-widget", self.manifest["kinds"])
        entry = self.manifest["entryPoints"]["barWidget"]
        self.assertTrue(os.path.isfile(os.path.join(PLUGIN_DIR, entry)))
        self.assertEqual(self.manifest["barWidget"]["category"], "Productivity")
        self.assertFalse(self.manifest["barWidget"]["allowMultiple"])


class TestPanel(unittest.TestCase):
    def setUp(self):
        self.qml = read(PANEL)

    def test_targets_the_plugin_id(self):
        self.assertIn('moduleName: "dexter.tasks"', self.qml)
        self.assertIn('ipcTarget: "dexter.tasks"', self.qml)

    def test_has_open_close_ipc(self):
        for method in ("open", "close", "show", "hide", "toggle"):
            self.assertRegex(self.qml, rf"function {method}\(\)")

    def test_writes_through_the_cli(self):
        self.assertIn("tasks add", self.qml)
        self.assertIn('tasks update "$@"', self.qml)
        self.assertIn('tasks rm "$1"', self.qml)
        self.assertIn("tasks clear-done", self.qml)
        self.assertIn('"done"', self.qml)

    def test_compact_board_supports_drag_and_drop(self):
        self.assertIn("Drag.active", self.qml)
        self.assertIn("DropArea {", self.qml)
        self.assertIn("drop.source.task", self.qml)

    def test_uses_omarchy_panel_primitives(self):
        for primitive in ("Panel {", "KeyboardPanel {", "PanelKeyCatcher {",
                          "BarIconButton {"):
            self.assertIn(primitive, self.qml)

    def test_no_debug_logging(self):
        self.assertNotIn("console.log", self.qml)


if __name__ == "__main__":
    unittest.main(verbosity=2)
