#!/usr/bin/env python3
"""Independent chronology oracle for MoonLineage job-status semantics."""

from __future__ import annotations

import argparse
import json
import random
import re
import subprocess
import tempfile
import uuid
from dataclasses import dataclass, field
from pathlib import Path
from typing import Any

ROOT = Path(__file__).resolve().parents[1]
NAMESPACE = "chronology"
RFC3339 = re.compile(
    r"^([0-9]{4})-([0-9]{2})-([0-9]{2})[Tt]"
    r"([0-9]{2}):([0-9]{2}):([0-9]{2})"
    r"(?:\.([0-9]+))?"
    r"(?:[Zz]|([+-])([0-9]{2}):([0-9]{2}))$"
)
LIFECYCLE = {
    "START": "active",
    "RUNNING": "active",
    "COMPLETE": "succeeded",
    "ABORT": "aborted",
    "FAIL": "failed",
    "OTHER": "unknown",
}
KNOWN_LEAP_SECOND_DATES = (
    (1972, 6, 30),
    (1972, 12, 31),
    (1973, 12, 31),
    (1974, 12, 31),
    (1975, 12, 31),
    (1976, 12, 31),
    (1977, 12, 31),
    (1978, 12, 31),
    (1979, 12, 31),
    (1981, 6, 30),
    (1982, 6, 30),
    (1983, 6, 30),
    (1985, 6, 30),
    (1987, 12, 31),
    (1989, 12, 31),
    (1990, 12, 31),
    (1992, 6, 30),
    (1993, 6, 30),
    (1994, 6, 30),
    (1995, 12, 31),
    (1997, 6, 30),
    (1998, 12, 31),
    (2005, 12, 31),
    (2008, 12, 31),
    (2012, 6, 30),
    (2015, 6, 30),
    (2016, 12, 31),
)


def civil_days(year: int, month: int, day: int) -> int:
    adjusted_year = year - (1 if month <= 2 else 0)
    era = adjusted_year // 400
    year_of_era = adjusted_year - era * 400
    shifted_month = month - 3 if month > 2 else month + 9
    day_of_year = (153 * shifted_month + 2) // 5 + day - 1
    day_of_era = (
        year_of_era * 365
        + year_of_era // 4
        - year_of_era // 100
        + day_of_year
    )
    return era * 146097 + day_of_era - 719468


KNOWN_LEAP_SECOND_BASE_SECONDS = {
    civil_days(year, month, day) * 86400 + 86399
    for year, month, day in KNOWN_LEAP_SECOND_DATES
}


def timestamp_key(value: str) -> tuple[int, int]:
    match = RFC3339.fullmatch(value)
    if match is None:
        raise ValueError(f"invalid timestamp fixture: {value}")
    year, month, day, hour, minute, second = (
        int(match.group(index)) for index in range(1, 7)
    )
    if match.group(8) is None:
        offset_seconds = 0
    else:
        sign = 1 if match.group(8) == "+" else -1
        offset_seconds = sign * (
            int(match.group(9)) * 3600 + int(match.group(10)) * 60
        )
    leap_nanos = 1_000_000_000 if second == 60 else 0
    comparable_second = 59 if second == 60 else second
    seconds = (
        civil_days(year, month, day) * 86400
        + hour * 3600
        + minute * 60
        + comparable_second
        - offset_seconds
    )
    if second == 60 and seconds not in KNOWN_LEAP_SECOND_BASE_SECONDS:
        raise ValueError(f"second 60 outside a known UTC leap second: {value}")
    fraction = (match.group(7) or "")[:9].ljust(9, "0")
    return seconds, int(fraction or "0") + leap_nanos


@dataclass
class RunModel:
    run_id: str
    latest_key: tuple[int, int]
    latest_type: str
    latest_time: str
    latest_order: int
    lifecycle_state: str
    lifecycle_key: tuple[int, int] | None

    def apply(
        self,
        event_type: str,
        event_time: str,
        key: tuple[int, int],
        order: int,
    ) -> None:
        if key >= self.latest_key:
            self.latest_key = key
            self.latest_type = event_type
            self.latest_time = event_time
            self.latest_order = order
        if event_type != "OTHER" and (
            self.lifecycle_key is None or key >= self.lifecycle_key
        ):
            self.lifecycle_state = LIFECYCLE[event_type]
            self.lifecycle_key = key


@dataclass
class JobModel:
    runs: dict[str, RunModel] = field(default_factory=dict)

    def status(self) -> dict[str, Any]:
        active_runs = sum(
            run.lifecycle_state == "active" for run in self.runs.values()
        )
        current = max(
            self.runs.values(),
            key=lambda run: (run.latest_key, run.latest_order),
        )
        return {
            "lifecycle": current.lifecycle_state,
            "active_runs": active_runs,
            "current_run": current.run_id,
            "latest_type": current.latest_type,
            "latest_time": current.latest_time,
        }


def oracle_status(events: list[dict[str, Any]]) -> dict[str, Any]:
    job = JobModel()
    seen: set[str] = set()
    accepted_order = 0
    for event in events:
        canonical = json.dumps(event, sort_keys=True, separators=(",", ":"))
        if canonical in seen:
            continue
        seen.add(canonical)
        run_id = event["run"]["runId"]
        run_key = run_id.lower()
        event_type = event["eventType"]
        event_time = event["eventTime"]
        key = timestamp_key(event_time)
        run = job.runs.get(run_key)
        if run is None:
            job.runs[run_key] = RunModel(
                run_id=run_id,
                latest_key=key,
                latest_type=event_type,
                latest_time=event_time,
                latest_order=accepted_order,
                lifecycle_state=LIFECYCLE[event_type],
                lifecycle_key=key if event_type != "OTHER" else None,
            )
        else:
            run.apply(event_type, event_time, key, accepted_order)
        accepted_order += 1
    return job.status()


def run_id(value: int) -> str:
    return str(uuid.UUID(int=0xC0000000000000000000000000000000 + value))


def make_case(
    name: str,
    rows: list[tuple[str, str, int]],
) -> dict[str, Any]:
    job = f"job-{name}"
    events = []
    for index, (event_type, event_time, run_number) in enumerate(rows):
        events.append(
            {
                "eventType": event_type,
                "eventTime": event_time,
                "producer": "https://github.com/404-32/byc003",
                "schemaURL": (
                    "https://openlineage.io/spec/2-0-2/"
                    "OpenLineage.json#/$defs/RunEvent"
                ),
                "run": {"runId": run_id(run_number)},
                "job": {"namespace": NAMESPACE, "name": job},
                "inputs": [
                    {"namespace": NAMESPACE, "name": f"input-{name}-{index}"}
                ],
                "outputs": [
                    {"namespace": NAMESPACE, "name": f"output-{name}-{index}"}
                ],
            }
        )
    return {
        "name": name,
        "job": job,
        "events": events,
        "expected": oracle_status(events),
    }


def random_timestamp(rng: random.Random) -> str:
    year = rng.randrange(0, 10_000)
    leap = year % 400 == 0 or (year % 4 == 0 and year % 100 != 0)
    month_lengths = [
        31,
        29 if leap else 28,
        31,
        30,
        31,
        30,
        31,
        31,
        30,
        31,
        30,
        31,
    ]
    month = rng.randint(1, 12)
    day = rng.randint(1, month_lengths[month - 1])
    base = (
        f"{year:04d}-{month:02d}-{day:02d}"
        f"T{rng.randrange(24):02d}:{rng.randrange(60):02d}:"
        f"{rng.randrange(60):02d}"
    )
    if rng.random() < 0.6:
        base += "." + "".join(
            str(rng.randrange(10)) for _ in range(rng.randint(1, 12))
        )
    zone = rng.randrange(3)
    if zone == 0:
        return base + "Z"
    sign = "+" if zone == 1 else "-"
    return (
        base
        + sign
        + f"{rng.randrange(24):02d}:{rng.randrange(60):02d}"
    )


def scenarios() -> list[dict[str, Any]]:
    fixed = [
        make_case(
            "stale-start-after-complete",
            [
                ("COMPLETE", "2026-12-16T10:10:00Z", 1),
                ("START", "2026-12-16T10:00:00Z", 1),
            ],
        ),
        make_case(
            "start-after-newer-other",
            [
                ("OTHER", "2026-12-16T10:10:00Z", 2),
                ("START", "2026-12-16T10:00:00Z", 2),
            ],
        ),
        make_case(
            "complete-after-newer-other",
            [
                ("OTHER", "2026-12-16T10:10:00Z", 3),
                ("START", "2026-12-16T09:50:00Z", 3),
                ("COMPLETE", "2026-12-16T10:00:00Z", 3),
            ],
        ),
        make_case(
            "stale-fail-after-complete",
            [
                ("COMPLETE", "2026-12-16T10:00:00Z", 4),
                ("FAIL", "2026-12-16T09:55:00Z", 4),
            ],
        ),
        make_case(
            "stale-running-after-complete",
            [
                ("RUNNING", "2026-12-16T09:50:00Z", 5),
                ("COMPLETE", "2026-12-16T10:10:00Z", 5),
                ("RUNNING", "2026-12-16T10:00:00Z", 5),
            ],
        ),
        make_case(
            "abort-after-newer-other",
            [
                ("OTHER", "2026-12-16T10:10:00Z", 6),
                ("ABORT", "2026-12-16T10:00:00Z", 6),
            ],
        ),
        make_case(
            "other-only-static-run",
            [("OTHER", "2026-12-16T10:00:00Z", 7)],
        ),
        make_case(
            "old-active-run-beside-new-complete",
            [
                ("START", "2026-12-16T09:00:00Z", 8),
                ("START", "2026-12-16T10:00:00Z", 9),
                ("COMPLETE", "2026-12-16T10:05:00Z", 9),
            ],
        ),
        make_case(
            "offset-tie-uses-ingestion-order",
            [
                ("COMPLETE", "2026-12-16T10:00:00+08:00", 10),
                ("RUNNING", "2026-12-16T02:00:00Z", 10),
            ],
        ),
        make_case(
            "offset-order-crosses-date",
            [
                ("COMPLETE", "2026-12-16T07:00:00+08:00", 11),
                ("START", "2026-12-15T22:59:00Z", 11),
                ("RUNNING", "2026-12-15T23:00:00Z", 11),
            ],
        ),
        make_case(
            "nanosecond-order",
            [
                ("COMPLETE", "2026-12-16T10:00:00.123456789Z", 12),
                ("RUNNING", "2026-12-16T10:00:00.123456788Z", 12),
            ],
        ),
        make_case(
            "nanosecond-truncation-tie",
            [
                ("COMPLETE", "2026-12-16T10:00:00.1234567899Z", 13),
                ("RUNNING", "2026-12-16T10:00:00.1234567890Z", 13),
            ],
        ),
        make_case(
            "two-runs-same-instant",
            [
                ("COMPLETE", "2026-12-16T10:00:00Z", 14),
                ("START", "2026-12-16T10:00:00Z", 15),
            ],
        ),
        make_case(
            "exact-duplicate-is-ignored",
            [
                ("COMPLETE", "2026-12-16T10:00:00Z", 16),
                ("COMPLETE", "2026-12-16T10:00:00Z", 16),
                ("RUNNING", "2026-12-16T10:01:00Z", 16),
            ],
        ),
        make_case(
            "latest-run-controls-job",
            [
                ("START", "2026-12-16T10:00:00Z", 17),
                ("COMPLETE", "2026-12-16T10:10:00Z", 18),
                ("RUNNING", "2026-12-16T09:59:00+00:00", 17),
            ],
        ),
        make_case(
            "other-does-not-replace-terminal",
            [
                ("COMPLETE", "2026-12-16T10:00:00Z", 19),
                ("OTHER", "2026-12-16T10:05:00Z", 19),
                ("FAIL", "2026-12-16T09:59:00Z", 19),
            ],
        ),
        make_case(
            "year-zero-leap-day",
            [
                ("RUNNING", "0000-03-01T12:00:00Z", 20),
                ("COMPLETE", "0000-02-29T12:00:00Z", 20),
            ],
        ),
        make_case(
            "leap-second-before-next-minute",
            [
                ("COMPLETE", "2017-01-01T00:00:00Z", 21),
                ("RUNNING", "2016-12-31T23:59:60Z", 21),
            ],
        ),
    ]
    uuid_case = make_case(
        "uuid-case-run-identity",
        [
            ("START", "2026-12-16T10:00:00Z", 31),
            ("COMPLETE", "2026-12-16T10:01:00Z", 31),
        ],
    )
    uuid_case["events"][0]["run"]["runId"] = (
        "abcdef01-2345-4678-8abc-0123456789ab"
    )
    uuid_case["events"][1]["run"]["runId"] = (
        "ABCDEF01-2345-4678-8ABC-0123456789AB"
    )
    uuid_case["expected"] = oracle_status(uuid_case["events"])
    fixed.append(uuid_case)
    rng = random.Random(20261216)
    generated = []
    for index in range(24):
        while True:
            first = random_timestamp(rng)
            second = random_timestamp(rng)
            first_key = timestamp_key(first)
            second_key = timestamp_key(second)
            if first_key != second_key:
                break
        earlier, later = (
            (first, second)
            if first_key < second_key
            else (second, first)
        )
        generated.append(
            make_case(
                f"random-order-{index:02d}",
                [
                    ("COMPLETE", later, 100 + index),
                    ("RUNNING", earlier, 100 + index),
                ],
            )
        )
    return fixed + generated


def run_cli(
    moon: str,
    path: Path,
    job: str,
    command: str,
    mode_args: list[str],
) -> subprocess.CompletedProcess[str]:
    return subprocess.run(
        [
            moon,
            "run",
            *mode_args,
            "cmd/main",
            "--",
            command,
            str(path),
            NAMESPACE,
            job,
        ],
        cwd=ROOT,
        check=False,
        capture_output=True,
        text=True,
        encoding="utf-8",
        errors="replace",
    )


def parse_status(stdout: str) -> dict[str, Any]:
    fields: dict[str, str] = {}
    for line in stdout.splitlines():
        if ": " in line:
            key, value = line.split(": ", 1)
            fields[key] = value
    return {
        "lifecycle": fields["Lifecycle"],
        "active_runs": int(fields["Active runs"]),
        "current_run": fields["Current run"],
        "latest_type": fields["Latest event"],
        "latest_time": fields["Latest event time"],
    }


def main() -> int:
    parser = argparse.ArgumentParser()
    parser.add_argument("--moon", default="moon")
    parser.add_argument(
        "--debug",
        action="store_true",
        help="use debug execution instead of the default release profile",
    )
    args = parser.parse_args()
    mode_args = ["--debug"] if args.debug else ["--release"]
    with tempfile.TemporaryDirectory(prefix="moonlineage-chronology-") as temp:
        root = Path(temp)
        for index, scenario in enumerate(scenarios()):
            path = root / f"{index:02d}-{scenario['name']}.ndjson"
            path.write_text(
                "\n".join(
                    json.dumps(event, separators=(",", ":"))
                    for event in scenario["events"]
                )
                + "\n",
                encoding="utf-8",
            )
            result = run_cli(
                args.moon,
                path,
                scenario["job"],
                "status",
                mode_args,
            )
            if result.returncode != 0:
                raise AssertionError(
                    f"{scenario['name']} failed:\n"
                    f"{result.stdout}\n{result.stderr}"
                )
            actual = parse_status(result.stdout)
            if actual != scenario["expected"]:
                raise AssertionError(
                    f"{scenario['name']} mismatch\n"
                    f"expected={scenario['expected']}\nactual={actual}"
                )
            json_result = run_cli(
                args.moon,
                path,
                scenario["job"],
                "status-json",
                mode_args,
            )
            if json_result.returncode != 0:
                raise AssertionError(
                    f"{scenario['name']} JSON status failed:\n"
                    f"{json_result.stdout}\n{json_result.stderr}"
                )
            report = json.loads(json_result.stdout)
            actual_json = {
                "lifecycle": report["lifecycle"],
                "active_runs": report["active_runs"],
                "current_run": report["current_run_id"],
                "latest_type": report["latest_event_type"],
                "latest_time": report["latest_event_time"],
            }
            if actual_json != scenario["expected"]:
                raise AssertionError(
                    f"{scenario['name']} JSON mismatch\n"
                    f"expected={scenario['expected']}\nactual={actual_json}"
                )
    print(
        f"MoonLineage independent chronology oracle: {len(scenarios())} scenarios passed"
    )
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
