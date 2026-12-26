# Bounded column lineage

## Purpose

The column-lineage parser maps explicitly selected output columns back to source
table columns. Its grammar is deliberately smaller than full SQL so a CI gate
never receives plausible but incomplete lineage.

```bash
moon run cmd/main -- column-lineage examples/column-lineage.sql
```

The output schema is `moonlineage.column-lineage.v1`:

```json
{
  "schema": "moonlineage.column-lineage.v1",
  "source_tables": ["raw_orders", "customers"],
  "outputs": [
    {
      "output": "order_id",
      "inputs": [{"table": "raw_orders", "column": "order_id"}]
    }
  ]
}
```

## Supported grammar

- `SELECT` with one or more direct column references.
- Output aliases written with `AS`.
- One source table with optional `AS` table alias.
- One or more equality-based `INNER JOIN`s.
- Each `ON` may contain multiple equalities joined by `AND`.
- Qualified and unqualified columns when they resolve without ambiguity.
- `UNION ALL` branches with the same output names in the same order.
- One optional trailing semicolon.

Identifiers are unquoted ASCII letters, digits, and underscores.
Keywords and unquoted identifier comparisons are ASCII case-insensitive, while
the original spelling is preserved in `source_tables`, output names, and input
table/column references. For example, `RawOrders AS O` resolves references to
`O` or `o` but reports `RawOrders`; duplicate output names or aliases differing
only by case are rejected. The deterministic standard/common deny-list contains
141 keywords, including `SELECT`, `FROM`, `JOIN`, `ON`, `WHERE`, `ORDER`,
`GROUP`, `UNION`, `AS`, `LEADING`, `TRAILING`, `LATERAL`, `ONLY`, `TABLESAMPLE`,
`VARIADIC`, `CURRENT_CATALOG`, `CURRENT_PATH`, `CURRENT_ROLE`, and
`CURRENT_SCHEMA`. They are rejected as unquoted tables, aliases, qualified
columns, and the first unqualified projection identifier. This is a
conservative cross-dialect guard, not a claim that every SQL product shares one
reserved-word list.

```sql
SELECT o.order_id AS order_id, c.segment AS segment
FROM raw_orders AS o
INNER JOIN customers AS c ON o.customer_id = c.customer_id;
```

## Explicit failures

The parser returns an error and the CLI exits with status `2` for:

- CTEs (`WITH`);
- subqueries and parenthesized expressions;
- functions, arithmetic, literals, and window expressions;
- `SELECT *`;
- `LEFT`, `RIGHT`, or `FULL` joins;
- `WHERE`, `GROUP BY`, `ORDER BY`, `HAVING`, and `LIMIT`;
- non-equality or non-`AND` join conditions;
- reserved SQL keywords used as unquoted identifiers;
- unknown or ambiguous source aliases;
- duplicate output names;
- `UNION` without `ALL`;
- mismatched `UNION ALL` output names, positions, or column counts.

Errors include the unsupported construct or the unresolved output column.
Failure never produces a partial lineage report.

## Boundaries

- SQL input is limited to 1 MiB (`1_048_576` bytes). The CLI rejects larger
  files before reading them, the library parser rechecks the UTF-8 byte bound
  before tokenization, and either path fails explicitly with exit status `2`.
- Alias, output-name, source-table, and `UNION ALL` source deduplication use
  hash-indexed lookups so near-limit valid queries do not degrade quadratically.
- Join keys validate table aliases but do not become inputs of every projected
  column.
- Nested fields and computed expressions are not represented.
- Identifier quoting and dialect-specific syntax are not supported.

## Independent verification

`scripts/verify_column_lineage.py` checks documented supported, rejected, and
resource fixtures, including mixed-case identifiers, case-equivalent duplicates,
and the expanded reserved-keyword positions.
`scripts/verify_column_oracle.py` additionally generates 20
multi-branch, multi-join `UNION ALL` queries with deterministic aliases and
independently derives expected ordered source tables, outputs, and merged
column inputs. `scripts/verify_column_scale.py` runs 80,000 projections, a
20,000-JOIN chain, and 28,000 union branches under a combined release-mode
time guard.
