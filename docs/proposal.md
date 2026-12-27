# MoonLineage 项目申报书

## 基本信息

- 项目名称：MoonLineage
- GitHub 账号：404-32
- 项目方向：数据处理 / 开发者工具 / 数据治理基础设施
- 项目仓库：https://github.com/404-32/byc003
- Mooncakes 包：`404-32/moonlineage`
- 项目性质：原创实现，参考 OpenLineage 公开规范
- 主要实现语言：MoonBit
- 本次申报版本：`0.21.12`

## 项目定位

MoonLineage 是 MoonBit 原生的数据血缘图与变更影响分析基础设施。它把 OpenLineage
RunEvent 转换为可查询的任务—数据集依赖图，记录运行状态、数据输入输出和 Schema
变化，并计算上游变更会波及哪些下游任务、报表、特征集和模型。

项目不绑定调度器或数据库，提供事件互操作、增量建图、双向影响查询和 Schema Diff，
可作为 MoonBit 数据处理库、ETL CLI、CI 与数据治理服务的共同底层。

## 生态缺口与使用场景

MoonBit 已有 DataFrame、Parquet、SQL、对象存储和 workflow 项目，但缺少独立的
OpenLineage 兼容血缘层。若每个框架自行定义事件、Facet、去重和影响查询，生态会形成
不互通的私有协议；MoonLineage 专门补齐这一层，并保持执行引擎无关。

### 一个可复现的真实数据管道闭环

以订单清洗链路为例，评审可以直接沿一条业务路径理解项目：

1. MoonFrame 适配器读取订单 CSV，过滤缺失主键或金额的行，生成订单 Parquet，
   并同时输出 START/COMPLETE 两类 OpenLineage 事件。
2. MoonLineage 校验并增量摄取事件，记录原始订单、清洗任务、输出 Parquet、
   run 生命周期和 Schema Facet，形成可查询的血缘图。
3. 当上游订单字段被删除或类型变化时，`schema-check` 给出兼容性结论，并在破坏性
   变化时返回非零退出码，可直接作为数据工程 CI 门禁。
4. `impact`、机器可读 JSON 和离线 HTML/SVG 报告定位所有受影响的下游数据集、
   特征任务、报表和模型；整个过程不依赖调度器、数据库或外部网络服务。
5. `snapshot` 保存版本化血缘状态，`snapshot-update` 幂等合并新事件，后续查询和
   报告可以从同一快照精确重放。

这一闭环不是概念演示：MoonFrame CSV→Parquet 适配器、事件输出、影响查询、报告、
快照和破坏性 Schema 阻断都包含可运行命令、真实文件输出和回归测试，完整复现步骤见
`docs/end-to-end-case.md`。项目中的其他模块都是为这条实际链路提供边界、恢复和
互操作保障，而非彼此独立的功能堆叠。

1. 数据工程 CI：字段删除、类型变化或影响超限时，根据历史血缘阻断高风险合并。
2. 数据治理审计：从报表或模型追溯到特征任务、源数据和 Schema 版本。
3. 数据事故定位：反查上游根因任务，计算下游 blast radius，降低跨平台排查成本。

## 针对审核意见的修正

- 兼容基线固定为 OpenLineage 核心 Schema `2.0.2`、SchemaDatasetFacet `1.2.0`。
- 补齐必填 `schemaURL`，校验 EventTime、Producer URI、RunId UUID 与事件状态。
- 支持 START、RUNNING、COMPLETE、ABORT、FAIL、OTHER 全部 RunEvent 状态。
- 完整保留 Run、Job、Dataset、InputDataset、OutputDataset Facet 容器。
- 所有 Facet 校验并保留规范必填 `_producer`、`_schemaURL`。
- Schema Facet 保留字段描述、序号、嵌套字段、nullability 和扩展属性。
- 未知 Facet、自定义字段、扩展属性及“存在但为空”的容器不再被回写丢弃。
- 同一 run 的多次 RUNNING/OTHER 事件只有在内容完全相同才去重，避免丢失运行记录。
- Schema 字段缺失 nullability 时保持缺失，不擅自补成 `false`。
- EventTime 按 RFC 3339 日期、时间、时区和日历范围进行校验。
- 新增 `roundtrip` CLI，回写结果可直接交给其他 OpenLineage 生产者或消费者。
- 增加精确十进制数字校验、混合事件族一致拒绝、完整 Bidi/控制字符诊断与 JSON 转义，
  并修复高扇入建图和大型合法 SQL 的二次复杂度问题。

## 实际互操作流程

1. `compat/run-event.json` 覆盖 Run/Job/Dataset/Input/Output Facets、嵌套 Schema
   字段、自定义扩展和必填元数据。
2. MoonLineage 通过 `roundtrip` 解码、规范化并回写 RunEvent。
3. 输入和回写结果分别通过官方 OpenLineage `2.0.2` JSON Schema。
4. 回写结果通过固定版本 `openlineage-python 1.55.0` 构造 RunEvent、Schema Facet
   和嵌套字段。
5. 输入与回写结果 JSON 语义完全一致；任一环节失败均阻断 CI。

当前三项验证均已通过：官方 Schema 校验、同版本消费者重建、无损回写。

## 当前成果与后续安排

当前已完成 RunEvent 校验/序列化/NDJSON 回写、幂等增量图、双向影响查询、受影响
任务分析、UTC 时间线、多 run 当前状态、三类核心事件、版本化快照与确定性重放、
Schema Diff、机器可读的 Schema 兼容性策略、方向安全的上下游任务分析、
受限但真实可用的列级 SQL 血缘、137 个 MoonBit 核心测试、421 个去重独立场景、
独立图/时间线/递归 Schema/宽 Schema/生成 SQL/快照/规模压力 oracle、
MoonFrame CSV→Parquet 适配与 11 个额外集成测试（临时当前源码工作区与已发布依赖双验证）、可复现端到端基准、
机器可读的 `validate-json`/`impact-json`/`upstream-json`/`status-json` CLI、
事件/快照双入口的离线 HTML/SVG 影响报告与纯文本 CLI 统一显式区分 namespace/name（可见控制字符转义、有界标签与列表、8 MiB 输出预算）、
基于快照的六类查询与幂等 `snapshot-update` 合并、顺序无关去重指纹与
相同去重桶压力验证、保留大整数与极小数的精确十进制去重、精确整数 ordinal_position 校验、
CLI/适配器诊断与结构化 JSON 的 Bidi/控制字符转义、线性 SQL 别名/来源去重及高扇入数据集索引、
Parquet 临时文件原子发布、硬链接输入保护、跨平台文件系统别名探针（Windows/macOS）及近上限输出名短暂存路径、
图内部字段封装、事件与来源视图深拷贝、快照输入输出别名拒绝、
嵌套 Schema 子字段递归回写、事件构造器深拷贝、Schema Diff 路径转义、适配器双事件 Schema 隔离、目标预检与新旧解析器兼容的闰秒相邻秒排序、CLI 未知数据集目标严格拒绝、
Windows 最大路径边界原子暂存、有界空白行检查、
RFC 3986 组件级 URI 校验、
SQL 标识符大小写保真、程序化 JSON 迭代深度检查、前置普通文件校验的共享锁稳定读取、
OpenLineage Python 消费者时间兼容检查、适配器 CLI 事务清单/备份/回滚/恢复、
清单与输出/备份跨平台路径别名防护、1 MiB 清单稳定读取边界、
输出目录规范分片独占锁、OS 别名识别与并发发布串行化、
`snapshot` 全量重建与并发原地 `snapshot-update` 共用输出锁及顺序合并、
重叠未完成事务阻断、UUID 大小写无关运行身份与图级幂等去重（含标准
`ParentRunFacet`、`JobDependenciesRunFacet`、`LineageFacet` 引用，同时保持自定义
facet 不透明大小写语义）及原始事件无损保留、
已知 IERS 闰秒日期策略与非法 `:60` 拒绝、程序化事件官方解码归一化与精确深度边界、
迭代式 JSON/Schema 克隆编码差异与紧凑序列化、只读分片输出锁与句柄级原子写入、
增量 NDJSON 行扫描、输入路径替换检测、事务清单 JSON 嵌套深度预检、
保留内部锁/清单命名空间与流式事务目录扫描、非有限程序化数字拒绝、
清空或恢复 Schema facet 时与保留原始字段保持一致、
内存索引与有序邻接查询、每任务 run 索引、1 万 run/1 万共享数据集任务规模验证、
Wasm/Wasm GC/JS/native CI、精确版本发布消费验证，以及官方 Schema、
独立格式守卫与消费者 CI。核心
输入限制、静态事件幂等性、乱序生命周期、只读快照访问和 URI 校验均已有坏输入/
边界回归覆盖；事件/Schema 的文本与程序化 JSON 嵌套深度限制为 256 层，快照因多一层
根对象和 events 数组使用 258 层上限以保留合法边界事件；快照采用紧凑 JSON 并
保留数字字面量，文件读取上限 67,174,400 字节以保证近上限输入可自回放；列级
SQL 文本在分词前限制为 1 MiB。
2026-12-24 至 12-25 完成连续多轮无功能发布审计、真实缺陷修复与精确版本发布：
`0.21.1` 发布后由外部边界审计发现 UUID 大小写运行身份、非法闰秒校验和报告标签
歧义三项缺陷；`0.21.2` 已修复并补充核心与 CLI 回归。随后每日全项目审计继续发现
图级幂等去重仍按原始 UUID 大小写分桶，同一事件的大小写变体被错误计为两条；
`0.21.3` 将来源事件分桶、指纹与精确等价统一到规范 UUID 视图，同时保留首个接受
事件的原始写法用于无损快照回放。随后同日全项目审计发现纯文本 `impact`、`upstream`
与状态诊断仍用 `namespace/name` 拼接，能与 HTML 修复前一样混淆复合身份；`0.21.4`
提取共享引号转义标签，使纯文本、诊断和 HTML 使用同一无歧义格式。随后终审前完整
边界审查发现标准 Facet 中父/根/依赖/显式血缘 `runId` 的大小写变体仍被当作不同事件；
`0.21.5` 仅按官方 facet `_schemaURL` 对这些标准 UUID 引用统一大小写身份，并保留原始
事件文本，自定义 facet 的 `runId` 仍按不透明字符串区分。各补丁版本均重新
执行精确版本消费、公共 API、18 项 CLI、发布依赖 MoonFrame 双目标集成验证，并固定
机器可读发布证据。
随后两轮复核继续修复 MoonFrame 更新期间已有输出短暂不可见的问题：新 Parquet
与事件文件先完整暂存并同步，旧输出仅在原子替换瞬间切换，异常中断前保持原文件；
同时拒绝列级 SQL 保留字误用和 CLI 多余参数，补齐 OpenLineage 2.0.2 `oneOf`
允许的 RunEvent `dataset`、DatasetEvent `run` 扩展无损保留，修正上游基准为空查询
的问题，并让 DatasetEvent/JobEvent 独立消费者验证重建全部 Facet 容器。
`0.21.8`/`0.21.9` 进一步扩充标准及常用 SQL 保留字集合，并修复 Windows 只读
已有输出在事务替换时被拒绝及旧备份清理失败的问题，使用清单跟踪的备份回退、
回滚路径和 Windows 只读属性清理。随后三轮独立审查又发现：通用 CLI 与适配器
直接 API 尚未支持 Windows 只读目标替换、同一全局 Run UUID 仍可被拆分到不同 Job、
适配器恢复清单区分 UUID 大小写、提交后忽略备份清理错误、SQL 首列未走保留字检查，
且“完整保留字/全程可见”的文档表述过强。`0.21.10` 集中修复上述问题，新增
`published` 事务阶段、141 项保守保留字守卫、提交及恢复故障注入回归，并在发布文档
中明确记录历史标签和仅注册表中间版本 `0.21.8` 的溯源边界。
随后再次执行三次互不继承结论的独立审查，新发现程序化保留数字文本可绕过 JSON
合法性校验、并发恢复会在获得锁前读取过期清单并误删刚提交输出、Windows 通用只读
回退在强制终止时存在目标缺失窗口、以及 `published` 恢复缺少输出存在性验证。
`0.21.11` 集中修复这些根因：保留数字文本按 RFC 8259 校验；恢复在持锁后重新读取并
验证清单；通用 CLI 与直接 Parquet API 改为清除只读属性后重试原子重命名；已提交
阶段恢复必须先确认两个输出均为正常文件。
根据更新后的参赛要求，`0.21.12` 将最低编译器门槛从 `moonc 1.0.0-rc1` 提升为
`moonc 1.0.0-rc3`，同步更新工具链检查脚本、README 徽章与安装说明、验收矩阵，
并在 rc3 下重新执行完整门禁、发布和精确消费者验收。
最终验收要求中的 MoonBit 编译器门槛、README、构建/检查/测试 CI、可运行示例、
Mooncakes 发布和 Apache-2.0 许可均有独立复现入口，见 `docs/ACCEPTANCE.md`。
源码已按模型、图存储/摄取/查询、事件身份、JSON 编解码、URI、Schema、
列级 SQL、快照与报告拆分；CI 使用明确的 MoonBit `pre-release` 稳定通道并校验
编译器最低版本，同时提供从
MoonFrame CSV→Parquet 到影响查询、报告、快照和破坏性 Schema 阻断的完整案例。

## 行为范围与验收

本期保证 RunEvent、DatasetEvent、JobEvent 及标准 Facet 容器互操作；暂不承诺
全部自定义 Facet 的语义校验或非 JSON 传输。当前运行图驻留内存，版本化快照可
持久化和重放，并提供进程内事件/任务/运行/数据集索引与有序邻接表；增量数据库
存储、持久化二级索引及更大规模性能调优仍列入后续计划。

验收产物包括：已发布至 Mooncakes 的 `0.21.12` 库与 CLI、OpenLineage `2.0.2` 兼容事件、
Schema Facet、无损回写、官方 Schema/同版本消费者/JSON 等价性三重验证，以及
CI、README、架构、兼容范围、许可证、来源说明和
`docs/release-evidence-0.21.12.json` 精确消费证据。
