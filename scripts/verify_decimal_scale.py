#!/usr/bin/env python3
"""Guard exact decimal exponent normalization against quadratic BigInt work."""

from __future__ import annotations

import argparse
import json
import subprocess
import tempfile
from pathlib import Path

ROOT = Path(__file__).resolve().parents[1]
SCENARIO = "long-exponent-linear-normalization"
TIMEOUT_SECONDS = 6


def main() -> int:
    parser = argparse.ArgumentParser()
    parser.add_argument("--moon", default="moon")
    args = parser.parse_args()

    exponent = "9" * 900_000
    exponent_minus_one = "9" * 899_999 + "8"
    prefix = (
        '{"eventType":"COMPLETE","eventTime":"2026-12-19T10:00:00Z",'
        '"producer":"https://example.com/producer","schemaURL":'
        '"https://openlineage.io/spec/2-0-2/OpenLineage.json#/$defs/RunEvent",'
        '"run":{"runId":"11111111-1111-4111-8111-111111111111"},'
        '"job":{"namespace":"decimal","name":"exponent"},"x":'
    )
    first = prefix + "1e" + exponent + "}"
    second = prefix + "10e" + exponent_minus_one + "}"
    if len(first.encode("utf-8")) > 1_048_576:
        raise AssertionError("decimal scale fixture exceeded the 1 MiB line limit")

    with tempfile.TemporaryDirectory(
        prefix="ml-decimal-scale-",
        dir=r"C:\Users\Public" if Path(r"C:\Users\Public").is_dir() else None,
    ) as temp:
        source = Path(temp) / "events.ndjson"
        source.write_text(first + "\n" + second + "\n", encoding="utf-8")
        try:
            result = subprocess.run(
                [
                    args.moon,
                    "run",
                    "--release",
                    "cmd/main",
                    "--",
                    "validate-json",
                    str(source),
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
                f"{SCENARIO}: exceeded {TIMEOUT_SECONDS}s linear guard"
            ) from error
        if result.returncode != 0:
            raise AssertionError(
                f"{SCENARIO} failed:\n{result.stdout}\n{result.stderr}"
            )
        report = json.loads(result.stdout)
        if (
            report.get("input_events") != 2
            or report.get("run_events") != 1
        ):
            raise AssertionError(
                f"{SCENARIO} did not canonicalize equal exponents: {report!r}"
            )
    print(
        "MoonLineage decimal scale: two equivalent 900,000-digit exponents "
        "canonicalized linearly and deduplicated"
    )
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
