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
/// 连一次：TCP + （https 时）TLS 握手。超时由外层套 `connect_timeout_ms`。
async fn connect_once(
  url : HttpUrl,
  verify_tls : Bool,
) -> Transport raise HttpError {
  let tcp = @socket.Tcp::connect_to_host(url.host, port=url.port) catch {
    e => raise Connect(connect_failure_text(url, e))
  }
  if !url.is_tls() {
    return Plain(tcp)
  }
  let trust = if verify_tls {
    @tls.TrustedRoot::SystemRoot
  } else {
    NoVerification
  }
  let tls = @tls.Tls::client(tcp, host=url.host, require_shutdown=false, trust~) catch {
    e => {
      tcp.close()
      raise Tls(tls_failure_text(url, e))
    }
  }
  Secure(tls, tcp)
}

///|
/// 连到 `url` 的 host:port，连接段单独套 `connect_timeout_ms`：黑洞 IP / SYN drop /
/// 慢 DNS 会把连接阶段拖住，这时报 `ConnectTimeout` 而不是整包的 `Timeout`。
async fn connect(
  url : HttpUrl,
  verify_tls : Bool,
  connect_timeout_ms : Int32,
) -> Transport raise HttpError {
  let result : Result[Transport, HttpError]? = @async.with_timeout_opt(
    connect_timeout_ms,
    () => {
      async fn attempt() -> Result[Transport, HttpError] {
        let result = Ok(connect_once(url, verify_tls)) catch { e => Err(e) }
        rethrow_if_cancelled()
        result
      }
      attempt()
    },
  ) catch {
    e => raise Io(error_text(e))
  }
  match result {
    None => raise ConnectTimeout(connect_timeout_ms)
    Some(Ok(transport)) => transport
    Some(Err(e)) => raise e
  }
}

///|
/// 累积已读到的字节。`pump` 从连接再读一批。
priv struct Conn {
  transport : Transport
  buf : @buffer.Buffer
}

///|
/// 从传输层读一批字节直接写入 `buf[0:end]`，返回本次读到多少（0 = 对端关闭）。
async fn Transport::read_into(
  self : Transport,
  buf : FixedArray[Byte],
  end : Int32,
) -> Int32 raise HttpError {
  let view = buf.mut_view(start=0, end~)
  match self {
    Plain(tcp) => tcp.read_into(view) catch { e => raise Io(error_text(e)) }
    Secure(tls, _) => tls.read_into(view) catch { e => raise Io(error_text(e)) }
  }
}

///|
/// 读一批字节追加到 `buf`；返回本次读到多少（0 = 对端关闭）。
async fn Conn::pump(self : Conn, want : Int32) -> Int32 raise HttpError {
  let chunk = FixedArray::make(want, b'\x00')
  let n = self.transport.read_into(chunk, want)
  if n > 0 {
    self.buf.write_bytesview(chunk.unsafe_reinterpret_as_bytes()[:n])
  }
  n
}

///|
/// 读到响应头结束（`\r\n\r\n`）为止，返回 body 起始偏移。
///
/// 扫描位置只往前推（每轮从上次停下的地方接着找），不再每次从 0 重扫；
/// `max_head_bytes` 一到就断：对端一直发头不发空行时不能让内存无界涨。
async fn Conn::read_head(
  self : Conn,
  max_head_bytes : Int32,
) -> Int32 raise HttpError {
  let max_head_bytes = if max_head_bytes < 0 { 0 } else { max_head_bytes }
  let mut scanned = 0
  while true {
    let data = self.buf.to_bytes()
    // 从上次扫描位置回退 3 个字节，免得把跨批次的 `\r\n\r\n` 漏掉；
    // 必须先找 `\r\n\r\n` 再判总量超限，否则小响应头 + 大 body 同包到达时会误判。
    let from = @cmp.maximum(scanned - 3, 0)
    match find_head_end(data, from) {
      Some(body_start) => {
        if body_start - 4 > max_head_bytes {
          raise BadResponse("response head too large")
        }
        return body_start
      }
      None => ()
    }
    if data.length() > max_head_bytes + 3 {
      raise BadResponse("response head too large")
    }
    scanned = data.length()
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
fn timeline_human_bytes(n : Int32) -> String {
  if n < 1024 {
    n.to_string() + " B"
  } else {
    let tenths = (n.to_int64() * 10L + 512L) / 1024L
    (tenths / 10L).to_string() + "." + (tenths % 10L).to_string() + " KB"
  }
}

///|
fn is_redirect_status(status : Int32) -> Bool {
  status == 301 ||
  status == 302 ||
  status == 303 ||
  status == 307 ||
  status == 308
}

///|
fn same_origin(a : HttpUrl, b : HttpUrl) -> Bool {
  a.scheme == b.scheme && a.host == b.host && a.port == b.port
}

///|
fn resolve_redirect_url(
  current_url : HttpUrl,
  loc : String,
) -> HttpUrl raise HttpError {
  let next_url = current_url.resolve(loc) catch {
    UnsupportedScheme(scheme) =>
      raise UnsupportedScheme("redirect to unsupported scheme: " + scheme)
    err => raise err
  }
  if next_url.is_ws() {
    raise UnsupportedScheme(
      "redirect to unsupported scheme: " + next_url.scheme,
    )
  }
  if current_url.is_tls() && !next_url.is_tls() {
    raise UnsupportedScheme(
      "refusing HTTPS to HTTP downgrade redirect: " + next_url.to_string(),
    )
  }
  next_url
}

///|
fn redirect_request(
  current : HttpRequest,
  status : Int32,
  next_url : HttpUrl,
) -> (HttpRequest, String) {
  let preserve = status == 307 ||
    status == 308 ||
    current.verb == "GET" ||
    current.verb == "HEAD"
  let (next_verb, next_body, next_chunked, mode_label) = if preserve {
    (current.verb, current.body, current.chunked, "preserve")
  } else {
    ("GET", None, false, "GET")
  }
  let cross_origin = !same_origin(current.url, next_url)
  let next_req = HttpRequest::new(next_verb, next_url)
  for h in current.headers {
    let lower = h.name.to_lower()
    if lower == "host" ||
      lower == "content-length" ||
      lower == "transfer-encoding" {
      continue
    }
    if cross_origin &&
      (
        lower == "authorization" ||
        lower == "proxy-authorization" ||
        lower == "cookie"
      ) {
      continue
    }
    next_req.headers.push(h)
  }
  next_req.body = next_body
  next_req.chunked = next_chunked
  (next_req, mode_label)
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
  timeline : Array[TimelineEntry],
) -> (Bytes, Bool) raise HttpError {
  let limit = if limit < 0 { 0 } else { limit }
  match mode {
    Empty => (b"", false)
    Fixed(len) => {
      let target = @cmp.minimum(len, limit)
      let initial = @cmp.minimum(self.buf.length() - body_start, len)
      if initial > 0 {
        timeline.push({
          kind: Info,
          text: "[\{timeline_human_bytes(initial)} received]",
        })
      }
      while self.buf.length() - body_start < target {
        let n = self.pump(65536)
        if n == 0 {
          break
        }
        timeline.push({
          kind: Info,
          text: "[\{timeline_human_bytes(n)} received]",
        })
      }
      let data = self.buf.to_bytes().exact_view(start=body_start)
      let available = data.length()
      if available < len && available < limit {
        // 对端提前关：手上的少于 Content-Length 承诺的，且还没到我们自己的上限 ——
        // 这是被截断的响应（CL 撒谎 / 连接被切），不能当完整响应返回
        raise Io(
          "body ended early: got " +
          available.to_string() +
          " of " +
          len.to_string(),
        )
      }
      let take = @cmp.minimum(len, available)
      let truncated = take < len || len > limit
      (data[:@cmp.minimum(take, limit)].to_owned(), truncated)
    }
    UntilEof => {
      let initial = self.buf.length() - body_start
      if initial > 0 {
        timeline.push({
          kind: Info,
          text: "[\{timeline_human_bytes(initial)} received]",
        })
      }
      while self.buf.length() - body_start <= limit {
        let n = self.pump(65536)
        if n == 0 {
          break
        }
        timeline.push({
          kind: Info,
          text: "[\{timeline_human_bytes(n)} received]",
        })
      }
      let data = self.buf.to_bytes().exact_view(start=body_start)
      let truncated = data.length() > limit
      (data[:@cmp.minimum(data.length(), limit)].to_owned(), truncated)
    }
    Chunked => {
      let mut data = self.buf.to_bytes().exact_view(start=body_start)
      self.buf.reset()
      let mut pos = 0
      if data.length() > 0 {
        timeline.push({
          kind: Info,
          text: "[\{timeline_human_bytes(data.length())} received]",
        })
      }
      let out = @buffer.Buffer()
      let scratch = FixedArray::make(65536, b'\x00')
      let line = @buffer.Buffer()
      let mut raw_consumed = 0L
      let mut truncated = false
      // 0 = 读 size 行, 1 = 读块数据, 2 = 读块尾 CRLF, 3 = 读 trailer
      let mut state = 0
      let mut chunk_rem = 0
      let mut prev_byte : Byte = b'\x00'
      let mut have_prev = false
      let mut crlf_first : Byte = b'\x00'
      let mut crlf_seen = 0
      let mut trailer_bytes = 0
      let mut trailer_line_len = 0
      let mut done = false
      while !done {
        while pos < data.length() && !done {
          match state {
            0 => {
              let b = data[pos]
              pos = pos + 1
              raw_consumed = raw_consumed + 1L
              if have_prev && prev_byte == b'\r' && b == b'\n' {
                have_prev = false
                let size_raw = line.to_bytes()
                let size_line_bytes = if size_raw.length() > 0 &&
                  size_raw[size_raw.length() - 1] == b'\r' {
                  size_raw[:size_raw.length() - 1]
                } else {
                  size_raw[:]
                }
                line.reset()
                if size_line_bytes.length() > max_chunk_size_line_bytes {
                  raise BadChunked(
                    "chunk size line too long (" +
                    size_line_bytes.length().to_string() +
                    " > " +
                    max_chunk_size_line_bytes.to_string() +
                    ")",
                  )
                }
                let size_line = @utf8.decode_lossy(size_line_bytes).trim()
                let size_text = match size_line.find(";") {
                  Some(i) => size_line[:i].trim()
                  None => size_line
                }
                if size_text.is_empty() {
                  raise BadChunked("empty chunk size")
                }
                if !is_hex_digits(size_text) {
                  raise BadChunked("bad chunk size: " + size_text.to_owned())
                }
                let size = @string.parse_int(size_text, radix=16) catch {
                  _ =>
                    raise BadChunked("bad chunk size: " + size_text.to_owned())
                }
                if size < 0 {
                  raise BadChunked("bad chunk size: " + size_text.to_owned())
                }
                if size == 0 {
                  state = 3
                  trailer_bytes = 0
                  trailer_line_len = 0
                  have_prev = false
                } else if out.length() >= limit {
                  truncated = true
                  done = true
                } else {
                  chunk_rem = size
                  state = 1
                }
              } else {
                line.write_byte(b)
                prev_byte = b
                have_prev = true
                if line.length() > max_chunk_size_line_bytes + 1 {
                  raise BadChunked(
                    "chunk size line too long (" +
                    line.length().to_string() +
                    " > " +
                    max_chunk_size_line_bytes.to_string() +
                    ")",
                  )
                }
              }
            }
            1 => {
              let avail = data.length() - pos
              let room = limit - out.length()
              if room <= 0 {
                truncated = true
                done = true
              } else {
                let take = @cmp.minimum(chunk_rem, @cmp.minimum(avail, room))
                out.write_bytesview(data[pos:pos + take])
                pos = pos + take
                raw_consumed = raw_consumed + take.to_int64()
                chunk_rem = chunk_rem - take
                if chunk_rem == 0 {
                  state = 2
                  crlf_seen = 0
                } else if out.length() >= limit {
                  // 块尚未收完但输出已满 max_body_bytes：立即截断返回，不等整块到达
                  truncated = true
                  done = true
                }
              }
            }
            2 => {
              let b = data[pos]
              pos = pos + 1
              raw_consumed = raw_consumed + 1L
              if crlf_seen == 0 {
                crlf_first = b
                crlf_seen = 1
              } else {
                if crlf_first != b'\r' || b != b'\n' {
                  raise BadChunked("missing CRLF after chunk data")
                }
                state = 0
                have_prev = false
              }
            }
            _ => {
              let b = data[pos]
              pos = pos + 1
              raw_consumed = raw_consumed + 1L
              trailer_bytes = trailer_bytes + 1
              if trailer_bytes > max_trailer_bytes + 2 {
                raise BadChunked("chunked trailer too large")
              }
              if have_prev && prev_byte == b'\r' && b == b'\n' {
                have_prev = false
                if trailer_line_len == 1 {
                  // 空行 `\r\n`：trailer 结束
                  done = true
                } else {
                  trailer_line_len = 0
                }
              } else {
                prev_byte = b
                have_prev = true
                trailer_line_len = trailer_line_len + 1
              }
            }
          }
        }
        if done {
          break
        }
        let n = self.transport.read_into(scratch, scratch.length())
        if n == 0 {
          // 对端提前关了，手上的就是不完整的分块流
          raise Io(
            "chunked body ended early: got " +
            raw_consumed.to_string() +
            " bytes",
          )
        }
        timeline.push({
          kind: Info,
          text: "[\{timeline_human_bytes(n)} received]",
        })
        data = scratch.unsafe_reinterpret_as_bytes()[:n]
        pos = 0
      }
      (out.to_bytes(), truncated)
    }
  }
}

///|
let max_informational_responses : Int32 = 16

///|
/// 读响应头并写时间线（不读 body）。自动跳过 1xx 临时响应（101 除外）。
/// 返回 `(head, body 起始偏移)`。
async fn process_head(
  conn : Conn,
  opts : RequestOptions,
  timeline : Array[TimelineEntry],
) -> (ResponseHead, Int32) raise HttpError {
  let mut skipped = 0
  while true {
    let body_start = conn.read_head(opts.max_head_bytes)
    let data = conn.buf.to_bytes()
    let head = parse_head_slice(data[:body_start - 4])
    timeline.push({
      kind: Response,
      text: "\{head.http_version} \{head.status} \{head.reason}",
    })
    for h in head.headers {
      timeline.push({ kind: Response, text: "\{h.name}: \{h.value}", })
    }
    if head.status >= 100 && head.status < 200 && head.status != 101 {
      skipped = skipped + 1
      if skipped > max_informational_responses {
        raise BadResponse("too many informational (1xx) responses")
      }
      timeline.push({
        kind: Info,
        text: "Skipping informational \{head.status} response",
      })
      // 丢掉已经消费掉的 1xx 响应头，保留同包到达的后续响应字节
      let rest = data[body_start:]
      conn.buf.reset()
      if rest.length() > 0 {
        conn.buf.write_bytesview(rest)
      }
      continue
    }
    for line in framing_warnings(head) {
      timeline.push({ kind: Info, text: line, })
    }
    return (head, body_start)
  }
  abort("unreachable")
}

///|
/// 把响应头已有的字节读成 `HttpResponse`（body 已解压）。
/// `method` 用于决定 HEAD 的响应没有 body。
async fn read_response_from_head(
  conn : Conn,
  head : ResponseHead,
  body_start : Int32,
  verb : String,
  started : Int64,
  opts : RequestOptions,
  timeline : Array[TimelineEntry],
  cookies_stored : Int32,
) -> HttpResponse raise HttpError {
  let will_redirect = is_redirect_status(head.status) &&
    opts.follow_redirects &&
    header_merged(head.headers, "Location") is Some(_)
  if will_redirect {
    timeline.push({ kind: Info, text: "Ignoring the response body", })
  }
  let mode = body_mode(head, Some(verb))
  let (encoded, truncated) = conn.read_body(
    body_start,
    mode,
    opts.max_body_bytes,
    timeline,
  )
  let body = if will_redirect {
    b""
  } else {
    let encoding = header_merged(head.headers, "Content-Encoding").unwrap_or("")
    decompress_body(encoding, encoded, opts.max_body_bytes, cancelled=fn() {
      @async.is_being_cancelled()
    })
  }
  {
    status: head.status,
    reason: head.reason,
    http_version: head.http_version,
    headers: head.headers,
    body,
    elapsed_ms: @async.now() - started,
    encoded_size: encoded.length(),
    truncated,
    timeline,
    cookies_stored,
  }
}

///|
/// 时间线的开头：几条设置项（每次请求都记，方便在 TUI 里对照）。
fn options_timeline(opts : RequestOptions) -> Array[TimelineEntry] {
  [
    { kind: Info, text: "Setting validate_certificates=\{opts.verify_tls}", },
    { kind: Info, text: "Setting redirects=\{opts.follow_redirects}", },
    { kind: Info, text: "Setting timeout=\{opts.timeout_ms}ms", },
    {
      kind: Info,
      text: "Setting connect_timeout=\{opts.connect_timeout_ms}ms",
    },
    { kind: Info, text: "Setting max_body_bytes=\{opts.max_body_bytes}", },
  ]
}

///|
fn validate_request_head(req : HttpRequest) -> Unit raise HttpError {
  if !is_valid_http_method(req.verb) {
    raise InvalidMethod(req.verb)
  }
  if !is_valid_host(req.url.host) {
    raise InvalidUrl("invalid host: " + req.url.host)
  }
  for h in req.headers {
    if !is_valid_header_name(h.name) {
      raise Io("invalid request header name: " + h.name)
    }
    if has_header_ctl(h.value) {
      raise Io("invalid control character in request header: " + h.name)
    }
  }
}

///|
/// 连一次、发一次请求、读到响应头为止（不读 body，不跟重定向）。
/// 返回的连接里 `buf` 还留着 body 起始处的字节。
async fn open_once(
  req : HttpRequest,
  opts : RequestOptions,
  timeline : Array[TimelineEntry],
) -> (Conn, ResponseHead, Int32) raise HttpError {
  validate_request_head(req)
  let payload = req.to_bytes()
  timeline.push({
    kind: Request,
    text: "\{req.verb} \{req.url.request_target()}",
  })
  for h in req.headers {
    timeline.push({ kind: Request, text: "\{h.name}: \{h.value}", })
  }
  timeline.push({ kind: Info, text: "Sending request to server", })
  let transport = connect(req.url, opts.verify_tls, opts.connect_timeout_ms)
  errdefer transport.close()
  transport.write_all(payload)
  let conn : Conn = { transport, buf: Buffer(), }
  errdefer conn.transport.close()
  let (head, body_start) = process_head(conn, opts, timeline)
  (conn, head, body_start)
}

///|
/// 发送一条 HTTP 请求（支持重定向跟随与 timeline 记录）。`elapsed_ms` 是墙钟耗时，`body` 已解压。
pub async fn send(
  req : HttpRequest,
  options? : RequestOptions,
) -> HttpResponse raise HttpError {
  // `ws://` / `wss://` 是 WebSocket 地址，不能当普通 HTTP 请求发（走 `ws_connect`）
  if req.url.is_ws() {
    raise UnsupportedScheme(req.url.scheme)
  }
  let opts = options.unwrap_or(RequestOptions::default())
  let started = @async.now()
  let timeline = options_timeline(opts)
  let explicit_cookie = req.has_header("Cookie")
  let jar = opts.cookie_jar
  let result = @async.with_timeout_opt(opts.timeout_ms, () => {
    async fn inner() -> HttpResponse raise HttpError {
      let mut current_req = req
      let mut stored_total = 0
      for hop = 0; ; hop = hop + 1 {
        let now = @async.now()
        let hop_req = prepare_hop_request(
          current_req, jar, explicit_cookie, now,
        )
        let (conn, head, body_start) = open_once(hop_req, opts, timeline)
        stored_total = stored_total +
          absorb_set_cookie(head, hop_req.url, jar, timeline, now)
        defer conn.transport.close()
        let resp = read_response_from_head(
          conn,
          head,
          body_start,
          hop_req.verb,
          started,
          opts,
          timeline,
          stored_total,
        )
        rethrow_if_cancelled()
        if opts.follow_redirects && is_redirect_status(resp.status) {
          match resp.header("Location") {
            Some(loc) => {
              if hop >= opts.max_redirects {
                raise BadResponse(
                  "too many redirects (max \{opts.max_redirects})",
                )
              }
              let next_url = resolve_redirect_url(current_req.url, loc)
              let (next_req, mode_label) = redirect_request(
                current_req,
                resp.status,
                next_url,
              )
              timeline.push({
                kind: Info,
                text: "Redirect \{resp.status} -> \{next_url.to_string()} (\{mode_label})",
              })
              current_req = next_req
              continue
            }
            None => ()
          }
        }
        return resp
      }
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
