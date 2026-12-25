# 端到端案例：从 CSV 到可阻断 CI 的血缘证据

这个案例覆盖 MoonLineage 的完整真实工作流：

1. MoonFrame 读取订单 CSV，清理关键字段为空的行，原子写入并重新校验 Parquet；
2. 适配器生成共享同一 `runId` 的 START/COMPLETE OpenLineage 事件与 Schema Facet；
3. MoonLineage 校验事件、构建图并回答下游影响；
4. 生成可重放快照；
5. 用 Schema 兼容性报告阻断破坏性字段变更。

核心计算全部由 MoonBit 完成，Python 只用于独立验收。

![MoonLineage 端到端流程](images/moonlineage-flow.svg)

## 1. 运行真实的 CSV → Parquet 适配器

```bash
cd examples/moonframe-adapter
moon update
mkdir -p _build/case
moon run cmd/main -- \
  data/orders.csv \
  _build/case/orders.parquet \
  _build/case/orders.events.ndjson \
  11111111-2222-4333-8444-555555555555 \
  2026-12-24T22:00:00Z \
  2026-12-24T22:01:00Z
```

预期输出：

```text
adapter: 4 input rows, 4 output rows, 4 columns
```

适配器在目标目录创建并校验 Parquet，再通过事务清单发布 Parquet 与事件文件。
如果中断或写事件失败，已有输出可以从同目录备份恢复；`recover <run-id>`
会先验证清单路径、文件身份、大小和修改时间。

## 2. 校验真实事件并计算影响

回到仓库根目录：

```bash
moon run cmd/main -- validate \
  examples/moonframe-adapter/_build/case/orders.events.ndjson
moon run cmd/main -- impact \
  examples/moonframe-adapter/_build/case/orders.events.ndjson \
  file data/orders.csv
```

实际结果：

```text
valid: 2 events, 2 run events, 1 jobs, 2 datasets
Downstream impact: 1
  - namespace="file" · name="_build/case/orders.parquet"
Affected jobs: 1
  - namespace="moonframe" · name="csv_to_parquet"
```

这回答了生产事故中的第一个问题：源 CSV 发生变化时，哪个任务和哪个
Parquet 产物会受影响。

## 3. 生成离线可视化影响报告

```bash
moon run cmd/main -- report \
  examples/moonframe-adapter/_build/case/orders.events.ndjson \
  _build/case-impact.html \
  file data/orders.csv
```

输出：

```text
report: 1 downstream datasets, 1 affected jobs
```

用浏览器直接打开 `_build/case-impact.html` 即可看到自包含的 SVG 血缘图、
上游/下游任务列表和治理摘要。报告不加载网络脚本；所有名称都经过 HTML 转义，
输入、未知目标和输出路径别名都会被预检。

仓库中的 [订单影响报告示例](../examples/orders-impact-report.html) 是使用
`examples/orders.ndjson` 运行同一命令生成的静态结果。

已经有快照时无需保留原始 NDJSON：

```bash
moon run cmd/main -- \
  --snapshot _build/case-adapter.snapshot.json \
  report _build/case-from-snapshot.html \
  file data/orders.csv
```

## 4. 生成并重放快照

```bash
moon run cmd/main -- snapshot \
  examples/moonframe-adapter/_build/case/orders.events.ndjson \
  _build/case-adapter.snapshot.json
moon run cmd/main -- replay _build/case-adapter.snapshot.json
```

输出：

```text
snapshot: 2 OpenLineage events
replayed: 2 events, 1 jobs, 2 datasets
```

快照保留原始 OpenLineage 事件和数字字面量，单文件上限为 67,174,400 字节。
`snapshot-update` 以幂等方式合并新批次，并与全量 `snapshot` 共用目录级规范锁。

## 5. 在 CI 中阻断破坏性 Schema 变更

```bash
moon run cmd/main -- schema-check \
  compat/schema-before.json \
  compat/schema-breaking-after.json
```

命令返回退出码 `3`，并输出：

```json
{
  "schema": "moonlineage.schema-compatibility.v1",
  "compatible": false,
  "severity": "breaking",
  "changes": [
    {
      "kind": "type_changed",
      "severity": "breaking",
      "field": "order_id",
      "before_type": "LONG",
      "after_type": "STRING"
    },
    {
      "kind": "removed",
      "severity": "breaking",
      "field": "amount",
      "before_type": "DECIMAL"
    }
  ]
}
```

在流水线中，非零退出码可以直接阻断合并，同时保留机器可读的变更证据。

## 6. 在示例订单图上验证多级影响

```bash
moon run cmd/main -- validate examples/orders.ndjson
moon run cmd/main -- impact examples/orders.ndjson s3 raw/orders
```

```text
valid: 4 events, 4 run events, 3 jobs, 4 datasets
Downstream impact: 3
  - namespace="s3" · name="curated/orders"
  - namespace="warehouse" · name="ml/orders_features"
  - namespace="ml" · name="fraud-model-v3"
Affected jobs: 3
  - namespace="orders" · name="clean"
  - namespace="ml" · name="build_features"
  - namespace="ml" · name="train"
```

## 7. 自动化验收

```bash
python scripts/verify_cli.py
python scripts/verify_input_matrix.py
python scripts/verify_snapshot_matrix.py
python scripts/verify_moonframe_adapter.py
python scripts/verify_openlineage.py \
  compat/run-event.json \
  _build/compat/run-event.roundtrip.json
```

这些脚本由 Python 构造独立预期、坏输入、并发竞争和官方 Schema/消费者检查；
它们验证的是 MoonBit 生产实现，不是另一套运行时实现。
