///|
/// 请求编辑的**就地**表单视图（#53 + 方案 §3.5）：编辑态下右栏 `request` 面板
/// 是「请求行 + 标签行 + 横线 + 当前标签内容」，与浏览态同位置、同视觉。
///
/// 行构造是纯函数（不碰终端）：`render.mbt` 拿它画，`app.mbt` 拿它算旋转位置。

///|
/// 编辑光标落在第几行（从 0 起，与 `editor_lines` 的下标对齐）。
pub fn editor_caret_line(editor : EditorState) -> Int32 {
  match editor.active {
    EditField::Method | EditField::Scheme | EditField::Url => 0
    EditField::Tab => 1
    EditField::Body =>
      if editor.tab == RequestTab::Body {
        3 + caret_line_offset(editor.body)
      } else {
        1
      }
    EditField::HeaderKey | EditField::HeaderValue =>
      if editor.tab == RequestTab::Headers {
        3 + clamp(editor.header_index, 0, max(editor.headers.length() - 1, 0))
      } else {
        1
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
/// 请求编辑态要画的行：
/// 第 0 行 `── [POST v] [https v] /auth/login ──`；
/// 第 1 行 `[+ body]  [- headers (2)]`（内容标签单选展开）；
/// 第 2 行横线；第 3 行起是当前标签内容（body 多行文本 / headers k/v 表）。
pub fn editor_lines(editor : EditorState) -> Array[DetailLine] {
  let lines : Array[DetailLine] = []
  let method_sel = editor.active == EditField::Method
  let scheme_sel = editor.active == EditField::Scheme
  let url_sel = editor.active == EditField::Url
  // 第 0 行：method / protocol / uri 同行
  let banner : Array[Span] = [
    Span::new("── [", style_title),
    Span::new(editor.verb, if method_sel { style_cursor } else { style_active }),
    Span::new(" v] [", style_title),
    Span::new(
      scheme_label(editor.scheme),
      if scheme_sel {
        style_cursor
      } else {
        style_active
      },
    ),
    Span::new(" v] ", style_title),
  ]
  let (caret_line, caret_col) = caret_line_and_col(editor.url)
  let uri_chars = editor.url.text().to_array()
  let url_caret = clamp(caret_col, 0, uri_chars.length())
  if url_sel && caret_line == 0 {
    banner.push(Span::new(slice_chars(uri_chars, 0, url_caret), style_default))
    let at = slice_chars(uri_chars, url_caret, url_caret + 1)
    banner.push(Span::new(if at == "" { " " } else { at }, style_cursor))
    banner.push(
      Span::new(
        slice_chars(uri_chars, url_caret + 1, uri_chars.length()),
        style_default,
      ),
    )
  } else {
    banner.push(Span::new(editor.url.text(), style_default))
  }
  banner.push(Span::new(" ──", style_title))
  lines.push(DetailLine::new(banner, None))
  // 第 1 行：标签行（与响应区共用 `[- 已显示] [+ 未显示]` 语法）
  let body_label = tab_label(
    editor.tab == RequestTab::Body,
    "body",
    if editor.body.is_empty() {
      Some(0)
    } else {
      None
    },
  )
  let headers_label = tab_label(
    editor.tab == RequestTab::Headers,
    "headers",
    if editor.headers.is_empty() {
      Some(0)
    } else {
      Some(editor.headers.length())
    },
  )
  let tabs = tab_line([
    (body_label, editor.tab == RequestTab::Body),
    (headers_label, editor.tab == RequestTab::Headers),
  ])
  if editor.active == EditField::Tab {
    lines.push(
      DetailLine::new([Span::new("> ", style_title), ..tabs.spans], None),
    )
  } else {
    lines.push(tabs)
  }
  // 第 2 行：横线
  lines.push(separator_line(1))
  // 第 3 行起：当前标签内容
  match editor.tab {
    RequestTab::Body => {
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
    RequestTab::Headers => {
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
  }
  lines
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
