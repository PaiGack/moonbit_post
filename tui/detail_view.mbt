///|
/// P3 详情面板的行构造：请求区 + 响应区，响应区支持三种视图
/// （`body` / `headers` / `raw`），`body` 里再做 JSON 树形折叠 + 语法着色、
/// 二进制十六进制 dump、大响应 64KB 截断提示。
///
/// 全部是纯函数（不碰终端）：`render.mbt` 拿结果画，`keys.mbt` 拿结果做折叠落点。

///|
/// 响应视图：`body` / `headers` / `raw` 三档，`s` 循环切换。
#derive(Eq, Debug)
pub(all) enum ResponseView {
  Body
  Headers
  Raw
}

///|
pub fn ResponseView::next(self : ResponseView) -> ResponseView {
  match self {
    Body => Headers
    Headers => Raw
    Raw => Body
  }
}

///|
pub fn ResponseView::label(self : ResponseView) -> String {
  match self {
    Body => "body"
    Headers => "headers"
    Raw => "raw"
  }
}

///|
/// 只解析 / 展示响应体的前 64KB（方案 §4.3）。
pub let max_body_preview_bytes : Int32 = 65536

///|
/// 二进制响应只给前 512 字节的十六进制。
pub let max_binary_preview_bytes : Int32 = 512

///|
/// 详情面板里响应区的渲染选项。
pub(all) struct ResponseRenderOptions {
  view : ResponseView
  /// 折叠的 JSON 节点路径集合
  folds : Map[String, Unit]
}

///|
/// 详情面板的文本行（带样式片段）。
///
/// 排版：`[方法] 协议://uri` 一行打头，下面按节摊开 `- headers` 表、`- body`、
/// `- response`（状态码 / 耗时 / 大小 + 视图内容）。
pub fn detail_lines_for(
  details : DetailSource,
  response : ResponseState,
  opts : ResponseRenderOptions,
) -> Array[DetailLine] {
  let lines : Array[DetailLine] = []
  let warn = if details.undefined_vars.is_empty() {
    style_default
  } else {
    style_warn
  }
  match details.request {
    Some(request) => {
      // 第一行：`[请求方式] 协议://uri`
      lines.push(request_line(request.http_method, request.url, warn))
      match request.description {
        Some(description) if description != "" =>
          lines.push(
            DetailLine::plain(
              truncate_to_width(description, 200),
              style_default,
            ),
          )
        _ => ()
      }
      if !details.undefined_vars.is_empty() {
        lines.push(
          DetailLine::plain(
            "undefined vars: \{details.undefined_vars.join(", ")}",
            style_warn,
          ),
        )
      }
      // `- headers (n)` + 两列对齐的表
      lines.push(section_line("headers", request.headers.length()))
      if request.headers.is_empty() {
        lines.push(DetailLine::plain("(none)", style_dim))
      } else {
        for line in table_lines(request.headers) {
          lines.push(line)
        }
      }
      lines.push(DetailLine::empty())
      // `- body` + 正文（空 body 压成一行）
      match request.body {
        Some(body) if body != "" => {
          lines.push(section_line("body", 0))
          for body_line in body.split("\n") {
            lines.push(DetailLine::plain(trim_cr(body_line), style_default))
          }
        }
        _ => lines.push(DetailLine::plain("- body (empty)", style_dim))
      }
    }
    None =>
      match details.message {
        Some(message) => {
          lines.push(DetailLine::plain(details.name, style_title))
          lines.push(DetailLine::plain(message, style_dim))
        }
        None => lines.push(DetailLine::plain(details.name, style_title))
      }
  }
  lines.push(DetailLine::empty())
  // `- response` 一节：视图提示跟在标题后面，状态行 / 响应体往下摊
  lines.push(
    DetailLine::new(
      [
        Span::new(section_line("response", 0).text(), style_title),
        Span::new("   [view: \{opts.view.label()}] (s to switch)", style_dim),
      ],
      None,
    ),
  )
  let status_style = response_style(response)
  match response {
    Idle => lines.push(DetailLine::plain("(press Enter to send)", style_dim))
    Sending => lines.push(DetailLine::plain("sending...", style_default))
    Failed(message) =>
      lines.push(DetailLine::plain("failed: \{message}", style_removed))
    Received(outcome) => {
      lines.push(
        DetailLine::plain(
          "\{outcome.status} \{outcome.reason}  \{outcome.elapsed_ms}ms  \{human_size(outcome.size())}",
          status_style,
        ),
      )
      lines.push(DetailLine::empty())
      for line in response_view_lines(outcome, opts.view, opts.folds) {
        lines.push(line)
      }
    }
  }
  lines
}

///|
/// 请求区第一行：`[POST] https://api.example.com/login`。
///
/// 方式放在方括号里、后面留一个空格接完整 url：详情面板一次只看一条请求，
/// 不需要按最长方式补空格对齐——省下来的列留给 url。
pub fn request_line(
  http_method : String,
  url : String,
  style : Style,
) -> DetailLine {
  let label = "[" + http_method.to_upper() + "] "
  DetailLine::new(
    [
      Span::new(
        label,
        if style == style_default {
          style_active
        } else {
          style
        },
      ),
      Span::new(url, style),
    ],
    None,
  )
}

///|
/// 一节的小标题：`- headers (2)` / `- body` / `- response`（`count` 为 0 时不带括号）。
pub fn section_line(name : String, count : Int32) -> DetailLine {
  let text = if count > 0 { "- \{name} (\{count})" } else { "- \{name}" }
  DetailLine::plain(text, style_title)
}

///|
/// 两列表格：左列 `key` 按最长的键补齐宽度（上限 24 列，太长的截断），
/// 右列 `value` 紧跟其后。值里还留着 `{{var}}` 的标红。
pub fn table_lines(rows : Array[(String, String)]) -> Array[DetailLine] {
  let mut key_width = 0
  for (key, _) in rows {
    key_width = max(key_width, display_width(key))
  }
  key_width = min(key_width, max_table_key_width)
  let pad_width = max(key_width + 2, 2)
  let out : Array[DetailLine] = []
  for (key, value) in rows {
    let head = pad_to_width(truncate_to_width(key, key_width), pad_width)
    out.push(
      DetailLine::new(
        [Span::new(head, style_key), Span::new(value, header_style(value))],
        None,
      ),
    )
  }
  out
}

///|
/// 表格左列最宽多少列（再长就截断，值那一列总要留地方）。
let max_table_key_width : Int32 = 24

///|
/// header 行样式：值里还留着 `{{var}}`（未定义变量原样保留）就标红。
pub fn header_style(value : String) -> Style {
  if value.contains("{{") {
    style_warn
  } else {
    style_default
  }
}

///|
fn trim_cr(view : StringView) -> String {
  let text = view.to_owned()
  if text.has_suffix("\r") {
    text[:text.length() - 1].to_owned()
  } else {
    text
  }
}

///|
/// 响应区按当前视图出的一串行（不含状态行）。
pub fn response_view_lines(
  outcome : SendOutcome,
  view : ResponseView,
  folds : Map[String, Unit],
) -> Array[DetailLine] {
  match view {
    Headers => response_header_lines(outcome)
    Raw => response_raw_lines(outcome)
    Body =>
      if looks_binary(outcome) {
        response_binary_lines(outcome)
      } else {
        response_body_lines(outcome, folds)
      }
  }
}

///|
fn response_header_lines(outcome : SendOutcome) -> Array[DetailLine] {
  let lines : Array[DetailLine] = []
  for (key, value) in outcome.headers {
    lines.push(DetailLine::plain("\{key}: \{value}", style_default))
  }
  if lines.is_empty() {
    lines.push(DetailLine::plain("(no headers)", style_dim))
  }
  lines
}

///|
/// `raw` 视图：原始 HTTP 响应报文（状态行 + header + 空行 + body 原文，不着色、不格式化）。
fn response_raw_lines(outcome : SendOutcome) -> Array[DetailLine] {
  let lines : Array[DetailLine] = []
  lines.push(
    DetailLine::plain("HTTP/1.1 \{outcome.status} \{outcome.reason}", style_dim),
  )
  for (key, value) in outcome.headers {
    lines.push(DetailLine::plain("\{key}: \{value}", style_dim))
  }
  lines.push(DetailLine::empty())
  let text = body_preview_text(outcome)
  for line in text.split("\n") {
    lines.push(DetailLine::plain(trim_cr(line), style_dim))
  }
  push_truncation_notice(lines, outcome)
  lines
}

///|
fn response_body_lines(
  outcome : SendOutcome,
  folds : Map[String, Unit],
) -> Array[DetailLine] {
  let lines : Array[DetailLine] = []
  let text = body_preview_text(outcome)
  match try_json_parse(text) {
    Some(json) => {
      emit_json_node(lines, "$", None, json, 0, false, folds)
      push_truncation_notice(lines, outcome)
    }
    None => {
      for line in text.split("\n") {
        lines.push(DetailLine::plain(trim_cr(line), style_default))
      }
      push_truncation_notice(lines, outcome)
    }
  }
  lines
}

///|
fn response_binary_lines(outcome : SendOutcome) -> Array[DetailLine] {
  let lines : Array[DetailLine] = []
  let shown = min(outcome.body.length(), max_binary_preview_bytes)
  lines.push(
    DetailLine::plain(
      "binary: showing first \{shown} of \{outcome.size()} bytes (hex)",
      style_dim,
    ),
  )
  let dump = hex_dump(outcome.body, max_binary_preview_bytes)
  for line in dump.split("\n") {
    let text = trim_cr(line)
    if text != "" {
      lines.push(DetailLine::plain(text, style_dim))
    }
  }
  push_truncation_notice(lines, outcome)
  lines
}

///|
/// 大响应截断提示：「…截断，共 N 字节」。
fn push_truncation_notice(
  lines : Array[DetailLine],
  outcome : SendOutcome,
) -> Unit {
  if outcome.truncated || outcome.size() > max_body_preview_bytes {
    lines.push(
      DetailLine::plain("…截断，共 \{outcome.size()} 字节", style_dim),
    )
  }
}

///|
/// 响应体前 64KB 的文本视图（坏字节替换成 U+FFFD）。
fn body_preview_text(outcome : SendOutcome) -> String {
  let n = min(outcome.body.length(), max_body_preview_bytes)
  @utf8.decode_lossy(outcome.body[:n])
}

///|
/// 二进制判定：Content-Type 说是文本就放行；否则看前 1KB 有没有控制字节。
pub fn looks_binary(outcome : SendOutcome) -> Bool {
  let body = outcome.body
  if body.length() == 0 {
    return false
  }
  let content_type = match outcome_header(outcome, "Content-Type") {
    Some(value) => value.to_lower()
    None => ""
  }
  if is_text_content_type(content_type) {
    return false
  }
  let n = min(body.length(), 1024)
  for i = 0; i < n; i = i + 1 {
    let b = body[i].to_int()
    if b == 0 || b < 0x09 || (b > 0x0d && b < 0x20) {
      return true
    }
  }
  false
}

///|
fn is_text_content_type(content_type : String) -> Bool {
  content_type.has_prefix("text/") ||
  content_type.contains("json") ||
  content_type.contains("xml") ||
  content_type.contains("javascript") ||
  content_type.contains("x-www-form-urlencoded") ||
  content_type.contains("yaml")
}

///|
/// 解析 JSON；解析不了（不是 JSON / 截断在半个 JSON 上）给 `None`。
fn try_json_parse(text : String) -> @json.Json? {
  if text.trim().is_empty() {
    return None
  }
  try @json.parse(text[:]) catch {
    _ => None
  } noraise {
    json => Some(json)
  }
}

///|
/// 十六进制 dump：每行 16 字节。实现放在 `http_client` 之外的本地版本
/// （`tui` 不依赖 `http_client`，见方案第三节的依赖方向）。
fn hex_dump(data : Bytes, limit : Int32) -> String {
  let out = StringBuilder()
  let n = min(limit, data.length())
  let digits = "0123456789abcdef"
  for offset = 0; offset < n; offset = offset + 16 {
    for shift in [12, 8, 4, 0] {
      out.write_char(digit_char(digits, (offset >> shift) & 0xF))
    }
    out.write_string("  ")
    for i = 0; i < 16; i = i + 1 {
      if offset + i < n {
        let b = data[offset + i].to_int()
        out.write_char(digit_char(digits, (b >> 4) & 0xF))
        out.write_char(digit_char(digits, b & 0xF))
      } else {
        out.write_string("  ")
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
/// 把 JSON 节点摊成带样式的行。
///
/// 可折叠节点（非空 object / array）起始行记 `fold_path = path`，
/// 折叠时压成一行 `+ "k": { ... }`，展开时 `- "k": {` 后跟子行。
/// 节点路径按「子下标」编号（`$/0/1`），与键名无关，重名键也不会撞。
fn emit_json_node(
  out : Array[DetailLine],
  path : String,
  key : String?,
  value : @json.Json,
  depth : Int32,
  comma : Bool,
  folds : Map[String, Unit],
) -> Unit {
  let spans : Array[Span] = []
  let indent = spaces(depth * 2)
  if indent != "" {
    spans.push(Span::new(indent, style_default))
  }
  // 折叠标记放在行首（缩进之后、key 之前）：`- "a": {` / `+ "a": { ... }`
  let foldable = match value {
    @json.Object(members) => members.length() > 0
    @json.Array(items) => items.length() > 0
    _ => false
  }
  if foldable {
    let collapsed = folds.contains(path)
    spans.push(Span::new(if collapsed { "+ " } else { "- " }, style_dim))
  } else {
    spans.push(Span::new("  ", style_default))
  }
  match key {
    Some(k) => {
      spans.push(Span::new(@json.Json::string(k).stringify(), style_key))
      spans.push(Span::new(": ", style_default))
    }
    None => ()
  }
  let tail = if comma { "," } else { "" }
  match value {
    @json.Object(members) =>
      if members.length() == 0 {
        spans.push(Span::new("{}" + tail, style_default))
        out.push(DetailLine::new(spans, None))
      } else if folds.contains(path) {
        spans.push(Span::new("{ ... }" + tail, style_default))
        out.push(DetailLine::new(spans, Some(path)))
      } else {
        spans.push(Span::new("{", style_default))
        out.push(DetailLine::new(spans, Some(path)))
        let entries = members.to_array()
        for index, entry in entries {
          emit_json_node(
            out,
            path + "/" + index.to_string(),
            Some(entry.0),
            entry.1,
            depth + 1,
            index + 1 < entries.length(),
            folds,
          )
        }
        out.push(
          DetailLine::plain(spaces(depth * 2 + 2) + "}" + tail, style_default),
        )
      }
    @json.Array(items) =>
      if items.length() == 0 {
        spans.push(Span::new("[]" + tail, style_default))
        out.push(DetailLine::new(spans, None))
      } else if folds.contains(path) {
        spans.push(Span::new("[ ... ]" + tail, style_default))
        out.push(DetailLine::new(spans, Some(path)))
      } else {
        spans.push(Span::new("[", style_default))
        out.push(DetailLine::new(spans, Some(path)))
        for index, item in items {
          emit_json_node(
            out,
            path + "/" + index.to_string(),
            None,
            item,
            depth + 1,
            index + 1 < items.length(),
            folds,
          )
        }
        out.push(
          DetailLine::plain(spaces(depth * 2 + 2) + "]" + tail, style_default),
        )
      }
    @json.String(_) => {
      spans.push(Span::new(value.stringify() + tail, style_string))
      out.push(DetailLine::new(spans, None))
    }
    @json.Number(_, ..) => {
      spans.push(Span::new(value.stringify() + tail, style_number))
      out.push(DetailLine::new(spans, None))
    }
    @json.True | @json.False | @json.Null => {
      spans.push(Span::new(value.stringify() + tail, style_bool))
      out.push(DetailLine::new(spans, None))
    }
  }
}

///|
fn digit_char(digits : String, index : Int32) -> Char {
  match digits.at(index).to_char() {
    Some(c) => c
    None => '0'
  }
}
