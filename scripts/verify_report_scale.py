#!/usr/bin/env python3
"""Guard 10,000-event offline HTML report generation against scale regressions."""

from __future__ import annotations

import argparse
import json
import subprocess
import tempfile
import time
from pathlib import Path

ROOT = Path(__file__).resolve().parents[1]
SCENARIO = "wide-report-10000-events"
EVENT_COUNT = 10_000
TIMEOUT_SECONDS = 20


def main() -> int:
    parser = argparse.ArgumentParser()
    parser.add_argument("--moon", default="moon")
    args = parser.parse_args()

    lines = []
    for index in range(EVENT_COUNT):
        event = {
            "eventType": "COMPLETE",
            "eventTime": (
                f"2026-12-24T22:{index // 6000:02d}:{(index // 100) % 60:02d}Z"
            ),
            "producer": "https://example.com/producer",
            "schemaURL": (
                "https://openlineage.io/spec/2-0-2/"
                "OpenLineage.json#/$defs/RunEvent"
            ),
            "run": {
                "runId": f"{index + 1:08x}-1111-4111-8111-111111111111"
            },
            "job": {"namespace": "scale", "name": f"job{index}"},
            "inputs": [{"namespace": "scale", "name": "source"}],
            "outputs": [{"namespace": "scale", "name": f"out{index}"}],
        }
        lines.append(json.dumps(event, separators=(",", ":")))

    with tempfile.TemporaryDirectory(prefix="moonlineage-report-scale-") as temp:
        root = Path(temp)
        source = root / "events.ndjson"
        output = root / "report.html"
        source.write_text("\n".join(lines) + "\n", encoding="utf-8")
        started = time.monotonic()
        try:
            result = subprocess.run(
                [
                    args.moon,
                    "run",
                    "--release",
                    "cmd/main",
                    "--",
                    "report",
                    str(source),
                    str(output),
                    "scale",
                    "source",
                ],
                cwd=ROOT,
                check=False,
                capture_output=True,
                text=True,
                encoding="utf-8",
                errors="replace",
                timeout=TIMEOUT_SECONDS,
            )
        except subprocess.TimeoutExpired as error:
            raise AssertionError(
                f"{SCENARIO}: exceeded {TIMEOUT_SECONDS}s release-mode guard"
            ) from error
        elapsed = time.monotonic() - started
        if (
            result.returncode != 0
            or "report: 10000 downstream datasets, 10000 affected jobs"
            not in result.stdout
        ):
            raise AssertionError(
                f"{SCENARIO} failed:\n{result.stdout}\n{result.stderr}"
            )
        if not output.is_file():
            raise AssertionError(f"{SCENARIO} did not create its report")
        report_bytes = output.stat().st_size
        report = output.read_text(encoding="utf-8")
        if (
            report_bytes > 8_388_608
            or report.count('class="node downstream"') != 12
            or "+9988 more downstream datasets" not in report
        ):
            raise AssertionError(
                f"{SCENARIO} broke its output budget or bounded graph rendering"
            )

    print(
        f"MoonLineage report scale: {SCENARIO} passed "
        f"({report_bytes} bytes, {elapsed:.3f}s)"
    )
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
