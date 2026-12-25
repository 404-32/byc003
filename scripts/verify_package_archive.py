#!/usr/bin/env python3
"""Verify that the packed Mooncakes archive is complete and self-contained."""

from __future__ import annotations

import argparse
import os
import re
import subprocess
import sys
import tempfile
import zipfile
from pathlib import Path

ROOT = Path(__file__).resolve().parents[1]
sys.path.insert(0, str(Path(__file__).resolve().parent))
from verify_release_consumer import consumer_test_source  # noqa: E402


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
        workspace = temp_root / "workspace"
        unpacked = workspace / "moonlineage"
        unpacked.mkdir(parents=True)
        with zipfile.ZipFile(archive) as package:
            forbidden_entries = [
                name
                for name in package.namelist()
                if any(
                    part in {"_build", ".mooncakes", "__pycache__", "moon.work"}
                    or part.endswith(".pyc")
                    for part in Path(name).parts
                )
            ]
            if forbidden_entries:
                raise AssertionError(
                    f"package archive contains build/workspace junk: "
                    f"{forbidden_entries[:8]}"
                )
            package.extractall(unpacked)
        module_root = extracted_module_root(unpacked)

        missing = [
            relative
            for relative in expected_files
            if not (module_root / relative).is_file()
        ]
        if missing:
            raise AssertionError(f"package archive is missing source files: {missing}")
        mismatched = []
        for relative in expected_files:
            checkout_bytes = (ROOT / relative).read_bytes().replace(b"\r\n", b"\n")
            packed_bytes = (module_root / relative).read_bytes().replace(
                b"\r\n",
                b"\n",
            )
            if checkout_bytes != packed_bytes:
                mismatched.append(relative)
        if mismatched:
            raise AssertionError(
                f"package archive source bytes differ from checkout: {mismatched}"
            )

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
        if "135, passed: 135, failed: 0." not in test_result.stdout:
            raise AssertionError(
                f"packed archive core tests did not report 135/135:\n"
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
        native_report_path = temp_root / "package-native-report.html"
        run(
            [
                args.moon,
                "run",
                "--target",
                "native",
                "cmd/main",
                "--",
                "report",
                "examples/orders.ndjson",
                str(native_report_path),
                "s3",
                "raw/orders",
            ],
            module_root,
        )
        if native_report_path.read_bytes() != report_path.read_bytes():
            raise AssertionError(
                "packed archive native report differs from the default-target report"
            )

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
        native_snapshot_report_path = temp_root / "package-native-snapshot-report.html"
        run(
            [
                args.moon,
                "run",
                "--target",
                "native",
                "cmd/main",
                "--",
                "--snapshot",
                str(snapshot_path),
                "report",
                str(native_snapshot_report_path),
                "s3",
                "raw/orders",
            ],
            module_root,
        )
        if native_snapshot_report_path.read_bytes() != snapshot_report_path.read_bytes():
            raise AssertionError(
                "packed archive native snapshot report differs from the "
                "default-target report"
            )

        consumer = workspace / "consumer"
        consumer.mkdir(parents=True)
        module_member = os.path.relpath(module_root, workspace).replace("\\", "/")
        (workspace / "moon.work").write_text(
            'members = [\n'
            f'  "./{module_member}",\n'
            '  "./consumer",\n'
            ']\n',
            encoding="utf-8",
        )
        (consumer / "moon.mod").write_text(
            'name = "404-32/releasecheck"\n\n'
            'version = "0.1.0"\n\n'
            'preferred_target = "wasm"\n\n'
            'import {\n'
            f'  "404-32/moonlineage@{version}",\n'
            '}\n',
            encoding="utf-8",
        )
        (consumer / "moon.pkg").write_text(
            'import {\n'
            '  "404-32/moonlineage",\n'
            '  "moonbitlang/core/json",\n'
            '} for "test"\n',
            encoding="utf-8",
        )
        (consumer / "consumer_test.mbt").write_text(
            consumer_test_source(),
            encoding="utf-8",
        )
        run([args.moon, "check", "--deny-warn"], consumer)
        consumer_tests = run(
            [args.moon, "test", "-p", "404-32/releasecheck"],
            consumer,
        )
        if "Total tests: 5, passed: 5, failed: 0." not in consumer_tests.stdout:
            raise AssertionError(
                "packed archive public API tests did not report 5/5:\n"
                f"{consumer_tests.stdout}"
            )
        consumer_native = run(
            [
                args.moon,
                "test",
                "-p",
                "404-32/releasecheck",
                "--target",
                "native",
            ],
            consumer,
        )
        if "Total tests: 5, passed: 5, failed: 0." not in consumer_native.stdout:
            raise AssertionError(
                "packed archive native public API tests did not report 5/5:\n"
                f"{consumer_native.stdout}"
            )

    print(
        f"MoonLineage package archive: {len(expected_files)} source files, "
        "CLI/example docs, check, 135 tests, default+native event/snapshot "
        "reports, and "
        "5 default+native consumer API tests passed"
    )
    return 0


if __name__ == "__main__":
    try:
        raise SystemExit(main())
    except Exception as error:
        print(f"package archive verification failed: {error}", file=sys.stderr)
        raise SystemExit(1)
