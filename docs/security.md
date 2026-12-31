# 安全与边界

一份「默认值 / 上限 / 报错文案」的对照表，验收时对着勾。实现分别在
`http_client/`（网络侧）、`workspace/`（磁盘侧）、`cmd/mpost/limits.mbt`（配置侧）。

对应验收清单第 2 节：**2.1 保存完整性** 见第四节末（保存完整性），**2.2 恶意服务端**
见第三节，**2.3 超时设置** 见第一、二节，**2.4 其他边界** 见第五节。

## 一、默认值与上限

| 项 | 默认值 | 上限 / 说明 | 在哪 |
|---|---|---|---|
| 请求总超时 `timeout_ms` | 30 000 ms | 整条流程（连接 + 发送 + 读完响应） | `RequestOptions::default` |
| 连接超时 `connect_timeout_ms` | 10 000 ms | 只算 TCP + TLS 握手 | 同上 |
| 响应体上限 `max_body_bytes` | 4 MB | 超出截断并标 `truncated`；gzip 解压后也按它截 | 同上 |
| 响应头上限 `max_head_bytes` | 64 KB | 超了报 `BadResponse` | 同上 |
| 重定向跳数 `max_redirects` | 10 | 超了报 `BadResponse("too many redirects")` | 同上 |
| chunked size 行 | 1024 字节 | 超了报 `BadChunked` | `http_client::max_chunk_size_line_bytes` |
| chunked trailer 段 | 8 KB | 超了报 `BadChunked` | `http_client::max_trailer_bytes` |
| 请求体文件（`file` / `formdata`） | 8 MB | 读文件之前先查大小，超了报 `Io` | `http_client::max_request_body_bytes_default` |
| TUI 响应预览初始窗口 | 64 KB | 按 `m` 每次 +64 KB | `tui::max_body_preview_bytes` |
| 文件名 / id | `[A-Za-z0-9_-]{1,64}` | 其余一律 `InvalidId`（堵路径穿越） | `workspace::is_valid_id` |
| 请求方法名 | 任意 7 项标准方法或自定义方法 | 1..=32 个 RFC 7230 tchar，含空格 / 控制字符 / 换行一律拒绝，自动转大写；非法 / 超长报 `InvalidMethod`，文案 `invalid method: <值>`；TUI 编辑态拦在保存前（状态行红字，留在编辑态） | `collection::is_valid_http_method` / `http_client::validate_request_head` / `tui::EditorState::verb_error` |

## 二、配置优先级

请求限制与安全选项：

**单请求 `x-mpost-settings` > CLI flag > 环境变量 > `workspace.json` 的 `settings` 段 > 默认值**

单请求设置存在请求文件（`.mpost/requests/<id>.json`）的 `request.x-mpost-settings` 里，
由 TUI 的 req 页 `Settings` 标签**就地编辑**（按 `i` 编辑后切到 `Settings` 标签或点标签内容行，支持 `Ctrl+D` 重置单请求字段回 `(inherited)`）；
workspace 级默认值与 `Path Display` 模式由 Top Bar 右侧 `[Settings]`（或全局按 `s`）打开 `Workspace Settings` 浮层
编辑并写入 `workspace.json` 的 `settings` 段。
批量跑（`mpost run`）同样逐请求应用 `x-mpost-settings` 覆盖。

| 项 | 单请求字段 | CLI flag | 环境变量 | workspace `settings` 字段 |
|---|---|---|---|---|
| 总超时 | `timeout_ms` | `--timeout <ms>` | `MPOST_TIMEOUT_MS` | `timeout_ms` |
| 连接超时 | `connect_timeout_ms` | `--connect-timeout <ms>` | `MPOST_CONNECT_TIMEOUT_MS` | `connect_timeout_ms` |
| 响应体上限 | `max_body_bytes` | `--max-body <bytes>` | `MPOST_MAX_BODY_BYTES` | `max_body_bytes` |
| 校验 TLS 证书 | `verify_tls` | `--no-verify-tls` / `--verify-tls` | `MPOST_VERIFY_TLS` | `verify_tls` |
| 跟随重定向 | `follow_redirects` | `--no-redirect` / `--follow-redirects` | `MPOST_FOLLOW_REDIRECTS` | `follow_redirects` |

非法值（非整数、`<= 0`、超 Int32；布尔不是 true/false/1/0/yes/no/on/off）**不静默回退**：CLI / 环境变量给一行明确报错、退出码 2；
`settings` / `x-mpost-settings` 里的非正值 / 非布尔值当缺省（写到磁盘上的值不可信，宁可退回默认）。

`$MPOST_WORKSPACE` 是工作区定位的唯一旁路（给了就不再向上找 `.mpost/`）。

## 三、恶意服务端的应对

| 场景 | 现在的行为 | 报错 / 标记 |
|---|---|---|
| 无限发响应头 | 收到 `max_head_bytes` 就断 | `BadResponse("response head too large")` |
| `Content-Length` 撒谎（对端提前关） | 网络路径直接判失败 | `Io("body ended early: got x of y")` |
| 重复 / 冲突 `Content-Length` | 必须唯一一致，否则失败 | `BadResponse("conflicting content-length: 3 vs 5")` |
| 负 / 非数字 / 越界 `Content-Length` | 一律失败 | `BadResponse("bad content-length: -1")` |
| `Content-Length` 与 `Transfer-Encoding` 并存 | 按 RFC 7230 §3.3.3 以 TE 为准 | timeline 记一行 `warning: ignoring content-length, …` |
| chunked size 行注水 | 行长超限 / 非法都失败 | `BadChunked("chunk size line too long …")` |
| chunked 流中途断 | 不再当正常响应，判失败 | `Io("chunked body ended early: …")` |
| chunked trailer 注水 | 超 8KB 失败 | `BadChunked("chunked trailer too large")` |
| chunked 超大块声明后停住 | 已到的块数据填满 `max_body_bytes` 就截断返回，不等整块收完 | `truncated = true`（不拖到 `Timeout`） |
| chunked 大量小块（块头开销） | 解码后丢掉已消费前缀，只按未消费原始字节限流 | 不误报 `BadChunked("chunked body too large")` |
| 状态行 / 头值里的 ESC 等控制字符 | 除 HTAB 外的 C0 / C1 / DEL 一律拒绝 | `BadResponse("invalid control character …")` |
| 头名不是 RFC 7230 token（如 `X(Bad)`） | 拒绝 | `BadResponse("bad response header name: …")` |
| 请求头值含 ESC 等控制字符 | 发送前拦截，不产出字节流 | `Io("invalid control character in request header: …")` |
| gzip / deflate bomb | 解压到 `max_body_bytes` 截断 | `Decompress("decompressed body exceeds max_body_bytes (n)")` |
| 黑洞 IP / SYN drop / 慢 DNS | 连接段单独判超时 | `ConnectTimeout(ms)`（与整包的 `Timeout(ms)` 区分） |
| 慢 drip 响应 | 命中整包超时 | `Timeout(ms)` |
| 重定向到非 http(s) scheme | 拒绝跟随 | `UnsupportedScheme("redirect to unsupported scheme: file")` |
| 跨源重定向 | 剥掉 `Authorization` / `Cookie` / `Host` / `Content-Length` / `Transfer-Encoding` | — |
| 301/302/303 降级为 GET | 只有 307 / 308 或 GET / HEAD 保留方法与 body | — |
| 方法名注入（空格 / `\r\n` / 控制字符） | 发送前按 tchar 校验，非法不产出字节流 | `InvalidMethod("GET /evil")` |

纯字节入口（`parse_response_bytes` / `body_mode` / `decode_chunked_step`）刻意**不抛
「提前 EOF」**：那是「数据还没收齐」，由网络路径决定是继续等还是判失败。所以单测喂一段短
数据时看到的是 `truncated = true`，网络路径看到的是 `Io("body ended early")`。

## 四、磁盘侧的边界

- `workspace.json` 的 `version` 是硬门槛：不等于 `version_current` 直接 `UnsupportedVersion`，不猜结构
- 未知字段全部进 `extra` 原样写回（`collection` / `workspace` / `NativeRequest` / `EnvFile` 一致）
- 请求 / 环境 / 快照文件名都过 `check_id`；`active_env` 读到非法名字当「没有环境」
- `imports/<hash>.json` 的 hash 同样过 `is_valid_id`，坏快照当没有（触发重导），不把工作区打死
- 单个导入源出问题只记 warning（`SyncReport::warnings`），不影响其它源

### 保存完整性（验收 2.1）

- 编辑已有请求保存：`build_request` + `Request::with_editor_fields` 以原请求为基底，只覆盖
  method / url（raw + query）/ headers / body / auth；`description`、请求级 `extra`、url 的
  其它字段与 `extra`、header / query / urlencoded / formdata 的 `disabled` + `description` +
  `extra`、同 mode body 的 `extra`（v2.1 的 `options`）、编辑器不认识的 body mode / auth
  类型（如 `graphql` / `oauth2`）原样保留；老的禁用项不在新列表里就补回末尾。
- `NativeRequest::updated` 保留 `assertions` / `source` / 顶层 `extra`；`save_variables` 按 key
  合并保留旧变量的 `type_` / `disabled` / `extra`；`save_settings` 只换 workspace `settings` 的已知字段（含 `verify_tls` / `follow_redirects`），
  未知字段照旧；单请求设置随 inline 编辑的 `SaveRequest` → `build_request` 写回该请求的
  `request.x-mpost-settings`（请求其它字段 / 嵌套未知字段照旧）。
- 禁用内置头与 WebSocket 配置落在 `x-mpost-disabled-headers` / `x-mpost-ws` 里随请求文件落盘。
- 写盘动作在退出时受取消保护（`protect_from_cancel`），`Ctrl+S` 后马上 `q` 不会把写盘掐断。
- 端到端用例：`cmd/mpost/backend_wbtest.mbt`「save_draft: 编辑保存后所有字段完整保留」、
  `collection/persist_test.mbt`、`workspace/request_test.mbt`、`tests/workspace_cli_test.mbt`
  的 PTY 落盘用例。

## 五、其他已加固的边界（验收 2.4）

| 项 | 现在的行为 | 在哪 / 测试 |
|---|---|---|
| 终端转义注入 | TUI 画布 `sanitize_cluster` 把 C0（TAB 转空格）/ C1 / DEL 换成 `?`；runner 文本报告 `sanitize_report_text` 做同样清洗 | `tui/screen.mbt` / `runner/report.mbt` |
| auth 与 env Secret 遮蔽 | Auth 标签、编辑表单/预览、内置 `Authorization` 头与 env 管理器/编辑器默认以 `*` 遮蔽标记为 Secret（env 中的 `type: "secret"`）及凭证字段；点/按 `m` 在 env 管理器与 cURL 预览浮层切换显隐，`Space` 在结构化 env 编辑器中切换变量 `secret` 标记 | `tui/model.mbt` / `tui/detail_view.mbt` / `tui/env_editor.mbt` / `tui/overlay.mbt` |
| cURL 预览与复制默认脱敏 | 全局 `y` 复制与 cURL 预览默认调用 `curl_of_redacted`：普通 `{{var}}` 原样保留，Secret 变量转为 `${VAR}` 占位，Auth 与 `Authorization`/`Proxy-Authorization`/`Cookie`/`X-API-Key` 字面量转为 `<REDACTED>`；按 `c` 或点击 req 标签行的 `cURL` 标签打开预览浮层，支持 `m` / 点 `[show secrets]` 切换明文预览并显式复制（`y` / 点 `[copy]`），或通过 `ctrl+p` 命令面板显式执行明文复制。复制先走系统剪贴板命令（`pbcopy` / `clip` / `wl-copy` / `xclip` / `xsel`，文本走子进程 stdin），命令不可用时回落 OSC 52 | `curl/emit.mbt` / `tui/app.mbt` / `tui/overlay.mbt` / `tui/clipboard.mbt` |
| SSE 注水 / 单事件膨胀 | 单行 256KB、单事件 `data` 4MB 上限；超了报 `BadResponse` | `http_client/sse.mbt`（`max_sse_line_bytes` / `max_sse_event_bytes`） |
| WebSocket 消息 / 写超时 | 单消息超 `max_body_bytes` 报 `Io`；收发空闲与写入走 `timeout_ms`；握手建连单独 `connect_timeout_ms` | `http_client/ws.mbt` |
| URL / Host | URL 里的 CR/LF/NUL 拒绝；path 除 `/` 与合法 `%XX` 外按 unreserved 百分号编码（不二次编码 `%20`）；query 重新编码；Host 只收可见 ASCII | `http_client/url.mbt` |
| 请求头 / 方法名 | 方法名 1..=32 个 tchar；请求 / 响应 header 名按 RFC 7230 tchar；header 值拒绝除 HTAB 外的控制字符 | `collection/method.mbt` / `http_client/client.mbt` / `http_client/response.mbt` |
| multipart 头注入 | formdata 的 name / filename 去掉 CR/LF / 引号 / 控制符 | `http_client/request.mbt` |
| 解析器递归 / 膨胀 | JSON body 树深度 ≤128；YAML 嵌套深度 ≤128 且展开节点 ≤200_000（防别名指数膨胀）；collection 嵌套 ≤64 层；OpenAPI `$ref` 深度 ≤32 | `tui/body_tree.mbt` / `openapi/yaml.mbt` / `collection/parse.mbt` / `openapi/ref.mbt` |
| 变量插值 | `{{var}}` 循环引用检测、展开深度 ≤32、展开结果 ≤4MB | `collection/variable.mbt` |
| 导入文件 / 请求体文件 | 导入文件 ≤32MB（读前先查大小）；`file` / `formdata` 本地文件读前查 8MB 上限（`max_request_body_bytes_default`） | `cmd/mpost/import.mbt` / `http_client/request.mbt` |
| 流式队列 / 大响应预览 | SSE 事件与 WS 帧各只保留最近 2000 条（超出丢弃并提示）；TUI 响应预览初始 64KB，按 `m` 每次 +64KB | `tui/model.mbt` / `tui/detail_view.mbt` |

## 六、不在范围

- 不做 HTTP 代理 / 证书固定 / 客户端证书（见 Issue #67）
- WebSocket（`ws://` / `wss://`）已支持：RFC 6455 由 `moonbitlang/async` 的 websocket 实现，
  握手头里的协议保留头由库自己设（用户填的同名头被过滤掉）；`wss` 走同一条 TLS 校验，
  `verify_tls=false` 才关校验；不做代理 / 压缩扩展 / 自动重连
- `Content-Encoding: br` 这类未知编码原样返回（不解压，也不报错）
## 七、边界模糊测试（回归）

固定种子的 xorshift 随机化用例已进 `moon test`（不需要额外脚本/依赖），
逐项覆盖上面的边界；失败时种子与迭代号会直接打出，可复现：

| 验收项 | 模糊测试文件 | 覆盖与断言 |
|---|---|---|
| 2.1 保存完整性 | `cmd/mpost/fuzz_wbtest.mbt` | 60 轮随机旧请求（header/query/urlencoded 的启用/禁用项、description、extra、oauth2 auth、未知字段）随机编辑合并：不丢禁用项/元数据/auth/extra，JSON 往返不漂移 |
| 2.2 恶意响应 | `http_client/fuzz_test.mbt` | 2000 轮随机/结构化响应头与 body 解析（成功则 body 不超限额且头值/状态短语无控制符、头名为安全 token）；1500 轮随机与合法 chunked 解码（截断边界精确）；800 轮 SSE 随机字节与随机分片；40 轮本地回环服务器随机/畸形响应网络路径（有界返回、错误文案非空）；6 轮随机 `timeout_ms` 快/慢响应边界 |
| 2.2/2.4 请求头 | `http_client/fuzz_wbtest.mbt` | 1000 轮随机头名/头值对照 RFC 7230 tchar 与「除 HTAB 外控制符拒绝」规则，校验 `validate_request_head` 接受/拒绝一致 |
| 2.3 超时/限制 | `cmd/mpost/fuzz_wbtest.mbt` | 400 轮限制字符串解析 + 200 轮三层配置优先级随机缺失 + 150 轮 `settings` 数值/未知字段容错与往返 |
| 2.4 URL | `http_client/fuzz_test.mbt` | 1500 轮随机 URL：成功结果 target/host/`to_string` 仅可见 ASCII 且 `parse(to_string())` 往返稳定（发现并修复路径 `%XX` 二次编码） |
| 2.4 变量/集合 | `collection/fuzz_test.mbt` | 800 轮随机变量图与模板（循环检测、输出预算、undefined 去重）；300 轮随机 JSON → collection 解析往返 |
| 2.4 body 树/画布 | `tui/fuzz_test.mbt` | 1000 轮随机 JSON/XML 文本解析与序列化往返；500 轮画布写入控制字符/宽字符后输出不含 C0/C1/DEL；30 轮 0..320 层嵌套不栈溢出 |
| 2.4 文件 id | `workspace/fuzz_test.mbt` | 1000 轮随机 id 对照 `[A-Za-z0-9_-]{1,64}`，拒绝 `..` / 分隔符 / 控制符与超长，有效 id 生成路径安全 |
| 2.4 YAML/OpenAPI | `openapi/fuzz_test.mbt` | 600 轮随机 YAML/JSON 文本解析不 panic、成功结果可序列化；深嵌套 0..400 层返回错误或结果 |

单跑模糊测试：`moon test --target native --filter "*fuzz*"`。
