///|
/// 请求编辑的**就地**表单视图（#53）：编辑态下右栏 `request` 面板不再是响应详情，
/// 而是这几行可编辑字段 —— 左栏请求树照旧可见，`Esc` 退出后响应区原样回来。
///
/// 行构造是纯函数（不碰终端）：`render.mbt` 拿它画，`app.mbt` 拿它算
/// 「光标在哪一行」把视口滚过去。

///|
/// 字段名那一列的宽度：最长的是 `protocol`（8 列），补一格分隔。
let field_label_width : Int32 = 9

///|
/// 一个字段占几行：下拉字段 1 行，文本字段按换行数算。
fn editor_field_line_count(editor : EditorState, field : EditField) -> Int32 {
  if field.is_select() {
    return 1
  }
  let mut count = 1
  for ch in editor.buffer(field).text() {
    if ch == '\n' {
      count = count + 1
    }
  }
  count
}

///|
/// 编辑光标落在第几行（从 0 起，与 `editor_lines` 的下标对齐）——
/// 视口要滚到这一行才看得见在改哪儿。
pub fn editor_caret_line(editor : EditorState) -> Int32 {
  let mut line = 0
  for field in edit_field_order() {
    if field == editor.active {
      if field.is_select() {
        return line
      }
      let (caret_line, _) = caret_line_and_col(editor.buffer(field))
      return line + caret_line
    }
    line = line + editor_field_line_count(editor, field)
  }
  line
}

///|
/// 编辑态右栏要画的行：六个字段，现行字段标题高亮、文本字段画出反白光标，
/// 下拉字段画成 `[ GET v ]` 并附一句 `←→ change`。
///
/// 第一行是字段名那一列（`method` / `name` / `protocol` / `uri` / `headers` / `body`），
/// 现行字段前面加 `>` 当行标记——与详情面板的光标标记同一个视觉语言。
pub fn editor_lines(editor : EditorState) -> Array[DetailLine] {
  let lines : Array[DetailLine] = []
  for field in edit_field_order() {
    let active = field == editor.active
    let gutter = if active { "> " } else { "  " }
    let label = pad_to_width(field.label(), field_label_width)
    let head_style = if active { style_active } else { style_dim }
    if field.is_select() {
      let selected = editor.select_value(field)
      let spans : Array[Span] = [
        Span::new(gutter, head_style),
        Span::new(label, head_style),
        Span::new("[ ", style_default),
        Span::new(selected, if active { style_active } else { style_default }),
        Span::new(" v ]", style_default),
      ]
      if active {
        spans.push(Span::new("   ←→ change", style_dim))
      }
      lines.push(DetailLine::new(spans, None))
      continue
    }
    let buffer = editor.buffer(field)
    let (caret_line, caret_col) = caret_line_and_col(buffer)
    let text_lines = buffer
      .text()
      .split("\n")
      .map(fn(line) { line.to_owned() })
      .collect()
    let mut index = 0
    for text_line in text_lines {
      let spans : Array[Span] = []
      if index == 0 {
        spans.push(Span::new(gutter, head_style))
        spans.push(Span::new(label, head_style))
      } else {
        spans.push(Span::new(spaces(2 + field_label_width), style_default))
      }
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
      index = index + 1
    }
  }
  lines
}
