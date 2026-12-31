///|
/// 请求历史的字段截断、脱敏与条数 / 字节预算裁剪（纯逻辑，不做文件 IO）。

///|
/// 普通响应正文摘录上限（UTF-8 字节）。
pub let max_body_preview_bytes : Int32 = 8 * 1024

///|
/// 流式响应摘要上限（UTF-8 字节）。
pub let max_stream_preview_bytes : Int32 = 2 * 1024

///|
/// 流结束说明上限。
pub let max_ending_bytes : Int32 = 512

///|
/// 状态短语上限。
pub let max_reason_bytes : Int32 = 512

///|
/// 响应头总字节上限。
pub let max_headers_bytes : Int32 = 4 * 1024

///|
/// 响应头条数上限。
pub let max_headers_count : Int32 = 32

///|
/// 失败原因上限。
pub let max_error_bytes : Int32 = 2 * 1024

///|
/// URL 上限（脱敏后再截断）。
pub let max_url_bytes : Int32 = 4 * 1024

///|
/// 请求显示名上限。
pub let max_request_name_bytes : Int32 = 1024

///|
/// 环境名上限。
pub let max_environment_bytes : Int32 = 1024

///|
/// 请求方法上限（与请求方法校验一致）。
pub let max_method_bytes : Int32 = 32

///|
/// 敏感响应头名单（小写）。
pub let sensitive_header_names : Array[String] = [
  "set-cookie", "cookie", "authorization", "proxy-authorization", "www-authenticate",
  "proxy-authenticate", "x-api-key",
]

///|
/// 敏感查询参数名关键字（小写，包含即命中）。
pub let sensitive_query_keywords : Array[String] = [
  "token", "key", "secret", "password", "signature", "auth", "session",
]

///|
/// 脱敏占位符。
pub let redacted_placeholder : String = "<REDACTED>"

///|
fn utf8_len(text : String) -> Int32 {
  @utf8.encode(text).length()
}

///|
/// 按原始 UTF-8 字节截断，落在 UTF-8 边界。返回 `(截断文本, 是否截断)`。
pub fn truncate_utf8_bytes(text : String, max_bytes : Int32) -> (String, Bool) {
  if max_bytes <= 0 {
    return ("", text.length() > 0)
  }
  if utf8_len(text) <= max_bytes {
    return (text, false)
  }
  let out = StringBuilder()
  let mut used = 0
  let mut truncated = false
  for ch in text {
    let ch_text = ch.to_string()
    let size = utf8_len(ch_text)
    if used + size > max_bytes {
      truncated = true
      break
    }
    out.write_char(ch)
    used = used + size
  }
  (out.to_string(), truncated)
}

///|
/// 替换所有字面量匹配（不解释替换串里的 `$` 等特殊字符）。
fn replace_all_literal(
  text : String,
  needle : String,
  replacement : String,
) -> String {
  if needle == "" {
    return text
  }
  let out = StringBuilder()
  let mut rest = text[:]
  while true {
    guard rest.find(needle) is Some(index) else {
      out.write_stringview(rest)
      break
    }
    out.write_stringview(rest[:index])
    out.write_string(replacement)
    rest = rest[index + needle.length():]
  }
  out.to_string()
}

///|
fn secret_values_longest_first(secret_values : Array[String]) -> Array[String] {
  let values : Array[String] = []
  for value in secret_values {
    if value != "" && !values.contains(value) {
      values.push(value)
    }
  }
  values.sort_by(fn(a, b) { utf8_len(b).compare(utf8_len(a)) })
  values
}

///|
/// 把 Secret 变量的实际值替换成 `<REDACTED>`（不区分出现在哪一段）。
pub fn redact_secret_values(
  text : String,
  secret_values : Array[String],
) -> String {
  let mut out = text
  for value in secret_values_longest_first(secret_values) {
    out = replace_all_literal(out, value, redacted_placeholder)
  }
  out
}

///|
fn is_sensitive_header_name(name : String) -> Bool {
  sensitive_header_names.contains(name.to_lower())
}

///|
/// 响应头脱敏：敏感头值替换为 `<REDACTED>`，保留头名。
pub fn redact_headers(headers : Array[HistoryHeader]) -> Array[HistoryHeader] {
  let out : Array[HistoryHeader] = []
  for header in headers {
    if is_sensitive_header_name(header.name) {
      out.push({ name: header.name, value: redacted_placeholder, })
    } else {
      out.push(header)
    }
  }
  out
}

///|
fn is_sensitive_query_key(key : String) -> Bool {
  let lower = key.to_lower()
  for keyword in sensitive_query_keywords {
    if lower.contains(keyword) {
      return true
    }
  }
  false
}

///|
fn redact_query_param(part : String) -> String {
  match part.split_once("=") {
    Some((key, _value)) => {
      let key = key.to_owned()
      if is_sensitive_query_key(key) {
        key + "=" + redacted_placeholder
      } else {
        part
      }
    }
    None =>
      if is_sensitive_query_key(part) {
        part + "=" + redacted_placeholder
      } else {
        part
      }
  }
}

///|
fn redact_query(query : String) -> String {
  let parts : Array[String] = []
  for part in query.split("&") {
    parts.push(redact_query_param(part.to_owned()))
  }
  parts.join("&")
}

///|
/// URL 脱敏：userinfo 凭据与敏感 query 参数值替换为 `<REDACTED>`。
///
/// 不依赖 http_client：只按字符串结构处理（scheme://userinfo@host/path?query#frag）。
pub fn redact_url(url : String) -> String {
  let mut with_user = url
  match url.find("://") {
    Some(sep) => {
      let prefix_end = sep + 3
      let rest = url[prefix_end:]
      let mut auth_end = rest.length()
      for delimiter in ["/", "?", "#"] {
        match rest.find(delimiter) {
          Some(index) if index < auth_end => auth_end = index
          _ => ()
        }
      }
      let authority = rest[:auth_end]
      match authority.rev_find("@") {
        Some(at) => {
          let userinfo = authority[:at]
          let hostport = authority[at + 1:]
          let builder = StringBuilder()
          builder.write_stringview(url[:prefix_end])
          if userinfo != "" {
            builder.write_string(redacted_placeholder)
          }
          builder.write_string("@")
          builder.write_stringview(hostport)
          builder.write_stringview(rest[auth_end:])
          with_user = builder.to_string()
        }
        None => ()
      }
    }
    None => ()
  }
  let (before_fragment, fragment) = match with_user.find("#") {
    Some(index) => (with_user[:index].to_owned(), with_user[index:].to_owned())
    None => (with_user, "")
  }
  match before_fragment.find("?") {
    Some(index) => {
      let head = before_fragment[:index].to_owned()
      let query = before_fragment[index + 1:].to_owned()
      head + "?" + redact_query(query) + fragment
    }
    None => before_fragment + fragment
  }
}

///|
fn find_url_scheme_index(text : StringView) -> Int32? {
  let lower = text.to_owned().to_lower()
  let mut best : Int32? = None
  for scheme in ["http://", "https://", "ws://", "wss://"] {
    match lower.find(scheme) {
      Some(index) =>
        match best {
          None => best = Some(index)
          Some(current) => if index < current { best = Some(index) }
        }
      None => ()
    }
  }
  best
}

///|
fn redact_urls_in_text(text : String) -> String {
  let out = StringBuilder()
  let mut rest = text[:]
  while true {
    guard find_url_scheme_index(rest) is Some(start) else {
      out.write_stringview(rest)
      break
    }
    out.write_stringview(rest[:start])
    let tail = rest[start:]
    let mut end = tail.length()
    for delimiter in [" ", "\t", "\n", "\r", "\"", "'", "<", ">", ")", "]", "}"] {
      match tail.find(delimiter) {
        Some(index) if index < end => end = index
        _ => ()
      }
    }
    let candidate = tail[:end].to_owned()
    out.write_string(redact_url(candidate))
    rest = tail[end:]
  }
  out.to_string()
}

///|
/// 失败文本脱敏：至少遮蔽 Secret 变量值，以及文本中出现的 URL 的 userinfo /
/// 敏感 query 值。
pub fn redact_text(text : String, secret_values : Array[String]) -> String {
  redact_urls_in_text(redact_secret_values(text, secret_values))
}

///|
/// 二进制 / 无效文本响应的占位摘要。
pub fn binary_body_preview(size : Int32) -> String {
  "(binary response, \{size} bytes)"
}

///|
fn fit_headers_budget(headers : Array[HistoryHeader]) -> Array[HistoryHeader] {
  let out : Array[HistoryHeader] = []
  let mut used = 0
  for header in headers {
    if out.length() >= max_headers_count {
      break
    }
    // 名字 + 值 + ": " + CRLF 的余量，保证预算按原始字节计
    let cost = utf8_len(header.name) + utf8_len(header.value) + 4
    if used + cost > max_headers_bytes {
      break
    }
    used = used + cost
    out.push(header)
  }
  out
}

///|
fn optional_truncate(value : String?, max_bytes : Int32) -> String? {
  match value {
    None => None
    Some(text) => {
      let (cut, _) = truncate_utf8_bytes(text, max_bytes)
      Some(cut)
    }
  }
}

///|
fn entry_json_bytes(entry : HistoryEntry) -> Int32 {
  utf8_len(entry.to_json().stringify())
}

///|
fn shrink_string_half(text : String) -> String {
  let size = utf8_len(text)
  if size <= 1 {
    return ""
  }
  let target = size / 2
  let (cut, _) = truncate_utf8_bytes(text, target)
  cut
}

///|
/// 单条记录按 §3.1/§3.2 裁剪与脱敏，并保证序列化后 ≤ 64 KB。
pub fn sanitize_history_entry(
  entry : HistoryEntry,
  secret_values : Array[String],
) -> HistoryEntry {
  let (url, _) = truncate_utf8_bytes(
    redact_url(redact_secret_values(entry.url, secret_values)),
    max_url_bytes,
  )
  let (request_name, _) = truncate_utf8_bytes(
    entry.request_name,
    max_request_name_bytes,
  )
  let (http_method, _) = truncate_utf8_bytes(
    entry.http_method,
    max_method_bytes,
  )
  let environment = match entry.environment {
    None => None
    Some(name) => {
      let (cut, _) = truncate_utf8_bytes(name, max_environment_bytes)
      Some(cut)
    }
  }
  let reason = optional_truncate(entry.reason, max_reason_bytes)
  let error = match entry.error {
    None => None
    Some(text) => {
      let (cut, _) = truncate_utf8_bytes(
        redact_text(text, secret_values),
        max_error_bytes,
      )
      Some(cut)
    }
  }
  let ending = match entry.ending {
    None => None
    Some(text) => {
      let (cut, _) = truncate_utf8_bytes(
        redact_text(text, secret_values),
        max_ending_bytes,
      )
      Some(cut)
    }
  }
  let headers = fit_headers_budget(redact_headers(entry.headers))
  let stream = optional_truncate(entry.stream, 32)
  let (body_preview, body_truncated) = match entry.body_preview {
    None => (None, false)
    Some(text) => {
      let budget = if entry.stream is Some(_) {
        max_stream_preview_bytes
      } else {
        max_body_preview_bytes
      }
      let (cut, truncated) = truncate_utf8_bytes(text, budget)
      (Some(cut), entry.body_truncated || truncated)
    }
  }
  let mut out : HistoryEntry = {
    ..entry,
    request_name,
    http_method,
    url,
    environment,
    reason,
    error,
    headers,
    body_preview,
    body_truncated,
    stream,
    ending,
  }
  // 64 KB 硬上限：JSON 转义可能放大体积；先缩 body_preview，其次丢 headers 尾部
  while entry_json_bytes(out) > max_history_entry_bytes {
    match out.body_preview {
      Some(preview) if preview != "" =>
        out = {
          ..out,
          body_preview: Some(shrink_string_half(preview)),
          body_truncated: true,
        }
      _ =>
        if out.headers.length() > 0 {
          let headers = out.headers.copy()
          ignore(headers.pop())
          out = { ..out, headers, }
        } else if out.url != "" {
          out = { ..out, url: shrink_string_half(out.url), }
        } else if out.error is Some(text) && text != "" {
          out = { ..out, error: Some(shrink_string_half(text)), }
        } else if out.ending is Some(text) && text != "" {
          out = { ..out, ending: Some(shrink_string_half(text)), }
        } else if out.reason is Some(text) && text != "" {
          out = { ..out, reason: Some(shrink_string_half(text)), }
        } else if out.request_name != "" {
          out = { ..out, request_name: shrink_string_half(out.request_name), }
        } else {
          break
        }
    }
  }
  out
}

///|
/// 写盘前的历史文件构建：已有条目 + 新条目（可选）→ 脱敏/裁剪/稳定倒序 →
/// 50 条上限 → 序列化后 1 MB 预算裁剪（从最旧开始删，至少保留最新一条）。
pub fn build_history_file(
  request_id : String,
  existing : Array[HistoryEntry],
  new_entry : HistoryEntry?,
  secret_values : Array[String],
) -> HistoryFile {
  let sorted = sort_history_entries_desc(existing)
  let sanitized : Array[HistoryEntry] = []
  for entry in sorted {
    sanitized.push(sanitize_history_entry(entry, secret_values))
  }
  let merged = match new_entry {
    Some(entry) =>
      insert_history_entry_desc(
        sanitized,
        sanitize_history_entry(entry, secret_values),
      )
    None => sanitized
  }
  let kept = take_history_entries(merged)
  while kept.length() > 1 {
    let file = HistoryFile::from_entries(request_id, kept)
    if @utf8.encode(file.to_text()).length().to_int64() <=
      max_history_file_bytes {
      break
    }
    ignore(kept.pop())
  }
  HistoryFile::from_entries(request_id, kept)
}
