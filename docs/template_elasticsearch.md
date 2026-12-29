1. **elasticsearch 识别**：mpost 能判断"对面是（或这条请求是）Elasticsearch"
2. **内置 elasticsearch 模板**：预置一套 ES 常用请求，一键灌进工作区直接用

顺着现有架构走（`collection` 是唯一模型、`tui` 不碰 IO、所有写盘动作编成 `Effect`），不引新依赖。

## 一、模板放哪

新增根级包 `templates/`（只依赖 `collection`，与 `openapi/`/`curl/` 同级）：

```
templates/
  moon.pkg
  elasticsearch.mbt     elasticsearch_template() -> @collection.Collection
  registry.mbt          list_templates()：名字 + 说明 + 构造函数（后续 milvus/graphql 往里加）
  templates_test.mbt    单测：条目数、变量、body/auth 形态
```

用 `collection/build.mbt` 的构造器**代码构造**，不塞 JSON 资源文件 —— 不依赖任何嵌入机制，`moon check` 就能保证字段正确。

ES 模板内容（8.x 语法，7.x 也能跑），变量 `baseUrl=http://localhost:9200`、`index=my-index`、`id`，auth 走 `basic`：

| 请求 | 方法 / 路径 |
|---|---|
| cluster info | `GET /` |
| cluster health | `GET /_cluster/health` |
| cat indices | `GET /_cat/indices?v` |
| cat nodes | `GET /_cat/nodes?v` |
| create index | `PUT /{{index}}`（settings + mappings） |
| get mapping | `GET /{{index}}/_mapping` |
| index doc (auto id) | `POST /{{index}}/_doc` |
| index doc (with id) | `PUT /{{index}}/_doc/{{id}}` |
| get doc | `GET /{{index}}/_doc/{{id}}` |
| search | `POST /{{index}}/_search`（query DSL，body `raw_language=json`） |
| bulk | `POST /_bulk`（ndjson 示例） |
| delete index | `DELETE /{{index}}` |

## 二、模板怎么用

- **TUI**：浏览态新增键 `t`（目前空闲）→ 弹「模板」浮层（沿用 `overlay.mbt` 那套模态），列出 `elasticsearch` 条目，回车 → `Effect::ApplyTemplate("elasticsearch")`。
- **后端**（`cmd/mpost/backend.mbt`）：把模板里的请求逐条写成 `.mpost/requests/<id>.json`，id 用固定前缀如 `tpl-es-cluster-health`，**幂等**：已存在就覆盖更新、不重复建；`EffectOutcome::done` 带回新 collection + `focus_id`，光标直接落到第一条。
- **CLI**（顺手）：`mpost template list` / `mpost template elasticsearch`，打印或落到当前工作区（`run` 的流式写法复用）。
- 一次性入口（`mpost <file>` 无工作区）按现有约定：只在状态行说一句，不落盘。

## 三、识别怎么做

识别分两层，都是纯函数，好单测：

**A. 响应指纹自动识别**（主力，新文件 `tui/detect.mbt`）
- `detect_service(outcome) -> ServiceKind?`，判据按优先级：
  1. 响应头 `X-Elastic-Product: Elasticsearch`（ES 7.14+ 稳定带）
  2. body JSON 里 `version.distribution == "elasticsearch"` 或 `tagline == "You Know, for Search"`
- 命中后：状态行提示 `detected elasticsearch 8.13.4 · press t for template`，并在响应区标题旁挂个小标记。不做任何自动改写请求的事。

**B. 请求路径特征**（轻量，可选）
- URL 路径命中 `/_search`、`/_doc`、`/_cat/`、`/_cluster/`、`/_bulk`、`/_mapping` 等特征且 body 是 JSON 时，不自动加头（`detect_body_content_type` 已经覆盖 JSON 推断），只在详情区标一下 `es` 标签，避免误判干扰用户。

`ServiceKind` 先只放 `Elasticsearch`，以后 milvus 直接往同一个枚举加分支。

## 四、落地清单

1. `templates/` 包 + ES 模板 + 单测（黑盒，断言条目名/路径/body 形态）
2. `tui/keys.mbt` 加 `Action::OpenTemplates`（`t`）、`tui/overlay.mbt` 画模板浮层、`tui/effect.mbt` 加 `Effect::ApplyTemplate`
3. `cmd/mpost/backend.mbt` 实现模板落盘（幂等）+ `cmd/mpost/main.mbt` 加 `template` 子命令
4. `tui/detect.mbt` 响应识别 + 状态行提示 + 单测
5. `docs/keymap.md` / `README.mbt.md` 补键位与模板说明
6. 验证：`moon check --deny-warn` → `moon test` → `moon info && moon fmt` 看 `.mbti` diff

