///|
/// SSE（`text/event-stream`）解析：纯函数 + 增量状态，不碰 IO。
///
/// 规则按 WHATWG event stream 规范：
/// - 行以 `\r\n` / `\n` / `\r` 结尾（跨批次的 `\r\n` 也吃得下）
/// - 行首 `:` 是注释（心跳）直接忽略；`field: value` 里 value 前的**一个**空格丢掉
/// - `data` 多行按 `\n` 拼；空行派发一个事件；`data` 空的事件不派发
/// - `id` / `retry` 记在事件上展示用，**不**自动重连（第一版只展示，不续传）
/// - 首行前的 BOM 自动剥掉
///
/// 两个上限（防止对端注水把内存吃光）：单行字节数、单事件 `data` 累计字节数，
/// 超了抛 `BadResponse`。

///|
/// 一个 SSE 事件。
#derive(Eq, Debug)
pub(all) struct SseEvent {
  /// `event:` 字段；`None` 表示默认的 `message`
  event : String?
  /// `data:` 各行按 `\n` 拼起来的内容
  data : String
  /// `id:` 字段（流里最后一次设置的值，跨事件保留）
  id : String?
  /// `retry:` 字段（毫秒）
  retry : Int32?
}

///|
/// 事件名：没有 `event:` 字段（或空串）时按规范算 `message`。
pub fn SseEvent::event_name(self : SseEvent) -> String {
  match self.event {
    Some(name) if name != "" => name
    _ => "message"
  }
}

///|
/// 单行（一条 field 行）最长允许多少字节。
pub let max_sse_line_bytes : Int32 = 256 * 1024

///|
/// 单个事件的 `data` 累计最长允许多少字节。
pub let max_sse_event_bytes : Int32 = 4 * 1024 * 1024

///|
/// 增量解析器：`feed` 喂任意切分的字节块，返回这一块里派发出来的事件。
#warnings("-pub_struct_all_private")
pub struct SseParser {
  priv line : @buffer.Buffer
  priv data : Array[String]
  priv mut data_bytes : Int32
  priv mut event : String?
  priv mut id : String?
  priv mut retry : Int32?
  /// 还没读过第一行（首行的 BOM 要剥）
  priv mut first_line : Bool
  /// 上一块结尾是 `\r`：下一块开头的 `\n` 属于同一个换行，要吃掉
  priv mut pending_cr : Bool
}

///|
pub fn SseParser::new() -> SseParser {
  {
    line: Buffer(),
    data: [],
    data_bytes: 0,
    event: None,
    id: None,
    retry: None,
    first_line: true,
    pending_cr: false,
  }
}

///|
/// 喂一块字节，返回这一块里派发出来的事件（可能是空数组）。
pub fn SseParser::feed(
  self : SseParser,
  bytes : BytesView,
) -> Array[SseEvent] raise HttpError {
  let out : Array[SseEvent] = []
  for i = 0; i < bytes.length(); i = i + 1 {
    let b = bytes[i]
    if self.pending_cr {
      self.pending_cr = false
      if b == b'\n' {
        continue
      }
    }
    if b == b'\r' {
      self.handle_line(out)
      self.pending_cr = true
    } else if b == b'\n' {
      self.handle_line(out)
    } else {
      self.line.write_byte(b)
      if self.line.length() > max_sse_line_bytes {
        raise BadResponse("sse line too long (> \{max_sse_line_bytes} bytes)")
      }
    }
  }
  out
}

///|
/// 流到 EOF：把没换行的尾行也当一行处理，并补发还没等到空行的事件
/// （规范里这种残事件是丢掉的，这里按「宁滥勿缺」补一次，省得对端忘了结尾空行）。
pub fn SseParser::finish(self : SseParser) -> Array[SseEvent] raise HttpError {
  let out : Array[SseEvent] = []
  if self.line.length() > 0 {
    self.handle_line(out)
  }
  self.dispatch(out)
  out
}

///|
fn SseParser::handle_line(
  self : SseParser,
  out : Array[SseEvent],
) -> Unit raise HttpError {
  let raw = @utf8.decode_lossy(self.line.to_bytes())
  self.line.reset()
  let line = if self.first_line {
    self.first_line = false
    strip_bom(raw)
  } else {
    raw
  }
  if line == "" {
    self.dispatch(out)
    return
  }
  if line.has_prefix(":") {
    // 注释行（心跳）
    return
  }
  let (field, value) = match line.find(":") {
    Some(i) => {
      let v = line[i + 1:].to_owned()
      let trimmed = if v.has_prefix(" ") { v[1:].to_owned() } else { v }
      (line[:i].to_owned(), trimmed)
    }
    None => (line, "")
  }
  match field {
    "event" => self.event = Some(value)
    "data" => {
      let sep = if self.data.is_empty() { 0 } else { 1 }
      // 上限按 UTF-8 字节计（与单行上限同口径），不能用 String::length()（字符数）
      self.data_bytes = self.data_bytes + @utf8.encode(value).length() + sep
      if self.data_bytes > max_sse_event_bytes {
        raise BadResponse(
          "sse event data too large (> \{max_sse_event_bytes} bytes)",
        )
      }
      self.data.push(value)
    }
    "id" =>
      // 含 NUL 的 id 按规范忽略
      if !contains_nul(value) {
        self.id = Some(value)
      }
    "retry" =>
      match parse_retry(value) {
        Some(ms) => self.retry = Some(ms)
        None => ()
      }
    _ => ()
  }
}

///|
fn SseParser::dispatch(self : SseParser, out : Array[SseEvent]) -> Unit {
  if self.data.is_empty() {
    // 空行但没攒到 data：只把事件名清掉，id / retry 保留
    self.event = None
    return
  }
  let data = if self.data.length() == 1 {
    self.data[0]
  } else {
    self.data.join("\n")
  }
  out.push({ event: self.event, data, id: self.id, retry: self.retry, })
  self.data.clear()
  self.data_bytes = 0
  self.event = None
}

///|
fn strip_bom(text : String) -> String {
  if text.has_prefix("\u{feff}") {
    text[1:].to_owned()
  } else {
    text
  }
}

///|
fn contains_nul(text : String) -> Bool {
  for ch in text {
    if ch == '\u{0}' {
      return true
    }
  }
  false
}

///|
/// `retry:` 只认纯数字（规范：非全数字忽略）。
fn parse_retry(text : String) -> Int32? {
  let t = text.trim()
  if t.is_empty() {
    return None
  }
  for i = 0; i < t.length(); i = i + 1 {
    match t.at(i).to_char() {
      Some(c) => if c < '0' || c > '9' { return None }
      None => return None
    }
  }
  try @string.parse_int(t, radix=10) catch {
    _ => None
  } noraise {
    ms => if ms < 0 { None } else { Some(ms) }
  }
}
