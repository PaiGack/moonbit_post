///|
/// 响应：状态行 / header / body 的解析与解压。
///
/// 这里全是纯函数（不碰 IO），单测直接喂手工构造的字节流；
/// `client.mbt` 负责把 socket 上的字节读出来再交给这里。
///
/// body 三种分帧模式都覆盖：`Content-Length`、`Transfer-Encoding: chunked`、
/// 读到 EOF（HTTP/1.0 或 `Connection: close`）。
/// `Content-Encoding` 覆盖 `gzip` 与 `deflate`（zlib 包装 / 裸 deflate 都试）。

///|

///|
/// HTTP 请求/响应时间线条目类型。
#derive(Eq, Debug)
pub(all) enum TimelineKind {
  Info
  Request
  Response
}

///|
/// HTTP 请求/响应时间线单条记录。
#derive(Eq, Debug)
pub(all) struct TimelineEntry {
  kind : TimelineKind
  text : String
}

///|
pub fn TimelineEntry::to_string(self : TimelineEntry) -> String {
  let prefix = match self.kind {
    Info => "*"
    Request => ">"
    Response => "<"
  }
  prefix + " " + self.text
}

///|
pub struct HttpResponse {
  status : Int32
  reason : String
  http_version : String
  /// 原始头列表（同名多值各占一条，保持出现顺序）；要合并值用 `header()`
  headers : Array[Header]
  /// 解压后的 body
  body : Bytes
  /// 从发起连接到读完全部响应用的毫秒数
  elapsed_ms : Int64
  /// 读取时实际收到的 body 字节数（解压 / 截断前）
  encoded_size : Int32
  /// body 超过 `max_body_bytes` 被截断
  truncated : Bool
  /// 请求/响应过程时间线（含设置、请求头、响应头、接收字节、重定向）
  timeline : Array[TimelineEntry]
}

///|
/// 解析出来的响应头（body 另行处理）。
pub struct ResponseHead {
  status : Int32
  reason : String
  http_version : String
  headers : Array[Header]
}

///|
/// 响应体分帧方式。
pub enum BodyMode {
  /// `Content-Length: n`
  Fixed(Int32)
  /// `Transfer-Encoding: chunked`
  Chunked
  /// 没有长度信息，读到 EOF
  UntilEof
  /// 状态码 / 方法规定没有 body（1xx / 204 / 304、HEAD 的响应）
  Empty
}

///|
pub fn HttpResponse::header(self : HttpResponse, name : String) -> String? {
  header_merged(self.headers, name)
}

///|
pub fn HttpResponse::headers_all(
  self : HttpResponse,
  name : String,
) -> Array[String] {
  headers_named(self.headers, name)
}

///|
/// `Content-Type` 去掉参数部分并小写。
pub fn HttpResponse::content_type(self : HttpResponse) -> String {
  match self.header("Content-Type") {
    None => ""
    Some(v) => {
      let stripped = match v.find(";") {
        Some(i) => v[:i].trim()
        None => v.trim()[:]
      }
      stripped.to_lower().to_owned()
    }
  }
}

///|
/// body 按 UTF-8 解读（坏字节替换成 U+FFFD）。
pub fn HttpResponse::text(self : HttpResponse) -> String {
  @utf8.decode_lossy(self.body)
}

///|
pub fn HttpResponse::is_success(self : HttpResponse) -> Bool {
  self.status >= 200 && self.status < 300
}

///|
pub fn HttpResponse::is_redirect(self : HttpResponse) -> Bool {
  self.status >= 300 && self.status < 400
}

///|
/// 十六进制 dump：前 `limit` 字节，每行 16 字节 `offset  00 01 ...  ascii`。
pub fn hex_dump(data : Bytes, limit : Int32) -> String {
  let out = StringBuilder()
  let n = @cmp.minimum(limit, data.length())
  let digits = "0123456789abcdef"
  for offset = 0; offset < n; offset = offset + 16 {
    for shift in [12, 8, 4, 0] {
      out.write_char(digits.at((offset >> shift) & 0xF).to_char().unwrap())
    }
    out.write_char(' ')
    out.write_char(' ')
    for i = 0; i < 16; i = i + 1 {
      if offset + i < n {
        let b = data[offset + i].to_int()
        out.write_char(digits.at((b >> 4) & 0xF).to_char().unwrap())
        out.write_char(digits.at(b & 0xF).to_char().unwrap())
      } else {
        out.write_char(' ')
        out.write_char(' ')
      }
      out.write_char(' ')
    }
    out.write_char(' ')
    for i = 0; i < 16; i = i + 1 {
      if offset + i < n {
        let b = data[offset + i].to_int()
        if b >= 32 && b < 127 {
          out.write_char(b.to_char().unwrap())
        } else {
          out.write_char('.')
        }
      }
    }
    out.write_char('\n')
  }
  out.to_string()
}

///|
/// 头部解析：`\\r\\n\\r\\n` 之前是状态行 + 头。
/// 返回 `(ResponseHead, body 起始偏移)`；找不到分隔符返回 `None`（数据还没收齐）。
pub fn parse_response_head(data : Bytes) -> (ResponseHead, Int32)? {
  let n = data.length()
  for i in 0..<n {
    if data[i] == b'\r' &&
      i + 3 < n &&
      data[i + 1] == b'\n' &&
      data[i + 2] == b'\r' &&
      data[i + 3] == b'\n' {
      let head_text = @utf8.decode_lossy(data[:i])
      let lines = head_text.split("\r\n").map(fn(x) { x.to_owned() }).to_array()
      let head = parse_status_and_headers(lines) catch { _ => return None }
      return Some((head, i + 4))
    }
  }
  None
}

///|
fn parse_status_and_headers(
  lines : Array[String],
) -> ResponseHead raise HttpError {
  guard lines.length() > 0 else { raise BadResponse("empty response") }
  let status_line = lines[0]
  guard status_line.has_prefix("HTTP/") else {
    raise BadResponse("bad status line: " + status_line)
  }
  let parts = status_line.split(" ").map(fn(x) { x.to_owned() }).to_array()
  guard parts.length() >= 2 else {
    raise BadResponse("bad status line: " + status_line)
  }
  let status = @string.parse_int(parts[1], radix=10) catch {
    _ => raise BadResponse("bad status code: " + parts[1])
  }
  let reason = if parts.length() > 2 { parts[2:].join(" ") } else { "" }
  {
    status,
    reason,
    http_version: parts[0],
    headers: split_header_lines(lines[1:]),
  }
}

///|
/// 行 → header 数组：保留每一条原始项（同名多值不合入数组），
/// 需要合并时由 `header_merged` 用 `", "` 连接。
fn split_header_lines(lines : ArrayView[String]) -> Array[Header] {
  let out : Array[Header] = []
  for line in lines {
    match line.find(":") {
      None => ()
      Some(i) => {
        let name = line[:i].trim().to_owned()
        let value = line[i + 1:].trim().to_owned()
        if name == "" {
          continue
        }
        out.push({ name, value, })
      }
    }
  }
  out
}

///|
/// 按状态码 / 请求方法决定 body 分帧方式。
pub fn body_mode(head : ResponseHead, request_verb : String?) -> BodyMode {
  let verb = request_verb.unwrap_or("GET").to_upper()
  if verb == "HEAD" ||
    head.status == 204 ||
    head.status == 304 ||
    (head.status >= 100 && head.status < 200) {
    return Empty
  }
  match header_merged(head.headers, "Transfer-Encoding") {
    Some(te) => if te.to_lower().contains("chunked") { return Chunked }
    None => ()
  }
  match header_merged(head.headers, "Content-Length") {
    Some(cl) =>
      match parseIntStrict(cl) {
        Some(n) => return Fixed(n)
        None => ()
      }
    None => ()
  }
  UntilEof
}

///|
/// 严格的非负十进制整数解析（不接受前后空格以外的垃圾）。
fn parseIntStrict(text : String) -> Int32? {
  let t = text.trim()
  if t.is_empty() {
    return None
  }
  let r = @string.parse_int(t, radix=10) catch { _ => -1 }
  if r < 0 {
    None
  } else {
    Some(r)
  }
}

///|
/// 从 `data` 里切出 body 的编码字节。
///
/// 返回 `(body 编码字节, 是否截断)`。`max` 限制的是「读进来的编码字节数」，
/// 这样大的响应体不会把内存吃光。
pub fn extract_body(
  mode : BodyMode,
  data : BytesView,
  max : Int32,
) -> (Bytes, Bool) raise HttpError {
  match mode {
    Empty => (b"", false)
    Fixed(len) => {
      let available = data.length()
      let take = @cmp.minimum(len, available)
      let truncated = take < len || len > max
      let keep = @cmp.minimum(take, max)
      (data[:keep].to_owned(), truncated)
    }
    UntilEof => {
      let truncated = data.length() > max
      let keep = @cmp.minimum(data.length(), max)
      (data[:keep].to_owned(), truncated)
    }
    Chunked => decode_chunked_bytes(data, max)
  }
}

///|
/// chunked 增量解码的状态。
pub enum ChunkState {
  /// 数据还不够，等更多字节
  NeedMore
  /// 遇到结尾块（`0\r\n` + trailer），流结束
  Done
}

///|
/// 从 `data[offset:]` 里尽可能多地把「完整的块」解出来写进 `out`。
/// 写到 `out.length() == max` 后就不再写（只推进偏移），第三项返回是否丢过数据。
///
/// 返回 `(新偏移, 状态, 是否截断)`。不完整的块留在原处，调用方接着补字节。
pub fn decode_chunked_step(
  data : BytesView,
  offset : Int32,
  out : @buffer.Buffer,
  max : Int32,
) -> (Int32, ChunkState, Bool) raise HttpError {
  let n = data.length()
  let mut off = offset
  let mut truncated = false
  while true {
    // 找 size 行的 CRLF
    let mut line_end = -1
    for i = off; i + 1 < n; i = i + 1 {
      if data[i] == b'\r' && data[i + 1] == b'\n' {
        line_end = i
        break
      }
    }
    if line_end < 0 {
      return (off, NeedMore, truncated)
    }
    let size_line = @utf8.decode_lossy(data[off:line_end]).trim()
    let size_text = match size_line.find(";") {
      Some(i) => size_line[:i].trim()
      None => size_line
    }
    if size_text.is_empty() {
      raise BadChunked("empty chunk size")
    }
    let size = @string.parse_int(size_text, radix=16) catch {
      _ => raise BadChunked("bad chunk size: " + size_text.to_owned())
    }
    if size < 0 {
      raise BadChunked("bad chunk size: " + size_text.to_owned())
    }
    let next = line_end + 2
    if size == 0 {
      // 结尾块：后面是若干 trailer 行，最后是一行空行（`\r\n`）
      match find_trailer_end(data, next) {
        None => return (off, NeedMore, truncated)
        Some(end) => return (end, Done, truncated)
      }
    }
    if next + size + 2 > n {
      return (off, NeedMore, truncated)
    }
    let chunk = data[next:next + size]
    let room = max - out.length()
    if room <= 0 {
      truncated = true
    } else if chunk.length() > room {
      out.write_bytesview(chunk[:room])
      truncated = true
    } else {
      out.write_bytesview(chunk)
    }
    off = next + size + 2
  }
  (off, NeedMore, truncated)
}

///|
/// `0\r\n` 之后的 trailer 段：逐行找，直到遇到空行；返回空行之后的位置。
fn find_trailer_end(data : BytesView, start : Int32) -> Int32? {
  let n = data.length()
  let mut pos = start
  while pos + 1 < n {
    let mut line_end = -1
    for i = pos; i + 1 < n; i = i + 1 {
      if data[i] == b'\r' && data[i + 1] == b'\n' {
        line_end = i
        break
      }
    }
    if line_end < 0 {
      return None
    }
    if line_end == pos {
      return Some(line_end + 2)
    }
    pos = line_end + 2
  }
  None
}

///|
/// 一次解完整个 chunked body（单测 / 已有完整字节流时用）。
/// 数据不完整或格式不对抛 `BadChunked`。
pub fn decode_chunked_bytes(
  data : BytesView,
  max : Int32,
) -> (Bytes, Bool) raise HttpError {
  let out = @buffer.Buffer()
  let mut off = 0
  let mut truncated = false
  while true {
    let (next, state, dropped) = decode_chunked_step(data, off, out, max)
    if dropped {
      truncated = true
    }
    off = next
    match state {
      Done => break
      NeedMore => raise BadChunked("chunked body truncated")
    }
  }
  (out.to_bytes(), truncated)
}

///|
/// 按 `Content-Encoding` 解压。支持 `gzip`、`deflate`（先按 zlib 包装解，
/// 失败再按裸 deflate 试）、`identity` 与未知编码（原样返回）。
pub fn decompress_body(
  encoding : String,
  data : Bytes,
  max : Int32,
) -> Bytes raise HttpError {
  let enc = encoding.trim().to_lower()
  if enc == "" || enc == "identity" {
    return data
  }
  if enc == "gzip" || enc == "x-gzip" {
    return @gzip.decompress(data, max_output_bytes=max) catch {
      e => raise Decompress(Show::to_string(e))
    }
  }
  if enc == "deflate" {
    let zlib_result = Ok(@zlib.decompress(data, max_output_bytes=max)) catch {
      _ => Err(())
    }
    match zlib_result {
      Ok(bytes) => return bytes
      Err(_) => ()
    }
    return @flate.inflate_exact(data, max_output_bytes=max) catch {
      e => raise Decompress(Show::to_string(e))
    }
  }
  // 未知编码：原样返回
  data
}

///|
/// 纯字节流入口：从一个完整响应（状态行 + 头 + body）解析出 `HttpResponse`。
/// 单测走这里；真实网络路径走 `client.mbt`。
pub fn parse_response_bytes(
  data : Bytes,
  request_verb~ : String? = None,
  max_body_bytes~ : Int32 = 4 * 1024 * 1024,
) -> HttpResponse raise HttpError {
  guard parse_response_head(data) is Some((head, body_start)) else {
    raise BadResponse("incomplete head")
  }
  let mode = body_mode(head, request_verb)
  let body_data = data[body_start:]
  let (encoded, truncated) = extract_body(mode, body_data, max_body_bytes)
  let encoding = header_merged(head.headers, "Content-Encoding").unwrap_or("")
  let body = decompress_body(encoding, encoded, max_body_bytes)
  {
    status: head.status,
    reason: head.reason,
    http_version: head.http_version,
    headers: head.headers,
    body,
    elapsed_ms: 0L,
    encoded_size: encoded.length(),
    truncated,
    timeline: [],
  }
}
