# 架构设计

> 本文描述当前已落地的架构与边界；尚未实现的方向见 [roadmap.md](roadmap.md)，TUI 细节见 [tui.md](tui.md) 与 [keymap.md](keymap.md)。

## 1. 定位与边界

`mpost` 是一个用 MoonBit 实现的终端 HTTP 客户端：全屏 TUI 用于浏览、编辑、发送
HTTP/1.1 请求并查看响应/SSE/WebSocket；`mpost run` 用于批量执行与断言。核心能力
（协议层、集合模型、导入、变量插值、TUI、Runner）全部由 MoonBit 实现。

明确的非目标与约束：

- 不内嵌 JS 运行时，不实现完整 Postman `pm.*` 沙箱；断言是声明式子集（含常见 `pm.*`
  写法的等价转换）。
- 不调用 `curl` 子进程；只支持把请求导出为 `curl` 文本，以及从 `curl` 文本导入。
- 不引入 `moonfetch` / `moonpostman` / `rabbita_tui` / `mizchi/tui`。
- HTTP/1.1 明文与 TLS；当前不支持 HTTP/2、gRPC、HTTP 代理、证书固定或客户端证书（后续
  方向见 [roadmap.md](roadmap.md)）。
- GraphQL 只做请求体（`query` + `variables`），当前不做订阅、introspection 或语法校验
  （后续方向见 [roadmap.md](roadmap.md)）。
- 本地 `.mpost/` 工作区是唯一持久化入口；不提供多用户/云同步。
- Cookie Jar 实现 RFC 6265 子集：不做 SameSite 发送时机、HttpOnly 脚本隔离、Public Suffix
  List 完整校验；WebSocket 握手不自动收发 Cookie。

## 2. 依赖与约束

| 依赖 | 用途与边界 |
|---|---|
| `moonbitlang/async` | 异步运行时、socket/TLS、文件、HTTP/WebSocket 底层能力 |
| `moonbit-community/tty` | 终端输入事件、SGR 鼠标、命令序列、颜色；TUI 底座 |
| `moonbit-community/yaml` | 仅用于 YAML → `Json` 的事件流；不调用 `Yaml::to_json()` |
| `moonbit-community/XMLParser` | XML 解析（请求体树编辑与响应预览） |
| `moonbitlang/x` | 本地时区时间解析（`tui/` 中 `moonbitlang/x/time` 用于历史请求时间显示） |
| `moonbit-community/pty` | 仅 `tests/` 的 PTY 界面端到端测试使用 |

TUI 底座沿用自有项目 `PaiGack/moonbit_dive` 的 `tui` 包（Apache-2.0），在本仓作为
`tui/` 统一维护；原许可见 `LICENSE.dive`，派生说明与依赖归属见仓库根 `NOTICE`。
产品代码不依赖任何外部网络服务；`http_client/live_test.mbt` 的公网用例除外。

文档与命名约定：同一功能只维护一份文档；文档文件名与标题使用无歧义完整术语
（WebSocket 文档为 `websocket.md`，不缩写为 `ws.md`）。`Workspace` 专指 `.mpost/`
工作区，`WebSocket` 专指 `ws://` / `wss://` 协议，`WS` 仅作为界面标签/徽标缩写。

## 3. 包划分与依赖方向

```
collection/    公共对象模型：Collection / Item / Request / Url / Body / Auth /
               Variable / 断言脚本子集 / 方法名校验 / GraphQL 头尾 / 请求设置
cookie/        Cookie / CookieUrl / Set-Cookie 解析 / CookieJar / JSON 与 Netscape 转换
history/       请求历史纯逻辑：HistoryEntry / HistoryFile、严格 JSON 校验、
               结果分类、字段截断/脱敏/条数/字节预算与展示格式化
curl/          curl 命令文本 ↔ Collection（词法、参数映射、导出）
openapi/       OpenAPI / Swagger 文档（JSON/YAML）→ Collection
http_client/   HTTP/1.1 客户端、SSE 增量流、WebSocket 连接、URL/头/响应解析
runner/        批量执行、断言判定、text/JSON 报告
workspace/     .mpost 目录布局与读写、请求/环境/导入快照、workspace 设置
tui/           纯 UI 状态机、布局、渲染、键鼠/浮层；不直接做网络与磁盘 IO
cmd/mpost/     CLI 入口、参数、导入分发、发送器与后端注入、限制解析
tests/         PTY 端到端与跨包集成测试（含 Python 辅助脚本）
```

依赖方向：

- `collection`、`cookie`、`history` 只依赖 core；`cookie` 不碰 IO，是所有 Cookie 逻辑的唯一实现；
  `history` 不碰 IO，是历史模型、脱敏与限额的唯一实现。
- `openapi` 只依赖 `collection` 与 `yaml`（YAML 事件流）；`curl` 依赖 `collection` +
  `cookie`（`-b <文件>` 的 Netscape 解析），两者是并列的导入适配器。
- `http_client` 依赖 `collection`（请求/设置类型）、`cookie`、core 的
  socket/TLS/websocket/gzip/flate/zlib 与 `XMLParser`（请求体 XML Content-Type 嗅探）。
- `runner` 依赖 `collection` + `http_client` + `cookie`。
- `workspace` 依赖 `collection` + `cookie` + `history`，不识别文档格式；解析由调用方注入。
- `tui` 依赖 `collection`、`curl`、`cookie`（共享 Cookie Jar 与管理器）、`history`（历史模型、
  展示辅助与内存缓存）与终端/时间/XML 解析库（本地时区解析用于历史请求时间显示），
  **不依赖** `http_client`、`runner`、`workspace` 或 `cmd/mpost`。
- `cmd/mpost` 依赖 `workspace` + `history` + `tui`，负责把历史 Loading/Recording 后端接到
  `Backend`。
- `cmd/mpost` 组合以上包：TUI 通过回调注入 `Sender`（发请求）与 `Backend`（工作区
  读写），因此 TUI 的全部状态转移与渲染可脱离真实网络/磁盘单测。

## 4. 核心设计

### 4.1 导入：文本 → Json → Collection

所有入口最终产出同一个 `collection.Collection`：

```text
文本 ─┬─ looks_like_curl ─► curl/import_curl ─┐
      └─ parse_document ─► Json ─► kind_of ──┼─► Collection
                         (JSON 或 YAML)      │
                         ├─ OpenAPI/Swagger ─► openapi/
                         └─ info + item ─────► collection/parse
```

- `openapi/doc.mbt::parse_document` 先按 JSON 解析，失败再按 YAML；`kind_of` 识别
  Swagger 2.0 / OpenAPI 3.0 / 3.1，不认识的 version 报 `UnsupportedDocument`。
- YAML 读取 `moonbit-community/yaml` 的事件流自行拼 `Json`，容忍非字符串键，锚点/别名
  不 panic；多文档只取第一份。
- `$ref` 支持本地 JSON 指针（环检测、深度上限 32），外部文件引用不跟进；schema 示例
  生成有环检测与深度上限。
- curl 支持 shell 引号/续行/多条命令/`$'...'`，映射 `-X/-H/-b/-u/-d/--data*/-F/-G/-I/-A/-e`
  等参数；不支持的 flag 按无害/带参规则忽略或消费参数。
- 导入入口：`mpost <file>`（只读打开）、`mpost -`（stdin）、`mpost run <file|->`、
  TUI `o` 文件/目录选择或粘贴 `curl`。导入文件大小上限 32MB。
- 工作区导入落盘：原文快照 + 按 collection 重建的请求文件 + `workspace.json.sources[]`
  引用；启动时按 sha256 对账，源缺失/解析失败时保留旧快照并记 warning。
- 导入完成在 TUI 展示结构化 `Import Summary`（请求数、文件夹数、环境数、断言数、警告）。

详见 [import.md](import.md)。

### 4.2 变量插值

- 语法 `{{var}}`，支持递归展开；优先级 **激活环境 > workspace/collection 变量 >
  导入源 collection 变量 > 内置动态变量**（`{{$guid}}`、`{{$timestamp}}`、`{{$randomInt}}`）。
- 循环引用抛 `Circular`；展开深度上限 32，输出预算 4MB。
- 未定义变量保持 `{{var}}` 原样并收集到 `undefined`，发送前显式报错，不静默替换为空串。
- 插值和显示分离：编辑器显示插值后的值，写回保存的是未插值原文。

实现见 `collection/variable.mbt`。

### 4.3 HTTP 客户端、SSE 与 WebSocket

- `http_client/url.mbt`：解析 `http(s)://` 与 `ws(s)://`，拒绝 CR/LF/NUL 等控制字符，
  路径/查询规范化编码，Host 校验。
- `http_client/request.mbt`：组装请求行、头、body（`raw`/`json`/`xml`/`urlencoded`/
  `formdata`/`file`/`graphql`），处理内置头、auth、`Content-Length`、分块与 multipart
  清洗；方法名按 RFC 7230 tchar 校验、上限 32、统一大写。
- `http_client/client.mbt`：TCP + TLS 连接，整包超时与连接超时分离，重定向跟随（最多
  10 跳，跨源剥离敏感头，301/302/303 降级规则），gzip/deflate 解压，响应头上限 64KB、
  正文上限默认 4MB 并标记截断，chunked/trailer 上限。
- Cookie Jar：`cookie/` 纯逻辑解析 `Set-Cookie`、按 domain/path/secure/过期匹配并限额；
  `http_client` 在 `send` / `open_stream` 的每一跳**复制请求**并按当前 URL 注入 `Cookie`，
  `open_once` 返回响应头即逐条吸收 `Set-Cookie`（重定向每跳重算、不残留旧 path Cookie），
  显式 `Cookie` 请求头整链优先；`cookies_stored` 回传写入条数。WS 握手不参与。
- `http_client/stream.mbt` + `sse.mbt`：`Content-Type: text/event-stream` 自动走增量流，
  BOM/CRLF/多行 data/注释/空行派发；空闲超时；单行 256KB、单事件 4MB 上限。
- `http_client/websocket.mbt`：薄封装 `moonbitlang/async` 的 WebSocket，按 URL scheme 判定；
  握手复用请求头，握手与每次 `recv()` 空闲超时走 `timeout_ms`；错误分类与 SSE 对齐。
- 所有失败统一为 `HttpError` 变体（`Connect` / `Tls` / `Timeout` / `ConnectTimeout` /
  `BadResponse` / `BadChunked` / `Decompress` / `Variable` / `UnsupportedBody` /
  `InvalidGraphQLVariables` / `InvalidMethod` 等）。

详见 [security.md](security.md) 与 [websocket.md](websocket.md)。

### 4.4 Runner 与断言

- `collection/script.mbt` 解析 Postman `event[listen=test].script.exec` 与工作区请求
  `assertions` 的声明式子集（`status`、`header`、`json_path`、`body`、`response_time` 及
  常见 `pm.*` 写法）；完整语法、支持矩阵与能力边界见 [assertions.md](assertions.md)。
  认不出的断言行作为失败断言并记 warning，不再静默跳过导致假 PASS。
- `runner` 按 collection 顺序执行，单条失败不中断后续请求；生成 `RunReport`，输出文本或
  JSON 报告（含 warnings）；`--show-body` 捕获响应体并写入文本 / JSON（文本保留换行并
  清洗控制字符，JSON 带 `body`）。`body_truncated` 无条件保留：即使不开 `--show-body`，
  JSON case 也带 `body_truncated`，文本报告在截断时追加 `body (truncated at max_body_bytes)`；
  截断的响应体也会让 `ResponseFacts` 的 `json_path` 失败文案点明 `max_body_bytes`。
- 退出码：全部通过 / 无断言 `0`；断言失败或请求出错 `1`；参数/读取/解析/工作区定位错误 `2`。
- `mpost run` 无参跑当前工作区（必须已存在 `.mpost/`，不就地新建）；逐请求应用
  `x-mpost-settings`。

## 5. 工作区与持久化

目录布局（`<ws>` 为含 `.mpost/` 的目录）：

```
<ws>/.mpost/workspace.json       name, variables, sources(bindings/removed),
                                 tree, active_env, settings, 未知字段 extra
<ws>/.mpost/requests/<id>.json   一请求一文件：id / name / request / assertions /
                                 source / source_key / 未知字段 extra
<ws>/.mpost/imports/<hash>.json  导入源原文快照 + 规范化 collection
<ws>/.mpost/env/<name>.json      环境文件：{ name, values: [Variable] }
<ws>/.mpost/backups/<name>.<n>   覆盖前轮转备份（最多 5 份）
<ws>/.mpost/cookies.json         Cookie Jar：cookies[]（首次有 Cookie 时创建）
<ws>/.mpost/history/<id>.json    单请求发送历史：version / request_id / entries[]
```

- 定位：`$MPOST_WORKSPACE` 优先；否则从当前目录逐级向上找 `.mpost/`（同 git 语义，
  最多 1024 层）。无参启动找不到就在当前目录新建空工作区；`mpost run` 找不到报错退 2；
  `mpost <file>` 只读打开，不创建/写入工作区；`mpost recover --from-backup | --salvage
  | --reset | --cleanup-history` 提供损坏恢复与历史维护入口。
- 工作区权威树：`workspace.json.tree` 是显式节点树（文件夹 `dir-` 稳定 id、请求节点
  引用请求 id），支持新建/重命名/移动（环检测）/删除文件夹；名字是不透明字符串，显示
  路径只用于展示。导入源按 `source_key`（`id:<文档 id>` 或路径键）绑定到节点，重导保留
  请求 id 与用户调整的位置，消失项转本地，用户删除项 tombstone 防复活。
- 标识与限额：请求 id / 文件夹 id `[A-Za-z0-9_-]{1,64}`，环境名 `[a-z0-9_-]{1,64}`；
  工作区树深度 ≤64、节点 ≤20000、源 ≤1000、名字 ≤1024 字节、文件体积与 JSON 嵌套深度
  均有限额（见 `workspace/limits.mbt`），超限报结构化错误。
- 读写：严格校验已知字段，未知字段通过 `extra` 原样保留；本文件写入临时文件 +
  `rename(replace)` 原子替换并轮转备份到 `.mpost/backups/`，加载后修改检测返回
  `Conflict`。保存已有请求只覆盖编辑器负责的字段（method/url/query/headers/body/auth），
  其余字段补回。
- 单请求扩展字段：`request.x-mpost-settings`（超时/TLS/重定向覆盖）、
  `request.x-mpost-ws`（WS 发送内容与预设）、`x-mpost-disabled-headers`（禁用内置头）。
- 请求限制优先级：**单请求 `x-mpost-settings` > CLI flag > 环境变量 > workspace
  `settings` > 默认值**（workspace 层在 workspace 会话与 `mpost run [file]` 定位到已有
  工作区时只读应用；一次性文件 TUI 入口不挂工作区）。非法 CLI/环境变量值报错退 2；
  `x-mpost-settings` 非法值按缺省处理，`workspace.json.settings` 非法值直接报 `InvalidJson`。
- 写路径：`tui` 只产生 `Effect`（保存/删除请求、新建/重命名/移动/删除文件夹、导入、
  环境、设置、列文件、复制、`LoadHistory` / `LoadAllHistory` / `RecordHistory`），由 `cmd/mpost` 的 `Backend`
  落盘并带回新的 `Collection` 或历史回执；失败折成状态行消息，不 panic、不改退出码。
  写盘动作在退出时受 `protect_from_cancel` 保护；覆盖前备份只读普通文件且 ≤64 MB
  （历史文件是例外：高频追加直接走原子写 `backup=false`，不产生备份轮转）。
- 请求历史：工作区会话把每条请求的历次结果写入 `.mpost/history/<request_id>.json`，
  只保存发送后的脱敏 URL、环境、响应摘要/头/正文摘录与失败原因；打开请求历史时按需加载
  单个文件（启动不扫描历史目录）；单条 64 KB、单请求 50 条且 ≤1 MB、全局 500 文件且
  ≤32 MB，详见 [workspace.md](workspace.md) 与 [security.md](security.md)。
- Cookie Jar：`workspace/cookie.mbt` 读写 `.mpost/cookies.json`（保存
  session cookie，损坏容错；读取前校验普通文件、≤16 MB 与 JSON 嵌套深度 ≤128；空 jar 删除前先备份）；
  `cmd/mpost` 启动加载，TUI Cookie 管理器与发送器共享同一
  内存 `CookieJar`（TUI 不碰 IO），退出时在 `protect_from_cancel` 内写回；`mpost <file>`
  只用内存 jar。`mpost run` 默认本次运行独立内存 jar，`--cookie-jar` / `--cookie` /
  `--workspace-cookies` 显式加载/写入文件。
- 环境文件与工作区变量共享 baseline 合并语义：编辑器删除行才删除，磁盘新增/未展示
  变量保留，`type` / `disabled` / `extra` 等元数据保留。

详见 [env.md](env.md)；安全与限额细节见 [security.md](security.md)。

## 6. TUI 结构

`tui` 包按纯函数分层组织（与 `moonbit_dive` 同路子）：

```text
screen / style / width / width_tables / terminal / alt_screen   L0 画布、样式、宽度、终端输出
layout / viewport / components / tab_strip                      L1 布局与视口
list_view / detail_view / editor_view / body_tree_view /
overlay / history_view / render                                 L2 视图与浮层渲染
keys / mouse / focus / palette / env_* / settings_editor / cookie_manager /
importer / file_picker / editor / body_tree_*                   L3 事件 → 动作 → 纯状态
app                                                             L4 主循环与异步调度
```

- `AppState` 持有树、详情、响应/流、编辑器、各类浮层与 effect；`apply_action`、
  `handle_text_mode`、`EditorState`、`BodyTree`、布局计算等均为纯函数。
- 主循环 `run_app` 负责进入/恢复终端、读取 `tty.read_event`、渲染脏格、派发 `Sender` /
  `Backend` 任务与回收回执；请求/导入等异步工作不阻塞画帧。
- 一条请求的响应、SSE 流、WS 连接按请求稳定键管理（工作区节点 id / 请求 id，非工作区
  退回显示路径），切换请求不丢已有响应；活动流可在后台继续并通过 `x` 明确停止。
- 请求历史同样按请求键缓存；发送元数据按唯一发送序号隔离，结束事件只消费一次，迟到事件
  不会覆盖新一次发送或重复记录；`e` 当前请求历史浮层与顶栏 `[History]` 全部历史
  浮层只展示已存结果，不回填/重发。

页面、布局、交互与终端协议细节见 [tui.md](tui.md)；完整键位与鼠标表见 [keymap.md](keymap.md)。

## 7. 错误处理约定

- 可预期错误使用 `suberror` / 枚举（`HttpError`、`WorkspaceError`、`ImportError`、
  `OpenApi` 文档错误、`CurlError`、`VarError`），消息包含具体原因与关键数值。
- CLI 参数 / 配置错误在入口层转成一行 stderr + 退出码 2；TUI 内部错误在状态行或浮层
  内显示，不退出也不写坏数据。
- 响应/报告等外部文本在渲染前清洗 C0/C1/DEL 控制字符，避免终端转义注入。

## 8. 扩展方式

- **新增导入来源**：新建只依赖 `collection` 的适配器包，在 `cmd/mpost/import.mbt` 的
  `import_text` 中按文本特征分发；产物统一为 `Collection`。
- **新增请求体模式**：在 `collection.Body` 解析/写出与 `http_client/request.mbt::body_bytes`
  补齐后，在 TUI `BodyMode` / `EditorState` / 视图中接入；保存仍落 Postman 兼容结构。
- **新增工作区写操作**：在 `tui/effect.mbt` 增加 `Effect`，在 `cmd/mpost/backend.mbt`
  实现落盘并返回新 `Collection` 与 `focus_id`，保持 `tui` 不直接 IO。
