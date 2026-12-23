///|
/// 真正的网络客户端：`@socket.Tcp` 连接 + `@tls.Tls` 握手、发送请求、读响应。
///
/// 整条流程（连接 → TLS 握手 → 发完请求 → 读完响应）套一个 `with_timeout_opt`，
/// 超时抛 `HttpError::Timeout`；外层被取消时任务被取消，socket 由 `defer` 关掉。
///

///|
/// 连接对象：读完响应后统一关掉。
priv enum Transport {
  Plain(@socket.Tcp)
  Secure(@tls.Tls, @socket.Tcp)
}

///|
fn Transport::close(self : Transport) -> Unit {
  match self {
    Plain(tcp) => tcp.close()
    Secure(tls, tcp) => {
      tls.close()
      tcp.close()
    }
  }
}

///|
async fn Transport::write_all(
  self : Transport,
  data : Bytes,
) -> Unit raise HttpError {
  match self {
    Plain(tcp) => tcp.write(data) catch { e => raise Io(error_text(e)) }
    Secure(tls, _) => tls.write(data) catch { e => raise Io(error_text(e)) }
  }
}

///|
/// 连到 `url` 的 host:port。https 走 TLS（`host` 用于 SNI 与证书校验）。
async fn connect(url : HttpUrl, verify_tls : Bool) -> Transport raise HttpError {
  let tcp = @socket.Tcp::connect_to_host(url.host, port=url.port) catch {
    e => raise Connect(error_text(e))
  }
  if !url.is_tls() {
    return Plain(tcp)
  }
  let trust = if verify_tls {
    @tls.TrustedRoot::SystemRoot
  } else {
    @tls.TrustedRoot::NoVerification
  }
  let tls = @tls.Tls::client(tcp, host=url.host, require_shutdown=false, trust~) catch {
    e => {
      tcp.close()
      raise Tls(error_text(e))
    }
  }
  Secure(tls, tcp)
}

///|
/// 累积已读到的字节。`pump` 从连接再读一批。
priv struct Conn {
  transport : Transport
  buf : @buffer.Buffer
}

///|
/// 读一批字节追加到 `buf`；返回本次读到多少（0 = 对端关闭）。
async fn Conn::pump(self : Conn, want : Int32) -> Int32 raise HttpError {
  let chunk = FixedArray::make(want, b'\x00')
  let view = chunk.mut_view(start=0, end=want)
  let n = match self.transport {
    Plain(tcp) => tcp.read_into(view) catch { e => raise Io(error_text(e)) }
    Secure(tls, _) => tls.read_into(view) catch { e => raise Io(error_text(e)) }
  }
  if n > 0 {
    self.buf.write_bytesview(chunk.unsafe_reinterpret_as_bytes()[:n])
  }
  n
}

///|
/// 读到响应头结束（`\r\n\r\n`）为止，返回 body 起始偏移。
async fn Conn::read_head(self : Conn) -> Int32 raise HttpError {
  while true {
    let data = self.buf.to_bytes()
    match parse_response_head(data) {
      Some((_, body_start)) => return body_start
      None => ()
    }
    let n = self.pump(4096)
    if n == 0 {
      if data.length() == 0 {
        raise Io("connection closed before any data")
      }
      raise BadResponse("connection closed in the middle of headers")
    }
  }
  abort("unreachable")
}

///|
/// 把 body 读进来并返回 `(body 字节, 是否截断)`。
///
/// - `Fixed`：读到 `Content-Length` 那么多字节，或对端先关、或到上限
/// - `UntilEof`：一直读到对端关闭或到上限
/// - `Chunked`：增量解块，解到结尾块为止；输出到 `limit` 就不再收
///
/// 上限存在的意义：TUI 里一条 10MB 的响应不能全塞进内存。
async fn Conn::read_body(
  self : Conn,
  body_start : Int32,
  mode : BodyMode,
  limit : Int32,
) -> (Bytes, Bool) raise HttpError {
  let cap = limit + 65536
  match mode {
    Empty => (b"", false)
    Fixed(len) => {
      while self.buf.length() - body_start < len && self.buf.length() < cap {
        let n = self.pump(65536)
        if n == 0 {
          break
        }
      }
      let data = self.buf.to_bytes().exact_view(start=body_start)
      let available = data.length()
      let take = @cmp.minimum(len, available)
      let truncated = take < len || len > limit
      (data[:@cmp.minimum(take, limit)].to_owned(), truncated)
    }
    UntilEof => {
      while self.buf.length() < cap {
        let n = self.pump(65536)
        if n == 0 {
          break
        }
      }
      let data = self.buf.to_bytes().exact_view(start=body_start)
      let truncated = data.length() > limit
      (data[:@cmp.minimum(data.length(), limit)].to_owned(), truncated)
    }
    Chunked => {
      let out = @buffer.Buffer()
      let mut off = 0
      let mut truncated = false
      while true {
        let data = self.buf.to_bytes().exact_view(start=body_start)
        let (next, state, dropped) = decode_chunked_step(data, off, out, limit)
        if dropped {
          truncated = true
        }
        off = next
        match state {
          Done => break
          NeedMore => ()
        }
        if out.length() >= limit {
          truncated = true
          break
        }
        let n = self.pump(4096)
        if n == 0 {
          // 对端提前关了，手上的就是不完整的分块流
          truncated = true
          break
        }
      }
      (out.to_bytes(), truncated)
    }
  }
}

///|
/// 读出一条响应（body 已解压）。`method` 用于决定 HEAD 的响应没有 body。
async fn read_response(
  conn : Conn,
  verb : String,
  started : Int64,
  max_body : Int32,
) -> HttpResponse raise HttpError {
  let body_start = conn.read_head()
  let data = conn.buf.to_bytes()
  let head = match parse_response_head(data) {
    Some((head, _)) => head
    None => raise BadResponse("incomplete head")
  }
  let mode = body_mode(head, Some(verb))
  let (encoded, truncated) = conn.read_body(body_start, mode, max_body)
  let encoding = header_merged(head.headers, "Content-Encoding").unwrap_or("")
  let body = decompress_body(encoding, encoded, max_body)
  {
    status: head.status,
    reason: head.reason,
    http_version: head.http_version,
    headers: head.headers,
    body,
    elapsed_ms: @async.now() - started,
    encoded_size: encoded.length(),
    truncated,
  }
}

///|
/// 发送一条 HTTP 请求。`elapsed_ms` 是墙钟耗时，`body` 已解压。
pub async fn send(
  req : HttpRequest,
  options? : RequestOptions,
) -> HttpResponse raise HttpError {
  let opts = options.unwrap_or(RequestOptions::default())
  let payload = req.to_bytes()
  let started = @async.now()
  let result = @async.with_timeout_opt(opts.timeout_ms, () => {
    async fn inner() -> HttpResponse raise HttpError {
      let transport = connect(req.url, opts.verify_tls)
      defer transport.close()
      transport.write_all(payload)
      let conn : Conn = { transport, buf: @buffer.Buffer(), }
      read_response(conn, req.verb, started, opts.max_body_bytes)
    }
    Ok(inner()) catch {
      e => Err(e)
    }
  }) catch {
    e => raise Io(error_text(e))
  }
  match result {
    None => raise Timeout(opts.timeout_ms)
    Some(Ok(resp)) => resp
    Some(Err(e)) => raise e
  }
}
