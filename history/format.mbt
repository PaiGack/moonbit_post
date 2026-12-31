///|
/// 历史浮层详情与复制所需的纯文本格式化辅助（不含终端 IO）。

///|
/// 清洗单个展示行的 C0/C1/DEL 控制字符（TAB 换空格，其余换成 `?`），
/// 换行也按可见占位符处理，避免响应内容注入终端转义序列。
pub fn sanitize_display_line(text : String) -> String {
  let out = StringBuilder()
  for ch in text {
    let code = ch.to_int()
    if code == 0x09 {
      out.write_char(' ')
    } else if code < 0x20 || (code >= 0x7f && code <= 0x9f) {
      out.write_char('?')
    } else {
      out.write_char(ch)
    }
  }
  out.to_string()
}

///|
/// 把可能含换行的文本拆成清洗后的展示行。
pub fn sanitize_display_lines(text : String) -> Array[String] {
  let lines : Array[String] = []
  for line in text.split("\n") {
    let trimmed = if line.has_suffix("\r") {
      line[:line.length() - 1].to_owned()
    } else {
      line.to_owned()
    }
    lines.push(sanitize_display_line(trimmed))
  }
  lines
}

///|
/// 相对时间文本（例如 `just now` / `12s ago` / `3m ago`）。
pub fn format_relative_time(timestamp_ms : Int64, now_ms : Int64) -> String {
  let diff = if now_ms > timestamp_ms { now_ms - timestamp_ms } else { 0L }
  if diff < 1000L {
    "just now"
  } else if diff < 60_000L {
    "\{diff / 1000L}s ago"
  } else if diff < 3_600_000L {
    "\{diff / 60_000L}m ago"
  } else if diff < 86_400_000L {
    "\{diff / 3_600_000L}h ago"
  } else {
    "\{diff / 86_400_000L}d ago"
  }
}

///|
/// 耗时文本（毫秒；超过 1 秒显示一位小数的秒）。
pub fn format_elapsed_ms(elapsed_ms : Int32) -> String {
  if elapsed_ms < 1000 {
    "\{elapsed_ms}ms"
  } else {
    let seconds = elapsed_ms / 1000
    let tenths = elapsed_ms % 1000 / 100
    "\{seconds}.\{tenths}s"
  }
}

///|
fn first_line(text : String) -> String {
  for line in text.split("\n") {
    return line.to_owned()
  }
  text
}

///|
/// 列表里的单行摘要：时间、结果徽标、状态码、耗时、error 或正文首行摘要。
pub fn history_summary_line(entry : HistoryEntry, now_ms : Int64) -> String {
  let badge = entry.outcome().badge()
  let status = match entry.status {
    Some(code) => code.to_string()
    None => "-"
  }
  let detail = match entry.error {
    Some(text) => "error: " + first_line(text)
    None =>
      match entry.body_preview {
        Some(text) => first_line(text)
        None =>
          match entry.ending {
            Some(ending) => ending
            None => ""
          }
      }
  }
  let time = format_relative_time(entry.timestamp_ms, now_ms)
  let base = "\{time}  \{badge}  \{status}  \{format_elapsed_ms(entry.elapsed_ms)}  \{detail}"
  sanitize_display_line(base)
}

///|
/// 详情页的纯文本行（也用于 `y` 复制）。
pub fn history_detail_lines(
  entry : HistoryEntry,
  now_ms : Int64,
) -> Array[String] {
  let lines : Array[String] = []
  lines.push(sanitize_display_line("\{entry.http_method} \{entry.url}"))
  lines.push(sanitize_display_line("request: \{entry.request_name}"))
  let environment = match entry.environment {
    Some(name) => name
    None => "(none)"
  }
  lines.push(sanitize_display_line("environment: \{environment}"))
  let time = format_relative_time(entry.timestamp_ms, now_ms)
  lines.push(sanitize_display_line("time: \{time} (\{entry.timestamp_ms} ms)"))
  lines.push(sanitize_display_line("result: \{entry.outcome().badge()}"))
  match entry.status {
    Some(status) => {
      let reason = match entry.reason {
        Some(reason) if reason != "" => " " + reason
        _ => ""
      }
      lines.push(sanitize_display_line("status: \{status}\{reason}"))
    }
    None => lines.push("status: (no response)")
  }
  lines.push(
    sanitize_display_line("elapsed: \{format_elapsed_ms(entry.elapsed_ms)}"),
  )
  match entry.error {
    Some(error) => {
      let error_lines = sanitize_display_lines(error)
      if error_lines.is_empty() {
        lines.push("error: ")
      } else {
        lines.push("error: " + error_lines[0])
        for i = 1; i < error_lines.length(); i = i + 1 {
          lines.push("  " + error_lines[i])
        }
      }
    }
    None => ()
  }
  match entry.stream {
    Some(stream) => {
      let count = match entry.event_count {
        Some(n) => n.to_string()
        None => "0"
      }
      lines.push(sanitize_display_line("stream: \{stream} · events: \{count}"))
      match entry.ending {
        Some(ending) => lines.push(sanitize_display_line("ending: \{ending}"))
        None => ()
      }
    }
    None => ()
  }
  if entry.headers.is_empty() {
    lines.push("headers: (none)")
  } else {
    lines.push("headers:")
    for header in entry.headers {
      lines.push(sanitize_display_line("  \{header.name}: \{header.value}"))
    }
  }
  let body_heading = if entry.body_truncated {
    "body (truncated):"
  } else {
    "body:"
  }
  match entry.body_preview {
    None => lines.push(body_heading + " (none)")
    Some(body) => {
      lines.push(body_heading)
      let body_lines = sanitize_display_lines(body)
      for line in body_lines {
        lines.push("  " + line)
      }
    }
  }
  lines
}

///|
/// 详情文本（复制用：各行以 `\n` 连接）。
pub fn history_detail_text(entry : HistoryEntry, now_ms : Int64) -> String {
  history_detail_lines(entry, now_ms).join("\n")
}
