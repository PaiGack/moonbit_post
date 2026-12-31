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
  /// 本次响应链写入 Cookie Jar 的条目数（未启用 jar 时为 0）
  cookies_stored : Int32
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
/// 响应头（状态行 + 头）最多允许多少字节。对端一直发头不发 `\r\n\r\n` 时，
/// 到这里就断，不让内存无界涨。
pub let max_head_bytes_default : Int32 = 64 * 1024

///|
/// chunked 的 size 行（含扩展）最长允许多少字节。超长的一行多半是注水，
/// 直接判非法而不是把它读进内存。
pub let max_chunk_size_line_bytes : Int32 = 1024

///|
/// 结尾块之后 trailer 段的总字节上限（超了就报 `BadChunked`，不让对端一直注水）。
pub let max_trailer_bytes : Int32 = 8192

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
  match find_head_end(data, 0) {
    None => None
    Some(head_end) => {
      let head = parse_head_slice(data[:head_end - 4]) catch {
        _ => return None
      }
      Some((head, head_end))
    }
  }
}

///|
fn parse_head_slice(slice : BytesView) -> ResponseHead raise HttpError {
  let head_text = @utf8.decode_lossy(slice)
  let lines = head_text.split("\r\n").map(fn(x) { x.to_owned() }).to_array()
  parse_status_and_headers(lines)
}

///|
/// 找 `\r\n\r\n`，从 `from` 起扫；命中返回**分隔符之后**的偏移（= body 起点）。
/// 找不到返回 `None`。供增量读使用：`from` 传上一轮的扫描位置，避免每次从头全扫（O(n²)）。
pub fn find_head_end(data : BytesView, from : Int32) -> Int32? {
  let n = data.length()
  let mut i = if from < 0 { 0 } else { from }
  while i + 3 < n {
    if data[i] == b'\r' &&
      data[i + 1] == b'\n' &&
      data[i + 2] == b'\r' &&
      data[i + 3] == b'\n' {
      return Some(i + 4)
    }
    i = i + 1
  }
  None
}

///|
fn is_three_digit_status(text : String) -> Bool {
  if text.length() != 3 {
    return false
  }
  for ch in text {
    if ch < '0' || ch > '9' {
      return false
    }
  }
  true
}

///|
fn is_http_version(text : String) -> Bool {
  if !text.has_prefix("HTTP/") || text.length() <= 5 {
    return false
  }
  let ver = text[5:]
  let mut has_digit = false
  for ch in ver {
    if ch >= '0' && ch <= '9' {
      has_digit = true
    } else if ch != '.' {
      return false
    }
  }
  has_digit
}

///|
fn parse_status_and_headers(
  lines : Array[String],
) -> ResponseHead raise HttpError {
  guard lines.length() > 0 else { raise BadResponse("empty response") }
  let status_line = lines[0]
  if has_header_ctl(status_line) {
    raise BadResponse("invalid control character in status line")
  }
  let parts = status_line.split(" ").map(fn(x) { x.to_owned() }).to_array()
  guard parts.length() >= 2 && is_http_version(parts[0]) else {
    raise BadResponse("bad status line: " + status_line)
  }
  guard is_three_digit_status(parts[1]) else {
    raise BadResponse("bad status code: " + parts[1])
  }
  let status = @string.parse_int(parts[1], radix=10) catch {
    _ => raise BadResponse("bad status code: " + parts[1])
  }
  guard status >= 100 else { raise BadResponse("bad status code: " + parts[1]) }
  let reason = if parts.length() > 2 { parts[2:].join(" ") } else { "" }
  {
    status,
    reason,
    http_version: parts[0],
    headers: split_header_lines(lines[1:]),
  }
}

///|
/// 是否含非法控制字符：C0（除 HTAB）与 C1/DEL 都拒绝。
/// 响应头值 / 状态短语 / 请求头值共用这一道（防止控制字符走私与终端转义注入）。
fn has_header_ctl(text : String) -> Bool {
  for ch in text {
    let code = ch.to_int()
    if code == 0x09 {
      continue
    }
    if code < 0x20 || code == 0x7f || (code >= 0x80 && code <= 0x9f) {
      return true
    }
  }
  false
}

///|
/// header 名必须是 RFC 7230 的 token（1 个以上 tchar），拒绝冒号、空格与分隔符。
fn is_valid_header_name(name : String) -> Bool {
  if name == "" {
    return false
  }
  for ch in name {
    if !@collection.is_http_method_tchar(ch) {
      return false
    }
  }
  true
}

///|
/// 响应头最多允许多少条（防对端在 `max_head_bytes` 内塞海量短头放大内存与遍历开销）。
let max_header_lines : Int32 = 1024

///|
/// 行 → header 数组：保留每一条原始项（同名多值不合入数组），
/// 需要合并时由 `header_merged` 用 `", "` 连接。
/// 拒绝裸 CR/LF/NUL、无 `:` 的非空行与空/含非法字符的 header 名（拦截响应头走私）。
fn split_header_lines(
  lines : ArrayView[String],
) -> Array[Header] raise HttpError {
  let out : Array[Header] = []
  for line in lines {
    if has_header_ctl(line) {
      raise BadResponse("invalid control character in response header")
    }
    if line == "" {
      continue
    }
    if out.length() >= max_header_lines {
      raise BadResponse("too many response headers")
    }
    match line.find(":") {
      None => raise BadResponse("bad response header line: " + line)
      Some(i) => {
        let name = line[:i].to_owned()
        let value = line[i + 1:].trim().to_owned()
        if !is_valid_header_name(name) {
          raise BadResponse("bad response header name: " + name)
        }
        out.push({ name, value, })
      }
    }
  }
  out
}

///|
priv enum TeMode {
  NoTe
  TeChunked
  TeOther
}

///|
/// 解析并严格校验 `Transfer-Encoding`（RFC 9112 §6.1 / §6.3）：
/// - `chunked` 最多出现一次，且必须位于末尾（拒绝 `chunked, gzip` / `chunked, chunked` 等）
/// - 空值直接拒（`BadResponse`）
/// - 若存在非 `chunked` 结尾的 TE（如仅 `gzip`），返回 `TeOther`（响应按 EOF 读取并忽略 CL）
fn parse_transfer_encoding(headers : Array[Header]) -> TeMode raise HttpError {
  match header_merged(headers, "Transfer-Encoding") {
    None => NoTe
    Some(te) => {
      let tokens : Array[String] = []
      for part in te.split(",") {
        let t = part.trim().to_lower()
        if t != "" {
          tokens.push(t.to_owned())
        }
      }
      if tokens.is_empty() {
        raise BadResponse("empty transfer-encoding")
      }
      let last = tokens.length() - 1
      let mut chunked_count = 0
      let mut chunked_idx = -1
      for i, tok in tokens {
        if tok == "chunked" {
          chunked_count = chunked_count + 1
          chunked_idx = i
        }
      }
      if chunked_count > 1 {
        raise BadResponse("invalid transfer-encoding: duplicate chunked")
      }
      if chunked_count == 1 && chunked_idx != last {
        raise BadResponse(
          "invalid transfer-encoding: chunked must be the final encoding",
        )
      }
      if chunked_count == 1 {
        TeChunked
      } else {
        TeOther
      }
    }
  }
}

///|
/// 按状态码 / 请求方法决定 body 分帧方式。
pub fn body_mode(
  head : ResponseHead,
  request_verb : String?,
) -> BodyMode raise HttpError {
  let verb = request_verb.unwrap_or("GET").to_upper()
  if verb == "HEAD" ||
    head.status == 204 ||
    head.status == 304 ||
    (head.status >= 100 && head.status < 200) {
    return Empty
  }
  match parse_transfer_encoding(head.headers) {
    TeChunked => return Chunked
    TeOther => return UntilEof
    NoTe => ()
  }
  match content_length_of(head.headers) {
    Some(n) => Fixed(n)
    None => UntilEof
  }
}

///|
/// 读出并校验 `Content-Length`：无 -> `None`（交给 UntilEof），有则必须**唯一且非负**。
///
/// 同名多值（含逗号分隔的合并值）不一致、负数、非数字、超 Int32 一律 `BadResponse` ——
/// 这类响应是实打实的走私 / 裁切攻击面，不再静默退回 `UntilEof`。
pub fn content_length_of(headers : Array[Header]) -> Int32? raise HttpError {
  let values = headers_named(headers, "Content-Length")
  if values.is_empty() {
    return None
  }
  let tokens : Array[String] = []
  for value in values {
    for part in value.split(",") {
      let t = part.trim()
      if t != "" {
        tokens.push(t.to_owned())
      }
    }
  }
  if tokens.is_empty() {
    raise BadResponse("empty content-length")
  }
  let mut parsed : Int64 = -1L
  let mut first = ""
  for token in tokens {
    let n = try parseContentLength(token) catch {
      BadResponse(msg) => raise BadResponse(msg)
      _ => raise BadResponse("bad content-length: " + token)
    } noraise {
      n => n
    }
    if parsed < 0L {
      parsed = n
      first = token
    } else if n != parsed {
      raise BadResponse("conflicting content-length: " + first + " vs " + token)
    }
  }
  if parsed > 2147483647L {
    raise BadResponse("content-length out of range: " + first)
  }
  Some(parsed.to_int())
}

///|
/// 严格的非负十进制整数（Int64 解析，避免极大值在 Int32 上绕回）。
fn parseContentLength(text : String) -> Int64 raise HttpError {
  let t = text.trim()
  if t.is_empty() {
    raise BadResponse("empty content-length")
  }
  let owned = t.to_owned()
  for i in 0..<t.length() {
    match t.at(i).to_char() {
      Some(c) =>
        if c < '0' || c > '9' {
          raise BadResponse("bad content-length: " + owned)
        }
      None => ()
    }
  }
  @string.parse_int64(t, radix=10) catch {
    _ => raise BadResponse("content-length out of range: " + owned)
  }
}

///|
/// 分帧方式相关的告警（写进 timeline，不打断请求）。
/// `Content-Length` 与 `Transfer-Encoding: chunked` 并存时按 RFC 7230 §3.3.3
/// 以 TE 为准，但要在时间线里留一笔，免得用户看着 CL 困惑。
pub fn framing_warnings(head : ResponseHead) -> Array[String] {
  let out : Array[String] = []
  let te = try parse_transfer_encoding(head.headers) catch {
    _ => TeOther
  } noraise {
    m => m
  }
  match te {
    TeChunked =>
      if !headers_named(head.headers, "Content-Length").is_empty() {
        out.push(
          "warning: ignoring content-length, transfer-encoding: chunked wins",
        )
      }
    TeOther =>
      if !headers_named(head.headers, "Content-Length").is_empty() {
        out.push("warning: ignoring content-length, transfer-encoding wins")
      }
    NoTe => ()
  }
  out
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
  let max = if max < 0 { 0 } else { max }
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
      if n - off > max_chunk_size_line_bytes {
        raise BadChunked(
          "chunk size line too long (" +
          (n - off).to_string() +
          " > " +
          max_chunk_size_line_bytes.to_string() +
          ")",
        )
      }
      return (off, NeedMore, truncated)
    }
    let line_len = line_end - off
    if line_len > max_chunk_size_line_bytes {
      raise BadChunked(
        "chunk size line too long (" +
        line_len.to_string() +
        " > " +
        max_chunk_size_line_bytes.to_string() +
        ")",
      )
    }
    let size_line = @utf8.decode_lossy(data[off:line_end]).trim()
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
    // 用 Int64 比：`size` 可以是 0x7fffffff，`next + size + 2` 会在 Int32 上绕回
    let chunk_end = next.to_int64() + size.to_int64() + 2L
    if chunk_end > n.to_int64() {
      return (off, NeedMore, truncated)
    }
    // 块数据后必须紧跟 CRLF（RFC 7230 §4.1），否则说明块长度与实际内容对不上
    if data[next + size] != b'\r' || data[next + size + 1] != b'\n' {
      raise BadChunked("missing CRLF after chunk data")
    }
    // `size` 已确认不超过剩余长度（chunk_end <= n），这里的加法在 Int32 内安全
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
fn is_hex_digits(text : StringView) -> Bool {
  for ch in text {
    let digit = ch >= '0' && ch <= '9'
    let lower = ch >= 'a' && ch <= 'f'
    let upper = ch >= 'A' && ch <= 'F'
    if !(digit || lower || upper) {
      return false
    }
  }
  true
}

///|
/// `0\r\n` 之后的 trailer 段：逐行找，直到遇到空行；返回空行之后的位置。
fn find_trailer_end(data : BytesView, start : Int32) -> Int32? raise HttpError {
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
      if n - start > max_trailer_bytes {
        raise BadChunked("chunked trailer too large")
      }
      return None
    }
    if line_end == pos {
      return Some(line_end + 2)
    }
    pos = line_end + 2
    if pos - start > max_trailer_bytes {
      raise BadChunked("chunked trailer too large")
    }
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
/// 解压失败文案：超上限 / 取消单独说清楚（gzip bomb 时用户能一眼看出是被限额挡住的）。
fn decompress_error_text(err : Error, max : Int32) -> String {
  let text = Show::to_string(err)
  if text.contains("OutputLimitExceeded") {
    "decompressed body exceeds max_body_bytes (" + max.to_string() + ")"
  } else if text.contains("Cancelled") {
    "decompression cancelled"
  } else {
    text
  }
}

///|
/// 按 `Content-Encoding` 解压。支持 `gzip`、`deflate`（先按 zlib 包装解，
/// 失败再按裸 deflate 试）、`identity` 与未知编码（原样返回）。
/// 传入 `cancelled` 回调时，解压循环会响应取消信号（防大包/gzip bomb 阻塞）。
pub fn decompress_body(
  encoding : String,
  data : Bytes,
  max : Int32,
  cancelled? : () -> Bool,
) -> Bytes raise HttpError {
  if data.is_empty() {
    return b""
  }
  match cancelled {
    Some(check) if check() => raise Decompress("decompression cancelled")
    _ => ()
  }
  let enc = encoding.trim().to_lower()
  if enc == "" || enc == "identity" {
    return data
  }
  if enc == "gzip" || enc == "x-gzip" {
    return @gzip.decompress(data, max_output_bytes=max, cancelled?) catch {
      e => raise Decompress(decompress_error_text(e, max))
    }
  }
  if enc == "deflate" {
    let zlib_result : Result[Bytes, Error] = Ok(
      @zlib.decompress(data, max_output_bytes=max, cancelled?),
    ) catch {
      e => Err(e)
    }
    match zlib_result {
      Ok(bytes) => return bytes
      Err(e) => {
        let msg = Show::to_string(e)
        // zlib 包装解压超过输出上限或被取消时直接报错，不要丢弃错误再拿原数据试裸 deflate
        if msg.contains("OutputLimitExceeded") || msg.contains("Cancelled") {
          raise Decompress(decompress_error_text(e, max))
        }
      }
    }
    return @flate.inflate_exact(data, max_output_bytes=max, cancelled?) catch {
      e => raise Decompress(decompress_error_text(e, max))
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
  max_head_bytes~ : Int32 = max_head_bytes_default,
) -> HttpResponse raise HttpError {
  let head_end = match find_head_end(data, 0) {
    Some(end) => end
    None => {
      if data.length() > max_head_bytes {
        raise BadResponse("response head too large")
      }
      raise BadResponse("incomplete head")
    }
  }
  if head_end - 4 > max_head_bytes {
    raise BadResponse("response head too large")
  }
  let (head, body_start) = match parse_response_head(data) {
    Some(pair) => pair
    None => raise BadResponse("bad response head")
  }
  let mode = body_mode(head, request_verb)
  let body_data = data[body_start:]
  let (encoded, truncated) = extract_body(mode, body_data, max_body_bytes)
  let encoding = header_merged(head.headers, "Content-Encoding").unwrap_or("")
  let body = decompress_body(encoding, encoded, max_body_bytes)
  let timeline : Array[TimelineEntry] = []
  for line in framing_warnings(head) {
    timeline.push({ kind: Info, text: line, })
  }
  {
    status: head.status,
    reason: head.reason,
    http_version: head.http_version,
    headers: head.headers,
    body,
    elapsed_ms: 0L,
    encoded_size: encoded.length(),
    truncated,
    timeline,
    cookies_stored: 0,
  }
}
