#!/usr/bin/env python3
"""Reject MoonBit compilers older than the contest baseline."""

from __future__ import annotations

import os
import re
import subprocess
import sys

MIN_RELEASE = (1, 0, 0)
MIN_PRERELEASE = 1


def main() -> int:
    expected_moon = os.environ.get("MOONBIT_EXPECTED_VERSION")
    if expected_moon:
        moon_version = subprocess.check_output(
            ["moon", "version"],
            text=True,
        ).strip()
        match = re.search(r"\bmoon\s+(\S+)", moon_version)
        if match is None:
            raise SystemExit(
                f"cannot determine MoonBit tool version from: {moon_version}"
            )
        installed = match.group(1)
        if installed != expected_moon:
            raise SystemExit(
                f"expected pinned MoonBit version {expected_moon}; "
                f"found {installed}"
            )

    raw = subprocess.check_output(["moonc", "-v"], text=True).strip()
    match = re.fullmatch(
        r"v?(\d+)\.(\d+)\.(\d+)(?:-([\w.-]+))?(?:\+[\w.-]+)?(?:\s+.*)?",
        raw,
    )
    if not match:
        raise SystemExit(f"cannot determine compiler version from: {raw}")

    release = tuple(map(int, match.groups()[:3]))
    prerelease = match.group(4)
    if release < MIN_RELEASE:
        raise SystemExit(
            f"MoonLineage requires moonc >= 1.0.0-rc1; found {raw}"
        )
    if release == MIN_RELEASE and prerelease is not None:
        prerelease_match = re.fullmatch(r"rc([1-9]\d*)(?:\.[\w.-]+)?", prerelease)
        if prerelease_match is None:
            raise SystemExit(
                f"MoonLineage requires moonc >= 1.0.0-rc1; found {raw}"
            )
        if int(prerelease_match.group(1)) < MIN_PRERELEASE:
            raise SystemExit(
                f"MoonLineage requires moonc >= 1.0.0-rc1; found {raw}"
            )

    suffix = f" (pinned moon {expected_moon})" if expected_moon else ""
    print(f"MoonBit compiler requirement satisfied: {raw}{suffix}")
    return 0


if __name__ == "__main__":
    sys.exit(main())
