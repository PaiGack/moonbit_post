///|
/// 请求历史（History）纯逻辑模型：每条记录、单请求历史文件与结果分类。
///
/// 这一层只依赖 core：JSON 编解码、严格校验与稳定排序；不做文件 IO。

///|
/// 历史文件版本（只接受 1）。
pub let history_version : Int32 = 1

///|
/// 单请求最多保留的记录条数。
pub let max_history_entries : Int32 = 50

///|
/// 单条记录序列化后的硬上限（字节）。
pub let max_history_entry_bytes : Int32 = 64 * 1024

///|
/// 单请求历史文件写出体积上限（字节）。
pub let max_history_file_bytes : Int64 = 1024L * 1024L

///|
/// 读取历史文件允许的最大体积（字节）；超过按损坏文件处理。
pub let max_history_read_bytes : Int64 = 2L * 1024L * 1024L

///|
/// 全局历史目录最多保留的合法历史文件数。
pub let max_history_files : Int32 = 500

///|
/// 全局历史目录总大小上限（字节）。
pub let max_history_total_bytes : Int64 = 32L * 1024L * 1024L

///|
/// 历史文件里的一个响应头条目。
#derive(Eq, Debug)
pub(all) struct HistoryHeader {
  name : String
  value : String
}

///|
pub fn HistoryHeader::new(name : String, value : String) -> HistoryHeader {
  { name, value, }
}

///|
/// 结果徽标分类，由 `error` / `status` 派生，不写进 JSON。
#derive(Eq, Debug)
pub(all) enum HistoryResult {
  Ok
  Fail
  Err
}

///|
pub fn HistoryResult::badge(self : HistoryResult) -> String {
  match self {
    Ok => "OK"
    Fail => "FAIL"
    Err => "ERR"
  }
}

///|
/// 一条发送历史记录。
#derive(Eq, Debug)
pub(all) struct HistoryEntry {
  /// 发送序号（同一历史文件内唯一；旧历史文件缺失时回退为 `""`）。
  send_id : String
  timestamp_ms : Int64
  request_name : String
  http_method : String
  url : String
  environment : String?
  status : Int32?
  reason : String?
  elapsed_ms : Int32
  error : String?
  headers : Array[HistoryHeader]
  body_preview : String?
  body_truncated : Bool
  stream : String?
  event_count : Int32?
  ending : String?
}

///|
pub fn HistoryEntry::new(
  timestamp_ms : Int64,
  request_name : String,
  http_method : String,
  url : String,
  elapsed_ms : Int32,
) -> HistoryEntry {
  {
    send_id: "",
    timestamp_ms,
    request_name,
    http_method,
    url,
    environment: None,
    status: None,
    reason: None,
    elapsed_ms,
    error: None,
    headers: [],
    body_preview: None,
    body_truncated: false,
    stream: None,
    event_count: None,
    ending: None,
  }
}

///|
/// 结果分类（纯函数，不写盘）：`error` 优先，其次看 HTTP 4xx/5xx；
/// `status == null && error == null` 的兜底按 `ERR`。
pub fn HistoryEntry::outcome(self : HistoryEntry) -> HistoryResult {
  match self.error {
    Some(_) => Err
    None =>
      match self.status {
        Some(code) if code >= 400 && code <= 599 => Fail
        Some(_) => Ok
        None => Err
      }
  }
}

///|
/// 单请求历史文件。
#derive(Eq, Debug)
pub(all) struct HistoryFile {
  request_id : String
  entries : Array[HistoryEntry]
}

///|
pub fn HistoryFile::new(request_id : String) -> HistoryFile {
  { request_id, entries: [], }
}

///|
pub fn HistoryFile::from_entries(
  request_id : String,
  entries : Array[HistoryEntry],
) -> HistoryFile {
  { request_id, entries, }
}

///|
fn optional_string_json(value : String?) -> Json {
  match value {
    Some(text) => Json::string(text)
    None => Json::null()
  }
}

///|
fn optional_int_json(value : Int32?) -> Json {
  match value {
    Some(n) => Json::number(n.to_double())
    None => Json::null()
  }
}

///|
fn history_entry_to_json(entry : HistoryEntry) -> Json {
  let headers : Array[Json] = []
  for header in entry.headers {
    headers.push(
      Json::object(
        Map([
          ("name", Json::string(header.name)),
          ("value", Json::string(header.value)),
        ]),
      ),
    )
  }
  Json::object(
    Map([
      ("send_id", Json::string(entry.send_id)),
      ("timestamp_ms", Json::number(entry.timestamp_ms.to_double())),
      ("request_name", Json::string(entry.request_name)),
      ("method", Json::string(entry.http_method)),
      ("url", Json::string(entry.url)),
      ("environment", optional_string_json(entry.environment)),
      ("status", optional_int_json(entry.status)),
      ("reason", optional_string_json(entry.reason)),
      ("elapsed_ms", Json::number(entry.elapsed_ms.to_double())),
      ("error", optional_string_json(entry.error)),
      ("headers", Json::array(headers)),
      ("body_preview", optional_string_json(entry.body_preview)),
      ("body_truncated", Json::boolean(entry.body_truncated)),
      ("stream", optional_string_json(entry.stream)),
      ("event_count", optional_int_json(entry.event_count)),
      ("ending", optional_string_json(entry.ending)),
    ]),
  )
}

///|
pub fn HistoryEntry::to_json(self : HistoryEntry) -> Json {
  history_entry_to_json(self)
}

///|
pub fn HistoryFile::to_json(self : HistoryFile) -> Json {
  Json::object(
    Map([
      ("version", Json::number(history_version.to_double())),
      ("request_id", Json::string(self.request_id)),
      (
        "entries",
        Json::array(
          self.entries.map(fn(entry) { history_entry_to_json(entry) }),
        ),
      ),
    ]),
  )
}

///|
/// 写盘用的文本（缩进 2 + 末尾换行）。
pub fn HistoryFile::to_text(self : HistoryFile) -> String {
  self.to_json().stringify(indent=2) + "\n"
}

///|
/// 历史文件解析 / 校验错误。
pub suberror HistoryError {
  InvalidHistory(String)
}

///|
impl Show for HistoryError with fn to_string(self) {
  match self {
    InvalidHistory(message) => message
  }
}

///|
/// 历史错误的文本化入口（跨包不直接调 Show::to_string）。
pub fn history_error_text(err : HistoryError) -> String {
  match err {
    InvalidHistory(message) => message
  }
}

///|
fn history_object(json : Json) -> Map[String, Json] raise HistoryError {
  match json {
    Object(m) => m
    _ => raise InvalidHistory("root must be an object")
  }
}

///|
fn history_required_string(
  m : Map[String, Json],
  key : String,
) -> String raise HistoryError {
  match m.get(key) {
    Some(String(s)) => s
    Some(_) => raise InvalidHistory("field `\{key}` must be a string")
    None => raise InvalidHistory("missing required field `\{key}`")
  }
}

///|
fn history_optional_string(
  m : Map[String, Json],
  key : String,
) -> String? raise HistoryError {
  match m.get(key) {
    None | Some(Null) => None
    Some(String(s)) => Some(s)
    Some(_) => raise InvalidHistory("field `\{key}` must be a string or null")
  }
}

///|
fn history_required_bool(
  m : Map[String, Json],
  key : String,
) -> Bool raise HistoryError {
  match m.get(key) {
    Some(True) => true
    Some(False) => false
    Some(_) => raise InvalidHistory("field `\{key}` must be a boolean")
    None => raise InvalidHistory("missing required field `\{key}`")
  }
}

///|
fn history_integer_number(
  d : Double,
  key : String,
) -> Double raise HistoryError {
  if d.is_nan() || d.is_inf() || d != d.floor() {
    raise InvalidHistory("field `\{key}` must be an integer")
  }
  d
}

///|
fn history_required_int64(
  m : Map[String, Json],
  key : String,
) -> Int64 raise HistoryError {
  match m.get(key) {
    Some(Number(d, ..)) => history_integer_number(d, key).to_int64()
    Some(_) => raise InvalidHistory("field `\{key}` must be a number")
    None => raise InvalidHistory("missing required field `\{key}`")
  }
}

///|
fn history_required_int32(
  m : Map[String, Json],
  key : String,
) -> Int32 raise HistoryError {
  match m.get(key) {
    Some(Number(d, ..)) => {
      let checked = history_integer_number(d, key)
      if checked < -2147483648.0 || checked > 2147483647.0 {
        raise InvalidHistory("field `\{key}` is out of Int32 range")
      }
      checked.to_int()
    }
    Some(_) => raise InvalidHistory("field `\{key}` must be a number")
    None => raise InvalidHistory("missing required field `\{key}`")
  }
}

///|
fn history_optional_int32(
  m : Map[String, Json],
  key : String,
) -> Int32? raise HistoryError {
  match m.get(key) {
    None | Some(Null) => None
    Some(Number(d, ..)) => {
      let checked = history_integer_number(d, key)
      if checked < -2147483648.0 || checked > 2147483647.0 {
        raise InvalidHistory("field `\{key}` is out of Int32 range")
      }
      Some(checked.to_int())
    }
    Some(_) => raise InvalidHistory("field `\{key}` must be a number or null")
  }
}

///|
fn history_required_headers(
  m : Map[String, Json],
  key : String,
) -> Array[HistoryHeader] raise HistoryError {
  match m.get(key) {
    None => raise InvalidHistory("missing required field `\{key}`")
    Some(Array(items)) => {
      let headers : Array[HistoryHeader] = []
      for item in items {
        let hm = match item {
          Object(hm) => hm
          _ => raise InvalidHistory("field `headers` must contain objects")
        }
        let name = history_required_string(hm, "name")
        let value = history_required_string(hm, "value")
        headers.push({ name, value, })
      }
      headers
    }
    Some(_) => raise InvalidHistory("field `\{key}` must be an array")
  }
}

///|
fn history_entry_from_json(json : Json) -> HistoryEntry raise HistoryError {
  let m = match json {
    Object(m) => m
    _ => raise InvalidHistory("entry must be an object")
  }
  {
    send_id: match history_optional_string(m, "send_id") {
      Some(id) if id != "" => id
      _ => ""
    },
    timestamp_ms: history_required_int64(m, "timestamp_ms"),
    request_name: history_required_string(m, "request_name"),
    http_method: history_required_string(m, "method"),
    url: history_required_string(m, "url"),
    environment: history_optional_string(m, "environment"),
    status: history_optional_int32(m, "status"),
    reason: history_optional_string(m, "reason"),
    elapsed_ms: history_required_int32(m, "elapsed_ms"),
    error: history_optional_string(m, "error"),
    headers: history_required_headers(m, "headers"),
    body_preview: history_optional_string(m, "body_preview"),
    body_truncated: history_required_bool(m, "body_truncated"),
    stream: history_optional_string(m, "stream"),
    event_count: history_optional_int32(m, "event_count"),
    ending: history_optional_string(m, "ending"),
  }
}

///|
/// 按 `timestamp_ms` 倒序稳定排序；相同时间戳保持输入原有顺序。
pub fn sort_history_entries_desc(
  entries : Array[HistoryEntry],
) -> Array[HistoryEntry] {
  let indexed : Array[(Int32, HistoryEntry)] = []
  for i, entry in entries {
    indexed.push((i, entry))
  }
  indexed.sort_by(fn(a, b) {
    if a.1.timestamp_ms > b.1.timestamp_ms {
      -1
    } else if a.1.timestamp_ms < b.1.timestamp_ms {
      1
    } else {
      a.0.compare(b.0)
    }
  })
  indexed.map(fn(pair) { pair.1 })
}

///|
/// 把新记录并入时间倒序：相同时间戳时新记录排在旧记录前。
pub fn insert_history_entry_desc(
  entries : Array[HistoryEntry],
  entry : HistoryEntry,
) -> Array[HistoryEntry] {
  let sorted = sort_history_entries_desc(entries)
  let out : Array[HistoryEntry] = []
  let mut inserted = false
  for existing in sorted {
    if !inserted && entry.timestamp_ms >= existing.timestamp_ms {
      out.push(entry)
      inserted = true
    }
    out.push(existing)
  }
  if !inserted {
    out.push(entry)
  }
  out
}

///|
/// 裁剪到单请求条数上限。
pub fn take_history_entries(
  entries : Array[HistoryEntry],
) -> Array[HistoryEntry] {
  let out : Array[HistoryEntry] = []
  for i = 0; i < entries.length() && i < max_history_entries; i = i + 1 {
    out.push(entries[i])
  }
  out
}

///|
/// 解析并严格校验历史文件。未知字段忽略；外部文件条目超过上限或顺序不对时
/// 规范化为倒序并只保留最近 50 条。
pub fn parse_history_text(
  text : String,
  expected_request_id : String,
) -> HistoryFile raise HistoryError {
  let json = @json.parse(text[:]) catch {
    err => raise InvalidHistory("invalid JSON: " + err.to_string())
  }
  let m = history_object(json)
  let version = match m.get("version") {
    Some(Number(d, ..)) =>
      if !d.is_nan() && !d.is_inf() && d == d.floor() {
        d.to_int64()
      } else {
        raise InvalidHistory("field `version` must be an integer")
      }
    Some(_) => raise InvalidHistory("field `version` must be a number")
    None => raise InvalidHistory("missing required field `version`")
  }
  if version != history_version.to_int64() {
    raise InvalidHistory("unsupported history version: \{version}")
  }
  let request_id = history_required_string(m, "request_id")
  if request_id != expected_request_id {
    raise InvalidHistory(
      "request_id mismatch: file has `\{request_id}`, expected `\{expected_request_id}`",
    )
  }
  let raw_entries = match m.get("entries") {
    Some(Array(items)) => items
    Some(_) => raise InvalidHistory("field `entries` must be an array")
    None => raise InvalidHistory("missing required field `entries`")
  }
  let entries : Array[HistoryEntry] = []
  for item in raw_entries {
    entries.push(history_entry_from_json(item))
  }
  let normalized = take_history_entries(sort_history_entries_desc(entries))
  { request_id, entries: normalized, }
}

///|
pub fn HistoryFile::from_json(
  json : Json,
  expected_request_id : String,
) -> HistoryFile raise HistoryError {
  parse_history_text(json.stringify(), expected_request_id)
}
