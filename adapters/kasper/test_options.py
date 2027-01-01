"""Run in the Kasper environment. No JAX inference or model assets required."""

import json
import unittest
from pathlib import Path

from worker import resolve


class ConfigTests(unittest.TestCase):
    def test_defaults(self):
        options = json.loads(Path(__file__).with_name("options.json").read_text())
        self.assertEqual(resolve({})[0], options["defaults"])
        for checkpoint in options["checkpoints"]:
            config, _ = resolve({"checkpoint": checkpoint})
            self.assertEqual(config["checkpoint"], checkpoint)

    def test_invalid_overrides(self):
        for config in (
            None,
            [],
            [["checkpoint", "s42"]],
            {"checkpoint": "unknown"},
            {"overlap": True},
            {"overlap": 0.01},
            {"overlap": float("nan")},
            {"finger_release": 1},
            {"decoder": "unknown"},
            {"onset_threshold": float("inf")},
            {"other": 0},
        ):
            with (
                self.subTest(config=config),
                self.assertRaises((ValueError, TypeError)),
            ):
                resolve(config)


if __name__ == "__main__":
    unittest.main()
