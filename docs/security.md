# 安全与边界

一份「默认值 / 上限 / 行为」对照，便于实现与验收时核对。实现位于
`http_client/`（网络侧）、`workspace/`（磁盘侧）、`history/`（历史模型/脱敏/限额）、
`cmd/mpost/limits.mbt`（配置侧）与 `tui/`（界面/输入清洗）。

## 一、默认值与上限

| 项 | 默认值 | 上限 / 说明 | 位置 |
|---|---|---|---|
| 请求总超时 `timeout_ms` | 30 000 ms | 整条流程（连接 + 发送 + 读完响应） | `RequestOptions::default` / `cmd/mpost/limits.mbt` |
| 连接超时 `connect_timeout_ms` | 10 000 ms | 只算 TCP + TLS 握手 | 同上 |
| 响应体上限 `max_body_bytes` | 4 MB | 超出截断并标 `truncated`；gzip/deflate 解压后超过上限报 `Decompress(...)`（文案点明 max_body_bytes） | 同上 |
| 响应头上限 `max_head_bytes` | 64 KB | 超了报 `BadResponse` | `http_client/request.mbt`（默认值，不单独开放配置） |
| 重定向跳数 `max_redirects` | 10 | 超了报 `BadResponse("too many redirects")` | `http_client/request.mbt`（默认值，不单独开放配置） |
| 单条 Cookie `max_cookie_bytes` | 4 KB | name+value+domain+path+`same_site`+元数据余量超限拒绝写入；`same_site` 仅接受 `Lax`/`Strict`/`None` 白名单 | `cookie/cookie.mbt` / `cookie/jar.mbt` |
| 单域 Cookie 条数 | 50 | 超限淘汰该域最旧 `created_at` 条目 | 同上 |
| Cookie Jar 总条数 | 3000 | 超限淘汰全局最旧条目 | 同上 |
| 单条 `Cookie` 请求头 | 8 KB | 按长 path 优先顺序跳过放不下的条目，不截断单个 value | 同上 |
| chunked size 行 | 1024 字节 | 超了报 `BadChunked` | `http_client` |
| chunked trailer 段 | 8 KB | 超了报 `BadChunked` | `http_client` |
| 请求体本地文件 | 8 MB | 只接受普通文件；读前先查类型与大小（含 formdata 多文件累计），超了报 `Io` | `http_client/request.mbt` |
| 导入文件 | 32 MB | 读前查大小，超了直接报错 | `cmd/mpost/import.mbt` |
| TUI 响应预览初始窗口 | 64 KB | 按 `m` 每次 +64 KB，UTF-8 边界对齐 | `tui/detail_view.mbt` / `tui/app.mbt` |
| SSE 单行 / 单事件 | 256 KB / 4 MB | 超了报 `BadResponse` | `http_client/sse.mbt` |
| SSE / WS 日志保留 | 最近 2000 条 | 超出丢弃并记录 `dropped` | `tui/model.mbt` |
| JSON 解析树深度 | 128（编辑树）/ 64（响应预览） | 超限回退文本/不展开，不栈溢出 | `tui/body_tree*.mbt` / `tui/detail_view.mbt` |
| YAML 嵌套 / 节点数 | 深度 128 / 展开 ≤ 200 000 | 防别名指数膨胀 | `openapi/yaml.mbt` |
| collection 嵌套 | ≤ 64 层 | 超限报错 | `collection/parse.mbt` |
| OpenAPI `$ref` 深度 | ≤ 32 | 环检测 + 深度上限，外部引用不跟进 | `openapi/ref.mbt` |
| 变量插值 | 深度 ≤ 32，结果 ≤ 4 MB | 循环/超限报 `Circular` | `collection/variable.mbt` |
| 请求 / 环境文件名 | 请求 id / 文件夹 id `[A-Za-z0-9_-]{1,64}`（`req-` / `dir-` 前缀）；环境名 `[a-z0-9_-]{1,64}` | 其余一律 `InvalidId`，堵路径穿越与大小写冲突 | `workspace` |
| 工作区树 / 节点 / 源 | 深度 ≤64 / 节点 ≤20000 / 源 ≤1000 / 名字 ≤1024 字节 / `source_key` ≤512 字节 | 超限报 `TooDeep` / `LimitExceeded`，不截断 | `workspace/limits.mbt` |
| 工作区文件体积 | `workspace.json` ≤16 MB；请求 / 环境文件 ≤4 MB；`cookies.json` ≤16 MB；导入快照 ≤64 MB；自动对账源 ≤32 MB | 读前查普通文件与大小；JSON 嵌套深度 ≤128；覆盖前备份同样校验普通文件且 ≤64 MB | `workspace/io.mbt` / `workspace/cookie.mbt` |
| 请求历史单条 | 字段预算见 `history/limits.mbt` | 正文 ≤8 KB（流摘要 ≤2 KB）、响应头 ≤32 条且 ≤4 KB、`error` ≤2 KB、`url` ≤4 KB、`ending`/`reason` ≤512 B、请求名/环境 ≤1 KB；单条 JSON 序列化 ≤64 KB | `history/limits.mbt` |
| 单请求历史文件 | ≤50 条且写出 ≤1 MB | 读取 ≤2 MB、必须为普通文件；超过 50 条/顺序不对读取时规范化倒序只留最近 50 条；损坏/类型错误返回空历史 + warning，下次写入覆盖为合法内容 | `history/model.mbt` / `workspace/history.mbt` |
| 全局 `history/` 目录 | ≤500 个合法历史文件且总大小 ≤32 MB | 只管理文件名合法且为普通文件的 `<request_id>.json`；追加后只读目录元数据扫描，超限按最新记录时间淘汰最旧并清理孤儿，不删目录/符号链接/其它文件 | `workspace/history.mbt` |
| 自动对账源路径 | 仅工作区内普通文件 | 工作区外标记外部源跳过，仅显式导入时读取 | `workspace/import.mbt` |
| 请求方法名 | 1..=32 个 RFC 7230 tchar | 空串回退 `GET`；其它非法/超长报 `InvalidMethod`，文案 `invalid method: <值>`；TUI 编辑态在保存前拦截 | `collection/method.mbt` / `http_client` / `tui` |

## 二、配置优先级

请求限制与安全选项：

**单请求 `x-mpost-settings` > CLI flag > 环境变量 > `workspace.json` 的 `settings` 段 > 默认值**

范围说明：workspace `settings` 在 workspace 会话（无参 TUI）与 `mpost run [file]` 中生效
（后者只要能定位到已有工作区就只读应用，不创建/写入工作区）；一次性文件 TUI 入口
（`mpost <file>` / `mpost -`）不挂工作区，因此只有环境变量、单请求设置与默认值。

单请求设置存在请求文件（`.mpost/requests/<id>.json`）的 `request.x-mpost-settings` 里，
由 TUI 的 req 页 `Settings` 标签**就地编辑**（`i` 后切到 `Settings`，`Ctrl+D` 重置为
`(inherited)`），标签内 `(inherited)` 显示当前生效值（含环境变量/workspace 覆盖）；
workspace 级默认值由顶栏 `[Settings]` 或 `s` 打开 `Workspace Settings` 浮层编辑并写入
`workspace.json` 的 `settings` 段（浮层只预填 workspace 已存值，不把环境变量值写回磁盘；
保存后环境变量层仍优先）；`Path Display` 模式在同一浮层切换，仅当次会话生效，
不写入 `workspace.json`。`mpost run` 逐请求应用 `x-mpost-settings`。

| 项 | 单请求字段 | CLI flag | 环境变量 | workspace `settings` |
|---|---|---|---|---|
| 总超时 | `timeout_ms` | `--timeout <ms>` | `MPOST_TIMEOUT_MS` | `timeout_ms` |
| 连接超时 | `connect_timeout_ms` | `--connect-timeout <ms>` | `MPOST_CONNECT_TIMEOUT_MS` | `connect_timeout_ms` |
| 响应体上限 | `max_body_bytes` | `--max-body <bytes>` | `MPOST_MAX_BODY_BYTES` | `max_body_bytes` |
| 校验 TLS 证书 | `verify_tls` | `--no-verify-tls` / `--verify-tls` | `MPOST_VERIFY_TLS` | `verify_tls` |
| 跟随重定向 | `follow_redirects` | `--no-redirect` / `--follow-redirects` | `MPOST_FOLLOW_REDIRECTS` | `follow_redirects` |

非法值（非整数、`<= 0`、超 Int32；布尔不是 true/false/1/0/yes/no/on/off）**不静默回退**：
CLI / 环境变量给一行明确报错（含 flag/env 名与非法值）、退出码 2；`x-mpost-settings`
非正值或非布尔值按缺省处理（宁可退回 workspace 默认）；`workspace.json` 的 `settings`
由严格解码保证非法直接报 `InvalidJson`（不静默回退）。

`$MPOST_WORKSPACE` 是工作区定位的唯一旁路（给了就不再向上找 `.mpost/`）。

## 三、恶意服务端的应对

| 场景 | 行为 | 报错 / 标记 |
|---|---|---|
| 无限发响应头 | 收到 `max_head_bytes` 即断 | `BadResponse("response head too large")` |
| `Content-Length` 撒谎（对端提前关） | 网络路径判失败 | `Io("body ended early: got x of y")` |
| 重复 / 冲突 `Content-Length` | 必须唯一一致 | `BadResponse("conflicting content-length: 3 vs 5")` |
| 负 / 非数字 / 越界 `Content-Length` | 一律失败 | `BadResponse("bad content-length: -1")` |
| `Content-Length` 与 `Transfer-Encoding` 并存 | 按 RFC 7230 §3.3.3 以 TE 为准 | timeline 记 warning |
| chunked size 行注水 / 非法 | 行长超限或非法都失败 | `BadChunked(...)` |
| chunked 流中途断 | 判失败，不当正常响应 | `Io("chunked body ended early: ...")` |
| chunked trailer 注水 | 超 8KB 失败 | `BadChunked("chunked trailer too large")` |
| chunked 超大块声明后停住 | 已到数据填满 `max_body_bytes` 就截断返回 | `truncated = true` |
| chunked 大量小块 | 只按未消费原始字节限流 | 不误报 `BadChunked` |
| 状态行 / 头值控制字符 | 除 HTAB 外 C0 / C1 / DEL 拒绝 | `BadResponse("invalid control character ...")` |
| 头名不是 RFC 7230 token | 拒绝 | `BadResponse("bad response header name: ...")` |
| 请求头值控制字符 | 发送前拦截，不产出字节流 | `Io("invalid control character in request header: ...")` |
| gzip / deflate bomb | 解压输出超 `max_body_bytes` 立即报错（不 OOM、不返回半截） | `Decompress(...)` |
| 黑洞 IP / SYN drop / 慢 DNS | 连接段单独判超时 | `ConnectTimeout(ms)` |
| 慢 drip 响应 | 非流式请求命中整包超时；SSE/WS 每次读按空闲超时判超时 | `Timeout(ms)` |
| 重定向到非 http(s) scheme（含 `ws://` / `wss://`） | 拒绝跟随 | `UnsupportedScheme(...)` |
| 跨源重定向 | 剥掉 `Authorization` / `Cookie` / `Proxy-Authorization` / `Host` / `Content-Length` / `Transfer-Encoding` | — |
| 恶意 `Set-Cookie` / 超量 Cookie | 逐条解析（不合并逗号）；非法名字/值/控制字符/`;`/非法 Domain 忽略并记 timeline warning；超限淘汰最旧条目 | timeline warning |
| `Domain` 越界 | 标签边界后缀（IP host 只接受完全相等）、拒绝裸 TLD、前导点归一；不引入 PSL | — |
| 显式 `Cookie` 头 + jar | 显式头优先，整条重定向链不自动注入（响应仍更新 jar）；跨源剥离后也不回退 jar | — |
| 301/302/303 降级为 GET | 仅 307/308 或 GET/HEAD 保留方法与 body | — |
| 方法名注入（空格 / `\r\n` / 控制字符） | 发送前按 tchar 校验，非法不产出字节流 | `InvalidMethod(...)` |
| multipart 头注入 | formdata 的 name / filename 去掉 CR/LF / 引号 / 控制符 | — |

纯字节入口（`parse_response_bytes` / `body_mode` / `decode_chunked_step`）刻意不抛
「提前 EOF」：那是数据未收齐，由网络路径决定继续等还是判失败。

## 四、磁盘侧的边界

- 严格校验已知字段（缺 `tree`、类型不对、重复节点 id、非法文件夹 id 均报错），
  未知字段全部进 `extra` 原样写回。
- 权威树为显式 `WorkspaceNode` 树：文件夹稳定 `dir-` id，请求节点引用请求 id；
  请求文件不保存 `folder`，只保留可选 `source_key`。
- 请求 / 环境 / 快照文件名都过校验；`active_env` 读到非法名字当作没有环境。
- `imports/<hash>.json` 的 hash 同样过 id 校验，坏快照当没有（触发重导）。
- 单个导入源出问题只记 warning（`SyncReport::warnings`），不影响其它源；源里消失的项
  转本地保留，用户删除项记入 `SourceRef.removed` tombstone，重导不复活。
- 写盘统一同目录临时文件 + `rename(replace)` 原子替换（不保证 fsync 落盘）；覆盖前先校验
  现有文件是普通文件且 ≤64 MB，再备份到 `.mpost/backups/<name>.1..5` 并轮转。
- 历史文件例外：`.mpost/history/<request_id>.json` 写入直接原子替换（`backup=false`），不产生
  备份轮转；写前若目标存在必须是普通文件（不跟随符号链接，目录/其它类型拒绝覆盖），
  读取现有文件容错（缺失/坏文件/超 2 MB 当空历史），写完成后做全局预算与孤儿清理。
- `.mpost/history/<request_id>.json`：明文本地 JSON（与 `.mpost/cookies.json` 同边界，`.mpost/`
  已列入 `.gitignore`）；只保存发送后的方法、脱敏 URL、环境、状态/原因/耗时、脱敏响应头、
  响应体或流摘要（明文摘录，按普通本地文件处理，不导出不联网）与失败原因。不保存请求头、
  请求体、认证配置与 Secret 变量值；URL 先脱敏 userinfo、敏感 query 参数名、Secret 插值
  结果与 auth 注入参数值；error/ending 同样遮蔽 Secret 值与其中 URL 的敏感部分；响应头
  `cookie` / `set-cookie` / `authorization` / `proxy-authorization` / `www-authenticate` /
  `proxy-authenticate` / `x-api-key` 的值写 `<REDACTED>`。历史文件损坏/超限不影响工作区启动
  与请求发送。
- 加载 `workspace.json` 时记录文件 sha256，保存前比对；外部修改返回 `Conflict` 不覆盖。
- 损坏恢复入口：`mpost recover --from-backup | --salvage | --reset | --cleanup-history`；`--from-backup`
  跳过损坏备份取最新一份**有效**备份并直接原子覆盖 `workspace.json`（不把当前损坏文件
  轮转进备份链）；`salvage` 保留有效请求为顶层请求树（降级恢复，层级丢失）并按
  `source_key` 还原源绑定；`--reset` 只重置 `workspace.json`（请求文件保留为隐藏孤儿，
  可用 `--salvage` 找回）；`--cleanup-history` 只清理 `history/`（孤儿文件与全局预算），
  不改动 `workspace.json` 与请求文件。
- 保存完整性：
  - 编辑已有请求保存：`build_request` + `Request::with_editor_fields` 以原请求为基底，只覆盖
    method / url（raw + query）/ headers / body / auth；`description`、请求级 `extra`、url 的
    其它字段与 `extra`、header / query / urlencoded / formdata 的 `disabled` + `description` +
    `extra`、同 mode body 的 `extra`（如 v2.1 的 `options`）、编辑器不认识的 body mode / auth
    类型原样保留；老的禁用项不在新列表里就补回末尾。
  - `NativeRequest::updated` 保留 `assertions` / `source` / `source_key` / 顶层 `extra`；`save_variables` /
    `save_env_variables` 按 key 合并保留旧变量的 `type_` / `disabled` / `extra`；
    `save_settings` 只替换 workspace `settings` 的已知字段，未知字段照旧；单请求设置随
    inline 编辑的 `SaveRequest` 写回 `request.x-mpost-settings`。
  - 禁用内置头与 WebSocket 配置落在 `x-mpost-disabled-headers` / `x-mpost-ws` 里随请求文件落盘。
  - 写盘动作在退出时受 `protect_from_cancel` 保护，保存后马上退出不会把写盘掐断。
- `.mpost/cookies.json`：明文落盘（同 curl/Postman）；工作区 jar 保留
  session cookie（`expires_at: null`，用于跨重启复用登录态）；读取前校验普通文件、
  ≤16 MB 与 JSON 嵌套深度 ≤128；损坏 JSON/单条畸形只丢弃并返回 warning，不阻止工作区启动；空 jar 保存时
  先备份现有 `cookies.json` 到 `backups/` 再删除文件，不会静默抹掉损坏内容；`.mpost/` 已在
  `.gitignore`。退出写盘受 `protect_from_cancel` 保护。
- `mpost run --cookie-jar <file>`：保存同样走同目录临时文件 + `rename(replace)` 原子替换，
  并受 `protect_from_cancel` 保护；写盘失败时若断言已失败仍保留退出码 1，否则退 2。

## 五、其他已加固的边界

| 项 | 行为 | 位置 |
|---|---|---|
| 终端转义注入 | TUI 画布 `sanitize_cluster` 把 C0（TAB 转空格）/ C1 / DEL 换成 `?`；runner 文本报告 `sanitize_report_text` 同样清洗；历史浮层展示文本同样清洗 C0/C1/DEL（含响应头/正文/错误） | `tui/screen.mbt` / `runner/report.mbt` / `history/format.mbt` |
| auth 与 env Secret 遮蔽 | Auth 标签、编辑表单/预览、内置 `Authorization` 头与 env 管理器/编辑器默认以 `*` 遮蔽标记为 Secret（env 中 `type: "secret"`）及凭证字段；`m` 在 env 管理器与 cURL 预览浮层切换显隐，结构化 env 编辑器中 `Space` 切换变量 `secret` 标记 | `tui/model.mbt` / `tui/detail_view.mbt` / `tui/env_editor.mbt` / `tui/overlay.mbt` |
| cURL 预览与复制默认脱敏 | 全局 `y` 复制与 cURL 预览默认调用脱敏逻辑：普通 `{{var}}` 原样保留，Secret 变量转为 `${VAR}`，Auth 与 `Authorization` / `Proxy-Authorization` / `Cookie` / `X-API-Key` 字面量转为 `<REDACTED>`；按 `c` 或点 cURL 标签打开预览，`m` / `[Show secrets]` 切换明文（Secret 变量展开为实际值），`y` / `[Copy]` 按所见内容复制，或命令面板显式执行含密钥复制；复制先走系统剪贴板命令，不可用回落 OSC 52 | `curl/emit.mbt` / `tui/app.mbt` / `tui/overlay.mbt` / `tui/clipboard.mbt` |
| SSE 注水 / 单事件膨胀 | 单行 256KB、单事件 `data` 4MB 上限；超限报 `BadResponse` | `http_client/sse.mbt` |
| WebSocket 消息 / 写超时 | 单消息超 `max_body_bytes` 报 `Io`；收发空闲与写入走 `timeout_ms`；握手建连单独 `connect_timeout_ms` | `http_client/websocket.mbt` |
| URL / Host | URL 里的 CR/LF/NUL 拒绝；path 除 `/` 与合法 `%XX` 外按 unreserved 百分号编码（不二次编码 `%20`）；query 重新编码；Host 只收可见 ASCII | `http_client/url.mbt` |
| 请求头 / 方法名 | 方法名 1..=32 tchar；请求 / 响应 header 名按 RFC 7230 tchar；header 值拒绝除 HTAB 外的控制字符 | `collection/method.mbt` / `http_client/client.mbt` / `http_client/response.mbt` |
| multipart 头注入 | formdata 的 name / filename 去掉 CR/LF / 引号 / 控制符 | `http_client/request.mbt` |
| 解析器递归 / 膨胀 | JSON body 树深度 ≤128；YAML 嵌套深度 ≤128 且展开节点 ≤200 000（防别名指数膨胀）；collection 嵌套 ≤64 层；OpenAPI `$ref` 深度 ≤32 | `tui/body_tree.mbt` / `openapi/yaml.mbt` / `collection/parse.mbt` / `openapi/ref.mbt` |
| 变量插值 | `{{var}}` 循环引用检测、展开深度 ≤32、展开结果 ≤4MB | `collection/variable.mbt` |
| 导入文件 / 请求体文件 | 导入文件 ≤32MB；`file` / `formdata` 本地文件读前查 8MB 上限 | `cmd/mpost/import.mbt` / `http_client/request.mbt` |
| 流式队列 / 大响应预览 | SSE 事件与 WS 帧各只保留最近 2000 条；TUI 响应预览初始 64KB，按 `m` 每次 +64KB | `tui/model.mbt` / `tui/detail_view.mbt` |
| Cookie 管理器 / Timeline | 管理器值默认 `****` 遮蔽（`m` 显隐）；Timeline 按实际发出请求头显示（含自动注入 Cookie），不自动脱敏；cURL 预览/复制仍默认脱敏 | `tui/cookie_view.mbt` / `http_client/cookie.mbt` |

## 六、不在范围

- 不做 HTTP 代理 / 证书固定 / 客户端证书（Issue #67）。
- WebSocket（`ws://` / `wss://`）已支持：RFC 6455 由 `moonbitlang/async` 的 websocket
  实现，握手头里的协议保留头由库自己设（用户填的同名头被过滤掉）；`wss` 走同一条 TLS
  校验，`verify_tls=false` 才关校验；不做代理 / 压缩扩展 / 自动重连。
- Cookie Jar 为 RFC 6265 子集：不实现 SameSite 发送时机、HttpOnly 脚本隔离、Public Suffix
  List 完整校验；WebSocket 握手不自动收发 Cookie；手工 `Cookie` 请求头照常发送且整链优先。
- `Content-Encoding: br` 这类未知编码原样返回（不解压，也不报错）。
