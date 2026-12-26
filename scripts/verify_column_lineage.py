#!/usr/bin/env python3
"""Independent file-level checks for the documented column-lineage subset."""

from __future__ import annotations

import argparse
import json
import subprocess
import tempfile
from pathlib import Path

ROOT = Path(__file__).resolve().parents[1]

CASES = [
    (
        "direct",
        "SELECT customer_id AS customer, amount FROM orders",
        {
            "source_tables": ["orders"],
            "outputs": [
                {
                    "output": "customer",
                    "inputs": [{"table": "orders", "column": "customer_id"}],
                },
                {
                    "output": "amount",
                    "inputs": [{"table": "orders", "column": "amount"}],
                },
            ],
        },
    ),
    (
        "join",
        (
            "SELECT o.id AS order_id, c.name AS customer_name "
            "FROM orders AS o "
            "INNER JOIN customers AS c ON o.customer_id = c.id"
        ),
        {
            "source_tables": ["orders", "customers"],
            "outputs": [
                {
                    "output": "order_id",
                    "inputs": [{"table": "orders", "column": "id"}],
                },
                {
                    "output": "customer_name",
                    "inputs": [{"table": "customers", "column": "name"}],
                },
            ],
        },
    ),
    (
        "union-all",
        (
            "SELECT id AS entity_id FROM current_entities "
            "UNION ALL "
            "SELECT legacy_id AS entity_id FROM legacy_entities"
        ),
        {
            "source_tables": ["current_entities", "legacy_entities"],
            "outputs": [
                {
                    "output": "entity_id",
                    "inputs": [
                        {"table": "current_entities", "column": "id"},
                        {"table": "legacy_entities", "column": "legacy_id"},
                    ],
                }
            ],
        },
    ),
    (
        "multi-join",
        (
            "SELECT o.id AS order_id, c.name AS customer, p.sku AS sku "
            "FROM orders AS o "
            "INNER JOIN customers AS c "
            "  ON o.customer_id = c.id AND o.region_id = c.region_id "
            "INNER JOIN products AS p ON o.product_id = p.id"
        ),
        {
            "source_tables": ["orders", "customers", "products"],
            "outputs": [
                {
                    "output": "order_id",
                    "inputs": [{"table": "orders", "column": "id"}],
                },
                {
                    "output": "customer",
                    "inputs": [{"table": "customers", "column": "name"}],
                },
                {
                    "output": "sku",
                    "inputs": [{"table": "products", "column": "sku"}],
                },
            ],
        },
    ),
    (
        "mixed-case-identifiers",
        (
            "SELECT O.OrderID AS OrderID, o.Amount AS amount "
            "FROM RawOrders AS O "
            "INNER JOIN Customers AS C ON o.CustomerID = c.CustomerID "
            "UNION ALL "
            "SELECT b.orderid AS orderid, b.amount AS Amount "
            "FROM ArchiveOrders AS B"
        ),
        {
            "source_tables": ["RawOrders", "Customers", "ArchiveOrders"],
            "outputs": [
                {
                    "output": "OrderID",
                    "inputs": [
                        {"table": "RawOrders", "column": "OrderID"},
                        {"table": "ArchiveOrders", "column": "orderid"},
                    ],
                },
                {
                    "output": "amount",
                    "inputs": [
                        {"table": "RawOrders", "column": "Amount"},
                        {"table": "ArchiveOrders", "column": "amount"},
                    ],
                },
            ],
        },
    ),
]

REJECTED = [
    (
        "cte",
        "WITH recent AS (SELECT id FROM orders) SELECT id FROM recent",
        "WITH/CTE",
    ),
    ("star", "SELECT * FROM orders", "SELECT *"),
    (
        "left-join",
        (
            "SELECT o.id FROM orders AS o "
            "LEFT JOIN customers AS c ON o.customer_id = c.id"
        ),
        "'left'",
    ),
    (
        "ambiguous",
        (
            "SELECT id FROM orders AS o "
            "INNER JOIN customers AS c ON o.customer_id = c.id"
        ),
        "ambiguous",
    ),
    ("function", "SELECT SUM(amount) AS total FROM orders", "function/expression"),
    (
        "duplicate-output-case",
        "SELECT a.id AS OrderID, a.id AS orderid FROM orders AS a",
        "duplicate output column",
    ),
    (
        "truncated-join",
        (
            "SELECT o.id FROM orders AS o "
            "INNER JOIN customers AS c ON o.customer_id = c."
        ),
        "right join column name",
    ),
    (
        "duplicate-alias",
        (
            "SELECT x.id FROM orders AS x "
            "INNER JOIN customers AS x ON x.id = x.id"
        ),
        "duplicate source alias",
    ),
    (
        "reserved-table",
        "SELECT a.id FROM select AS a",
        "reserved SQL keyword 'select'",
    ),
    (
        "reserved-column",
        "SELECT a.from FROM orders AS a",
        "reserved SQL keyword 'from'",
    ),
    (
        "reserved-alias",
        "SELECT where.id FROM orders AS where",
        "reserved SQL keyword 'where'",
    ),
    (
        "reserved-check-column",
        "SELECT a.check FROM orders AS a",
        "reserved SQL keyword 'check'",
    ),
    (
        "reserved-constraint-table",
        "SELECT a.id FROM constraint AS a",
        "reserved SQL keyword 'constraint'",
    ),
    (
        "reserved-schema-alias",
        "SELECT schema.id FROM orders AS schema",
        "reserved SQL keyword 'schema'",
    ),
    (
        "reserved-leading-column",
        "SELECT leading FROM orders",
        "reserved SQL keyword 'leading'",
    ),
    (
        "reserved-trailing-column",
        "SELECT trailing FROM orders",
        "reserved SQL keyword 'trailing'",
    ),
    (
        "reserved-lateral-table",
        "SELECT lateral.id FROM orders AS lateral",
        "reserved SQL keyword 'lateral'",
    ),
    (
        "reserved-only-alias",
        "SELECT only.id FROM orders AS only",
        "reserved SQL keyword 'only'",
    ),
    (
        "reserved-tablesample-column",
        "SELECT a.tablesample FROM orders AS a",
        "reserved SQL keyword 'tablesample'",
    ),
    (
        "reserved-variadic-column",
        "SELECT variadic FROM orders",
        "reserved SQL keyword 'variadic'",
    ),
    (
        "reserved-current-catalog-column",
        "SELECT current_catalog FROM orders",
        "reserved SQL keyword 'current_catalog'",
    ),
]

RESOURCE = [
    "oversized-ascii-sql-input",
    "oversized-multibyte-sql-input",
]


def run_cli(moon: str, path: Path) -> subprocess.CompletedProcess[str]:
    return subprocess.run(
        [moon, "run", "cmd/main", "--", "column-lineage", str(path)],
        cwd=ROOT,
        check=False,
        capture_output=True,
        text=True,
        encoding="utf-8",
    )


def main() -> int:
    parser = argparse.ArgumentParser()
    parser.add_argument("--moon", default="moon")
    args = parser.parse_args()

    with tempfile.TemporaryDirectory(prefix="moonlineage-column-") as temp:
        root = Path(temp)
        for name, sql, expected in CASES:
            path = root / f"{name}.sql"
            path.write_text(sql + "\n", encoding="utf-8")
            result = run_cli(args.moon, path)
            if result.returncode != 0:
                raise AssertionError(
                    f"{name} failed:\n{result.stdout}\n{result.stderr}"
                )
            report = json.loads(result.stdout)
            if report["schema"] != "moonlineage.column-lineage.v1":
                raise AssertionError(f"{name}: wrong report schema")
            if report["source_tables"] != expected["source_tables"]:
                raise AssertionError(
                    f"{name}: source tables {report['source_tables']!r}"
                )
            if report["outputs"] != expected["outputs"]:
                raise AssertionError(f"{name}: outputs {report['outputs']!r}")

        for name, sql, diagnostic in REJECTED:
            path = root / f"{name}.sql"
            path.write_text(sql + "\n", encoding="utf-8")
            result = run_cli(args.moon, path)
            if result.returncode != 2:
                raise AssertionError(f"{name}: expected exit code 2")
            if diagnostic not in result.stderr:
                raise AssertionError(
                    f"{name}: missing diagnostic {diagnostic!r}: {result.stderr}"
                )

        resource_payloads = {
            RESOURCE[0]: b"SELECT " + b"a" * 1_048_576,
            RESOURCE[1]: ("\u0800" * 524_289).encode("utf-8"),
        }
        for name, payload in resource_payloads.items():
            oversized = root / f"{name}.sql"
            oversized.write_bytes(payload)
            result = run_cli(args.moon, oversized)
            if result.returncode != 2:
                raise AssertionError(f"{name}: expected exit code 2")
            if "1048576-byte limit" not in result.stderr:
                raise AssertionError(
                    f"{name}: missing limit diagnostic: {result.stderr}"
                )

    print(
        "MoonLineage column-lineage checks: "
        f"{len(CASES)} supported, {len(REJECTED)} rejected, and "
        f"{len(RESOURCE)} resource cases passed"
    )
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
