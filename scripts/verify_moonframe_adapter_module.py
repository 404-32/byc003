#!/usr/bin/env python3
"""Test the MoonFrame adapter against local and published MoonLineage."""

from __future__ import annotations

import argparse
import os
import shutil
import subprocess
import sys
import tempfile
import time
from pathlib import Path

ROOT = Path(__file__).resolve().parents[1]
ADAPTER = ROOT / "examples" / "moonframe-adapter"


def run(
    moon: str,
    args: list[str],
    cwd: Path = ADAPTER,
) -> subprocess.CompletedProcess[str]:
    environment = os.environ.copy()
    if os.name == "nt":
        environment["GIT_CONFIG_COUNT"] = "1"
        environment["GIT_CONFIG_KEY_0"] = "http.sslBackend"
        environment["GIT_CONFIG_VALUE_0"] = "openssl"
    return subprocess.run(
        [moon, *args],
        cwd=cwd,
        check=False,
        capture_output=True,
        text=True,
        encoding="utf-8",
        errors="replace",
        env=environment,
    )


def checked(
    moon: str,
    args: list[str],
    cwd: Path = ADAPTER,
) -> subprocess.CompletedProcess[str]:
    result = run(moon, args, cwd)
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


def refresh_dependencies(moon: str, cwd: Path) -> None:
    for attempt in range(1, 4):
        result = run(moon, ["update"], cwd)
        if result.returncode == 0:
            break
        print(f"moon update attempt {attempt} failed:")
        print(result.stdout)
        print(result.stderr)
        if attempt == 3:
            raise AssertionError("Mooncakes dependency refresh failed after 3 attempts")
        time.sleep(5)


def moonlineage_tree_line(tree_output: str) -> str:
    for line in tree_output.splitlines():
        if "404-32/moonlineage ->" in line:
            return line
    raise AssertionError(
        f"MoonLineage dependency is missing from moon tree:\n{tree_output}"
    )


def verify_checkout(moon: str) -> None:
    with tempfile.TemporaryDirectory(
        prefix="moonlineage-adapter-workspace-",
    ) as temp:
        workspace = Path(temp) / "moonlineage"
        shutil.copytree(
            ROOT,
            workspace,
            ignore=shutil.ignore_patterns(
                "_build",
                ".mooncakes",
                ".git",
                "__pycache__",
                "*.pyc",
            ),
        )
        (workspace / "moon.work").write_text(
            'members = [\n  ".",\n  "./examples/moonframe-adapter",\n]\n',
            encoding="utf-8",
        )
        adapter_copy = workspace / "examples" / "moonframe-adapter"
        refresh_dependencies(moon, adapter_copy)
        tree = checked(moon, ["tree"], adapter_copy)
        dependency = moonlineage_tree_line(tree.stdout)
        if (
            "[workspace member]" not in dependency
            or "(local " not in dependency
        ):
            raise AssertionError(
                "adapter checkout must resolve MoonLineage from the "
                f"temporary workspace:\n{dependency}\n{tree.stdout}"
            )
        checked(moon, ["check", "--deny-warn"], adapter_copy)
        tests = checked(
            moon,
            ["test", "-p", "404-32/moonlineage_moonframe_adapter"],
            adapter_copy,
        )
        if "Total tests: 11, passed: 11, failed: 0." not in tests.stdout:
            raise AssertionError(
                "current-source MoonFrame adapter tests did not report 11/11 "
                f"passing:\n{tests.stdout}"
            )
        native_tests = checked(
            moon,
            [
                "test",
                "-p",
                "404-32/moonlineage_moonframe_adapter",
                "--target",
                "native",
            ],
            adapter_copy,
        )
        if "Total tests: 11, passed: 11, failed: 0." not in native_tests.stdout:
            raise AssertionError(
                "current-source MoonFrame adapter native tests did not "
                f"report 11/11 passing:\n{native_tests.stdout}"
            )


def verify_published_dependency(moon: str) -> None:
    with tempfile.TemporaryDirectory(prefix="moonlineage-adapter-release-") as temp:
        isolated = Path(temp) / "moonframe-adapter"
        shutil.copytree(
            ADAPTER,
            isolated,
            ignore=shutil.ignore_patterns("_build", ".mooncakes"),
        )
        refresh_dependencies(moon, isolated)
        tree = checked(moon, ["tree"], isolated)
        dependency = moonlineage_tree_line(tree.stdout)
        if (
            "404-32/moonlineage@0.21.10" not in dependency
            or "(local " in dependency
            or "[workspace member]" in dependency
        ):
            raise AssertionError(
                "isolated adapter copy did not resolve the published "
                "MoonLineage dependency:\n"
                f"{dependency}\n{tree.stdout}"
            )
        checked(moon, ["check", "--deny-warn"], isolated)
        tests = checked(
            moon,
            ["test", "-p", "404-32/moonlineage_moonframe_adapter"],
            isolated,
        )
        if "Total tests: 11, passed: 11, failed: 0." not in tests.stdout:
            raise AssertionError(
                "published-dependency adapter tests did not report 11/11 "
                f"passing:\n{tests.stdout}"
            )
        native_tests = checked(
            moon,
            [
                "test",
                "-p",
                "404-32/moonlineage_moonframe_adapter",
                "--target",
                "native",
            ],
            isolated,
        )
        if "Total tests: 11, passed: 11, failed: 0." not in native_tests.stdout:
            raise AssertionError(
                "published-dependency adapter native tests did not report "
                f"11/11 passing:\n{native_tests.stdout}"
            )


def main() -> int:
    sys.stdout.reconfigure(encoding="utf-8", errors="replace")
    sys.stderr.reconfigure(encoding="utf-8", errors="replace")
    parser = argparse.ArgumentParser()
    parser.add_argument("--moon", default="moon")
    args = parser.parse_args()

    try:
        verify_checkout(args.moon)
        verify_published_dependency(args.moon)
    except Exception as error:
        message = str(error)
        escaped = (
            message.replace("%", "%25")
            .replace("\r", "%0D")
            .replace("\n", "%0A")
        )
        print(f"::error title=MoonFrame adapter verification failed::{escaped}")
        return 1
    print(
        "MoonFrame adapter module: workspace and published-dependency "
        "check/build/test passed"
    )
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
