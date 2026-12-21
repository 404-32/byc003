#!/usr/bin/env python3
"""Resolve, check, and test the external-dependency MoonFrame adapter module."""

from __future__ import annotations

import argparse
import os
import subprocess
import sys
import time
from pathlib import Path

ROOT = Path(__file__).resolve().parents[1]
ADAPTER = ROOT / "examples" / "moonframe-adapter"


def run(moon: str, args: list[str]) -> subprocess.CompletedProcess[str]:
    environment = os.environ.copy()
    if os.name == "nt":
        environment["GIT_CONFIG_COUNT"] = "1"
        environment["GIT_CONFIG_KEY_0"] = "http.sslBackend"
        environment["GIT_CONFIG_VALUE_0"] = "openssl"
    return subprocess.run(
        [moon, *args],
        cwd=ADAPTER,
        check=False,
        capture_output=True,
        text=True,
        encoding="utf-8",
        errors="replace",
        env=environment,
    )


def checked(moon: str, args: list[str]) -> subprocess.CompletedProcess[str]:
    result = run(moon, args)
    print(f"$ moon {' '.join(args)}")
    if result.stdout:
        print(result.stdout, end="" if result.stdout.endswith("\n") else "\n")
    if result.stderr:
        print(result.stderr, end="" if result.stderr.endswith("\n") else "\n")
    if result.returncode != 0:
        details = f"{result.stdout}\n{result.stderr}".strip()
        raise AssertionError(
            f"moon {' '.join(args)} failed: {result.returncode}\n{details}"
        )
    return result


def verify(moon: str) -> None:
    for attempt in range(1, 4):
        result = run(moon, ["update"])
        if result.returncode == 0:
            break
        print(f"moon update attempt {attempt} failed:")
        print(result.stdout)
        print(result.stderr)
        if attempt == 3:
            raise AssertionError("Mooncakes dependency refresh failed after 3 attempts")
        time.sleep(5)

    checked(moon, ["tree"])
    checked(moon, ["check", "--deny-warn"])
    tests = checked(moon, ["test"])
    if "Total tests: 8, passed: 8, failed: 0." not in tests.stdout:
        raise AssertionError(
            "MoonFrame adapter module tests did not report 8/8 passing:\n"
            f"{tests.stdout}"
        )
    native_tests = checked(moon, ["test", "--target", "native"])
    if "Total tests: 8, passed: 8, failed: 0." not in native_tests.stdout:
        raise AssertionError(
            "MoonFrame adapter native tests did not report 8/8 passing:\n"
            f"{native_tests.stdout}"
        )


def main() -> int:
    sys.stdout.reconfigure(encoding="utf-8", errors="replace")
    sys.stderr.reconfigure(encoding="utf-8", errors="replace")
    parser = argparse.ArgumentParser()
    parser.add_argument("--moon", default="moon")
    args = parser.parse_args()

    try:
        verify(args.moon)
    except Exception as error:
        message = str(error)
        escaped = (
            message.replace("%", "%25")
            .replace("\r", "%0D")
            .replace("\n", "%0A")
        )
        print(f"::error title=MoonFrame adapter verification failed::{escaped}")
        return 1
    print("MoonFrame adapter module: dependency resolution, check, and tests passed")
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
