"""Print the configured or deterministic available iPhone simulator identifier."""

from __future__ import annotations

import json
import os
import re
import subprocess
import sys

# The app's deployment target; older runtimes cannot run its tests.
MINIMUM_IOS = (17, 0)


def ios_version(runtime_identifier: str) -> tuple[int, ...] | None:
    match = re.search(r"\.iOS-(\d+(?:-\d+)*)$", runtime_identifier)
    return tuple(int(part) for part in match.group(1).split("-")) if match else None


def select_identifier(devices: dict[str, list[dict]]) -> str | None:
    """Newest usable iOS runtime first, then the first iPhone by name and identifier."""
    runtimes = sorted(
        (
            (version, runtime)
            for runtime in devices
            if (version := ios_version(runtime)) and version >= MINIMUM_IOS
        ),
        reverse=True,
    )
    for _, runtime in runtimes:
        candidates = [
            device
            for device in devices[runtime]
            if device.get("isAvailable")
            and "iPhone" in device.get("deviceTypeIdentifier", "")
            and device.get("udid")
        ]
        if candidates:
            return min(candidates, key=lambda device: (device.get("name", ""), device["udid"]))["udid"]
    return None


def main() -> int:
    configured_identifier = os.environ.get("VIDEOGRAPHR_SIMULATOR_ID")
    if configured_identifier:
        print(configured_identifier)
        return 0

    try:
        result = subprocess.run(
            ["xcrun", "simctl", "list", "devices", "available", "-j"],
            check=False,
            capture_output=True,
            text=True,
        )
    except OSError as error:
        print(f"could not run xcrun simctl: {error}", file=sys.stderr)
        return 1
    if result.returncode != 0:
        print(f"could not list available simulators: {result.stderr.strip()}", file=sys.stderr)
        return result.returncode or 1

    try:
        devices = json.loads(result.stdout).get("devices", {})
    except json.JSONDecodeError as error:
        print(f"could not parse available simulators: {error}", file=sys.stderr)
        return 1

    selected = select_identifier(devices)
    if not selected:
        print(
            "no available iPhone simulator with iOS 17 or newer found; "
            "boot or install one, or set VIDEOGRAPHR_SIMULATOR_ID",
            file=sys.stderr,
        )
        return 1

    print(selected)
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
