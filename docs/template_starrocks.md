## 一、StarRocks 的 HTTP 能力面（据官方文档）

集群管理类接口都在 FE 的 `http_port`（默认 8030），BE 在 `be_http_port`（默认 8040），鉴权一律 HTTP Basic（`-u root:`）+ `--location-trusted`。

FE（8030）：
- 集群/节点：`GET /api/health`（FE 探活）、`GET /api/show_proc`、`GET /api/show_meta_info`、`GET /api/show_runtime_info`、`GET /api/role`、`GET /api/connection`、`GET /api/_meta_replay_state`
- 配置/运维：`GET /api/_set_config?k=v`（改 FE 配置）、`GET /api/colocate`、`POST /api/colocate/group_stable`、`GET /api/check_decommission`
- 元数据：`GET /api/{db}/{table}/_schema`、`GET /api/_get_ddl?db=&tbl=`、`GET /api/show_data?db=`、`GET /api/{db}/{table}/_count`、`GET|POST /api/{db}/{table}/_query_plan`
- 导入：`PUT /api/{db}/{table}/_stream_load`（`label` / `Expect: 100-continue` / `format` / `column_separator`）、`GET /api/{db}/_load_info`、`GET /api/{db}/get_load_state?label=`、`POST /api/{db}/{table}/_cancel?label=`
- 查询分析：`GET /api/query_detail?event_time=0`、`GET /api/v2/query_detail?event_time=0&is_request_all_frontend=true`、`GET /api/profile?query_id=`、`POST /api/query_dump`
- HTTP SQL API（v3.2+）：`POST /api/v1/catalogs/{{catalog}}/databases/{{db}}/sql`，JSON body `{"query":"...","sessionVariables":{...}}`，响应是 ndjson + `X-StarRocks-Query-Id` 头
- 指标：`GET /metrics?type=json`

BE（8040）：`GET /metrics`、`GET /varz`（当前配置）、`POST /api/update_config`、`GET /api/compaction/show?tablet_id=`、`POST /api/compact?tablet_id=&compaction_type=`、`GET /api/health`

## 二、模板内容与变量

变量：`baseUrl=http://localhost:8030`、`beUrl=http://localhost:8040`、`db`、`table`、`label`、`queryId`、`catalog=default_catalog`，auth 用 `basic`（`root:`，密码留空不编假密钥，沿用 openapi 导入的口径）。

按组铺约 20 条，请求名用 `METHOD /path` 风格（和 openapi/curl 导入一致）：
1. **cluster**：health / show_proc / show_meta_info / role / connection
2. **meta**：`_schema`、`_get_ddl`、`show_data`、`_count`、`_query_plan`
3. **load**：stream_load（CSV 示例 + 关键 header）、load_info、get_load_state、cancel
4. **query**：query_detail(v1/v2)、profile、query_dump、HTTP SQL API
5. **config/ops**：`_set_config`、colocate、`_meta_replay_state`、`/metrics?type=json`
6. **be**：BE 的 `/varz`、`/metrics`、`/api/compaction/show`

写操作（`_set_config`、stream_load、cancel、`_compact`、`colocate/group_stable`）在 `description` 里明确标「会改集群/写数据」，不隐藏但提示清楚。

## 三、识别（detect_service）

- 响应头 `X-StarRocks-Query-Id`，或 `content-type: application/x-ndjson` → 判 StarRocks
- body 里出现 `{"connectionId":` / `"meta":[` + `"statistics"` 的逐行 JSON → 判 StarRocks
- 请求侧特征：路径命中 `/api/v1/catalogs/.../sql`、`/_stream_load`、`/api/show_proc`、`/api/query_detail`、`/api/_set_config` → 详情区打 `starrocks` 标签
- 命中后状态行提示 `detected starrocks · press t for template`，不做任何自动改写请求的事
- 注意 `/api/health` 返回空、`/metrics` 是 prometheus 文本，二者都不是可靠指纹，不纳入判定

## 四、落地清单（和 ES/milvus 共用）

1. `templates/` 包（只依赖 `collection`）+ `registry.mbt` 注册表 + `starrocks.mbt` 常量模板 + 单测（条目数、请求名/路径、变量名、auth 形态）
2. TUI：`t` 键 → 模板浮层（复用 `overlay.mbt`）→ `Effect::ApplyTemplate("starrocks")`；后端幂等落盘 `.mpost/requests/`，id 前缀 `tpl-sr-`
3. CLI：`mpost template list` / `mpost template starrocks [--save]`
4. `tui/detect.mbt` 识别 + 状态行提示 + 单测
5. `docs/template_starrocks.md`、`docs/keymap.md`、`README.mbt.md` 补说明

## 五、两点要你拍板

1. **templates/ 包目前还没落地**（ES、milvus 两份目前也只是 `docs/` 方案文档）。要我这次把 `templates/` 骨架一起做（先只放 starrocks 一份），还是等 ES/milvus 一起做、我只出 starrocks 的模板定义？
2. FE(8030) 和 BE(8040) 放同一个 collection 用两个变量（`baseUrl` / `beUrl`），还是 BE 单独一个 collection？

顺带一句：`mpost` 已支持 `text/event-stream` 流式响应，HTTP SQL API 的 `application/x-ndjson` 目前会按普通 body 收全量，如果要边收边解析，得在 `http_client/stream.mbt` 补 ndjson 分支 —— 这个要不要一起做也请说一声。