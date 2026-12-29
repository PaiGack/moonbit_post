///|
/// WebSocket 客户端：薄封装 `@websocket` 的连接与收发（RFC 6455 由库实现，
/// 这里只做「用本仓的请求对象握手 + 把消息读出来」）。
///
/// 握手头直接复用请求里的 `headers`（`Authorization` 之类），协议保留的那些
/// （`Host` / `Connection` / `Upgrade` / `Sec-WebSocket-*` / `Content-Length` /
/// `Transfer-Encoding` / `Accept-Encoding`）由库自己设，这里过滤掉。
///
/// 超时语义与 SSE 一致：握手（连接 + 101 响应头）受 `timeout_ms` 管，之后每次
/// `recv()` 的空闲超时也是 `timeout_ms`（这么久没有新帧才算死）。

///|
/// 一条 WebSocket 消息。
pub(all) enum WsMessage {
  /// 文本帧（已解码成 UTF-8，坏字节替换成 U+FFFD）
  Text(String)
  /// 二进制帧（原始字节）
  Binary(Bytes)
  /// 对端发了 close 帧（`code` 可能没有）
  Closed(Int32?)
}

///|
/// 一条已经建好的 WebSocket 连接。
#warnings("-pub_struct_all_private")
pub struct WsConn {
  priv conn : @websocket.Conn
  priv started : Int64
  priv opts : RequestOptions
  priv timeline : Array[TimelineEntry]
}

///|
/// WebSocket 连接的时间线（设置项 + 握手请求 / 响应）。
pub fn WsConn::timeline(self : WsConn) -> Array[TimelineEntry] {
  self.timeline
}

///|
/// 握手头里由协议保留、不能由调用方设置的那些。
fn is_reserved_ws_header(name : String) -> Bool {
  match name.to_lower() {
    "host"
    | "connection"
    | "upgrade"
    | "content-length"
    | "transfer-encoding"
    | "accept-encoding"
    | "sec-websocket-key"
    | "sec-websocket-version"
    | "sec-websocket-extensions" => true
    _ => false
  }
}

///|
/// 建一条 WebSocket 连接（`ws://` / `wss://`）。
///
/// `connect_timeout_ms` 管建连（TCP + TLS 握手），超了报 `ConnectTimeout`；
/// `timeout_ms` 管整条握手（建连 + 101 响应头），超了报 `Timeout`；
/// `verify_tls` 照常管 `wss` 的证书校验。
pub async fn ws_connect(
  req : HttpRequest,
  options? : RequestOptions,
) -> WsConn raise HttpError {
  let opts = options.unwrap_or(RequestOptions::default())
  let url = req.url
  if !url.is_ws() {
    raise InvalidUrl("not a websocket url: " + url.to_string())
  }
  validate_request_head(req)
  let started = @async.now()
  let headers : @http.Headers = Map([])
  for h in req.headers {
    if is_reserved_ws_header(h.name) {
      continue
    }
    headers.set(@http.CaseInsensitiveString(h.name), h.value)
  }
  let origin = (if url.scheme == "wss" { "https://" } else { "http://" }) +
    url.host_header()
  let path = url.request_target()
  let trust = if opts.verify_tls {
    @tls.TrustedRoot::SystemRoot
  } else {
    @tls.TrustedRoot::NoVerification
  }
  let timeline = options_timeline(opts)
  timeline.push({
    kind: Request,
    text: "GET \{url.request_target()} (websocket handshake)",
  })
  for h in req.headers {
    timeline.push({ kind: Request, text: "\{h.name}: \{h.value}", })
  }
  let result : Result[@websocket.Conn, HttpError]? = @async.with_timeout_opt(
    opts.timeout_ms,
    () => {
      async fn attempt() -> Result[@websocket.Conn, HttpError] {
        Ok(
          ws_handshake(
            origin,
            path,
            headers,
            trust,
            url,
            opts.connect_timeout_ms,
          ),
        ) catch {
          e => Err(e)
        }
      }
      attempt()
    },
  ) catch {
    e => raise Io(error_text(e))
  }
  match result {
    None => raise Timeout(opts.timeout_ms)
    Some(Ok(conn)) => {
      timeline.push({
        kind: Response,
        text: "HTTP/1.1 101 Switching Protocols (websocket upgraded)",
      })
      { conn, started, opts, timeline, }
    }
    Some(Err(e)) => raise e
  }
}

///|
/// 握手本体：建 HTTP 连接（单独套 `connect_timeout_ms`）→ 发 101 升级请求 → 校验响应头。
async fn ws_handshake(
  origin : String,
  path : String,
  headers : @http.Headers,
  trust : @tls.TrustedRoot,
  url : HttpUrl,
  connect_timeout_ms : Int32,
) -> @websocket.Conn raise HttpError {
  let connect_result : Result[@http.ClientConnection, HttpError]? = @async.with_timeout_opt(
    connect_timeout_ms,
    () => {
      async fn attempt() -> Result[@http.ClientConnection, HttpError] {
        Ok(@http.ClientConnection(origin, headers~, trust~)) catch {
          e => Err(ws_connect_error(url, e))
        }
      }
      attempt()
    },
  ) catch {
    e => raise Io(error_text(e))
  }
  let client = match connect_result {
    None => raise ConnectTimeout(connect_timeout_ms)
    Some(Ok(c)) => c
    Some(Err(e)) => raise e
  }
  let conn = @websocket.from_http_client(client, path[:]) catch {
    e => {
      client.close()
      raise ws_handshake_error(url, e)
    }
  }
  conn
}

///|
/// 建连阶段失败：连不上给 `Connect`，证书问题给 `Tls`，其余给 `Connect`。
fn ws_connect_error(url : HttpUrl, err : Error) -> HttpError {
  let detail = error_text(err)
  if looks_like_certificate_error(detail) {
    Tls(
      "certificate verification failed for " +
      endpoint_text(url) +
      ": " +
      detail,
    )
  } else {
    Connect(endpoint_text(url) + ": " + detail)
  }
}

///|
/// 握手阶段失败（101 被拒 / 头不对 / 对端断连）。
fn ws_handshake_error(url : HttpUrl, err : Error) -> HttpError {
  match err {
    @websocket.WebSocketError::HandshakeRejected(msg, _) =>
      BadResponse(endpoint_text(url) + ": websocket handshake rejected: " + msg)
    @websocket.WebSocketError::InvalidHandshake(msg) =>
      BadResponse(endpoint_text(url) + ": invalid websocket handshake: " + msg)
    @websocket.WebSocketError::ProtocolError(msg) =>
      BadResponse(endpoint_text(url) + ": " + msg)
    @websocket.WebSocketError::ConnectionClosed(code, reason) =>
      Io(endpoint_text(url) + ": " + ws_closed_text(code, reason))
    other => {
      let detail = error_text(other)
      if looks_like_certificate_error(detail) {
        Tls(
          "certificate verification failed for " +
          endpoint_text(url) +
          ": " +
          detail,
        )
      } else {
        Io(endpoint_text(url) + ": " + detail)
      }
    }
  }
}

///|
/// close code → 数字（1000 / 1001 / …）。
pub fn close_code_number(code : @websocket.CloseCode) -> Int32 {
  match code {
    @websocket.CloseCode::Normal => 1000
    @websocket.CloseCode::GoingAway => 1001
    @websocket.CloseCode::ProtocolError => 1002
    @websocket.CloseCode::UnsupportedData => 1003
    @websocket.CloseCode::Abnormal => 1006
    @websocket.CloseCode::InvalidFramePayload => 1007
    @websocket.CloseCode::PolicyViolation => 1008
    @websocket.CloseCode::MessageTooBig => 1009
    @websocket.CloseCode::MissingExtension => 1010
    @websocket.CloseCode::InternalError => 1011
    @websocket.CloseCode::Other(n) => n.to_int()
  }
}

///|
/// 从建连到现在的墙钟毫秒数。
pub fn WsConn::elapsed_ms(self : WsConn) -> Int64 {
  @async.now() - self.started
}

///|
/// 取下一条消息。对端关连接时返回 `WsMessage::Closed`（不抛错）；
/// 空闲超时（`timeout_ms` 没有新帧）抛 `Timeout`。
pub async fn WsConn::recv(self : WsConn) -> WsMessage raise HttpError {
  let result : Result[WsMessage, HttpError]? = @async.with_timeout_opt(
    self.opts.timeout_ms,
    () => {
      async fn once() -> Result[WsMessage, HttpError] {
        Ok(ws_recv_once(self.conn, self.opts.max_body_bytes)) catch {
          e => Err(e)
        }
      }
      once()
    },
  ) catch {
    e => raise Io(error_text(e))
  }
  match result {
    None => raise Timeout(self.opts.timeout_ms)
    Some(Ok(msg)) => msg
    Some(Err(e)) => raise e
  }
}

///|
/// 读一条消息并翻成 `WsMessage`；对端 close → `Closed`，消息体积超 `max_body_bytes` 拦截报 `Io`。
async fn ws_recv_once(
  conn : @websocket.Conn,
  max_body_bytes : Int32,
) -> WsMessage raise HttpError {
  let limit = if max_body_bytes < 0 { 0 } else { max_body_bytes }
  let msg = conn.recv() catch {
    @websocket.WebSocketError::ConnectionClosed(code, _) =>
      return WsMessage::Closed(Some(close_code_number(code)))
    // 对端没发 close 帧就断流：按「对方关连接」算，不当成读失败
    e =>
      if is_eof_error(e) {
        return WsMessage::Closed(None)
      } else {
        raise ws_io_error(e)
      }
  }
  let buf = @buffer.Buffer()
  let tmp = FixedArray::make(4096, b'\x00')
  let view = tmp.mut_view(start=0, end=4096)
  while true {
    let n = msg.read_into(view) catch { e => raise ws_io_error(e) }
    if n == 0 {
      break
    }
    if buf.length() + n > limit {
      conn.close()
      raise Io(
        "websocket message exceeds max_body_bytes (" + limit.to_string() + ")",
      )
    }
    buf.write_bytesview(tmp.unsafe_reinterpret_as_bytes()[:n])
  }
  let data = buf.to_bytes()
  match msg.kind {
    @websocket.MessageKind::Text => WsMessage::Text(@utf8.decode_lossy(data))
    @websocket.MessageKind::Binary => WsMessage::Binary(data)
  }
}

///|
/// 关连接的一句话：`websocket closed (1000) bye`。
fn ws_closed_text(code : @websocket.CloseCode, reason : String?) -> String {
  let base = "websocket closed (" + close_code_number(code).to_string() + ")"
  match reason {
    Some(text) if text != "" => base + " " + text
    _ => base
  }
}

///|
/// 这个错误是不是「对端把连接断了」（EOF 一类），按正常关连接处理。
fn is_eof_error(err : Error) -> Bool {
  match err {
    @io.ReaderError::UnexpectedEof => true
    @io.ReaderError::TransportError(inner, ..) => is_eof_error(inner)
    other => {
      let text = error_text(other).to_lower()
      text.contains("unexpected end of stream") ||
      text.contains("connection reset") ||
      text.contains("broken pipe") ||
      text.contains("closed")
    }
  }
}

///|
/// 建连之后的读写失败：对端异常断连归 `Io`。
fn ws_io_error(err : Error) -> HttpError {
  match err {
    @websocket.WebSocketError::ConnectionClosed(code, reason) =>
      Io(ws_closed_text(code, reason))
    @websocket.WebSocketError::ProtocolError(msg) =>
      Io("websocket protocol error: " + msg)
    other => Io(error_text(other))
  }
}

///|
/// 发一条文本帧（受 `timeout_ms` 写入超时保护）。
pub async fn WsConn::send_text(
  self : WsConn,
  text : String,
) -> Unit raise HttpError {
  let result : Result[Unit, HttpError]? = @async.with_timeout_opt(
    self.opts.timeout_ms,
    () => {
      async fn once() -> Result[Unit, HttpError] {
        Ok(self.conn.send_text(text[:])) catch {
          e => Err(ws_io_error(e))
        }
      }
      once()
    },
  ) catch {
    e => raise Io(error_text(e))
  }
  match result {
    None => raise Timeout(self.opts.timeout_ms)
    Some(Ok(_)) => ()
    Some(Err(e)) => raise e
  }
}

///|
/// 发一条二进制帧（受 `timeout_ms` 写入超时保护）。
pub async fn WsConn::send_binary(
  self : WsConn,
  data : Bytes,
) -> Unit raise HttpError {
  let result : Result[Unit, HttpError]? = @async.with_timeout_opt(
    self.opts.timeout_ms,
    () => {
      async fn once() -> Result[Unit, HttpError] {
        Ok(self.conn.send_binary(data[:])) catch {
          e => Err(ws_io_error(e))
        }
      }
      once()
    },
  ) catch {
    e => raise Io(error_text(e))
  }
  match result {
    None => raise Timeout(self.opts.timeout_ms)
    Some(Ok(_)) => ()
    Some(Err(e)) => raise e
  }
}

///|
/// 关连接（幂等）。
pub fn WsConn::close(self : WsConn) -> Unit {
  self.conn.close()
}
