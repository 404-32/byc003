#!/usr/bin/env python3
"""End-to-end verification for the MoonFrame CSV-to-Parquet adapter."""

from __future__ import annotations

import argparse
import gzip
import json
import os
import signal
import shutil
import stat
import subprocess
import sys
import tempfile
import threading
import time
from pathlib import Path

ROOT = Path(__file__).resolve().parents[1]
ADAPTER = ROOT / "examples" / "moonframe-adapter"
FIXTURE = ADAPTER / "data" / "orders.csv"

sys.path.insert(0, str(ROOT / "scripts"))
from verify_openlineage import (  # noqa: E402
    build_consumer_event,
    validate_with_official_schema,
)


def lock_shard_for_path(path: Path) -> str:
    parent = os.path.realpath(str(path.parent))
    identity = "".join(
        chr(ord(char) + 32) if "A" <= char <= "Z" else char
        for char in parent
    )
    value = 14695981039346656037
    encoded = identity.encode("utf-16-le")
    for offset in range(0, len(encoded), 2):
        unit = encoded[offset] | (encoded[offset + 1] << 8)
        value = ((value ^ unit) * 1099511628211) & 0xFFFFFFFFFFFFFFFF
    return format(value % 4096, "x")


def run(
    command: list[str],
    cwd: Path,
    expected: int = 0,
    env: dict[str, str] | None = None,
) -> subprocess.CompletedProcess[str]:
    result = subprocess.run(
        command,
        cwd=cwd,
        check=False,
        capture_output=True,
        text=True,
        encoding="utf-8",
        env=env,
    )
    if result.returncode != expected:
        raise AssertionError(
            f"command returned {result.returncode}, expected {expected}: "
            f"{' '.join(command)}\n{result.stdout}\n{result.stderr}"
        )
    return result


def kill_process_tree(process: subprocess.Popen[str]) -> None:
    if process.poll() is not None:
        return
    if os.name == "nt":
        subprocess.run(
            ["taskkill", "/F", "/T", "/PID", str(process.pid)],
            check=False,
            stdout=subprocess.DEVNULL,
            stderr=subprocess.DEVNULL,
        )
    else:
        try:
            os.killpg(os.getpgid(process.pid), signal.SIGKILL)
        except ProcessLookupError:
            pass
    try:
        process.communicate(timeout=10)
    except subprocess.TimeoutExpired:
        process.kill()
        process.communicate(timeout=10)


def main() -> int:
    parser = argparse.ArgumentParser()
    parser.add_argument("--moon", default="moon")
    args = parser.parse_args()

    with tempfile.TemporaryDirectory(prefix="moonlineage-moonframe-") as temp:
        root = Path(temp)
        transaction_temp = Path(tempfile.gettempdir())
        parquet = root / "orders.parquet"
        events = root / "events.ndjson"
        run(
            [
                args.moon,
                "run",
                "cmd/main",
                "--",
                str(FIXTURE),
                str(parquet),
                str(events),
            ],
            ADAPTER,
        )

        if not parquet.is_file() or parquet.read_bytes()[:4] != b"PAR1":
            raise AssertionError("adapter did not produce a Parquet file")
        event_objects = [
            json.loads(line)
            for line in events.read_text(encoding="utf-8").splitlines()
            if line.strip()
        ]
        if [event["eventType"] for event in event_objects] != ["START", "COMPLETE"]:
            raise AssertionError("adapter must emit START then COMPLETE")
        if len({event["run"]["runId"] for event in event_objects}) != 1:
            raise AssertionError("adapter events must share one run ID")
        complete = event_objects[1]
        if len(complete.get("inputs", [])) != 1 or len(complete.get("outputs", [])) != 1:
            raise AssertionError("complete event must contain input and output datasets")
        output_schema = complete["outputs"][0]["facets"]["schema"]
        fields = output_schema["fields"]
        if [field["name"] for field in fields] != [
            "order_id",
            "customer_id",
            "amount",
            "status",
        ]:
            raise AssertionError(f"unexpected output schema: {fields!r}")

        for index, event in enumerate(event_objects):
            source = root / f"event-{index}.json"
            roundtrip = root / f"event-{index}.roundtrip.json"
            source.write_text(json.dumps(event), encoding="utf-8")
            run(
                [
                    args.moon,
                    "run",
                    "cmd/main",
                    "--",
                    "roundtrip",
                    str(source),
                    str(roundtrip),
                ],
                ROOT,
            )
            roundtrip_object = json.loads(roundtrip.read_text(encoding="utf-8"))
            if event != roundtrip_object:
                raise AssertionError(f"event {index} changed in round trip")
            validate_with_official_schema(event)
            validate_with_official_schema(roundtrip_object)

        native_parquet = root / "native-orders.parquet"
        native_events = root / "native-events.ndjson"
        run(
            [
                args.moon,
                "run",
                "--target",
                "native",
                "cmd/main",
                "--",
                str(FIXTURE),
                str(native_parquet),
                str(native_events),
            ],
            ADAPTER,
        )
        if (
            not native_parquet.is_file()
            or native_parquet.read_bytes()[:4] != b"PAR1"
        ):
            raise AssertionError("native adapter did not produce a Parquet file")
        native_objects = [
            json.loads(line)
            for line in native_events.read_text(encoding="utf-8").splitlines()
            if line.strip()
        ]
        if [event["eventType"] for event in native_objects] != [
            "START",
            "COMPLETE",
        ]:
            raise AssertionError("native adapter must emit START then COMPLETE")
        for event in native_objects:
            validate_with_official_schema(event)

        build_consumer_event(complete)

        custom_parquet = root / "custom.parquet"
        custom_events = root / "custom.ndjson"
        custom_run_id = "aaaaaaaa-aaaa-4aaa-8aaa-aaaaaaaaaaaa"
        custom_start = "2026-12-15T10:00:00+08:00"
        custom_complete = "2026-12-15T03:01:00Z"
        run(
            [
                args.moon,
                "run",
                "cmd/main",
                "--",
                str(FIXTURE),
                str(custom_parquet),
                str(custom_events),
                custom_run_id,
                custom_start,
                custom_complete,
            ],
            ADAPTER,
        )
        custom_objects = [
            json.loads(line)
            for line in custom_events.read_text(encoding="utf-8").splitlines()
            if line.strip()
        ]
        if [event.get("run", {}).get("runId") for event in custom_objects] != [
            custom_run_id,
            custom_run_id,
        ]:
            raise AssertionError("adapter did not preserve explicit run metadata")
        if [event.get("eventTime") for event in custom_objects] != [
            custom_start,
            custom_complete,
        ]:
            raise AssertionError("adapter did not preserve explicit event times")
        for event in custom_objects:
            validate_with_official_schema(event)

        collision_path = root / "collision-output"
        collision = run(
            [
                args.moon,
                "run",
                "cmd/main",
                "--",
                str(FIXTURE),
                str(collision_path),
                str(collision_path),
            ],
            ADAPTER,
            expected=2,
        )
        if "must be distinct" not in collision.stderr:
            raise AssertionError("path collision diagnostic is missing")
        if collision_path.exists():
            raise AssertionError("path collision must not overwrite an output")

        fixture_before = FIXTURE.read_bytes()
        alias_input = FIXTURE.parent / ".." / "data" / "orders.csv"
        alias_collision = run(
            [
                args.moon,
                "run",
                "cmd/main",
                "--",
                str(FIXTURE),
                str(alias_input),
                str(root / "alias-collision.ndjson"),
            ],
            ADAPTER,
            expected=2,
        )
        if "must be distinct" not in alias_collision.stderr:
            raise AssertionError("alias path collision diagnostic is missing")
        if FIXTURE.read_bytes() != fixture_before:
            raise AssertionError("alias path collision overwrote the CSV input")

        nonexistent_root = root / "nonexistent-output-alias"
        nonexistent_root.mkdir()
        (nonexistent_root / "sub").mkdir()
        alias_output = nonexistent_root / "result.parquet"
        alias_events = nonexistent_root / "sub" / ".." / "result.parquet"
        nonexistent_alias = run(
            [
                args.moon,
                "run",
                "cmd/main",
                "--",
                str(FIXTURE),
                str(alias_output),
                str(alias_events),
            ],
            ADAPTER,
            expected=2,
        )
        if "must be distinct" not in nonexistent_alias.stderr:
            raise AssertionError(
                "nonexistent output alias collision diagnostic is missing"
            )
        if alias_output.exists():
            raise AssertionError(
                "nonexistent output alias collision created an output"
            )

        hardlink_input = root / "hardlink-input.csv"
        hardlink_output = root / "hardlink-output.parquet"
        hardlink_events = root / "hardlink-events.ndjson"
        shutil.copyfile(FIXTURE, hardlink_input)
        hardlink_before = hardlink_input.read_bytes()
        os.link(hardlink_input, hardlink_output)
        hardlink = run(
            [
                args.moon,
                "run",
                "cmd/main",
                "--",
                str(hardlink_input),
                str(hardlink_output),
                str(hardlink_events),
            ],
            ADAPTER,
        )
        if "adapter: 4 input rows, 4 output rows, 4 columns" not in hardlink.stdout:
            raise AssertionError("hardlink-safe Parquet output summary is missing")
        if hardlink_input.read_bytes() != hardlink_before:
            raise AssertionError("hardlink Parquet output overwrote the CSV input")
        if os.path.samefile(hardlink_input, hardlink_output):
            raise AssertionError(
                "atomic Parquet publication did not detach the output hardlink"
            )
        if hardlink_output.read_bytes()[:4] != b"PAR1" or not hardlink_events.is_file():
            raise AssertionError("hardlink Parquet or lineage output is missing")
        if list(root.glob(".moonlineage-parquet-*")):
            raise AssertionError("atomic Parquet publication left a temporary file")
        if (
            list(root.glob(".moonlineage-tmp-*"))
            or list(root.glob(".moonlineage-alias-*"))
        ):
            raise AssertionError("adapter check left an event temp or alias probe")

        long_ext = ".parquet"
        long_name_len = min(240, 250 - len(str(root)) - 1)
        if long_name_len <= len(long_ext) + 20:
            raise AssertionError(
                "adapter test temp directory is too long for near-limit filename guard"
            )
        long_parquet = root / (
            "p" * (long_name_len - len(long_ext)) + long_ext
        )
        long_events = root / (
            "e" * (long_name_len - len(".ndjson")) + ".ndjson"
        )
        long_name = run(
            [
                args.moon,
                "run",
                "cmd/main",
                "--",
                str(FIXTURE),
                str(long_parquet),
                str(long_events),
            ],
            ADAPTER,
        )
        if (
            long_parquet.read_bytes()[:4] != b"PAR1"
            or not long_events.is_file()
            or list(root.glob(".moonlineage-parquet-*"))
            or list(root.glob(".moonlineage-tmp-*"))
            or list(root.glob(".moonlineage-alias-*"))
        ):
            raise AssertionError(
                "near-limit Parquet destination failed or left staging files: "
                f"{long_name.stderr}"
            )

        long_parent_length = 257
        long_component = long_parent_length - len(str(root)) - 1
        if not (1 <= long_component <= 255):
            raise AssertionError(
                "adapter test temp directory cannot fit the max-path parent guard"
            )
        long_parent = root / ("d" * long_component)
        long_parent.mkdir()
        max_path_parquet = long_parent / "0"
        max_path_events = long_parent / "1"
        max_path_run = run(
            [
                args.moon,
                "run",
                "cmd/main",
                "--",
                str(FIXTURE),
                str(max_path_parquet),
                str(max_path_events),
            ],
            ADAPTER,
        )
        if (
            len(str(max_path_parquet)) != 259
            or len(str(max_path_events)) != 259
            or max_path_parquet.read_bytes()[:4] != b"PAR1"
            or not max_path_events.is_file()
            or sorted(path.name for path in long_parent.iterdir()) != ["0", "1"]
        ):
            raise AssertionError(
                "adapter max-path atomic outputs failed or left staging files: "
                f"{max_path_run.stderr}"
            )

        if os.name == "nt":
            case_root = root / "case-alias"
            case_root.mkdir()
            case_output = case_root / "Result.Parquet"
            case_events = case_root / "result.parquet"
            case_alias = run(
                [
                    args.moon,
                    "run",
                    "cmd/main",
                    "--",
                    str(FIXTURE),
                    str(case_output),
                    str(case_events),
                ],
                ADAPTER,
                expected=2,
            )
            if "must be distinct" not in case_alias.stderr:
                raise AssertionError(
                    "Windows case-insensitive output alias was not rejected"
                )
            if case_output.exists():
                raise AssertionError(
                    "Windows case-insensitive alias created an output"
                )
            unicode_case_root = root / "unicode-case-alias"
            unicode_case_root.mkdir()
            unicode_case_output = unicode_case_root / "Ä.parquet"
            unicode_case_events = unicode_case_root / "ä.parquet"
            unicode_case_alias = run(
                [
                    args.moon,
                    "run",
                    "cmd/main",
                    "--",
                    str(FIXTURE),
                    str(unicode_case_output),
                    str(unicode_case_events),
                ],
                ADAPTER,
                expected=2,
            )
            if "must be distinct" not in unicode_case_alias.stderr:
                raise AssertionError(
                    "Windows Unicode case-insensitive output alias was not rejected"
                )
            if list(unicode_case_root.iterdir()):
                raise AssertionError(
                    "Windows Unicode case alias created an output"
                )
            long_alias_stem = (
                "p" * (long_name_len - len(long_ext) - 1) + "x"
            )
            long_alias_output = root / (long_alias_stem + ".parquet")
            long_alias_events = root / (long_alias_stem.upper() + ".Parquet")
            long_alias = run(
                [
                    args.moon,
                    "run",
                    "cmd/main",
                    "--",
                    str(FIXTURE),
                    str(long_alias_output),
                    str(long_alias_events),
                ],
                ADAPTER,
                expected=2,
            )
            if (
                "must be distinct" not in long_alias.stderr
                or long_alias_output.exists()
                or list(root.glob(".moonlineage-alias-*"))
            ):
                raise AssertionError(
                    "near-limit Unicode case alias was not rejected cleanly"
                )

        missing_event_parent_output = root / "missing-event-parent.parquet"
        missing_event_parent = root / "missing-event-dir" / "events.ndjson"
        missing_event_result = run(
            [
                args.moon,
                "run",
                "cmd/main",
                "--",
                str(FIXTURE),
                str(missing_event_parent_output),
                str(missing_event_parent),
            ],
            ADAPTER,
            expected=2,
        )
        if (
            "event output parent directory is unavailable"
            not in missing_event_result.stderr
        ):
            raise AssertionError("missing event parent diagnostic is missing")
        if missing_event_parent_output.exists() or missing_event_parent.exists():
            raise AssertionError(
                "missing event parent must fail before writing outputs"
            )

        missing_parquet_parent_output = (
            root / "missing-parquet-dir" / "orders.parquet"
        )
        missing_parquet_parent_events = root / "missing-parquet.ndjson"
        missing_parquet_result = run(
            [
                args.moon,
                "run",
                "cmd/main",
                "--",
                str(FIXTURE),
                str(missing_parquet_parent_output),
                str(missing_parquet_parent_events),
            ],
            ADAPTER,
            expected=2,
        )
        if (
            "Parquet output parent directory is unavailable"
            not in missing_parquet_result.stderr
        ):
            raise AssertionError("missing Parquet parent diagnostic is missing")
        if (
            missing_parquet_parent_output.exists()
            or missing_parquet_parent_events.exists()
        ):
            raise AssertionError(
                "missing Parquet parent must fail before writing outputs"
            )

        invalid_parquet = root / "invalid-metadata.parquet"
        invalid_events = root / "invalid-metadata.ndjson"
        invalid_metadata = run(
            [
                args.moon,
                "run",
                "cmd/main",
                "--",
                str(FIXTURE),
                str(invalid_parquet),
                str(invalid_events),
                "not-a-uuid",
                "2026-12-15T02:00:00Z",
                "2026-12-15T03:00:00Z",
            ],
            ADAPTER,
            expected=2,
        )
        if "runId" not in invalid_metadata.stderr:
            raise AssertionError("invalid run metadata diagnostic is missing")
        if invalid_parquet.exists() or invalid_events.exists():
            raise AssertionError("invalid metadata must fail before writing outputs")

        inverted_parquet = root / "inverted-time.parquet"
        inverted_events = root / "inverted-time.ndjson"
        inverted = run(
            [
                args.moon,
                "run",
                "cmd/main",
                "--",
                str(FIXTURE),
                str(inverted_parquet),
                str(inverted_events),
                "bbbbbbbb-bbbb-4bbb-8bbb-bbbbbbbbbbbb",
                "2026-12-15T03:01:00Z",
                "2026-12-15T03:00:00Z",
            ],
            ADAPTER,
            expected=2,
        )
        if "precedes start time" not in inverted.stderr:
            raise AssertionError("inverted time diagnostic is missing")
        if inverted_parquet.exists() or inverted_events.exists():
            raise AssertionError("inverted time range must fail before writing outputs")

        leap_parquet = root / "leap-adjacent.parquet"
        leap_events = root / "leap-adjacent.ndjson"
        leap_run = run(
            [
                args.moon,
                "run",
                "cmd/main",
                "--",
                str(FIXTURE),
                str(leap_parquet),
                str(leap_events),
                "bbbbbbbb-bbbb-4bbb-8bbb-bbbbbbbbbbbc",
                "2016-12-31T23:59:59Z",
                "2016-12-31T23:59:60Z",
            ],
            ADAPTER,
        )
        if (
            "adapter: 4 input rows, 4 output rows, 4 columns"
            not in leap_run.stdout
            or leap_parquet.read_bytes()[:4] != b"PAR1"
            or not leap_events.is_file()
        ):
            raise AssertionError(
                "a completion at :60 must sort after a start at :59"
            )
        illegal_leap_parquet = root / "illegal-leap.parquet"
        illegal_leap_events = root / "illegal-leap.ndjson"
        illegal_leap = run(
            [
                args.moon,
                "run",
                "cmd/main",
                "--",
                str(FIXTURE),
                str(illegal_leap_parquet),
                str(illegal_leap_events),
                "bbbbbbbb-bbbb-4bbb-8bbb-bbbbbbbbbbbd",
                "2026-12-01T12:34:59Z",
                "2026-12-01T12:34:60Z",
            ],
            ADAPTER,
            expected=2,
        )
        if "invalid run metadata" not in illegal_leap.stderr:
            raise AssertionError("illegal leap-second diagnostic is missing")
        if illegal_leap_parquet.exists() or illegal_leap_events.exists():
            raise AssertionError(
                "an illegal leap second must fail before writing outputs"
            )

        directory_input = root / "directory-input"
        directory_input.mkdir()
        directory_parquet = root / "directory-input.parquet"
        directory_events = root / "directory-input.ndjson"
        directory = run(
            [
                args.moon,
                "run",
                "cmd/main",
                "--",
                str(directory_input),
                str(directory_parquet),
                str(directory_events),
            ],
            ADAPTER,
            expected=2,
        )
        if "regular file" not in directory.stderr:
            raise AssertionError("directory input diagnostic is missing")
        if directory_parquet.exists() or directory_events.exists():
            raise AssertionError("directory input must fail before creating outputs")

        bad_csv = root / "bad.csv"
        bad_csv.write_text(
            "order_id,amount\nA-1,10\n",
            encoding="utf-8",
        )
        bad_events = root / "bad.ndjson"
        bad = run(
            [
                args.moon,
                "run",
                "cmd/main",
                "--",
                str(bad_csv),
                str(root / "bad.parquet"),
                str(bad_events),
            ],
            ADAPTER,
            expected=2,
        )
        if "customer_id" not in bad.stderr:
            raise AssertionError("missing-column failure is not actionable")
        if bad_events.exists():
            raise AssertionError("failed adapter run must not emit lineage events")

        invalid_utf8_csv = root / "invalid-utf8.csv"
        invalid_utf8_csv.write_bytes(b"order_id,amount\nA-1,\xff\n")
        invalid_utf8_parquet = root / "invalid-utf8.parquet"
        invalid_utf8_events = root / "invalid-utf8.ndjson"
        invalid_utf8 = run(
            [
                args.moon,
                "run",
                "cmd/main",
                "--",
                str(invalid_utf8_csv),
                str(invalid_utf8_parquet),
                str(invalid_utf8_events),
            ],
            ADAPTER,
            expected=2,
        )
        if (
            "MalformedText" not in invalid_utf8.stderr
            or invalid_utf8_parquet.exists()
            or invalid_utf8_events.exists()
        ):
            raise AssertionError(
                "invalid UTF-8 CSV must fail on the locked-handle read without "
                f"creating outputs: {invalid_utf8.stderr}"
            )

        gzip_csv = root / "orders.csv.gz"
        gzip_csv.write_bytes(gzip.compress(FIXTURE.read_bytes()))
        gzip_parquet = root / "gzip-orders.parquet"
        gzip_events = root / "gzip-events.ndjson"
        gzip_run = run(
            [
                args.moon,
                "run",
                "cmd/main",
                "--",
                str(gzip_csv),
                str(gzip_parquet),
                str(gzip_events),
            ],
            ADAPTER,
        )
        if (
            "adapter: 4 input rows, 4 output rows, 4 columns"
            not in gzip_run.stdout
            or gzip_parquet.read_bytes()[:4] != b"PAR1"
            or not gzip_events.is_file()
        ):
            raise AssertionError(
                "gzip-compressed CSV must retain normal adapter behavior: "
                f"{gzip_run.stdout}\n{gzip_run.stderr}"
            )

        gzip_bomb = root / "oversized.csv.gz"
        gzip_bomb.write_bytes(gzip.compress(b"a" * (67_108_864 + 1)))
        gzip_bomb_parquet = root / "gzip-bomb.parquet"
        gzip_bomb_events = root / "gzip-bomb.ndjson"
        gzip_bomb_run = run(
            [
                args.moon,
                "run",
                "cmd/main",
                "--",
                str(gzip_bomb),
                str(gzip_bomb_parquet),
                str(gzip_bomb_events),
            ],
            ADAPTER,
            expected=2,
        )
        if (
            "decompressed size exceeds the 67108864-byte limit"
            not in gzip_bomb_run.stderr
            or gzip_bomb_parquet.exists()
            or gzip_bomb_events.exists()
        ):
            raise AssertionError(
                "oversized gzip expansion must fail before creating outputs: "
                f"{gzip_bomb_run.stderr}"
            )

        concurrent_golden_parquet = root / "concurrent-golden.parquet"
        concurrent_golden_events = root / "concurrent-golden.ndjson"
        run(
            [
                args.moon,
                "run",
                "cmd/main",
                "--",
                str(FIXTURE),
                str(concurrent_golden_parquet),
                str(concurrent_golden_events),
            ],
            ADAPTER,
        )
        big_csv = root / "concurrent-big.csv"
        big_csv.write_text(
            "order_id,customer_id,amount,status\n"
            + "".join(
                f"B{index},c{index % 97},{index % 1000},paid\n"
                for index in range(120_000)
            ),
            encoding="utf-8",
        )
        concurrent_parquet = root / "concurrent.parquet"
        concurrent_events = root / "concurrent.ndjson"
        first_run_id = "cccccccc-cccc-4ccc-8ccc-ccccccccccc1"
        second_run_id = "cccccccc-cccc-4ccc-8ccc-ccccccccccc2"
        first_process = subprocess.Popen(
            [
                args.moon,
                "run",
                "cmd/main",
                "--",
                str(big_csv),
                str(concurrent_parquet),
                str(concurrent_events),
                first_run_id,
                "2026-12-22T22:00:00Z",
                "2026-12-22T22:01:00Z",
            ],
            cwd=ADAPTER,
            stdout=subprocess.PIPE,
            stderr=subprocess.PIPE,
            text=True,
            encoding="utf-8",
        )
        first_manifest = (
            transaction_temp
            / f"moonlineage-adapter-{first_run_id}.txn.json"
        )
        deadline = time.monotonic() + 20
        while not first_manifest.exists() and time.monotonic() < deadline:
            if first_process.poll() is not None:
                break
            time.sleep(0.005)
        if not first_manifest.exists():
            first_process.kill()
            first_stdout, first_stderr = first_process.communicate()
            raise AssertionError(
                "first concurrent adapter did not enter its transaction: "
                f"{first_stdout}\n{first_stderr}"
            )
        if os.name != "nt":
            manifest_mode = first_manifest.stat().st_mode & 0o777
            if manifest_mode & 0o077 != 0:
                first_process.kill()
                first_process.communicate()
                raise AssertionError(
                    "transaction manifest must not be readable by other "
                    f"users: mode {oct(manifest_mode)}"
                )
        second_process = subprocess.Popen(
            [
                args.moon,
                "run",
                "cmd/main",
                "--",
                str(FIXTURE),
                str(concurrent_parquet),
                str(concurrent_events),
                second_run_id,
                "2026-12-22T22:02:00Z",
                "2026-12-22T22:03:00Z",
            ],
            cwd=ADAPTER,
            stdout=subprocess.PIPE,
            stderr=subprocess.PIPE,
            text=True,
            encoding="utf-8",
        )
        first_finished_first = False
        try:
            second_deadline = time.monotonic() + 30
            while time.monotonic() < second_deadline:
                first_status = first_process.poll()
                second_status = second_process.poll()
                if first_status is not None:
                    first_finished_first = True
                    break
                if second_status is not None:
                    break
                time.sleep(0.005)
            first_stdout, first_stderr = first_process.communicate(timeout=30)
            second_stdout, second_stderr = second_process.communicate(
                timeout=30
            )
        finally:
            for process in (first_process, second_process):
                if process.poll() is None:
                    process.kill()
                    process.communicate()
        if (
            first_process.returncode != 0
            or second_process.returncode != 0
            or not first_finished_first
        ):
            raise AssertionError(
                "same-output adapter runs must serialize: "
                f"first={first_process.returncode} "
                f"second={second_process.returncode} "
                f"ordered={first_finished_first}\n"
                f"{first_stdout}\n{first_stderr}\n"
                f"{second_stdout}\n{second_stderr}"
            )
        final_events = [
            json.loads(line)
            for line in concurrent_events.read_text(
                encoding="utf-8"
            ).splitlines()
            if line.strip()
        ]
        if (
            final_events[0]["run"]["runId"] != second_run_id
            or concurrent_parquet.read_bytes()
            != concurrent_golden_parquet.read_bytes()
        ):
            raise AssertionError(
                "serialized concurrent runs published mixed Parquet/event "
                "outputs"
            )

        race_parquet = root / "recover-race.parquet"
        race_events = root / "recover-race.ndjson"
        race_run_id = "cccccccc-cccc-4ccc-8ccc-ccccccccccc4"
        race_manifest = (
            transaction_temp
            / f"moonlineage-adapter-{race_run_id}.txn.json"
        )
        race_owner = subprocess.Popen(
            [
                args.moon,
                "run",
                "cmd/main",
                "--",
                str(big_csv),
                str(race_parquet),
                str(race_events),
                race_run_id,
                "2026-12-22T22:06:00Z",
                "2026-12-22T22:07:00Z",
            ],
            cwd=ADAPTER,
            stdout=subprocess.PIPE,
            stderr=subprocess.PIPE,
            text=True,
            encoding="utf-8",
        )
        race_recovery = None
        try:
            race_deadline = time.monotonic() + 30
            while (
                not race_manifest.exists()
                and race_deadline > time.monotonic()
                and race_owner.poll() is None
            ):
                time.sleep(0.002)
            if not race_manifest.exists():
                raise AssertionError(
                    "recovery race owner did not publish a prepared manifest"
                )
            race_recovery = subprocess.Popen(
                [
                    args.moon,
                    "run",
                    "cmd/main",
                    "--",
                    "recover",
                    race_run_id,
                ],
                cwd=ADAPTER,
                stdout=subprocess.PIPE,
                stderr=subprocess.PIPE,
                text=True,
                encoding="utf-8",
            )
            race_owner_stdout, race_owner_stderr = race_owner.communicate(
                timeout=60
            )
            race_recovery_stdout, race_recovery_stderr = (
                race_recovery.communicate(timeout=60)
            )
        finally:
            for process in (race_owner, race_recovery):
                if process is not None and process.poll() is None:
                    process.kill()
                    process.communicate()
        race_events_payload = (
            [
                json.loads(line)
                for line in race_events.read_text(encoding="utf-8").splitlines()
                if line.strip()
            ]
            if race_events.exists()
            else []
        )
        if (
            race_owner.returncode != 0
            or race_recovery is None
            or race_recovery.returncode != 2
            or not race_parquet.is_file()
            or race_parquet.read_bytes()[:4] != b"PAR1"
            or not race_events_payload
            or any(
                event.get("run", {}).get("runId") != race_run_id
                for event in race_events_payload
            )
            or race_manifest.exists()
        ):
            raise AssertionError(
                "concurrent recovery must not roll back a transaction it "
                "observed before acquiring the output locks: "
                f"owner={race_owner.returncode} recovery="
                f"{race_recovery.returncode if race_recovery else None}\n"
                f"{race_owner_stdout}\n{race_owner_stderr}\n"
                f"{race_recovery_stdout}\n{race_recovery_stderr}"
            )

        visible_parquet = root / "visible-update.parquet"
        visible_events = root / "visible-update.ndjson"
        visible_parquet.write_bytes(b"old-visible-parquet")
        visible_events.write_bytes(b"old-visible-events")
        visible_process = subprocess.Popen(
            [
                args.moon,
                "run",
                "cmd/main",
                "--",
                str(big_csv),
                str(visible_parquet),
                str(visible_events),
                "dddddddd-dddd-4ddd-8ddd-ddddddddddd1",
                "2026-12-22T22:04:00Z",
                "2026-12-22T22:05:00Z",
            ],
            cwd=ADAPTER,
            stdout=subprocess.PIPE,
            stderr=subprocess.PIPE,
            text=True,
            encoding="utf-8",
        )
        visible_missing = 0
        visible_polls = 0
        try:
            visible_deadline = time.monotonic() + 60
            while visible_process.poll() is None:
                visible_polls += 1
                if not visible_parquet.exists() or not visible_events.exists():
                    visible_missing += 1
                if time.monotonic() > visible_deadline:
                    visible_process.kill()
                    raise AssertionError(
                        "existing-output visibility run exceeded 60 seconds"
                    )
                time.sleep(0.002)
            visible_stdout, visible_stderr = visible_process.communicate(timeout=10)
        finally:
            if visible_process.poll() is None:
                visible_process.kill()
                visible_process.communicate()
        if (
            visible_process.returncode != 0
            or visible_polls == 0
            or visible_missing != 0
            or visible_parquet.read_bytes()[:4] != b"PAR1"
            or not visible_events.is_file()
        ):
            raise AssertionError(
                "existing outputs disappeared while a successful replacement "
                f"was being prepared: polls={visible_polls} "
                f"missing={visible_missing}\n{visible_stdout}\n{visible_stderr}"
            )

        interrupted_run_id = "dddddddd-dddd-4ddd-8ddd-ddddddddddd2"
        interrupted_parquet = root / "interrupted-update.parquet"
        interrupted_events = root / "interrupted-update.ndjson"
        interrupted_parquet.write_bytes(b"old-interrupted-parquet")
        interrupted_events.write_bytes(b"old-interrupted-events")
        interrupted_process = subprocess.Popen(
            [
                args.moon,
                "run",
                "cmd/main",
                "--",
                str(big_csv),
                str(interrupted_parquet),
                str(interrupted_events),
                interrupted_run_id,
                "2026-12-22T22:06:00Z",
                "2026-12-22T22:07:00Z",
            ],
            cwd=ADAPTER,
            stdout=subprocess.PIPE,
            stderr=subprocess.PIPE,
            text=True,
            encoding="utf-8",
            **({"start_new_session": True} if os.name != "nt" else {}),
        )
        interrupted_manifest = (
            transaction_temp
            / f"moonlineage-adapter-{interrupted_run_id}.txn.json"
        )
        try:
            interrupted_deadline = time.monotonic() + 20
            while (
                not interrupted_manifest.exists()
                and time.monotonic() < interrupted_deadline
            ):
                if interrupted_process.poll() is not None:
                    break
                time.sleep(0.002)
            if not interrupted_manifest.exists():
                raise AssertionError(
                    "staged interruption run did not create its manifest"
                )
            kill_process_tree(interrupted_process)
        finally:
            if interrupted_process.poll() is None:
                kill_process_tree(interrupted_process)
        if (
            interrupted_parquet.read_bytes() != b"old-interrupted-parquet"
            or interrupted_events.read_bytes() != b"old-interrupted-events"
        ):
            raise AssertionError(
                "abrupt interruption before publication must leave existing "
                "outputs visible and unchanged"
            )
        interrupted_recovery = run(
            [
                args.moon,
                "run",
                "cmd/main",
                "--",
                "recover",
                interrupted_run_id,
            ],
            ADAPTER,
        )
        if (
            "adapter transaction recovered" not in interrupted_recovery.stdout
            or interrupted_manifest.exists()
            or interrupted_parquet.read_bytes() != b"old-interrupted-parquet"
            or interrupted_events.read_bytes() != b"old-interrupted-events"
            or list(root.glob(".moonlineage-tmp-*"))
        ):
            raise AssertionError(
                "staged interruption recovery did not preserve old outputs "
                f"and remove staging files: {interrupted_recovery.stderr}"
            )

        rollback_parquet = root / "rollback.parquet"
        rollback_events = root / "rollback.ndjson"
        rollback_parquet.write_bytes(b"previous-parquet")
        rollback_events.write_bytes(b"previous-events")
        rollback = run(
            [
                args.moon,
                "run",
                "cmd/main",
                "--",
                str(bad_csv),
                str(rollback_parquet),
                str(rollback_events),
            ],
            ADAPTER,
            expected=2,
        )
        if (
            "previous outputs restored" not in rollback.stderr
            or rollback_parquet.read_bytes() != b"previous-parquet"
            or rollback_events.read_bytes() != b"previous-events"
        ):
            raise AssertionError(
                "handled adapter failure did not restore previous outputs: "
                f"{rollback.stderr}"
            )

        replace_parquet = root / "replace.parquet"
        replace_events = root / "replace.ndjson"
        replace_parquet.write_bytes(b"old-parquet")
        replace_events.write_bytes(b"old-events")
        replace_run_id = "aaaaaaaa-0000-4000-8000-000000000004"
        replace = run(
            [
                args.moon,
                "run",
                "cmd/main",
                "--",
                str(FIXTURE),
                str(replace_parquet),
                str(replace_events),
                replace_run_id,
                "2026-12-22T22:00:00Z",
                "2026-12-22T22:01:00Z",
            ],
            ADAPTER,
        )
        replace_manifest = (
            Path(tempfile.gettempdir())
            / f"moonlineage-adapter-{replace_run_id}.txn.json"
        )
        if (
            "adapter: 4 input rows" not in replace.stdout
            or replace_parquet.read_bytes()[:4] != b"PAR1"
            or not replace_events.is_file()
            or replace_manifest.exists()
            or list(root.glob(".moonlineage-tmp-*"))
        ):
            raise AssertionError(
                "successful transaction did not replace existing outputs cleanly"
            )

        readonly_parquet = root / "readonly-replace.parquet"
        readonly_events = root / "readonly-replace.ndjson"
        readonly_parquet.write_bytes(b"readonly-old-parquet")
        readonly_events.write_bytes(b"readonly-old-events")
        os.chmod(readonly_parquet, stat.S_IREAD)
        os.chmod(readonly_events, stat.S_IREAD)
        try:
            readonly_replace = run(
                [
                    args.moon,
                    "run",
                    "cmd/main",
                    "--",
                    str(FIXTURE),
                    str(readonly_parquet),
                    str(readonly_events),
                    "aaaaaaaa-0000-4000-8000-000000000005",
                    "2026-12-22T22:08:00Z",
                    "2026-12-22T22:09:00Z",
                ],
                ADAPTER,
            )
        finally:
            os.chmod(readonly_parquet, stat.S_IWRITE | stat.S_IREAD)
            os.chmod(readonly_events, stat.S_IWRITE | stat.S_IREAD)
        if (
            "adapter: 4 input rows" not in readonly_replace.stdout
            or readonly_parquet.read_bytes()[:4] != b"PAR1"
            or not readonly_events.is_file()
            or list(root.glob(".moonlineage-tmp-*"))
        ):
            raise AssertionError(
                "existing read-only outputs must be replaced cleanly without "
                f"breaking rollback state: {readonly_replace.stderr}"
            )

        if os.name == "nt":
            cleanup_dir = root / "cleanup-fault"
            cleanup_dir.mkdir()
            cleanup_parquet = cleanup_dir / "orders.parquet"
            cleanup_events = cleanup_dir / "events.ndjson"
            cleanup_parquet.write_bytes(b"P" * (4 * 1024 * 1024))
            cleanup_events.write_bytes(b"E" * (16 * 1024 * 1024))
            cleanup_run_id = "eeeeeeee-0000-4000-8000-000000000005"
            cleanup_manifest_path = (
                transaction_temp
                / f"moonlineage-adapter-{cleanup_run_id}.txn.json"
            )
            holder: dict[str, object] = {}
            stop_watching = threading.Event()

            def watch_backup() -> None:
                while not stop_watching.is_set() and "file" not in holder:
                    if cleanup_manifest_path.exists():
                        try:
                            manifest_data = json.loads(
                                cleanup_manifest_path.read_text(encoding="utf-8")
                            )
                            backup_path = Path(
                                manifest_data["parquet"]["backup"]
                            )
                            holder["path"] = backup_path
                        except (OSError, ValueError, KeyError):
                            continue
                        while (
                            "path" in holder
                            and not stop_watching.is_set()
                            and "file" not in holder
                        ):
                            candidate = holder.get("path")
                            if isinstance(candidate, Path) and candidate.exists():
                                try:
                                    holder["file"] = candidate.open("rb+")
                                except OSError:
                                    pass
                            else:
                                time.sleep(0.0002)
                    else:
                        time.sleep(0.0002)

            watcher = threading.Thread(target=watch_backup, daemon=True)
            watcher.start()
            try:
                cleanup_result = run(
                    [
                        args.moon,
                        "run",
                        "cmd/main",
                        "--",
                        str(FIXTURE),
                        str(cleanup_parquet),
                        str(cleanup_events),
                        cleanup_run_id,
                        "2026-12-22T22:10:00Z",
                        "2026-12-22T22:11:00Z",
                    ],
                    ADAPTER,
                )
            finally:
                stop_watching.set()
                watcher.join(timeout=2)
            held_backup = holder.get("file")
            if not hasattr(held_backup, "close"):
                raise AssertionError(
                    "cleanup fault injection did not capture a live backup handle"
                )
            held_path = holder.get("path")
            try:
                if (
                    "adapter: 4 input rows" not in cleanup_result.stdout
                    or "adapter warning:" not in cleanup_result.stderr
                    or "recovery record retained" not in cleanup_result.stderr
                    or not cleanup_manifest_path.exists()
                    or not isinstance(held_path, Path)
                    or not held_path.exists()
                ):
                    raise AssertionError(
                        "backup cleanup failure must be reported and retain a "
                        f"published recovery record: {cleanup_result.stdout}\n"
                        f"{cleanup_result.stderr}"
                    )
            finally:
                held_backup.close()
            cleanup_recovery = run(
                [
                    args.moon,
                    "run",
                    "cmd/main",
                    "--",
                    "recover",
                    cleanup_run_id,
                ],
                ADAPTER,
            )
            recovered_events = [
                json.loads(line)
                for line in cleanup_events.read_text(encoding="utf-8").splitlines()
                if line.strip()
            ]
            if (
                "adapter transaction recovered" not in cleanup_recovery.stdout
                or cleanup_manifest_path.exists()
                or not isinstance(held_path, Path)
                or held_path.exists()
                or list(cleanup_dir.glob(".moonlineage-tmp-*"))
                or cleanup_parquet.read_bytes()[:4] != b"PAR1"
                or not recovered_events
                or any(
                    event.get("run", {}).get("runId") != cleanup_run_id
                    for event in recovered_events
                )
            ):
                raise AssertionError(
                    "published cleanup recovery must retain new outputs and remove backups"
                )

        oversized_csv = root / "oversized.csv"
        with oversized_csv.open("wb") as stream:
            stream.seek(67_108_865)
            stream.write(b"\n")
        oversized_events = root / "oversized.ndjson"
        oversized = run(
            [
                args.moon,
                "run",
                "cmd/main",
                "--",
                str(oversized_csv),
                str(root / "oversized.parquet"),
                str(oversized_events),
            ],
            ADAPTER,
            expected=2,
        )
        if "67108864-byte limit" not in oversized.stderr:
            raise AssertionError("oversized adapter input diagnostic is missing")
        if oversized_events.exists():
            raise AssertionError("oversized input must not emit lineage events")

        hostile_parent = root / (
            "missing\x1b[31m\nFORGED\x9b32m"
            "\u061c\u200e\u200f\u202e"
        )
        hostile = run(
            [
                args.moon,
                "run",
                "cmd/main",
                "--",
                str(FIXTURE),
                str(hostile_parent / "out.parquet"),
                str(root / "hostile.ndjson"),
            ],
            ADAPTER,
            expected=2,
        )
        if (
            "\x1b" in hostile.stderr
            or "\x9b" in hostile.stderr
            or "\u061c" in hostile.stderr
            or "\u200e" in hostile.stderr
            or "\u200f" in hostile.stderr
            or "\u202e" in hostile.stderr
            or hostile.stderr.count("\n") != 1
            or (
                "\\u{001b}[31m\\u{000a}FORGED\\u{009b}32m"
                "\\u{061c}\\u{200e}\\u{200f}\\u{202e}"
            )
            not in hostile.stderr
        ):
            raise AssertionError(
                "adapter diagnostics must escape untrusted path characters: "
                f"{hostile.stderr!r}"
            )
        if (hostile_parent / "out.parquet").exists():
            raise AssertionError("hostile output path must not create a file")

        overlap_dir = root / "overlap-stale-transaction"
        overlap_dir.mkdir()
        overlap_parquet = overlap_dir / "orders.parquet"
        overlap_events = overlap_dir / "events.ndjson"
        overlap_old_run_id = "aaaaaaaa-0000-4000-8000-000000000010"
        overlap_new_run_id = "aaaaaaaa-0000-4000-8000-000000000011"
        overlap_old_manifest = (
            transaction_temp
            / f"moonlineage-adapter-{overlap_old_run_id}.txn.json"
        )
        overlap_new_manifest = (
            transaction_temp
            / f"moonlineage-adapter-{overlap_new_run_id}.txn.json"
        )
        overlap_old_manifest.write_text(
            json.dumps(
                {
                    "schema": "moonlineage.adapter-transaction.v1",
                    "runId": overlap_old_run_id,
                    "parquet": {
                        "output": str(overlap_parquet.resolve()),
                        "backup": "",
                        "existed": False,
                    },
                    "events": {
                        "output": str(overlap_events.resolve()),
                        "backup": "",
                        "existed": False,
                    },
                },
                indent=2,
            ),
            encoding="utf-8",
        )
        overlap_attempt = run(
            [
                args.moon,
                "run",
                "cmd/main",
                "--",
                str(FIXTURE),
                str(overlap_parquet),
                str(overlap_events),
                overlap_new_run_id,
                "2026-12-22T22:00:00Z",
                "2026-12-22T22:01:00Z",
            ],
            ADAPTER,
            expected=2,
        )
        if (
            f"incomplete transaction exists for run {overlap_old_run_id}"
            not in overlap_attempt.stderr
            or overlap_parquet.exists()
            or overlap_events.exists()
            or not overlap_old_manifest.exists()
            or overlap_new_manifest.exists()
        ):
            raise AssertionError(
                "a new run must not overlap a different incomplete "
                f"transaction: {overlap_attempt.stderr}"
            )
        overlap_recovery = run(
            [
                args.moon,
                "run",
                "cmd/main",
                "--",
                "recover",
                overlap_old_run_id,
            ],
            ADAPTER,
        )
        overlap_retry = run(
            [
                args.moon,
                "run",
                "cmd/main",
                "--",
                str(FIXTURE),
                str(overlap_parquet),
                str(overlap_events),
                overlap_new_run_id,
                "2026-12-22T22:00:00Z",
                "2026-12-22T22:01:00Z",
            ],
            ADAPTER,
        )
        if (
            "adapter transaction recovered" not in overlap_recovery.stdout
            or "adapter: 4 input rows" not in overlap_retry.stdout
            or not overlap_parquet.is_file()
            or not overlap_events.is_file()
            or overlap_old_manifest.exists()
            or overlap_new_manifest.exists()
        ):
            raise AssertionError(
                "recovering the stale transaction must unblock the new run"
            )

        misnamed_dir = root / "misnamed-stale-manifest"
        misnamed_dir.mkdir()
        misnamed_parquet = misnamed_dir / "orders.parquet"
        misnamed_events = misnamed_dir / "events.ndjson"
        misnamed_file_run_id = "aaaaaaaa-0000-4000-8000-000000000012"
        misnamed_content_run_id = "aaaaaaaa-0000-4000-8000-000000000013"
        misnamed_run_id = "aaaaaaaa-0000-4000-8000-000000000014"
        misnamed_manifest_path = (
            transaction_temp
            / f"moonlineage-adapter-{misnamed_file_run_id}.txn.json"
        )
        misnamed_manifest_path.write_text(
            json.dumps(
                {
                    "schema": "moonlineage.adapter-transaction.v1",
                    "runId": misnamed_content_run_id,
                    "parquet": {
                        "output": str(misnamed_parquet.resolve()),
                        "backup": "",
                        "existed": False,
                    },
                    "events": {
                        "output": str(misnamed_events.resolve()),
                        "backup": "",
                        "existed": False,
                    },
                },
                indent=2,
            ),
            encoding="utf-8",
        )
        try:
            misnamed_run = run(
                [
                    args.moon,
                    "run",
                    "cmd/main",
                    "--",
                    str(FIXTURE),
                    str(misnamed_parquet),
                    str(misnamed_events),
                    misnamed_run_id,
                    "2026-12-22T22:00:00Z",
                    "2026-12-22T22:01:00Z",
                ],
                ADAPTER,
            )
            if (
                "adapter: 4 input rows" not in misnamed_run.stdout
                or not misnamed_parquet.is_file()
                or not misnamed_events.is_file()
            ):
                raise AssertionError(
                    "a manifest whose filename and runId disagree must not "
                    "block a new run"
                )
        finally:
            misnamed_manifest_path.unlink(missing_ok=True)

        recovery_existing = root / "recover-existing"
        recovery_existing.mkdir()
        old_parquet = recovery_existing / "orders.parquet"
        old_parquet_backup = recovery_existing / ".old-orders.parquet"
        old_events = recovery_existing / "events.ndjson"
        old_events_backup = recovery_existing / ".old-events.ndjson"
        old_parquet.write_bytes(b"new-parquet")
        old_parquet_backup.write_bytes(b"old-parquet")
        old_events.write_bytes(b"new-events")
        old_events_backup.write_bytes(b"old-events")
        existing_run_id = "aaaaaaaa-0000-4000-8000-000000000001"
        existing_manifest = (
            transaction_temp / f"moonlineage-adapter-{existing_run_id}.txn.json"
        )
        existing_manifest.write_text(
            json.dumps(
                {
                    "schema": "moonlineage.adapter-transaction.v1",
                    "runId": existing_run_id,
                    "parquet": {
                        "output": str(old_parquet.resolve()),
                        "backup": str(old_parquet_backup.resolve()),
                        "existed": True,
                    },
                    "events": {
                        "output": str(old_events.resolve()),
                        "backup": str(old_events_backup.resolve()),
                        "existed": True,
                    },
                },
                indent=2,
            ),
            encoding="utf-8",
        )
        existing_recovery = run(
            [
                args.moon,
                "run",
                "cmd/main",
                "--",
                "recover",
                existing_run_id,
            ],
            ADAPTER,
        )
        if (
            "adapter transaction recovered" not in existing_recovery.stdout
            or old_parquet.read_bytes() != b"old-parquet"
            or old_events.read_bytes() != b"old-events"
            or old_parquet_backup.exists()
            or old_events_backup.exists()
            or existing_manifest.exists()
        ):
            raise AssertionError("existing-output transaction recovery failed")

        case_recovery = root / "recover-uuid-case"
        case_recovery.mkdir()
        case_parquet = case_recovery / "orders.parquet"
        case_events = case_recovery / "events.ndjson"
        case_parquet_backup = case_recovery / ".old-orders.parquet"
        case_events_backup = case_recovery / ".old-events.ndjson"
        case_parquet.write_bytes(b"new-parquet")
        case_events.write_bytes(b"new-events")
        case_parquet_backup.write_bytes(b"old-parquet")
        case_events_backup.write_bytes(b"old-events")
        case_upper = "ABCDEF01-2345-4678-8ABC-0123456789AB"
        case_manifest = (
            transaction_temp / f"moonlineage-adapter-{case_upper}.txn.json"
        )
        case_manifest.write_text(
            json.dumps(
                {
                    "schema": "moonlineage.adapter-transaction.v1",
                    "runId": case_upper,
                    "phase": "prepared",
                    "parquet": {
                        "output": str(case_parquet.resolve()),
                        "backup": str(case_parquet_backup.resolve()),
                        "existed": True,
                    },
                    "events": {
                        "output": str(case_events.resolve()),
                        "backup": str(case_events_backup.resolve()),
                        "existed": True,
                    },
                },
                indent=2,
            ),
            encoding="utf-8",
        )
        case_recovery_result = run(
            [
                args.moon,
                "run",
                "cmd/main",
                "--",
                "recover",
                case_upper.lower(),
            ],
            ADAPTER,
        )
        if (
            "adapter transaction recovered" not in case_recovery_result.stdout
            or case_parquet.read_bytes() != b"old-parquet"
            or case_events.read_bytes() != b"old-events"
            or case_parquet_backup.exists()
            or case_events_backup.exists()
            or case_manifest.exists()
        ):
            raise AssertionError(
                "UUID case variants must locate and recover the same manifest"
            )

        published_dir = root / "recover-published"
        published_dir.mkdir()
        published_parquet = published_dir / "orders.parquet"
        published_events = published_dir / "events.ndjson"
        published_parquet_backup = published_dir / ".old-orders.parquet"
        published_events_backup = published_dir / ".old-events.ndjson"
        published_parquet.write_bytes(b"committed-parquet")
        published_events.write_bytes(b"committed-events")
        published_parquet_backup.write_bytes(b"old-parquet")
        published_events_backup.write_bytes(b"old-events")
        published_run_id = "aaaaaaaa-0000-4000-8000-00000000000b"
        published_manifest = (
            transaction_temp
            / f"moonlineage-adapter-{published_run_id}.txn.json"
        )
        published_manifest.write_text(
            json.dumps(
                {
                    "schema": "moonlineage.adapter-transaction.v1",
                    "runId": published_run_id,
                    "phase": "published",
                    "parquet": {
                        "output": str(published_parquet.resolve()),
                        "backup": str(published_parquet_backup.resolve()),
                        "existed": True,
                    },
                    "events": {
                        "output": str(published_events.resolve()),
                        "backup": str(published_events_backup.resolve()),
                        "existed": True,
                    },
                },
                indent=2,
            ),
            encoding="utf-8",
        )
        published_recovery = run(
            [
                args.moon,
                "run",
                "cmd/main",
                "--",
                "recover",
                published_run_id,
            ],
            ADAPTER,
        )
        if (
            "adapter transaction recovered" not in published_recovery.stdout
            or published_parquet.read_bytes() != b"committed-parquet"
            or published_events.read_bytes() != b"committed-events"
            or published_parquet_backup.exists()
            or published_events_backup.exists()
            or published_manifest.exists()
        ):
            raise AssertionError(
                "published-phase recovery must keep committed outputs and remove backups"
            )

        missing_published_dir = root / "recover-published-missing"
        missing_published_dir.mkdir()
        missing_published_run_id = "aaaaaaaa-0000-4000-8000-00000000000c"
        missing_published_manifest = (
            transaction_temp
            / f"moonlineage-adapter-{missing_published_run_id}.txn.json"
        )
        missing_published_manifest.write_text(
            json.dumps(
                {
                    "schema": "moonlineage.adapter-transaction.v1",
                    "runId": missing_published_run_id,
                    "phase": "published",
                    "parquet": {
                        "output": str(
                            (missing_published_dir / "orders.parquet").resolve()
                        ),
                        "backup": "",
                        "existed": False,
                    },
                    "events": {
                        "output": str(
                            (missing_published_dir / "events.ndjson").resolve()
                        ),
                        "backup": "",
                        "existed": False,
                    },
                },
                indent=2,
            ),
            encoding="utf-8",
        )
        missing_published_recovery = run(
            [
                args.moon,
                "run",
                "cmd/main",
                "--",
                "recover",
                missing_published_run_id,
            ],
            ADAPTER,
            expected=2,
        )
        if (
            "published transaction output is missing"
            not in missing_published_recovery.stderr
            or not missing_published_manifest.exists()
        ):
            raise AssertionError(
                "published recovery must fail and retain the manifest when "
                "committed outputs are missing"
            )
        missing_published_manifest.unlink()

        recovery_partial = root / "recover-partial"
        recovery_partial.mkdir()
        partial_parquet = recovery_partial / "orders.parquet"
        partial_events = recovery_partial / "events.ndjson"
        partial_parquet.write_bytes(b"partial-parquet")
        partial_events.write_bytes(b"partial-events")
        partial_run_id = "aaaaaaaa-0000-4000-8000-000000000002"
        partial_manifest = (
            transaction_temp / f"moonlineage-adapter-{partial_run_id}.txn.json"
        )
        partial_manifest.write_text(
            json.dumps(
                {
                    "schema": "moonlineage.adapter-transaction.v1",
                    "runId": partial_run_id,
                    "parquet": {
                        "output": str(partial_parquet.resolve()),
                        "backup": "",
                        "existed": False,
                    },
                    "events": {
                        "output": str(partial_events.resolve()),
                        "backup": "",
                        "existed": False,
                    },
                },
                indent=2,
            ),
            encoding="utf-8",
        )
        partial_recovery = run(
            [
                args.moon,
                "run",
                "cmd/main",
                "--",
                "recover",
                partial_run_id,
            ],
            ADAPTER,
        )
        if (
            "adapter transaction recovered" not in partial_recovery.stdout
            or partial_parquet.exists()
            or partial_events.exists()
            or partial_manifest.exists()
        ):
            raise AssertionError("partial-output transaction recovery failed")

        invalid_recovery_dir = root / "recover-invalid"
        invalid_recovery_dir.mkdir()
        invalid_target = invalid_recovery_dir / "orders.parquet"
        invalid_target.write_bytes(b"new-parquet")
        invalid_backup = root / "outside-backup.parquet"
        invalid_backup.write_bytes(b"outside-backup")
        invalid_run_id = "aaaaaaaa-0000-4000-8000-000000000003"
        invalid_manifest = (
            transaction_temp / f"moonlineage-adapter-{invalid_run_id}.txn.json"
        )
        invalid_manifest.write_text(
            json.dumps(
                {
                    "schema": "moonlineage.adapter-transaction.v1",
                    "runId": invalid_run_id,
                    "parquet": {
                        "output": str(invalid_target.resolve()),
                        "backup": str(invalid_backup.resolve()),
                        "existed": True,
                    },
                    "events": {
                        "output": str(
                            (invalid_recovery_dir / "events.ndjson").resolve()
                        ),
                        "backup": "",
                        "existed": False,
                    },
                },
                indent=2,
            ),
            encoding="utf-8",
        )
        invalid_recovery = run(
            [
                args.moon,
                "run",
                "cmd/main",
                "--",
                "recover",
                invalid_run_id,
            ],
            ADAPTER,
            expected=2,
        )
        if (
            "invalid backup path" not in invalid_recovery.stderr
            or invalid_target.read_bytes() != b"new-parquet"
            or invalid_backup.read_bytes() != b"outside-backup"
        ):
            raise AssertionError(
                "invalid recovery manifest must not modify or delete files"
            )
        invalid_manifest.unlink()

        manifest_collision_dir = root / "manifest-collision"
        manifest_collision_dir.mkdir()
        manifest_collision_run_id = (
            "aaaaaaaa-0000-4000-8000-000000000005"
        )
        manifest_collision_parquet = (
            transaction_temp
            / f"moonlineage-adapter-{manifest_collision_run_id}.txn.json"
        )
        manifest_collision_events = (
            manifest_collision_dir / "events.ndjson"
        )
        manifest_collision = run(
            [
                args.moon,
                "run",
                "cmd/main",
                "--",
                str(FIXTURE),
                str(manifest_collision_parquet),
                str(manifest_collision_events),
                manifest_collision_run_id,
                "2026-12-22T22:00:00Z",
                "2026-12-22T22:01:00Z",
            ],
            ADAPTER,
            expected=2,
        )
        if (
            (
                "transaction manifest and output paths"
                not in manifest_collision.stderr
                and "collides with the adapter coordination lock"
                not in manifest_collision.stderr
            )
            or manifest_collision_parquet.exists()
            or manifest_collision_events.exists()
        ):
            raise AssertionError(
                "transaction manifest/output collision must fail without "
                f"creating or deleting outputs: {manifest_collision.stderr}"
            )

        case_probe = root / "TransactionCaseProbe"
        case_probe.write_bytes(b"probe")
        case_insensitive_fs = (root / "transactioncaseprobe").exists()
        case_probe.unlink()
        if case_insensitive_fs:
            case_manifest_dir = root / "manifest-case-alias"
            case_manifest_dir.mkdir()
            case_manifest_run_id = (
                "aaaaaaaa-0000-4000-8000-000000000009"
            )
            case_manifest_path = (
                transaction_temp
                / f"moonlineage-adapter-{case_manifest_run_id}.txn.json"
            )
            case_manifest_alias = case_manifest_path.with_name(
                case_manifest_path.name.upper()
            )
            case_manifest_events = case_manifest_dir / "events.ndjson"
            case_manifest = run(
                [
                    args.moon,
                    "run",
                    "cmd/main",
                    "--",
                    str(FIXTURE),
                    str(case_manifest_alias),
                    str(case_manifest_events),
                    case_manifest_run_id,
                    "2026-12-22T22:00:00Z",
                    "2026-12-22T22:01:00Z",
                ],
                ADAPTER,
                expected=2,
            )
            if (
                (
                    "paths must use distinct paths" not in case_manifest.stderr
                    and "collides with the adapter coordination lock"
                    not in case_manifest.stderr
                )
                or case_manifest_path.exists()
                or case_manifest_alias.exists()
                or case_manifest_events.exists()
            ):
                raise AssertionError(
                    "case-equivalent manifest/output collision must fail on "
                    f"case-insensitive filesystems: {case_manifest.stderr}"
                )

        cross_path_dir = root / "recover-cross-path"
        cross_path_dir.mkdir()
        cross_parquet = cross_path_dir / "orders.parquet"
        cross_events = cross_path_dir / "events.ndjson"
        cross_parquet.write_bytes(b"new-parquet")
        cross_events.write_bytes(b"victim-events")
        cross_run_id = "aaaaaaaa-0000-4000-8000-000000000006"
        cross_manifest = (
            transaction_temp / f"moonlineage-adapter-{cross_run_id}.txn.json"
        )
        cross_manifest.write_text(
            json.dumps(
                {
                    "schema": "moonlineage.adapter-transaction.v1",
                    "runId": cross_run_id,
                    "parquet": {
                        "output": str(cross_parquet.resolve()),
                        "backup": str(cross_events.resolve()),
                        "existed": True,
                    },
                    "events": {
                        "output": str(cross_events.resolve()),
                        "backup": "",
                        "existed": False,
                    },
                },
                indent=2,
            ),
            encoding="utf-8",
        )
        cross_recovery = run(
            [
                args.moon,
                "run",
                "cmd/main",
                "--",
                "recover",
                cross_run_id,
            ],
            ADAPTER,
            expected=2,
        )
        if (
            "outputs and backups must use distinct paths"
            not in cross_recovery.stderr
            or cross_parquet.read_bytes() != b"new-parquet"
            or cross_events.read_bytes() != b"victim-events"
            or not cross_manifest.exists()
        ):
            raise AssertionError(
                "cross-role backup collision must be rejected before recovery "
                f"modifies files: {cross_recovery.stderr}"
            )
        cross_manifest.unlink()

        self_backup_run_id = "aaaaaaaa-0000-4000-8000-000000000007"
        self_backup_manifest = (
            transaction_temp
            / f"moonlineage-adapter-{self_backup_run_id}.txn.json"
        )
        self_backup_output = (
            transaction_temp
            / f"moonlineage-recovery-output-{self_backup_run_id}.parquet"
        )
        self_backup_events = (
            transaction_temp
            / f"moonlineage-recovery-events-{self_backup_run_id}.ndjson"
        )
        self_backup_output.write_bytes(b"new-parquet")
        self_backup_events.write_bytes(b"new-events")
        self_backup_manifest.write_text(
            json.dumps(
                {
                    "schema": "moonlineage.adapter-transaction.v1",
                    "runId": self_backup_run_id,
                    "parquet": {
                        "output": str(self_backup_output.resolve()),
                        "backup": str(self_backup_manifest.resolve()),
                        "existed": True,
                    },
                    "events": {
                        "output": str(self_backup_events.resolve()),
                        "backup": "",
                        "existed": False,
                    },
                },
                indent=2,
            ),
            encoding="utf-8",
        )
        self_backup_recovery = run(
            [
                args.moon,
                "run",
                "cmd/main",
                "--",
                "recover",
                self_backup_run_id,
            ],
            ADAPTER,
            expected=2,
        )
        if (
            (
                "collide with the transaction manifest"
                not in self_backup_recovery.stderr
                and "transaction paths must use distinct paths"
                not in self_backup_recovery.stderr
            )
            or self_backup_output.read_bytes() != b"new-parquet"
            or self_backup_events.read_bytes() != b"new-events"
            or not self_backup_manifest.exists()
        ):
            raise AssertionError(
                "recovery must reject a backup path that aliases its own "
                f"manifest: {self_backup_recovery.stderr}"
            )
        self_backup_manifest.unlink()
        self_backup_output.unlink()
        self_backup_events.unlink()

        oversized_manifest_dir = root / "recover-oversized-manifest"
        oversized_manifest_dir.mkdir()
        oversized_manifest_parquet = (
            oversized_manifest_dir / "orders.parquet"
        )
        oversized_manifest_events = (
            oversized_manifest_dir / "events.ndjson"
        )
        oversized_manifest_parquet.write_bytes(b"sentinel-parquet")
        oversized_manifest_events.write_bytes(b"sentinel-events")
        oversized_manifest_run_id = (
            "aaaaaaaa-0000-4000-8000-000000000008"
        )
        oversized_manifest = (
            transaction_temp
            / f"moonlineage-adapter-{oversized_manifest_run_id}.txn.json"
        )
        oversized_manifest.write_text(
            "{" + (" " * 1_048_577) + "}",
            encoding="utf-8",
        )
        oversized_manifest_recovery = run(
            [
                args.moon,
                "run",
                "cmd/main",
                "--",
                "recover",
                oversized_manifest_run_id,
            ],
            ADAPTER,
            expected=2,
        )
        if (
            "1048576-byte limit" not in oversized_manifest_recovery.stderr
            or oversized_manifest_parquet.read_bytes() != b"sentinel-parquet"
            or oversized_manifest_events.read_bytes() != b"sentinel-events"
            or not oversized_manifest.exists()
        ):
            raise AssertionError(
                "oversized recovery manifests must be rejected before "
                f"touching files: {oversized_manifest_recovery.stderr}"
            )
        oversized_manifest.unlink()

        deep_manifest_run_id = "aaaaaaaa-0000-4000-8000-00000000000a"
        deep_manifest = (
            transaction_temp
            / f"moonlineage-adapter-{deep_manifest_run_id}.txn.json"
        )
        deep_manifest.write_bytes(b"[" * 200_000 + b"]" * 200_000)
        deep_scan_parquet = root / "deep-manifest-scan.parquet"
        deep_scan_events = root / "deep-manifest-scan.ndjson"
        deep_scan = run(
            [
                args.moon,
                "run",
                "cmd/main",
                "--",
                str(FIXTURE),
                str(deep_scan_parquet),
                str(deep_scan_events),
            ],
            ADAPTER,
        )
        if (
            "adapter: 4 input rows" not in deep_scan.stdout
            or not deep_scan_parquet.is_file()
            or not deep_scan_events.is_file()
        ):
            raise AssertionError(
                "a deeply nested corrupt manifest must be ignored while "
                "scanning for overlaps"
            )
        deep_recovery = run(
            [
                args.moon,
                "run",
                "cmd/main",
                "--",
                "recover",
                deep_manifest_run_id,
            ],
            ADAPTER,
            expected=2,
        )
        if (
            "JSON nesting depth exceeds the 256-level limit"
            not in deep_recovery.stderr
            or not deep_manifest.exists()
        ):
            raise AssertionError(
                "explicit recovery must reject a deeply nested manifest "
                f"before JSON allocation: {deep_recovery.stderr}"
            )
        deep_manifest.unlink()

        lock_collision_parquet = root / "lock-collision.parquet"
        lock_collision_path = (
            transaction_temp
            / (
                "moonlineage-adapter-output-"
                f"{lock_shard_for_path(lock_collision_parquet)}.lock"
            )
        )
        lock_collision_existed = lock_collision_path.exists()
        lock_collision = run(
            [
                args.moon,
                "run",
                "cmd/main",
                "--",
                str(FIXTURE),
                str(lock_collision_parquet),
                str(lock_collision_path),
            ],
            ADAPTER,
            expected=2,
        )
        if (
            "output path collides with the adapter coordination lock"
            not in lock_collision.stderr
            or lock_collision_parquet.exists()
            or lock_collision_path.exists() != lock_collision_existed
        ):
            raise AssertionError(
                "an output path equal to another output's coordination lock "
                f"must be rejected: {lock_collision.stderr}"
            )

        manifest_namespace_output = (
            transaction_temp
            / "moonlineage-adapter-aaaaaaaa-0000-4000-8000-000000000099.txn.json"
        )
        manifest_namespace_events = root / "manifest-namespace.ndjson"
        manifest_namespace_before = (
            manifest_namespace_output.read_bytes()
            if manifest_namespace_output.exists()
            else None
        )
        manifest_namespace = run(
            [
                args.moon,
                "run",
                "cmd/main",
                "--",
                str(FIXTURE),
                str(manifest_namespace_output),
                str(manifest_namespace_events),
            ],
            ADAPTER,
            expected=2,
        )
        if (
            "collides with the adapter coordination lock"
            not in manifest_namespace.stderr
            or manifest_namespace_events.exists()
            or (
                manifest_namespace_output.read_bytes()
                if manifest_namespace_output.exists()
                else None
            )
            != manifest_namespace_before
        ):
            raise AssertionError(
                "transaction manifest filenames must be reserved from adapter "
                f"outputs: {manifest_namespace.stderr}"
            )

        if os.name != "nt":
            readonly_lock_parquet = root / "readonly-lock.parquet"
            readonly_lock_events = root / "readonly-lock.ndjson"
            readonly_locks = {}
            try:
                for output_path in (
                    readonly_lock_parquet,
                    readonly_lock_events,
                ):
                    shard = lock_shard_for_path(output_path)
                    lock_path = (
                        transaction_temp
                        / f"moonlineage-adapter-output-{shard}.lock"
                    )
                    previous_mode = (
                        lock_path.stat().st_mode & 0o777
                        if lock_path.exists()
                        else None
                    )
                    if lock_path not in readonly_locks:
                        readonly_locks[lock_path] = previous_mode
                    if previous_mode is None:
                        lock_path.write_bytes(b"")
                    lock_path.chmod(0o444)
                readonly_lock_run = run(
                    [
                        args.moon,
                        "run",
                        "cmd/main",
                        "--",
                        str(FIXTURE),
                        str(readonly_lock_parquet),
                        str(readonly_lock_events),
                    ],
                    ADAPTER,
                )
                if (
                    "adapter: 4 input rows" not in readonly_lock_run.stdout
                    or not readonly_lock_parquet.is_file()
                    or not readonly_lock_events.is_file()
                ):
                    raise AssertionError(
                        "read-only coordination lock blocked publication"
                    )
            finally:
                for lock_path, previous_mode in readonly_locks.items():
                    if previous_mode is None:
                        lock_path.unlink(missing_ok=True)
                    else:
                        lock_path.chmod(previous_mode)

        empty_temp_dir = root / "empty-temp-env"
        empty_temp_dir.mkdir()
        empty_temp_env = os.environ.copy()
        empty_temp_parquet = empty_temp_dir / "orders.parquet"
        empty_temp_events = empty_temp_dir / "events.ndjson"
        if os.name == "nt":
            empty_temp_env["TEMP"] = ""
            empty_temp_env["TMP"] = ""
        else:
            empty_temp_env["TMPDIR"] = ""
        empty_temp = run(
            [
                args.moon,
                "run",
                "cmd/main",
                "--",
                str(FIXTURE),
                str(empty_temp_parquet),
                str(empty_temp_events),
            ],
            ADAPTER,
            expected=2 if os.name == "nt" else 0,
            env=empty_temp_env,
        )
        if os.name == "nt":
            if (
                "cannot determine the system temporary directory"
                not in empty_temp.stderr
                or empty_temp_parquet.exists()
                or empty_temp_events.exists()
                or (
                    ADAPTER / "moonlineage-adapter-"
                    "11111111-2222-4333-8444-555555555555.txn.json"
                ).exists()
            ):
                raise AssertionError(
                    "empty Windows TEMP/TMP must fail without spilling a "
                    f"relative transaction manifest: {empty_temp.stderr}"
                )
        elif not (
            empty_temp_parquet.read_bytes()[:4] == b"PAR1"
            and empty_temp_events.is_file()
        ):
            raise AssertionError(
                "empty POSIX TMPDIR must fall back to /tmp: "
                f"{empty_temp.stderr}"
            )

        if (
            list(root.glob(".moonlineage-parquet-*"))
            or list(root.glob(".moonlineage-tmp-*"))
            or list(root.glob(".moonlineage-alias-*"))
        ):
            raise AssertionError("adapter checks left staging or alias probes")

    print("MoonFrame adapter: CSV, Parquet, OpenLineage, and failure checks passed")
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
