#!/usr/bin/env python3
"""Verify that the packed Mooncakes archive is complete and self-contained."""

from __future__ import annotations

import argparse
import re
import subprocess
import sys
import tempfile
import zipfile
from pathlib import Path

ROOT = Path(__file__).resolve().parents[1]


def release_files(source: Path) -> list[str]:
    files: set[str] = set()
    for pattern in ("*.mbt", "*.mbti", "moon.pkg", "moon.mod"):
        for path in source.rglob(pattern):
            relative = path.relative_to(source)
            if any(
                part in {"_build", ".mooncakes", ".git"} or part.startswith(".git")
                for part in relative.parts
            ):
                continue
            files.add(relative.as_posix())
    return sorted(files)


def run(command: list[str], cwd: Path, timeout: int = 180) -> subprocess.CompletedProcess[str]:
    result = subprocess.run(
        command,
        cwd=cwd,
        check=False,
        capture_output=True,
        text=True,
        encoding="utf-8",
        errors="replace",
        timeout=timeout,
    )
    if result.returncode != 0:
        raise AssertionError(
            f"command failed ({result.returncode}): {' '.join(command)}\n"
            f"{result.stdout}\n{result.stderr}"
        )
    return result


def extracted_module_root(directory: Path) -> Path:
    if (directory / "moon.mod").is_file():
        return directory
    children = [path for path in directory.iterdir() if path.is_dir()]
    if len(children) == 1 and (children[0] / "moon.mod").is_file():
        return children[0]
    raise AssertionError("packed archive does not contain one module root")


def main() -> int:
    parser = argparse.ArgumentParser()
    parser.add_argument("--moon", default="moon")
    args = parser.parse_args()

    manifest = (ROOT / "moon.mod").read_text(encoding="utf-8")
    match = re.search(r'^version\s*=\s*"([^"]+)"', manifest, re.MULTILINE)
    if match is None:
        raise AssertionError("moon.mod has no version")
    version = match.group(1)

    package_list = run([args.moon, "package", "--list"], ROOT)
    archive_dir = ROOT / "_build" / "publish"
    archives = sorted(
        archive_dir.glob(f"*-{version}.zip"),
        key=lambda path: path.stat().st_mtime,
    )
    if not archives:
        raise AssertionError(
            f"moon package did not create a version {version} archive:\n"
            f"{package_list.stdout}"
        )
    archive = archives[-1]

    expected_files = release_files(ROOT)
    with tempfile.TemporaryDirectory(prefix="moonlineage-package-") as temp:
        temp_root = Path(temp)
        unpacked = temp_root / "unpacked"
        unpacked.mkdir()
        with zipfile.ZipFile(archive) as package:
            package.extractall(unpacked)
        module_root = extracted_module_root(unpacked)

        missing = [
            relative
            for relative in expected_files
            if not (module_root / relative).is_file()
        ]
        if missing:
            raise AssertionError(f"package archive is missing source files: {missing}")

        required_examples = [
            Path("cmd/main/README.md"),
            Path("examples/orders-impact-report.html"),
        ]
        missing_examples = [
            str(relative)
            for relative in required_examples
            if not (module_root / relative).is_file()
        ]
        if missing_examples:
            raise AssertionError(
                f"package archive is missing CLI/example docs: {missing_examples}"
            )

        run([args.moon, "check", "--deny-warn"], module_root)
        test_result = run([args.moon, "test"], module_root)
        if "132, passed: 132, failed: 0." not in test_result.stdout:
            raise AssertionError(
                f"packed archive core tests did not report 132/132:\n"
                f"{test_result.stdout}"
            )

        report_path = temp_root / "package-report.html"
        run(
            [
                args.moon,
                "run",
                "cmd/main",
                "--",
                "report",
                "examples/orders.ndjson",
                str(report_path),
                "s3",
                "raw/orders",
            ],
            module_root,
        )
        expected_report = module_root / "examples" / "orders-impact-report.html"
        if report_path.read_bytes() != expected_report.read_bytes():
            raise AssertionError(
                "packed archive report differs from the checked-in example"
            )
        report_text = report_path.read_text(encoding="utf-8")
        if (
            '<svg class="graph"' not in report_text
            or "Content-Security-Policy" not in report_text
        ):
            raise AssertionError("packed archive report lost graph or CSP metadata")

        snapshot_path = temp_root / "package.snapshot.json"
        run(
            [
                args.moon,
                "run",
                "cmd/main",
                "--",
                "snapshot",
                "examples/orders.ndjson",
                str(snapshot_path),
            ],
            module_root,
        )
        snapshot_report_path = temp_root / "package-snapshot-report.html"
        run(
            [
                args.moon,
                "run",
                "cmd/main",
                "--",
                "--snapshot",
                str(snapshot_path),
                "report",
                str(snapshot_report_path),
                "s3",
                "raw/orders",
            ],
            module_root,
        )
        if (
            not snapshot_report_path.is_file()
            or '<svg class="graph"'
            not in snapshot_report_path.read_text(encoding="utf-8")
        ):
            raise AssertionError("packed archive snapshot report is incomplete")

    print(
        f"MoonLineage package archive: {len(expected_files)} source files, "
        "CLI/example docs, check, 132 tests, event report, and snapshot report passed"
    )
    return 0


if __name__ == "__main__":
    try:
        raise SystemExit(main())
    except Exception as error:
        print(f"package archive verification failed: {error}", file=sys.stderr)
        raise SystemExit(1)
