"""Run inside the adapter environment. No checkpoints or inference required."""

import unittest

from worker import OPTIONS, resolve


class ConfigTests(unittest.TestCase):
    def test_defaults(self):
        self.assertEqual(resolve({}), OPTIONS["defaults"])
        for checkpoint in OPTIONS["checkpoints"]:
            self.assertEqual(
                resolve({"checkpoint": checkpoint})["checkpoint"], checkpoint
            )

    def test_invalid_overrides(self):
        for config in (
            None,
            [],
            {"hop": True},
            {"segment": "16"},
            {"threads": True},
            {"interval_bias": False},
            {"hop": float("nan")},
            {"interval_bias": float("inf")},
            {"merge_incomplete": 0},
            {"hop": 16},
            {"other": 0},
        ):
            with (
                self.subTest(config=config),
                self.assertRaises((ValueError, TypeError)),
            ):
                resolve(config)


if __name__ == "__main__":
    unittest.main()
