#!/usr/bin/env python3
"""Reject MoonBit compilers older than the contest baseline."""

from __future__ import annotations

import re
import subprocess
import sys

MIN_RELEASE = (1, 0, 0)
MIN_PRERELEASE = 1


def main() -> int:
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

    print(f"MoonBit compiler requirement satisfied: {raw}")
    return 0


if __name__ == "__main__":
    sys.exit(main())
