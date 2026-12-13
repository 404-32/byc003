#!/usr/bin/env python3
"""Verify an exact Mooncakes release from a clean temporary consumer project."""

from __future__ import annotations

import argparse
import hashlib
import json
import os
import re
import subprocess
import tempfile
from pathlib import Path

ROOT = Path(__file__).resolve().parents[1]
PACKAGE = "404-32/moonlineage"


def release_files(source: Path) -> list[str]:
    files = set()
    for pattern in ("*.mbt", "*.mbti", "moon.pkg", "moon.mod"):
        for path in source.rglob(pattern):
            relative = path.relative_to(source)
            if any(
                part == "_build" or part == ".mooncakes" or part.startswith(".git")
                for part in relative.parts
            ):
                continue
            files.add(relative.as_posix())
    return sorted(files)


def run(command: list[str], cwd: Path) -> subprocess.CompletedProcess[str]:
    environment = os.environ.copy()
    if os.name == "nt":
        environment["GIT_CONFIG_COUNT"] = "1"
        environment["GIT_CONFIG_KEY_0"] = "http.sslBackend"
        environment["GIT_CONFIG_VALUE_0"] = "openssl"
    result = subprocess.run(
        command,
        cwd=cwd,
        check=False,
        capture_output=True,
        text=True,
        encoding="utf-8",
        errors="replace",
        env=environment,
    )
    if result.returncode != 0:
        raise AssertionError(
            f"command failed ({result.returncode}): {' '.join(command)}\n"
            f"{result.stdout}\n{result.stderr}"
        )
    return result


def sha256(path: Path) -> str:
    return hashlib.sha256(path.read_bytes()).hexdigest()


def main() -> int:
    parser = argparse.ArgumentParser()
    parser.add_argument("--moon", default="moon")
    parser.add_argument("--source-root", default=str(ROOT))
    parser.add_argument("--version")
    parser.add_argument("--output")
    args = parser.parse_args()

    source = Path(args.source_root).resolve()
    manifest = (source / "moon.mod").read_text(encoding="utf-8")
    match = re.search(r'^version\s*=\s*"([^"]+)"', manifest, re.MULTILINE)
    if not match:
        raise AssertionError("local moon.mod has no version")
    version = args.version or match.group(1)

    status = run(["git", "status", "--porcelain"], source).stdout.strip()
    if status:
        raise AssertionError("source checkout must be clean before release verification")
    commit = run(["git", "rev-parse", "HEAD"], source).stdout.strip()

    with tempfile.TemporaryDirectory(prefix="moonlineage-release-") as temp:
        consumer = Path(temp)
        (consumer / "moon.mod").write_text(
            'name = "404-32/releasecheck"\n\n'
            'version = "0.1.0"\n\n'
            'preferred_target = "wasm"\n',
            encoding="utf-8",
        )
        (consumer / "consumer.mbt").write_text(
            "// Public API release verification.\n",
            encoding="utf-8",
        )
        run([args.moon, "add", f"{PACKAGE}@{version}"], consumer)

        installed_root = consumer / ".mooncakes" / "404-32" / "moonlineage"
        if not installed_root.is_dir():
            raise AssertionError(f"exact package was not installed at {installed_root}")
        installed_manifest = (installed_root / "moon.mod").read_text(encoding="utf-8")
        if f'version = "{version}"' not in installed_manifest:
            raise AssertionError(f"installed version does not match requested {version}")

        hashes = {}
        for relative in release_files(source):
            local_path = source / relative
            installed_path = installed_root / relative
            if not local_path.is_file() or not installed_path.is_file():
                raise AssertionError(f"release file is missing: {relative}")
            local_hash = sha256(local_path)
            installed_hash = sha256(installed_path)
            if local_hash != installed_hash:
                raise AssertionError(f"published file differs from checkout: {relative}")
            hashes[relative] = local_hash

        (consumer / "moon.pkg").write_text(
            'import {\n  "404-32/moonlineage",\n} for "test"\n',
            encoding="utf-8",
        )
        (consumer / "consumer_test.mbt").write_text(
            "///|\n"
            'test "published graph query API" {\n'
            "  let graph = @moonlineage.LineageGraph::new()\n"
            '  let input = @moonlineage.DatasetId::new("check", "input")\n'
            '  let output = @moonlineage.DatasetId::new("check", "output")\n'
            "  let event = @moonlineage.LineageEvent::new(\n"
            '    "2026-12-11T13:00:00Z",\n'
            '    "https://github.com/404-32/byc003",\n'
            "    @moonlineage.Complete,\n"
            '    "73333333-3333-4333-8333-333333333333",\n'
            '    @moonlineage.JobId::new("check", "copy"),\n'
            "    [@moonlineage.DatasetRef::new(input)],\n"
            "    [@moonlineage.DatasetRef::new(output)],\n"
            "  )\n"
            "  ignore(graph.ingest([event]))\n"
            "  assert_eq(graph.downstream_datasets(input), [output])\n"
            "  assert_eq(\n"
            "    graph.impacted_jobs(input),\n"
            '    [@moonlineage.JobId::new("check", "copy")],\n'
            "  )\n"
            "}\n",
            encoding="utf-8",
        )
        run([args.moon, "check", "--deny-warn"], consumer)
        test_result = run([args.moon, "test"], consumer)

    report = {
        "schema": "moonlineage.release-consumer-verification.v1",
        "package": PACKAGE,
        "version": version,
        "source_commit": commit,
        "installed_exact_version": True,
        "public_api_test_passed": "Total tests: 1, passed: 1, failed: 0."
        in test_result.stdout,
        "critical_file_sha256": hashes,
    }
    encoded = json.dumps(report, indent=2)
    print(encoded)
    if args.output:
        Path(args.output).write_text(encoded + "\n", encoding="utf-8")
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
