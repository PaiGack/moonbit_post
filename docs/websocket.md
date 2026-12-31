# WebSocket 支持

> 术语约定：`WebSocket` 专指 `ws://` / `wss://` 协议，`Workspace` 专指 `.mpost/` 工作区，
> TUI 中的 `WS` 仅是 WebSocket 标签/徽标的缩写；本文档文件名使用完整术语 `websocket.md`。
>
> `ws://` / `wss://` 请求的握手、收发、消息日志与常驻可编辑发送输入行。
> SSE（`text/event-stream`）见 [tui.md](tui.md) 与 `http_client/sse.mbt`。

## 1. 判定与协议

**只看 URL 的 scheme**：`ws://` / `wss://` 走 WebSocket，`http(s)://` 照旧走 HTTP
（响应头 `text/event-stream` 再进入 SSE）。没有额外声明字段；collection / OpenAPI /
curl 导入结构不变。

- `http_client/url.mbt` 解析四种 scheme，`ws` 默认端口 80、`wss` 443，`wss` 走 TLS；
- `http_client/websocket.mbt` 薄封装 `moonbitlang/async` 的 websocket（RFC 6455 的分片、掩码、
  ping/pong、close 握手由库实现）；
- 握手复用请求 `headers`：协议保留头（`Host`/`Connection`/`Upgrade`/`Sec-WebSocket-*`/
  `Content-Length`/`Transfer-Encoding`/`Accept-Encoding`）由库设置，用户填写的同名头被
  过滤，`Authorization` 与自定义头原样带上；
- 超时语义与 SSE 一致：握手（连接 + 101 响应头）受 `timeout_ms` 管，之后每次 `recv()`
  的空闲超时也是 `timeout_ms`；
- 错误分类：连不上 `Connect`、证书 `Tls`、未升级 `BadResponse`、对端断流 `Io`；对端
  close 帧/断流表示为 `WsMessage::Closed(code?)`，不抛错。

对外类型：`WsMessage { Text(String) | Binary(Bytes) | Closed(Int32?) }`、`WsConn`
（`recv` / `send_text` / `send_binary` / `close` / `timeline` / `elapsed_ms`）。

## 2. 发送输入行与预设消息（存请求里）

发送输入行是常驻可编辑字段，不是流式态里的临时弹窗：

| 字段 | 存储位置 | 键 |
|---|---|---|
| 发送输入行内容 | `Request.extra` | `x-mpost-ws.message` |
| 预设消息列表 | `Request.extra` | `x-mpost-ws.presets` |

```json
{
  "method": "GET",
  "url": { "raw": "ws://127.0.0.1:8080/socket" },
  "x-mpost-ws": { "message": "{\"ping\":1}", "presets": ["hello", "{\"ping\":1}"] }
}
```

- 读写走 `collection/websocket.mbt`：`ws_message` / `ws_presets` / `with_ws_message` /
  `with_ws_presets`；两样都空时摘掉 `x-mpost-ws`，其它未知字段保留；
- `{{var}}` 与其它字段走同一插值路径；发送前按变量作用域展开，未定义变量照常报错；
- 保存时由 `cmd/mpost/backend.mbt` 写回请求文件的 `x-mpost-ws`。

## 3. TUI

### 3.1 浏览态

- `ws://` / `wss://` 请求的请求标签栏追加 `WS` / `WS (n)` 标签（`n` 为发送内容字节数，
  空为 `WS`）；非 WS 请求没有该标签。`[` / `]` 或鼠标点击可切到该标签。
- `WS` 标签内容：`> send message` + 多行正文 + `presets (n)` 列表（每条首行只读展示）；
  点击内容行直接进入编辑态并聚焦发送输入行。
- **`Enter` / `Space`**：连接未建立时建立连接；已连接时将输入行内容作为文本帧发送
  （空消息只提示不发空帧）；SSE 流进行中仍按上下文停流/管理。
- **`x`**：断开当前 WS 连接（与停止 SSE 流共用 `StopStream` 动作，按当前请求/活动流
  独立操作）。
- 活动连接在树上保留状态标识；切换到其他请求不会静默断开后台连接。

### 3.2 编辑态（`i`）

`WS` 标签与 `Body` 同一套就地表单：

```text
> send message
  {"ping":1}
  presets (2)
> · ping
  · hello
  [+ save as preset]
```

- 发送输入行：多行文本（`Enter` 换行、`Space` 插空格，与 `Body raw` 一致）；
- 预设列表：`↑↓` 选中；选中一条按 `Enter` 载入发送输入行；选中末行
  `[+ save as preset]` 按 `Enter` 把当前内容存为预设（去重）；`Ctrl+D` 删除当前预设
  （末行不可删）；
- 保存语义与其它编辑字段一致：`Ctrl+S` 保存并留在编辑态，`Ctrl+Enter` 保存并立即
  发送/建连，`Esc` 退出当前层（有未保存修改弹确认框）。

### 3.3 响应区（`ResponseState::Ws(WsOutcome)`）

按请求路径保存；切走再切回不丢。顶栏状态示例：

```text
◍ ws  101 Switching Protocols   3 msg  21 B  304ms
```

`Body` 视图是消息日志：

```text
↓ #1  text  17 B  +2ms
    hello from server
↑ #2  text  4 B  +304ms
    ping
* peer closed the connection (1000)
```

- `↓` 收到 / `↑` 发出 / `*` 系统行（对端 close、停止等）；文本是 JSON 时树形展开；
- 二进制帧只显示字节数与十六进制预览；
- `Raw` 视图显示 `<<` / `>>` 原始报文；`Headers` / `Timeline` 照常；
- 日志上限 `max_stream_events`（2000）条，超出丢弃旧条目并提示 `dropped`；默认跟随最后
  一条，手动上滚解除跟随。

## 4. 发送器（`cmd/mpost/main.mbt`）

`Sender` 接收 `WsOutbox`：建连后回传 `WsOpened(101, headers…)`，随后两个方向并行：

- 主任务循环 `recv()`，每帧回传 `StreamUpdate::WsFrame`；
- 后台任务循环 `outbox.take()`，发文本帧并回传 `WsFrame(OutText)`。

`recv()` 返回 `Closed` / 报错 / 任务取消（`x` 或退出）时整个任务组收尾，`defer
conn.close()` 关闭连接。

## 5. 边界

- 不做自动重连、压缩扩展（`Sec-WebSocket-Extensions`）、子协议协商下拉；握手头里的
  `Sec-WebSocket-Protocol` 可由用户自行填写；
- 二进制发送暂不支持（输入行只发文本帧）；
- `mpost run` 批量执行遇到 `ws://` / `wss://` 返回 `UnsupportedScheme`（无交互式发送语义）；
- 单消息超 `max_body_bytes` 报 `Io`；握手卡住单独 `ConnectTimeout`；
- 日志只保留最近 2000 条，不提供分片重组展示（库已重组完成）。
