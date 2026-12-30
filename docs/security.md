# 安全与边界

一份「默认值 / 上限 / 报错文案」的对照表，验收时对着勾。实现分别在
`http_client/`（网络侧）、`workspace/`（磁盘侧）、`cmd/mpost/limits.mbt`（配置侧）。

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

总超时 / 连接超时 / 响应体上限三项：

**CLI flag > 环境变量 > `workspace.json` 的 `settings` 段 > 默认值**

| 项 | CLI flag | 环境变量 | `settings` 字段 |
|---|---|---|---|
| 总超时 | `--timeout <ms>` | `MPOST_TIMEOUT_MS` | `timeout_ms` |
| 连接超时 | `--connect-timeout <ms>` | `MPOST_CONNECT_TIMEOUT_MS` | `connect_timeout_ms` |
| 响应体上限 | `--max-body <bytes>` | `MPOST_MAX_BODY_BYTES` | `max_body_bytes` |

非法值（非整数、`<= 0`、超 Int32）**不静默回退**：CLI / 环境变量给一行明确报错、退出码 2；
`settings` 里的非正值当缺省（写到磁盘上的值不可信，宁可退回默认）。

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

## 五、不在范围

- 不做 HTTP 代理 / 证书固定 / 客户端证书（见 Issue #67）
- WebSocket（`ws://` / `wss://`）已支持：RFC 6455 由 `moonbitlang/async` 的 websocket 实现，
  握手头里的协议保留头由库自己设（用户填的同名头被过滤掉）；`wss` 走同一条 TLS 校验，
  `verify_tls=false` 才关校验；不做代理 / 压缩扩展 / 自动重连
- `Content-Encoding: br` 这类未知编码原样返回（不解压，也不报错）
