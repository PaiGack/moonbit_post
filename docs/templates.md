# 内置服务模板与服务识别方案

> 状态：**待实现，已有方案**（见 [roadmap.md](roadmap.md)）。当前仓库尚无 `templates/`
> 包，也没有模板/服务识别入口；本文合并 Elasticsearch、Milvus、StarRocks 三份模板方案。

## 1. 目标与非目标

目标：

1. **内置模板**：预置常用请求集合，一键导入工作区（或用 CLI 只读打开/批量运行）；
2. **服务识别**：根据响应指纹或请求特征判断对面/当前请求像哪种服务，在状态行提示可按
   `t` 套用模板，**不自动改写请求**。

非目标：

- 不访问集群做主动探测（先做纯文本/响应判定，服务器探测留作后续可选增强）；
- 不内置真实密钥；模板变量使用未定义占位符或公开默认值，由用户填写；
- 不改变现有导入来源的模型与依赖方向。

## 2. 包与数据设计

新增根级包 `templates/`（只依赖 `collection`，与 `openapi/`、`curl/` 同级）：

```text
templates/
  moon.pkg
  registry.mbt            list_templates() / lookup(name)：名字 + 说明 + 构造函数
  elasticsearch.mbt       elasticsearch_template() -> Collection
  milvus.mbt              milvus_template() -> Collection
  starrocks.mbt           starrocks_template() -> Collection
  templates_test.mbt      条目数/请求名/路径/变量/auth 形态单测
```

- 用 `collection/build.mbt` 的构造器**代码构造** `Collection`，不使用资源嵌入文件，
  避免 `moon install` 后找不到盘上模板；
- 模板变量统一 `{{baseUrl}}` / `{{index}}` / `{{id}}` / `{{db}}` / `{{table}}` 等；
  默认值写进 collection 变量，待填项保持未定义（TUI 标红），不编假密钥；
- 请求命名沿用 `METHOD /path` 风格（与 OpenAPI/curl 导入一致）；写操作在请求
  `description` 明确标注「会改集群/写数据」。

### 2.1 各服务模板内容

- **Elasticsearch**（8.x 语法，7.x 可用）：变量 `baseUrl=http://localhost:9200`、
  `index=my-index`、`id`，auth `basic`。请求：cluster info/health、`_cat/indices`、
  `_cat/nodes`、create index/get mapping、index doc（自动/指定 id）、get doc、search
  （JSON body）、`_bulk`（ndjson 示例）、delete index。
- **Milvus**（v2 RESTful `/v2/vectordb/*`）：变量 `baseUrl=http://localhost:19530`、
  `dbName=_default`、`collectionName`、`token`（`user:pass`，占位）、`dimension`；
  auth `bearer`。请求：collections list/has/create/describe/drop、entities
  insert/search/query/delete、indexes create/list；统一 JSON 头与 `Request-Timeout` 示例。
- **StarRocks**：变量 `baseUrl=http://localhost:8030`（FE）、`beUrl=http://localhost:8040`
  （BE）、`db`、`table`、`label`、`queryId`、`catalog=default_catalog`；auth `basic`
  （`root:`，密码留空占位）。请求分组：cluster（health/show_proc/show_meta_info/role/
  connection）、meta（`_schema`/`_get_ddl`/`show_data`/`_count`/`_query_plan`）、load
  （`_stream_load`/`load_info`/`get_load_state`/cancel）、query（`query_detail` v1/v2、
  profile、query_dump、HTTP SQL API）、config/ops（`_set_config`、colocate、
  `_meta_replay_state`、`/metrics`）、BE（`/varz`、`/metrics`、`/api/compaction/show`）。
  FE 与 BE 放在同一 collection，使用 `baseUrl` / `beUrl` 两个变量。

## 3. 入口设计

- **CLI**：
  - `mpost template list`：列出可用模板；
  - `mpost template <name>`：只读打开模板 TUI（与 `mpost <file>` 同一路径，不写工作区）；
  - `mpost template <name> --save`：落盘进 `.mpost/`（请求 id 前缀 `tpl-<service>-`，
    幂等覆盖更新，不重复创建）；
  - `mpost run --template <name>`：直接批量运行模板。
- **TUI**：
  - 浏览态按 `t` 打开模板选择器浮层（沿用 `overlay.mbt` 模态机制），列出模板名与说明；
    `Enter` 应用为 `Effect::ApplyTemplate(name)`；
  - `cmd/mpost/backend.mbt` 将模板请求逐条写入 `.mpost/requests/<id>.json`，幂等覆盖，
    返回新 `Collection` 与 `focus_id`（光标落到新模板请求）；
  - 一次性只读入口（`mpost <file>`，无工作区）不落盘，在状态行说明；
  - 实施后同步更新 [keymap.md](keymap.md) 与 [tui.md](tui.md) 的 `t` 键说明。

## 4. 服务识别

纯函数模块 `tui/detect.mbt`（不碰 IO），返回 `ServiceKind?`：

- **Elasticsearch**：响应头 `X-Elastic-Product: Elasticsearch`；或 body JSON 中
  `version.distribution == "elasticsearch"` / `tagline == "You Know, for Search"`。
- **StarRocks**：响应头 `X-StarRocks-Query-Id`，或 `content-type: application/x-ndjson`；
  body 逐行 JSON 出现 `connectionId` / `"meta"`+`"statistics"`；请求路径命中
  `/api/v1/catalogs/.../sql`、`/_stream_load`、`/api/show_proc`、`/api/query_detail`、
  `/api/_set_config` 时标 `starrocks`。
- **Milvus**：请求侧 URL 端口 `19530` 或路径前缀 `/v2/vectordb/`（当前不做服务器探测）。

命中后状态行提示 `detected <service> · press t for template`（带版本号时附加），响应区
标题旁可挂小标记；不自动修改当前请求/响应；`/api/health`、prometheus `/metrics` 之类
不可靠指纹不纳入判定。请求路径特征只做标签提示，不自动加头或改请求。

## 5. 实施顺序

1. `templates/` 包骨架 + registry + 三个模板 + 单测；
2. `cmd/mpost` 的 `template` 子命令与 `run --template`；
3. TUI：`t` 模板浮层、`Effect::ApplyTemplate`、后端幂等落盘与 `focus_id`；
4. `tui/detect.mbt` 响应/请求识别 + 状态行提示；
5. 文档同步：`keymap.md` / `tui.md` / `README.mbt.md` / `roadmap.md`（完成后移入
   已实现并删除本方案文档）。
