## 一、先对齐「识别」的两种读法

1. **导入/入口识别**：用户给的文本不是文档，而是 milvus 的 curl 命令或一串 `/v2/vectordb/...` 请求，识别出「这是 milvus」由此打标分组、命名、给默认头。
2. **服务器探测**：连 `http://host:19530`（milvus 默认端口）发一条轻量请求，按响应特征判定「这是个 milvus 实例」并提示套用模板。

我建议**先做 1**（纯文本判定、无网络、可单测），2 留作后续可选增强（要发网络请求，得走 Sender 回调，成本高）。

## 二、内置模板怎么放（关键取舍）

`moon.mod` 里没有资源嵌入能力（`embed_file` 在这个工具链没有），把 JSON 模板放盘上，`moon install` 成 `~/.moon/bin/mpost` 后就会找不到文件。所以：

- 新增 `templates/` 包（只依赖 `collection`，与 `openapi` 同层），模板用 MoonBit 构造器写成**常量 `Collection`**：`templates/milvus.mbt` 提供 `milvus_collection() -> Collection`。
- `templates/registry.mbt` 做注册表：`names() -> Array[String]` / `lookup(name) -> Collection?`，后面 #70 elasticsearch 直接往同一张表里加一份，**一套框架覆盖 vec 那两个 issue**，不要各写各的。
- 模板里变量一律 `{{baseUrl}}` / `{{token}}` / `{{dbName}}` / `{{collectionName}}`，默认值写进 collection 变量（`baseUrl=http://localhost:19530`、`dbName=_default`、`token=root:milvus`），待填的标未定义让 UI 标红，不编假密钥——沿用 `openapi/to_collection.mbt` 的口径。

## 三、milvus 模板内容（v2 RESTful，`/v2/vectordb/*`）

按「能用一圈」铺 9~10 条，分两组：

- 集合：`collections/list`、`collections/has`、`collections/create`（含 `fields`/`dimension`）、`collections/describe`、`collections/drop`
- 数据：`entities/insert`、`entities/search`（带 `vectors` 示例数组 + `limit`/`annsField`/`outputFields`）、`entities/query`、`entities/delete`
- 索引：`indexes/create`、`indexes/list`

统一 `POST/GET`、`content-type: application/json`、`accept: application/json`，auth 用 `bearer {{token}}`（milvus 的 token 就是 `user:pass` 拼的），带 `Request-Timeout: 10` 请求头示例。请求名用 `METHOD /path` 风格（与 openapi 导入一致）。

## 四、入口怎么接

- **CLI**：`mpost template milvus` 只读打开模板 TUI（和 `mpost <file>` 同一路，不写工作区）；`mpost template milvus --save` 落盘进 `.mpost/`（走 `@workspace.import_source` 那条，source 记 `template:milvus`，之后 `d` 能删、`run` 能跑）；`mpost run --template milvus` 直接跑模板。
- **TUI**：`o` 导入浮层里候选列表顶部加「内置模板」分组（不进文件系统，直接选名字）；或新加一个 `t` 键开模板选择器——我倾向前者，少一类浮层，键位不膨胀。
- **识别**：`cmd/mpost/import.mbt` 保持「先 curl 再 JSON/YAML」的顺序不变；只在 curl 解析产物上做判定：URL 端口 `19530` 或路径前缀 `/v2/vectordb/` → 组名 `milvus`、请求名归到 `METHOD /v2/vectordb/...`，并在状态行提示「looks like milvus, press t to start from template」。这条依赖 #64 curl 导入先落地。

## 五、实施顺序

1. `templates/` 包骨架 + registry + `milvus.mbt` 常量模板 + 单测（断言条数、关键请求名/路径、变量名）
2. `cmd/mpost` 的 `template` 子命令（只读打开 / `--save` 落盘）
3. TUI 导入浮层加模板分组 + 单测
4. 识别（依赖 #64）：curl 产物打 milvus 标 + 提示

验证照旧：`moon check --deny-warn`、`moon test --target all`、`moon info && moon fmt`，外加 `mpost template milvus` 与 `run --template milvus` 端到端。
