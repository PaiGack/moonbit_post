///|
/// 请求编辑的**就地**表单视图（#53 + 方案 §3.5）：编辑态下右栏 `request` 面板
/// 是「请求行 + 标签行 + 横线 + 当前标签内容」，与浏览态同位置、同视觉。
///
/// 行构造是纯函数（不碰终端）：`render.mbt` 拿它画，`app.mbt` 拿它算旋转位置。

///|
/// 编辑光标落在第几行（从 0 起，与 `editor_lines` 的下标对齐）。
pub fn editor_caret_line(editor : EditorState) -> Int32 {
  match editor.active {
    EditField::Method | EditField::Url => 1
    EditField::Tab => 2
    EditField::Body =>
      if editor.tab == Some(RequestTab::Body) {
        4 + caret_line_offset(editor.body)
      } else {
        2
      }
    EditField::HeaderKey | EditField::HeaderValue =>
      if editor.tab == Some(RequestTab::Headers) {
        4 + clamp(editor.header_index, 0, max(editor.headers.length() - 1, 0))
      } else {
        2
      }
    EditField::AuthType =>
      if editor.tab == Some(RequestTab::Auth) {
        4
      } else {
        2
      }
    EditField::AuthField1 =>
      if editor.tab == Some(RequestTab::Auth) {
        5
      } else {
        2
      }
    EditField::AuthField2 =>
      if editor.tab == Some(RequestTab::Auth) {
        6
      } else {
        2
      }
    EditField::AuthIn =>
      if editor.tab == Some(RequestTab::Auth) {
        7
      } else {
        2
      }
  }
}

///|
/// 文本缓冲里光标对应的行号（从 0 起）。
fn caret_line_offset(buffer : TextBuffer) -> Int32 {
  let (line, _) = caret_line_and_col(buffer)
  line
}

///|
/// 计算单行 URI 在可视宽度 `budget` 内的水平滚动窗口 `[start, end)`，保证光标始终可见。
/// 当内容超出 `budget` 时预留左右溢出指示符（`‹` / `›`）的列宽。
fn uri_window(
  chars : Array[Char],
  caret : Int32,
  budget : Int32,
) -> (Int32, Int32) {
  let len = chars.length()
  let caret = clamp(caret, 0, len)
  let mut total = 0
  for ch in chars {
    total = total + char_width(ch)
  }
  if caret == len {
    total = total + 1
  }
  if total <= budget {
    return (0, len)
  }
  let inner_budget = max(budget - 2, 1)
  let mut start = caret
  let mut used = if caret < len { char_width(chars[caret]) } else { 1 }
  while start > 0 {
    let w = char_width(chars[start - 1])
    if used + w > max(inner_budget - 1, 1) {
      break
    }
    start = start - 1
    used = used + w
  }
  let mut end = min(caret + 1, len)
  while end < len {
    let w = char_width(chars[end])
    if used + w > inner_budget {
      break
    }
    used = used + w
    end = end + 1
  }
  (start, end)
}

///|
/// `[METHOD] ` 占用的列宽。
fn method_pill_width(verb : String) -> Int32 {
  1 + display_width(verb) + 2
}

///|
/// 根据 URL 编辑行内的列偏移（相对面板内容区左侧）反算光标字符下标。
pub fn url_caret_at_col(
  editor : EditorState,
  col_in_pane : Int32,
  max_width : Int32,
) -> Int32 {
  let chars = editor.url.text().to_array()
  let len = chars.length()
  let caret = clamp(editor.url.caret, 0, len)
  let prefix_w = method_pill_width(editor.verb)
  let budget = max(max_width - prefix_w - 2, 4)
  let (win_start, win_end) = uri_window(chars, caret, budget)
  let mut x : Int32 = prefix_w + 2 + (if win_start > 0 { 1 } else { 0 })
  if col_in_pane <= x {
    return win_start
  }
  for i = win_start; i < win_end; i = i + 1 {
    let w = char_width(chars[i])
    if col_in_pane < x + w {
      return i
    }
    x = x + w
  }
  win_end
}

///|
/// 请求编辑态要画的行：
/// 第 0 行 `── request · <workspace>/<name> ──`；
/// 第 1 行 `[POST] > <url>`（请求方法与完整 URL 同行，URL 支持水平滚动与 `‹` / `›` 溢出提示）；
/// 第 2 行 `[+ body]  [- headers (2)]`（支持同时折叠）；
/// 第 3 行起（展开时）横线 + 当前标签内容（body 多行文本 / headers k/v 表）。
pub fn editor_lines(
  editor : EditorState,
  max_width~ : Int32 = 57,
  workspace~ : String = "",
) -> Array[DetailLine] {
  let lines : Array[DetailLine] = []
  let method_sel = editor.active == EditField::Method
  let url_sel = editor.active == EditField::Url
  // 第 0 行：请求标题行（含命名空间）
  lines.push(
    request_title_line(workspace, editor.path, editor.name.text(), max_width~),
  )
  // 第 1 行：[METHOD] + URL 同一行，URL 围绕光标水平滚动
  let uri_spans : Array[Span] = [
    Span::new("[", style_title),
    Span::new(editor.verb, if method_sel { style_cursor } else { style_active }),
    Span::new("] ", style_title),
    Span::new(
      if url_sel {
        "> "
      } else {
        "  "
      },
      if url_sel {
        style_title
      } else {
        style_dim
      },
    ),
  ]
  let uri_chars = editor.url.text().to_array()
  let url_caret = clamp(editor.url.caret, 0, uri_chars.length())
  let prefix_w = method_pill_width(editor.verb)
  let uri_budget = max(max_width - prefix_w - 2, 4)
  if url_sel {
    let (win_start, win_end) = uri_window(uri_chars, url_caret, uri_budget)
    if win_start > 0 {
      uri_spans.push(Span::new("‹", style_dim))
    }
    let before = slice_chars(uri_chars, win_start, url_caret)
    if before != "" {
      uri_spans.push(Span::new(before, style_default))
    }
    let at = slice_chars(uri_chars, url_caret, url_caret + 1)
    uri_spans.push(Span::new(if at == "" { " " } else { at }, style_cursor))
    let after = slice_chars(uri_chars, url_caret + 1, win_end)
    if after != "" {
      uri_spans.push(Span::new(after, style_default))
    }
    if win_end < uri_chars.length() {
      uri_spans.push(Span::new("›", style_dim))
    }
  } else if editor.url.is_empty() {
    uri_spans.push(Span::new("(enter url)", style_dim))
  } else {
    uri_spans.push(
      Span::new(
        truncate_keep_tail(editor.url.text(), uri_budget),
        style_default,
      ),
    )
  }
  lines.push(DetailLine::new(uri_spans, None))
  // 第 2 行：标签行（与响应区共用 `[- 已显示] [+ 未显示]` 语法，支持同时折叠）
  let body_open = editor.tab == Some(RequestTab::Body)
  let headers_open = editor.tab == Some(RequestTab::Headers)
  let auth_open = editor.tab == Some(RequestTab::Auth)
  let body_label = tab_label(
    body_open,
    "body",
    if editor.body.is_empty() {
      Some(0)
    } else {
      None
    },
  )
  let headers_label = tab_label(
    headers_open,
    "headers",
    if editor.headers.is_empty() {
      Some(0)
    } else {
      Some(editor.headers.length())
    },
  )
  let auth_label = auth_tab_label(auth_open, editor.auth_config())
  let tabs = tab_line([
    (body_label, body_open),
    (headers_label, headers_open),
    (auth_label, auth_open),
  ])
  if editor.active == EditField::Tab {
    lines.push(
      DetailLine::new([Span::new("> ", style_title), ..tabs.spans], None),
    )
  } else {
    lines.push(tabs)
  }
  // 第 3 行起：仅在有标签展开时画横线与内容
  let (caret_line, caret_col) = caret_line_and_col(editor.body)
  match editor.tab {
    Some(RequestTab::Body) => {
      lines.push(separator_line(1))
      let text_lines = editor.body
        .text()
        .split("\n")
        .map(fn(line) { line.to_owned() })
        .collect()
      let active = editor.active == EditField::Body
      for index, text_line in text_lines {
        let spans : Array[Span] = []
        if active && index == caret_line {
          let chars : Array[Char] = text_line.to_array()
          let caret = clamp(caret_col, 0, chars.length())
          let before = slice_chars(chars, 0, caret)
          let at = slice_chars(chars, caret, caret + 1)
          let after = slice_chars(chars, caret + 1, chars.length())
          if before != "" {
            spans.push(Span::new(before, style_default))
          }
          spans.push(Span::new(if at == "" { " " } else { at }, style_cursor))
          if after != "" {
            spans.push(Span::new(after, style_default))
          }
        } else {
          spans.push(Span::new(text_line, style_default))
        }
        lines.push(DetailLine::new(spans, None))
      }
    }
    Some(RequestTab::Headers) => {
      lines.push(separator_line(1))
      let key_width = max_header_key_width(editor)
      let pad_width = max(key_width + 2, 2)
      for index, row in editor.headers {
        let selected = index == editor.header_index
        let key_active = selected && editor.active == EditField::HeaderKey
        let val_active = selected && editor.active == EditField::HeaderValue
        let mark = if selected { "> " } else { "  " }
        let key = row.key.text()
        let spans : Array[Span] = [Span::new(mark, style_title)]
        if key_active {
          append_caret_spans(spans, key, row.key.caret, style_key)
          let pad = max(pad_width - display_width(key), 0)
          if pad > 0 {
            spans.push(Span::new(spaces(pad), style_key))
          }
        } else {
          let head = pad_to_width(truncate_to_width(key, key_width), pad_width)
          spans.push(Span::new(pad_to_width(head, pad_width), style_key))
        }
        spans.push(Span::new(":", style_dim))
        spans.push(Span::new(" ", style_default))
        if val_active {
          append_caret_spans(
            spans,
            row.value.text(),
            row.value.caret,
            style_active,
          )
        } else {
          spans.push(Span::new(row.value.text(), style_default))
        }
        lines.push(DetailLine::new(spans, None))
      }
      if editor.headers.is_empty() {
        lines.push(
          DetailLine::plain(
            if editor.active == EditField::Tab {
              "> add header"
            } else {
              "  add header"
            },
            style_dim,
          ),
        )
      }
    }
    Some(RequestTab::Auth) => {
      lines.push(separator_line(1))
      let type_active = editor.active == EditField::AuthType
      let mark = if type_active { "> " } else { "  " }
      lines.push(
        DetailLine::new(
          [
            Span::new(mark, style_title),
            Span::new("[", style_title),
            Span::new(
              editor.auth_type.label(),
              if type_active {
                style_cursor
              } else {
                style_active
              },
            ),
            Span::new("]", style_title),
          ],
          None,
        ),
      )
      match editor.auth_type {
        NoAuth => ()
        Bearer =>
          lines.push(
            auth_input_line(
              "token",
              editor.auth_token,
              editor.active == EditField::AuthField1,
            ),
          )
        Basic => {
          lines.push(
            auth_input_line(
              "username",
              editor.auth_username,
              editor.active == EditField::AuthField1,
            ),
          )
          lines.push(
            auth_input_line(
              "password",
              editor.auth_password,
              editor.active == EditField::AuthField2,
            ),
          )
        }
        ApiKey => {
          lines.push(
            auth_input_line(
              "key",
              editor.auth_key,
              editor.active == EditField::AuthField1,
            ),
          )
          lines.push(
            auth_input_line(
              "value",
              editor.auth_value,
              editor.active == EditField::AuthField2,
            ),
          )
          lines.push(
            auth_pills_line(
              "in",
              auth_in_options(),
              editor.auth_in,
              editor.active == EditField::AuthIn,
            ),
          )
        }
      }
      match auth_preview_line(editor) {
        Some(line) => lines.push(line)
        None => ()
      }
    }
    None => ()
  }
  lines
}

///|
/// 内联分段选择行：`> type      : [noauth]  bearer  basic  apikey`。
fn auth_pills_line(
  label : String,
  options : Array[String],
  current : String,
  active : Bool,
) -> DetailLine {
  let mark = if active { "> " } else { "  " }
  let spans : Array[Span] = [
    Span::new(mark, style_title),
    Span::new(pad_to_width(label, 10), style_key),
    Span::new(": ", style_dim),
  ]
  for i, option in options {
    if i > 0 {
      spans.push(Span::new("  ", style_default))
    }
    let is_selected = option == current
    if is_selected {
      let pill = "[\{option}]"
      spans.push(
        Span::new(pill, if active { style_cursor } else { style_active }),
      )
    } else {
      spans.push(Span::new(option, style_dim))
    }
  }
  DetailLine::new(spans, None)
}

///|
/// 根据面板内列偏移反算点击了哪个分段选项。
pub fn auth_pill_at_col(
  options : Array[String],
  current : String,
  col_in_pane : Int32,
) -> String? {
  let mut x : Int32 = 14
  for i, option in options {
    if i > 0 {
      x = x + 2
    }
    let w = display_width(option) + (if option == current { 2 } else { 0 })
    if col_in_pane >= x && col_in_pane < x + w {
      return Some(option)
    }
    x = x + w
  }
  None
}

///|
/// 预览 auth 自动生成的请求头或 query 参数；若被显式同名头覆盖则给出提示。
fn auth_preview_line(editor : EditorState) -> DetailLine? {
  let auth = editor.auth_config()
  match auth.header() {
    Some((key, value)) =>
      if has_header_ci(editor.header_pairs(), key) {
        Some(
          DetailLine::plain(
            "  note: overridden by explicit \{key} header",
            style_warn,
          ),
        )
      } else {
        Some(DetailLine::plain("  → \{key}: \{value}", style_dim))
      }
    None =>
      match auth.query_param() {
        Some((key, value)) =>
          Some(DetailLine::plain("  → query: ?\{key}=\{value}", style_dim))
        None => None
      }
  }
}

///|
fn auth_input_line(
  label : String,
  buf : TextBuffer,
  active : Bool,
) -> DetailLine {
  let mark = if active { "> " } else { "  " }
  let spans : Array[Span] = [
    Span::new(mark, style_title),
    Span::new(pad_to_width(label, 10), style_key),
    Span::new(": ", style_dim),
  ]
  if active {
    append_caret_spans(spans, buf.text(), buf.caret, style_active)
  } else if buf.is_empty() {
    spans.push(Span::new("(empty)", style_dim))
  } else {
    spans.push(Span::new(buf.text(), style_default))
  }
  DetailLine::new(spans, None)
}

///|
/// 结构化 k/v 表对齐用的 key 列宽。
fn max_header_key_width(editor : EditorState) -> Int32 {
  let mut width = 14
  for row in editor.headers {
    width = max(width, display_width(row.key.text()))
  }
  min(width, 24)
}

///|
/// 把一段单行文本按光标位置拆成「前 / 光标格（反白）/ 后」三个 span 追加到 `spans`。
fn append_caret_spans(
  spans : Array[Span],
  text : String,
  caret_pos : Int32,
  style : Style,
) -> Unit {
  let chars = text.to_array()
  let caret = clamp(caret_pos, 0, chars.length())
  let before = slice_chars(chars, 0, caret)
  let at = slice_chars(chars, caret, caret + 1)
  let after = slice_chars(chars, caret + 1, chars.length())
  if before != "" {
    spans.push(Span::new(before, style))
  }
  spans.push(Span::new(if at == "" { " " } else { at }, style_cursor))
  if after != "" {
    spans.push(Span::new(after, style))
  }
}
