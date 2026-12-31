# 请求体（Body）

> 覆盖 TUI 的 8 种 `BodyMode`、Postman 存储映射、JSON/XML 树编辑与 GraphQL 请求体。
> 键位见 [keymap.md](keymap.md)，TUI 整体见 [tui.md](tui.md)。

## 1. 模式与存储映射

TUI `BodyMode` 与 Postman Collection v2.1 存储形态对应如下：

| `BodyMode` | 存储形态 | 发送 / 行为 |
|---|---|---|
| `none` | 无 body | 不发正文（POST/PUT/PATCH 自动 `Content-Length: 0`） |
| `raw` | `mode: "raw"` + `raw` 文本，`raw_language` 原样保留 | 按 `raw_language`（`json`/`xml`/…）或内容推断 `Content-Type` |
| `json` | `mode: "raw"` + `options.raw.language: "json"` | 树节点编辑；固定 `application/json`（空正文/含 `{{var}}` 也一样） |
| `xml` | `mode: "raw"` + `options.raw.language: "xml"` | 树节点编辑；固定 `application/xml` |
| `urlencoded` | `Body::urlencoded`（数组） | 表单编码发送 |
| `formdata` | `Body::formdata`（数组，`Text` / `File`） | multipart 发送；文件路径支持 `{{var}}` 与文件选择器 |
| `file` | `Body::file`（`src`） | 读取本地文件作为正文；读前检查 8MB 上限 |
| `graphql` | `mode: "graphql"` + `graphql.query` / `graphql.variables` | `POST` 语义外壳 `{"query":…,"variables":…}` + `application/json`（方法仍由用户选择） |

`json` / `xml` 在 `collection` 层不新增 mode：读入时提升为可编辑树模式，保存/发送时
序列化回 `raw + raw_language`；显式选择的 json/xml 空正文也保留 `raw_language`，
不会重新打开后退化成 `raw`。历史 `raw_language`（`html` / `text` / `yaml` 等）原样保留。

## 2. JSON / XML 树编辑

### 数据模型（`tui/body_tree.mbt`）

- **JSON**：`Object(Array[(String, JsonNode)])` 保持成员顺序并允许重复键；
  `Array`；`String` / `Number(保留原始拼写)` / `Bool` / `Null`；`Placeholder(String)`
  表示字符串字面量之外的未加引号 `{{var}}`。解析先按标准 JSON，失败再用占位符容忍解析。
- **XML**：`Element(name, attrs, children)` / `Text` / `Comment` / `CData` / `PI`，并保留
  `prolog`（`<?xml ...?>`）与 `dtd`，基于 `moonbit-community/XMLParser` 解析。
- 节点用「子下标序列」定位（如 `$/0/2`），不依赖键名；折叠、选中、鼠标目标共用同一路径。

### 序列化与不改写原则

- 仅打开查看不重排原文本，也不标脏；只有第一次节点/类型改动才按规范序列化：
  JSON 2 空格缩进、成员 `"key": value`、数字保留拼写、`Placeholder` 原样不加引号；
  XML 2 空格缩进、属性逻辑值自动转义 `& < > "`、注释/CDATA/PI 原样保留。
- 树是编辑态真相，`body` 文本是保存/发送/快照真相；所有树变更统一走
  `tree → serialize → body text` 单一路径。
- 解析失败、超大（>256KB）或超深（JSON 深度 >128）时不丢原文，回退普通文本编辑并
  显示错误提示；`Ctrl+R` 或切换格式时重新解析，成功即回到树编辑。
- 文本回退态保存允许保留错误内容，但发送前仍由 `http_client` 校验/报错；
  切到 `raw` 后解除固定语言；`json ↔ xml` 不自动转换结构，按目标格式重新解析或回退文本。

### 交互

- 行模型：JSON 每行一个节点（缩进 2 空格，容器显示 `[object]`/`[array]`，标量显示
  `[string]`/`[number]`/`[boolean]`/`[null]`/`[var]`）；XML 元素行 + 属性行 `@name = "value"`
  + 文本/子节点行 + 动作行 `+ add member/item/child/attribute`。
- 树导航：`↑↓` 选可见行，`←→` 在 key/type/value（XML tag/attr/text）格间移动，
  `Space` 折叠或打开类型菜单，`Enter` 进入内联编辑/执行动作/切换布尔，`t` 打开类型菜单，
  `a` 新增子节点/成员，`Ctrl+D` 删除当前节点/属性（根节点与只读节点不可删），
  `Ctrl+R` 重解析；鼠标可点折叠标记、格、类型徽标、动作行，双击文本格进入编辑。
- 类型菜单候选：`string / number / boolean / null / object / array / var`（JSON）；
  切换类型给默认值（`number=0`、`string=""`、`boolean=true`、`var={{var}}`，
  标量 ↔ 容器转换丢弃旧子树）。
- 校验：JSON number 需合法数字语法，var 需 `{{...}}` 形式；XML 标签/属性名非空且不含
  空白与 `< > / = " '`，同元素属性名不重复；非法值留在内联编辑格并红字提示，不提交、
  不落盘、不发送。XML 注释/CDATA/PI 只读保留。

## 3. GraphQL 请求体

`collection/graphql.mbt` 统一外壳拼装与校验，TUI / `http_client` / curl 导出共用：

- `BodyMode::GraphQL` 在 TUI 中分 Query 与 Variables 两块多行编辑（`Enter` 换行）；
- 发送为 `{"query":"...","variables":{...}}` + `Content-Type: application/json`；
- `variables` 必须是合法 JSON 对象/数组，否则 `InvalidGraphQLVariables` 拦截；TUI
  编辑态用模板口径校验（先把 `{{var}}` 替成 `0` 再判 JSON），发送前再次校验；
- `query` 与 `variables` 中的 `{{var}}` 走统一插值路径，未定义变量照常报错；
- 不校验 GraphQL 语法、不处理 operationName、不做 introspection / 订阅 / WebSocket 传输。

## 4. 其它模式要点

- **urlencoded / formdata**：k/v 表格编辑（`Ctrl+D` 删除、动作行新增）；formdata 每行
  可切 `Text` / `File`，文件行按 `Enter` 打开文件选择器；发送前对 name / filename 清洗
  CR/LF/引号/控制字符；多文件累计读取上限 8MB。
- **file**：路径可为相对路径或 `{{var}}` 模板；读取前检查 8MB 上限；`Enter` 打开文件
  选择器（支持目录导航与 `../`，目录本身不能作为最终值）。
- **浏览态**：Body 标签显示模式与语言（如 `Body (json)` / `Body (raw)` / `Body (empty)`）；
  JSON/XML 使用同一棵树模型只读渲染并支持逐节点折叠与 `{{var}}` 高亮；解析失败回退文本。
- **保存完整性**：编辑只覆盖编辑器负责的字段，同 mode body 的 `extra`（如 v2.1 的
  `options`）与未知字段原样保留。

主要文件：`collection/types.mbt`、`collection/parse.mbt`、`collection/emit.mbt`、
`collection/graphql.mbt`、`collection/websocket.mbt`、`http_client/request.mbt`、
`tui/model.mbt`、`tui/body_tree.mbt`、`tui/body_tree_editor.mbt`、`tui/editor.mbt`、
`tui/editor_view.mbt`、`tui/detail_view.mbt`、`curl/emit.mbt`。
