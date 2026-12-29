# WebSocket 支持

对应 [todo.md](todo.md) 第 3 条 / Issue [#66](https://cnb.cool/nrzhangsan/moonbit_post/-/issues/66)：
`ws://` / `wss://` 请求的握手、收发与消息日志，以及**常驻可编辑的发送输入行**
（与 `body` 同一路子，编辑态里能存成预设消息）。

SSE（`text/event-stream`）那部分见 [design.md](design.md) §2.2 与
`http_client/sse.mbt` / `http_client/stream.mbt`；本文只讲 WS。

---

## 1. 判定

**只看 URL 的 scheme**：`ws://` / `wss://` 走 WebSocket，`http(s)://` 照旧走 HTTP
（响应头 `text/event-stream` 再进 SSE）。没有声明字段、没有协议下拉，工作区 JSON、
Postman / OpenAPI 导入都不动。

`http_client/url.mbt` 里 `HttpUrl::parse` 认这 4 个 scheme；新增 `HttpUrl::is_ws()`，
`default_port`（`ws` 80 / `wss` 443）与 `is_tls`（`wss`）跟着对齐。

## 2. `http_client/ws.mbt`

薄封装 `moonbitlang/core/async/websocket`（RFC 6455 由库实现：分片、掩码、
ping/pong、close 握手）。本层只做三件事：

- **用本仓的 `HttpRequest` 握手**：`ws_connect(req, options?)` 把 `req.headers`
  里非协议保留的（`Host` / `Connection` / `Upgrade` / `Sec-WebSocket-*` /
  `Content-Length` / `Transfer-Encoding` / `Accept-Encoding` 由库自己设）塞进
  握手头，其余（`Authorization`、自定义头）原样带。
- **超时语义与 SSE 一致**：握手（连接 + 101 响应头）受 `timeout_ms` 管，
  之后每次 `recv()` 的空闲超时也是 `timeout_ms`（这么久没有新帧才算死）。
- **错误分类**：连不上 `Connect`、证书问题 `Tls`、没升级（200 之类）`BadResponse`、
  对端断流 `Io`；对端发 close 帧或断流 → `WsMessage::Closed(code?)`，不抛错。

对外类型：`WsMessage { Text(String) | Binary(Bytes) | Closed(Int32?) }`、
`WsConn`（`recv` / `send_text` / `send_binary` / `close` / `timeline` / `elapsed_ms`）。

## 3. 发送输入行 + 预设消息（存在请求里）

发送输入行做成**跟 `body` 一样常驻的可编辑字段**，不是流式态里按 `s` 弹的一行：

| 字段 | 存在哪 | 键 |
|---|---|---|
| 发送输入行内容 | `Request.extra` | `x-mpost-ws.message` |
| 预设消息 | `Request.extra` | `x-mpost-ws.presets` |

```json
{
  "method": "GET",
  "url": { "raw": "ws://127.0.0.1:8080/socket" },
  "x-mpost-ws": { "message": "{\"ping\":1}", "presets": ["hello", "{\"ping\":1}"] }
}
```

- 读写走 `collection/ws.mbt`：`Request::ws_message` / `ws_presets` /
  `with_ws_message` / `with_ws_presets`；两样都空就把 `x-mpost-ws` 摘掉（不写空配置），
  其它未知字段照旧原样保留。
- `{{var}}` 与其他字段同一条插值路径（`tui/model.mbt` 的 `prepare_request` /
  `apply_draft`）。
- 落盘：`cmd/mpost/backend.mbt` 的 `build_request` 把编辑器的 `ws_message` /
  `ws_presets` 写回请求文件。

## 4. TUI

### 4.1 浏览态

- 请求标签行在 ws 请求上多一个 `[+ ws (n)]`（`n` = 发送内容的字节数，
  空为 `[+ ws]`）；非 ws 请求没有这个标签。`W` 展开 / 收起。
- 展开内容：`> send message` + 正文（多行），下面 `presets (n)` 列每条预设的
  首行，只读展示。点一下直接进编辑态并聚焦发送输入行。
- **`Enter` / `Space`**：连接不在跑 → 建连；连接在跑 → 把输入行内容发一帧
  （`ws_outbox` 交给发送 task），状态行说 `sent N B`。空消息只提示不发空帧。
  （SSE 流在跑时 `Enter` 仍按老语义「停流」。）
- **`x`**：断连（与停 SSE 流同一个 `Action::StopStream`）。

### 4.2 编辑态（`i`）

`ws` 标签内容与 `body` 同一套就地表单：

```
> send message
  {"ping":1}
  presets (2)
> · ping
  · hello
  [+ save as preset]
```

- 发送输入行：多行文本（`Enter` 换行、`Space` 插空格，与 `body` 的 raw 一致）。
- 预设列表：`↑↓` 选中；选中一条按 `Enter` 载入发送输入行；末行
  `[+ save as preset]` 按 `Enter` 把当前内容存成预设（去重）。
- `Ctrl+D` 删掉当前选中的预设（末行删不了）。
- `Esc` / `Ctrl+S` 保存退出；`Ctrl+Enter` 保存并立刻发送（发的是当前内容）。

### 4.3 响应区（`ResponseState::Ws(WsOutcome)`）

按路径存在 `responses` 里，切走再切回不丢；跟 SSE 的 `Streaming` 一个路子。
状态行：

```
◍ ws  101 Switching Protocols   3 msg  21 B  304ms
```

`body` 视图是**消息日志**：

```
↓ #1  text  17 B  +2ms
    hello from server
↑ #2  text  4 B  +304ms
    ping
* peer closed the connection (1000)
```

- `↓` 收到 / `↑` 发出 / `*` 系统行（对端 close、停止等）；文本是 JSON 就树形展开。
- 二进制帧只给字节数与十六进制预览（`hex_dump`）。
- `raw` 视图铺 `<< text` / `>> text` 原始报文；`headers` / `timeline` 照常。
- 日志上限 `max_stream_events`（2000）条，超了丢老的并计 `dropped`；
  从最后一条自动跟尾，手动上滚就解除跟随。

## 5. 发送器（`cmd/mpost/main.mbt`）

`Sender` 签名多一个 `WsOutbox` 参数：`(SendRequest, RequestLimits, on_update, outbox) -> StreamEnd`。
`send_ws_request` 建连后回传 `WsOpened(101, …)`，然后两个方向并行：

- 主 task 循环 `recv()`，每帧回传 `StreamUpdate::WsFrame`
- 背景 task 循环 `outbox.take()`，发一帧文本并回传 `WsFrame(OutText)`

`recv()` 返回 `Closed` / 报错 / 任务被取消（用户 `x` 或退出）时整个 task group
收摊，连接 `defer conn.close()` 关掉。

## 6. 边界

- 不做自动重连、`Sec-WebSocket-Extensions`（压缩）、子协议协商下拉；
  握手头里的 `Sec-WebSocket-Protocol` 可以由用户自己填。
- 二进制发送暂不支持（输入行只发文本帧）。
- `mpost run` 批量执行遇到 `ws://` 直接按 `UnsupportedScheme` 报错（批量跑没有
  「交互式发消息」的语义）。
- 不做分片重组展示（库已重组好，一条消息一行日志）。
