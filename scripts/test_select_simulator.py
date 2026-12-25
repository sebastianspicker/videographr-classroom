from __future__ import annotations

import json
import sys
import unittest
from pathlib import Path

sys.path.insert(0, str(Path(__file__).resolve().parent))

from select_simulator import select_identifier

PREFIX = "com.apple.CoreSimulator.SimRuntime."


def devices(runtimes: str) -> dict:
    return json.loads(runtimes)["devices"]


def iphone(name: str, udid: str, available: bool = True) -> dict:
    return {
        "name": name,
        "udid": udid,
        "isAvailable": available,
        "deviceTypeIdentifier": "com.apple.CoreSimulator.SimDeviceType." + name.replace(" ", "-"),
    }


def fixture(**runtimes: list[dict]) -> dict:
    return devices(json.dumps({"devices": {PREFIX + key.replace("_", "-"): value for key, value in runtimes.items()}}))


class SelectIdentifierTests(unittest.TestCase):
    def test_runtime_below_minimum_is_skipped(self) -> None:
        data = fixture(iOS_16_4=[iphone("iPhone 11", "old")], iOS_17_0=[iphone("iPhone 16", "new")])
        self.assertEqual(select_identifier(data), "new")

    def test_newest_runtime_wins_over_device_name(self) -> None:
        data = fixture(
            iOS_17_5=[iphone("iPhone 15", "a")],
            iOS_18_2=[iphone("iPhone 16", "b")],
            iOS_26_0=[iphone("iPhone 17", "c")],
        )
        self.assertEqual(select_identifier(data), "c")

    def test_runtime_without_usable_iphone_falls_back(self) -> None:
        data = fixture(iOS_18_0=[iphone("iPhone 16", "gone", available=False)], iOS_17_0=[iphone("iPhone 15", "ok")])
        self.assertEqual(select_identifier(data), "ok")

    def test_only_old_or_other_platforms_yields_nothing(self) -> None:
        data = fixture(iOS_16_0=[iphone("iPhone 14", "old")], watchOS_11_0=[iphone("iPhone 16", "watch")])
        self.assertIsNone(select_identifier(data))


if __name__ == "__main__":
    unittest.main()
