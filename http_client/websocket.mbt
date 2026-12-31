///|
/// WebSocket 客户端（RFC 6455）：复用本包的 `connect()` 与 `process_head()` 做握手，
/// 严格执行 `max_head_bytes` 上限与 1xx 跳过（不再受限于标准库无上限的响应头读取）。
///
/// 握手头直接复用请求里的 `headers`（`Authorization` 之类），协议保留的那些
/// （`Host` / `Connection` / `Upgrade` / `Sec-WebSocket-*` / `Content-Length` /
/// `Transfer-Encoding` / `Accept-Encoding`）由客户端自己设，这里过滤掉。
///
/// 超时语义与 SSE 一致：握手（连接 + 101 响应头）受 `timeout_ms` 管，之后每次
/// `recv()` 的空闲超时也是 `timeout_ms`（这么久没有新帧才算死）。

///|
let ws_accept_guid : String = "258EAFA5-E914-47DA-95CA-C5AB0DC85B11"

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
  priv transport : Transport
  priv mut read_buf : Bytes
  priv mut read_pos : Int32
  priv scratch : FixedArray[Byte]
  priv started : Int64
  priv opts : RequestOptions
  priv timeline : Array[TimelineEntry]
  priv mut closed : Bool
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
fn random_ws_key() -> String {
  let nonce = FixedArray::make(16, b'\x00')
  let a = @random.uint64()
  let b = @random.uint64()
  for i in 0..<8 {
    nonce[i] = ((a >> (i * 8)) & 0xffUL).to_byte()
    nonce[8 + i] = ((b >> (i * 8)) & 0xffUL).to_byte()
  }
  @base64.encode(nonce.unsafe_reinterpret_as_bytes())
}

///|
fn compute_ws_accept(key : String) -> String {
  @base64.encode(@sha1.sum(@utf8.encode(key + ws_accept_guid)))
}

///|
fn has_connection_upgrade(headers : Array[Header]) -> Bool {
  match header_merged(headers, "Connection") {
    Some(value) => {
      for part in value.split(",") {
        if part.trim().to_lower() == "upgrade" {
          return true
        }
      }
      false
    }
    None => false
  }
}

///|
fn build_ws_handshake_request(
  req : HttpRequest,
  key : String,
) -> (Bytes, Array[Header]) {
  let url = req.url
  let buf = StringBuilder()
  buf.write_string("GET ")
  buf.write_string(url.request_target())
  buf.write_string(" HTTP/1.1\r\n")
  buf.write_string("Host: ")
  buf.write_string(url.host_header())
  buf.write_string("\r\n")
  let sent_headers : Array[Header] = [
    Header::new("Host", url.host_header()),
    Header::new("Upgrade", "websocket"),
    Header::new("Connection", "Upgrade"),
    Header::new("Sec-WebSocket-Key", key),
    Header::new("Sec-WebSocket-Version", "13"),
  ]
  buf.write_string("Upgrade: websocket\r\n")
  buf.write_string("Connection: Upgrade\r\n")
  buf.write_string("Sec-WebSocket-Key: ")
  buf.write_string(key)
  buf.write_string("\r\n")
  buf.write_string("Sec-WebSocket-Version: 13\r\n")
  for h in req.headers {
    if is_reserved_ws_header(h.name) {
      continue
    }
    buf.write_string(h.name)
    buf.write_string(": ")
    buf.write_string(h.value)
    buf.write_string("\r\n")
    sent_headers.push(h)
  }
  buf.write_string("\r\n")
  (@utf8.encode(buf.to_string()), sent_headers)
}

///|
/// 建一条 WebSocket 连接（`ws://` / `wss://`）。
///
/// `connect_timeout_ms` 管建连（TCP + TLS 握手），超了报 `ConnectTimeout`；
/// `timeout_ms` 管整条握手（建连 + 101 响应头），超了报 `Timeout`；
/// `max_head_bytes` 管 101 握手响应头上限（含跳过的 1xx），超了报 `BadResponse`；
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
  let key = random_ws_key()
  let (payload, _) = build_ws_handshake_request(req, key)
  let timeline = options_timeline(opts)
  timeline.push({
    kind: Request,
    text: "GET \{url.request_target()} (websocket handshake)",
  })
  for h in req.headers {
    timeline.push({ kind: Request, text: "\{h.name}: \{h.value}", })
  }
  let result : Result[WsConn, HttpError]? = @async.with_timeout_opt(
    opts.timeout_ms,
    () => {
      async fn attempt() -> Result[WsConn, HttpError] {
        let result = Ok(
          ws_handshake(req, payload, key, opts, timeline, started),
        ) catch {
          e => Err(e)
        }
        rethrow_if_cancelled()
        result
      }
      attempt()
    },
  ) catch {
    e => raise Io(error_text(e))
  }
  match result {
    None => raise Timeout(opts.timeout_ms)
    Some(Ok(conn)) => conn
    Some(Err(e)) => raise e
  }
}

///|
/// 握手本体：复用 `connect` + `process_head`（受 `max_head_bytes` 限制并自动跳过 1xx）
/// → 校验 101 与 `Sec-WebSocket-Accept`。
async fn ws_handshake(
  req : HttpRequest,
  payload : Bytes,
  key : String,
  opts : RequestOptions,
  timeline : Array[TimelineEntry],
  started : Int64,
) -> WsConn raise HttpError {
  let url = req.url
  let transport = connect(url, opts.verify_tls, opts.connect_timeout_ms)
  errdefer transport.close()
  transport.write_all(payload)
  let conn : Conn = { transport, buf: Buffer(), }
  let (head, body_start) = process_head(conn, opts, timeline)
  if head.status != 101 {
    raise BadResponse(
      endpoint_text(url) +
      ": websocket handshake rejected: Server did not respond with 101 Switching Protocols: \{head.status} \{head.reason}",
    )
  }
  match header_merged(head.headers, "Upgrade") {
    Some(up) if up.trim().to_lower() == "websocket" => ()
    _ =>
      raise BadResponse(
        endpoint_text(url) +
        ": websocket handshake rejected: Missing or invalid Upgrade header",
      )
  }
  if !has_connection_upgrade(head.headers) {
    raise BadResponse(
      endpoint_text(url) +
      ": websocket handshake rejected: Missing or invalid Connection header",
    )
  }
  let expected_accept = compute_ws_accept(key)
  match header_merged(head.headers, "Sec-WebSocket-Accept") {
    Some(accept) if accept.trim() == expected_accept => ()
    Some(accept) =>
      raise BadResponse(
        endpoint_text(url) +
        ": websocket handshake rejected: Invalid Sec-WebSocket-Accept value: \{accept} != \{expected_accept}",
      )
    None =>
      raise BadResponse(
        endpoint_text(url) +
        ": websocket handshake rejected: Missing Sec-WebSocket-Accept header",
      )
  }
  let leftover = conn.buf.to_bytes()[body_start:].to_owned()
  conn.buf.reset()
  {
    transport,
    read_buf: leftover,
    read_pos: 0,
    scratch: FixedArray::make(65536, b'\x00'),
    started,
    opts,
    timeline,
    closed: false,
  }
}

///|
/// close code → 数字（1000 / 1001 / …）。
pub fn close_code_number(code : @websocket.CloseCode) -> Int32 {
  match code {
    Normal => 1000
    GoingAway => 1001
    ProtocolError => 1002
    UnsupportedData => 1003
    Abnormal => 1006
    InvalidFramePayload => 1007
    PolicyViolation => 1008
    MessageTooBig => 1009
    MissingExtension => 1010
    InternalError => 1011
    Other(n) => n.to_int()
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
  if self.closed {
    return Closed(None)
  }
  let result : Result[WsMessage, HttpError]? = @async.with_timeout_opt(
    self.opts.timeout_ms,
    () => {
      async fn once() -> Result[WsMessage, HttpError] {
        let result = Ok(self.recv_once()) catch { e => Err(e) }
        rethrow_if_cancelled()
        result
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
/// 从缓冲或传输层补读一批字节。返回 `false` 表示对端已关（EOF）。
async fn WsConn::fill(self : WsConn) -> Bool raise HttpError {
  let n = self.transport.read_into(self.scratch, self.scratch.length()) catch {
    e => if is_eof_error(e) { return false } else { raise e }
  }
  if n == 0 {
    return false
  }
  self.read_buf = self.scratch.unsafe_reinterpret_as_bytes()[:n].to_owned()
  self.read_pos = 0
  true
}

///|
/// 读取恰好 `count` 字节。`allow_eof_at_start` 为 `true` 时，若一字节未读到即 EOF，
/// 返回 `None`；否则返回 `Some(bytes)`，中途 EOF 同样视作对端关闭（返回 `None`）。
async fn WsConn::read_exact(
  self : WsConn,
  count : Int32,
  allow_eof_at_start : Bool,
) -> Bytes? raise HttpError {
  if count == 0 {
    return Some(b"")
  }
  // 常见快路径：当前缓冲里已经够了
  if self.read_buf.length() - self.read_pos >= count {
    let slice = self.read_buf[self.read_pos:self.read_pos + count].to_owned()
    self.read_pos = self.read_pos + count
    if self.read_pos >= self.read_buf.length() {
      self.read_buf = b""
      self.read_pos = 0
    }
    return Some(slice)
  }
  let out = @buffer.Buffer(capacity=count)
  let mut got = 0
  while got < count {
    let avail = self.read_buf.length() - self.read_pos
    if avail > 0 {
      let take = @cmp.minimum(avail, count - got)
      out.write_bytesview(self.read_buf[self.read_pos:self.read_pos + take])
      self.read_pos = self.read_pos + take
      got = got + take
      if self.read_pos >= self.read_buf.length() {
        self.read_buf = b""
        self.read_pos = 0
      }
      continue
    }
    if !self.fill() {
      if allow_eof_at_start && got == 0 {
        return None
      }
      return None
    }
  }
  Some(out.to_bytes())
}

///|
/// 读取并重组一条 WebSocket 消息（自动处理 Ping→Pong 与分片帧，拦截超 `max_body_bytes` 消息）。
async fn WsConn::recv_once(self : WsConn) -> WsMessage raise HttpError {
  let limit = if self.opts.max_body_bytes < 0 {
    0
  } else {
    self.opts.max_body_bytes
  }
  let msg_buf = @buffer.Buffer()
  let mut msg_opcode : Int32? = None
  while true {
    let hdr = match self.read_exact(2, msg_opcode is None) {
      Some(b) => b
      None => {
        self.closed = true
        return Closed(None)
      }
    }
    let b0 = hdr[0].to_int()
    let b1 = hdr[1].to_int()
    let fin = (b0 & 0x80) != 0
    let rsv = b0 & 0x70
    let opcode = b0 & 0x0f
    let masked = (b1 & 0x80) != 0
    let len7 = b1 & 0x7f
    if rsv != 0 {
      self.close()
      raise Io("websocket protocol error: unexpected reserved bits")
    }
    if masked {
      self.close()
      raise Io("websocket protocol error: server frame must not be masked")
    }
    let is_control = opcode >= 0x8
    if is_control && (!fin || len7 > 125) {
      self.close()
      raise Io("websocket protocol error: invalid control frame")
    }
    let payload_len : Int32 = if len7 < 126 {
      len7
    } else if len7 == 126 {
      let ext = match self.read_exact(2, false) {
        Some(b) => b
        None => {
          self.closed = true
          return Closed(None)
        }
      }
      (ext[0].to_int() << 8) | ext[1].to_int()
    } else {
      let ext = match self.read_exact(8, false) {
        Some(b) => b
        None => {
          self.closed = true
          return Closed(None)
        }
      }
      let mut len64 = 0UL
      for i in 0..<8 {
        len64 = (len64 << 8) | ext[i].to_uint64()
      }
      if (len64 & 0x8000000000000000UL) != 0UL {
        self.close()
        raise Io("websocket protocol error: invalid 64-bit payload length")
      }
      if len64 > limit.to_uint64() {
        self.close()
        raise Io(
          "websocket message exceeds max_body_bytes (" + limit.to_string() + ")",
        )
      }
      len64.to_int()
    }
    if is_control {
      let payload = match self.read_exact(payload_len, false) {
        Some(b) => b
        None => {
          self.closed = true
          return Closed(None)
        }
      }
      match opcode {
        0x8 => {
          if payload.length() == 1 {
            self.close()
            raise Io("websocket protocol error: invalid close frame payload")
          }
          let code : Int32? = if payload.length() >= 2 {
            Some((payload[0].to_int() << 8) | payload[1].to_int())
          } else {
            None
          }
          self.send_frame(0x8, payload) catch {
            _ => ()
          }
          self.close()
          return Closed(code)
        }
        0x9 => {
          self.send_frame(0xa, payload)
          continue
        }
        0xa => continue
        _ => {
          self.close()
          raise Io("websocket protocol error: unknown control opcode")
        }
      }
    }
    match opcode {
      0x0 =>
        if msg_opcode is None {
          self.close()
          raise Io("websocket protocol error: unexpected continuation frame")
        }
      0x1 | 0x2 => {
        if msg_opcode is Some(_) {
          self.close()
          raise Io("websocket protocol error: expected continuation frame")
        }
        msg_opcode = Some(opcode)
      }
      _ => {
        self.close()
        raise Io("websocket protocol error: unknown data opcode")
      }
    }
    if payload_len.to_int64() + msg_buf.length().to_int64() > limit.to_int64() {
      self.close()
      raise Io(
        "websocket message exceeds max_body_bytes (" + limit.to_string() + ")",
      )
    }
    let chunk = match self.read_exact(payload_len, false) {
      Some(b) => b
      None => {
        self.closed = true
        return Closed(None)
      }
    }
    msg_buf.write_bytesview(chunk)
    if fin {
      let data = msg_buf.to_bytes()
      return match msg_opcode {
        Some(0x1) => Text(@utf8.decode_lossy(data))
        _ => Binary(data)
      }
    }
  }
  abort("unreachable")
}

///|
/// 构造并发送一帧掩码客户端帧（RFC 6455 §5.2 / §5.3）。
async fn WsConn::send_frame(
  self : WsConn,
  opcode : Int32,
  payload : Bytes,
) -> Unit raise HttpError {
  if self.closed {
    raise Io("websocket connection is closed")
  }
  let len = payload.length()
  let header_len = if len < 126 { 2 } else if len <= 65535 { 4 } else { 10 }
  let total = header_len + 4 + len
  let frame = FixedArray::make(total, b'\x00')
  frame[0] = (0x80 | opcode).to_byte()
  if len < 126 {
    frame[1] = (0x80 | len).to_byte()
  } else if len <= 65535 {
    frame[1] = (0x80 | 126).to_byte()
    frame[2] = ((len >> 8) & 0xff).to_byte()
    frame[3] = (len & 0xff).to_byte()
  } else {
    frame[1] = (0x80 | 127).to_byte()
    let len64 = len.to_uint64()
    for i in 0..<8 {
      frame[2 + i] = ((len64 >> ((7 - i) * 8)) & 0xffUL).to_byte()
    }
  }
  let mask_key = @random.uint32()
  let m0 = (mask_key & 0xffU).to_byte()
  let m1 = ((mask_key >> 8) & 0xffU).to_byte()
  let m2 = ((mask_key >> 16) & 0xffU).to_byte()
  let m3 = ((mask_key >> 24) & 0xffU).to_byte()
  frame[header_len] = m0
  frame[header_len + 1] = m1
  frame[header_len + 2] = m2
  frame[header_len + 3] = m3
  let mask : FixedArray[Byte] = [m0, m1, m2, m3]
  let data_off = header_len + 4
  for i in 0..<len {
    frame[data_off + i] = payload[i] ^ mask[i & 3]
  }
  self.transport.write_all(frame.unsafe_reinterpret_as_bytes())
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
/// 发一条文本帧（受 `timeout_ms` 写入超时保护）。
pub async fn WsConn::send_text(
  self : WsConn,
  text : String,
) -> Unit raise HttpError {
  let result : Result[Unit, HttpError]? = @async.with_timeout_opt(
    self.opts.timeout_ms,
    () => {
      async fn once() -> Result[Unit, HttpError] {
        let result = Ok(self.send_frame(0x1, @utf8.encode(text))) catch {
          e => Err(e)
        }
        rethrow_if_cancelled()
        result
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
        let result = Ok(self.send_frame(0x2, data)) catch { e => Err(e) }
        rethrow_if_cancelled()
        result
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
  if !self.closed {
    self.closed = true
    self.transport.close()
  }
}
