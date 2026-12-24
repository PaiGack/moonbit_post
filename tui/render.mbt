// Derived from PaiGack/moonbit_dive tui/render.mbt
// https://github.com/PaiGack/dive/blob/main/tui/render.mbt
// Apache-2.0 (见仓库根 LICENSE / NOTICE)
// 改写：数据源由 @layer_tree / @image_analysis 换成 collection（请求树 + 请求/响应详情）

///|
/// L2 画一帧。
///
/// 几何全部来自 `Layout`（分栏 + 边框 + 内容区），一块面板交给 `components.mbt`
/// 里的一个组件画；这一层只负责「按什么顺序画、画什么内容」。
///
/// 「画什么」和「数据从哪来」仍然分开：视图状态（光标、折叠）来自 `ListView`，
/// 右侧面板的内容来自 `DetailSource`（选中项 + 插值后的请求 + 响应状态）。
/// 渲染函数只读这两份，不改动它们。
#derive(Debug)
pub(all) struct Frame {
  layout : Layout
  view : ListView
  /// collection 的名字（标题行用）
  title : String
  /// 详情面板数据源；空表示没有选中项
  details : DetailSource?
  /// 上一次响应的状态
  response : ResponseState
  /// 当前聚焦的面板
  mut focus : Focus
  /// 详情面板的滚动位置
  detail_scroll : Viewport
  /// 帮助浮层是否展开（`layout.help_visible` 已经收了「放不下」的情况）
  help_visible : Bool
  /// P3：响应视图（body / headers / raw）
  response_view : ResponseView
  /// P3：折叠的 JSON 节点路径
  folds : Map[String, Unit]
  /// P3：详情面板光标所在行
  detail_cursor : Int32
  /// P3：编辑器（非空时画模态浮层）
  editor : EditorState?
  /// P3：过滤输入态
  filter_input : Bool
  /// 状态行的临时消息（保存 / 导入 / 失败原因）
  status : String?
  /// 临时消息是不是错误（标红）
  status_error : Bool
  /// 等待确认删除的请求 id（`y` 确认）
  confirm_delete : String?
  /// 导入文件的选择器
  importer : ImportState?
  /// env 编辑器
  env_editor : EnvEditorState?
}

///|
/// 画一整帧。
///
/// 顺序：标题行 → 两个主面板的框 → 主体内容 → 状态行 → 帮助浮层（最后画，
/// 压在别的面板之上）。
pub fn draw(screen : Screen, frame : Frame) -> Unit {
  let layout = frame.layout
  draw_header(screen, layout, frame)
  for pane in layout.panes {
    paint_pane(screen, pane, is_focused_pane(frame, pane.id))
  }
  draw_list_pane(screen, layout, frame)
  draw_detail_pane(screen, layout, frame)
  draw_status_bar(screen, layout, frame)
  if frame.help_visible {
    draw_help(screen, layout, frame)
  }
  match frame.editor {
    Some(editor) => draw_editor(screen, layout, frame, editor)
    None => ()
  }
  match frame.importer {
    Some(importer) => draw_importer(screen, layout, frame, importer)
    None => ()
  }
  match frame.env_editor {
    Some(editor) => draw_env_editor(screen, layout, frame, editor)
    None => ()
  }
  match frame.confirm_delete {
    Some(_) => draw_delete_confirm(screen, layout, frame)
    None => ()
  }
}

///|
/// 该面板是不是当前焦点所在。
fn is_focused_pane(frame : Frame, id : PaneId) -> Bool {
  id == focus_pane_id(frame.focus)
}

///|
/// 标题行：左对齐工具名与数据源名，右对齐当前响应状态。
fn draw_header(screen : Screen, layout : Layout, frame : Frame) -> Unit {
  screen.clear_row(layout.header_row)
  let mark = status_mark(frame)
  let mark_width = display_width(mark)
  if mark_width >= layout.cols {
    screen.write_text(
      0,
      layout.header_row,
      truncate_to_width(mark, layout.cols),
    )
    return
  }
  let title_width = layout.cols - mark_width - 1
  let title = "mpost  \{frame.title}"
  screen.write_text(0, layout.header_row, pad_to_width(title, title_width))
  screen.write_text(layout.cols - mark_width, layout.header_row, mark)
}

///|
/// 标题行右侧那句话。
fn status_mark(frame : Frame) -> String {
  match frame.response {
    Idle => "idle"
    Sending => "sending..."
    Received(outcome) =>
      "\{outcome.status}  \{outcome.elapsed_ms}ms  \{human_size(outcome.size())}"
    Failed(_) => "failed"
  }
}

///|
/// 左栏：请求树。光标行左侧 `>`，文件夹前带 `-`/`+`（展开/收起），
/// 请求行右侧对齐 HTTP 方法。
fn draw_list_pane(screen : Screen, layout : Layout, frame : Frame) -> Unit {
  let pane = match layout.pane(PaneId::List) {
    Some(pane) => pane
    None => return
  }
  clear_pane(screen, pane)
  let view = frame.view
  let width = pane.inner_width()
  let height = pane.inner_height()
  let (origin_col, origin_row) = (pane.inner_left(), pane.inner_top())
  let focused = frame.focus == Focus::List
  for row = 0; row < height; row = row + 1 {
    let index = view.offset + row
    if index < 0 || index >= view.visible.length() {
      continue
    }
    let item = view.visible[index]
    let selected = index == view.cursor
    screen.write_styled(
      origin_col,
      origin_row + row,
      format_row(item, view, width, selected, focused),
      row_style(item, selected),
    )
  }
  if view.visible.length() == 0 {
    screen.write_text(
      origin_col,
      origin_row,
      truncate_to_width("(empty workspace: a new request / i import)", width),
    )
    if height > 1 {
      screen.write_text(
        origin_col,
        origin_row + 1,
        truncate_to_width("", width),
      )
    }
  }
  paint_overflow_hint(screen, pane, view.offset + height, view.visible.length())
}

///|
/// 行上色：文件夹用标题色（加粗），请求行默认。
///
/// 光标行不换色：光标位置已经由 `>` / `:` 标出来，再叠一层颜色只会让
/// 「光标在哪」和「这行是什么」互相盖住。
fn row_style(item : Row, selected : Bool) -> Style {
  if selected {
    return style_default
  }
  if item.is_folder {
    style_title
  } else {
    style_default
  }
}

///|
/// 单行文本：`> ` + 缩进 + 折叠标记 + 名称 …… 右对齐方法。
fn format_row(
  item : Row,
  view : ListView,
  width : Int32,
  selected : Bool,
  focused : Bool,
) -> String {
  let cursor = if !selected {
    " "
  } else if focused {
    ">"
  } else {
    // 焦点不在树上：光标行仍在，但不再宣称「按下去就动它」
    ":"
  }
  let indent = spaces(max((item.depth - 1) * 2, 0))
  let marker = if item.is_folder {
    if view.collapsed.contains(item.path) {
      "+ "
    } else {
      "- "
    }
  } else {
    "  "
  }
  let lead = "\{cursor} \{indent}\{marker}"
  let lead_width = display_width(lead)
  let tail = if item.is_folder { "" } else { item.http_method }
  let tail_width = display_width(tail)
  let name_budget = max(width - lead_width - tail_width - 1, 1)
  let name = pad_to_width(
    truncate_to_width(item.name, name_budget),
    name_budget,
  )
  pad_to_width("\{lead}\{name} \{tail}", width)
}

///|
/// 右栏：选中项 + 插值后的请求 + 响应，按 `frame.detail_scroll` 滚动。
///
/// 行由 `detail_view.mbt` 现算（带样式片段 + 折叠路径），这里只负责把片段
/// 落到画布上；焦点在详情面板时，光标行左侧多一个 `>`。
fn draw_detail_pane(screen : Screen, layout : Layout, frame : Frame) -> Unit {
  let pane = match layout.pane(PaneId::Detail) {
    Some(pane) => pane
    None => return
  }
  clear_pane(screen, pane)
  let lines = match frame.details {
    Some(details) =>
      detail_lines_for(details, frame.response, {
        view: frame.response_view,
        folds: frame.folds,
      })
    None => [DetailLine::plain("(no selection)", style_default)]
  }
  frame.detail_scroll.set_content(lines.length())
  let height = pane.inner_height()
  let width = pane.inner_width()
  let (origin_col, origin_row) = (pane.inner_left(), pane.inner_top())
  let focused = frame.focus == Focus::Detail
  for row = 0; row < height; row = row + 1 {
    match frame.detail_scroll.line_at(row) {
      Some(index) => {
        let line = lines[index]
        let selected = focused && index == frame.detail_cursor
        if selected {
          let marker : Array[Span] = [
            Span::new("> ", style_title),
            ..line.spans,
          ]
          write_spans(screen, origin_col, origin_row + row, width, marker)
        } else {
          write_spans(screen, origin_col, origin_row + row, width, line.spans)
        }
      }
      None => ()
    }
  }
  paint_overflow_hint(
    screen,
    pane,
    frame.detail_scroll.offset + height,
    lines.length(),
  )
}

///|
/// 响应区按状态码上色：2xx 绿、3xx 黄、4xx/5xx 红，失败红。
pub fn response_style(response : ResponseState) -> Style {
  match response {
    Received(outcome) => {
      let code = outcome.status
      if code >= 200 && code < 300 {
        style_added
      } else if code >= 300 && code < 400 {
        style_modified
      } else {
        style_removed
      }
    }
    Failed(_) => style_removed
    Idle | Sending => style_default
  }
}

///|
/// 状态行：按键提示 + 光标位置。
fn draw_status_bar(screen : Screen, layout : Layout, frame : Frame) -> Unit {
  screen.clear_row(layout.status_row)
  let hint = if frame.confirm_delete is Some(_) {
    "delete request?  y confirm  any other key cancel"
  } else if frame.filter_input {
    "filter: /" + frame.view.query + "_   enter keep  esc clear"
  } else if frame.view.has_query() {
    "filter: /" + frame.view.query + "   / edit  esc quit"
  } else {
    match frame.focus {
      Focus::List =>
        "↑↓ move  enter send  a new  e edit  d delete  i import  v env  / filter  ? keys  q quit"
      Focus::Detail =>
        "↑↓ scroll  ←→ fold  s view  tab focus  ? keys  q quit"
    }
  }
  let position = if frame.view.visible.length() == 0 {
    "0/0"
  } else {
    "\{frame.view.cursor + 1}/\{frame.view.visible.length()}"
  }
  let position_width = display_width(position)
  let position_start = layout.cols - position_width
  if position_width < layout.cols {
    screen.write_text(position_start, layout.status_row, position)
  }
  // 有临时消息（保存成功 / 失败 / 导入中）就替掉按键提示：状态行只有一行，
  // 消息比键位表更值得让人看见；消息随下一次动作被新的覆盖。
  match frame.status {
    Some(message) =>
      screen.write_styled(
        0,
        layout.status_row,
        truncate_to_width(message, max(position_start - 1, 1)),
        if frame.status_error {
          style_removed
        } else {
          style_added
        },
      )
    None =>
      screen.write_text(
        0,
        layout.status_row,
        truncate_to_width(hint, max(position_start - 1, 1)),
      )
  }
}

///|
/// 帮助浮层：一段固定说明，按面板高度截断。
fn draw_help(screen : Screen, layout : Layout, frame : Frame) -> Unit {
  let pane = match layout.pane(PaneId::Help) {
    Some(pane) => pane
    None => return
  }
  clear_pane(screen, pane)
  let lines = [
    "list     ↑↓/jk move  ←→/hl fold-unfold  space fold  enter send", "list     ctrl+space fold all  g/G top-bottom  pgup/pgdn page",
    "detail   ↑↓/jk scroll  ←→/hl fold json  space fold  s view", "request  e edit  ctrl+s save  esc cancel",
    "edit     tab next  ←→ pick method/protocol  (a = new)", "work     a/n new  d delete  i import  v env (vars)",
    "global   / filter  tab/shift+tab focus  ? help  q/ctrl+c/esc quit", "mouse    click select  right click fold  wheel scroll  ctrl+click focus",
  ]
  let height = pane.inner_height()
  let (origin_col, origin_row) = (pane.inner_left(), pane.inner_top())
  for index, line in lines {
    if index >= height {
      break
    }
    screen.write_text(
      origin_col,
      origin_row + index,
      truncate_to_width(line, pane.inner_width()),
    )
  }
  let _ = frame
}

///|
/// 人类可读的字节数：`512 B` / `1.2 KB` / `3.4 MB`（1024 进制）。
pub fn human_size(bytes : Int32) -> String {
  if bytes < 0 {
    return "0 B"
  }
  if bytes < 1024 {
    return "\{bytes} B"
  }
  let units = ["KB", "MB", "GB", "TB"]
  let mut value = bytes.to_double() / 1024.0
  let mut unit = 0
  while value >= 1024.0 && unit < units.length() - 1 {
    value = value / 1024.0
    unit = unit + 1
  }
  "\{format_one_decimal(value)} \{units[unit]}"
}

///|
/// 一位小数，且整数时不留 `.0`。
fn format_one_decimal(value : Double) -> String {
  let scaled = (value * 10.0).round().to_int()
  let whole = scaled / 10
  let fraction = scaled % 10
  if fraction == 0 {
    "\{whole}"
  } else {
    "\{whole}.\{fraction}"
  }
}

///|
/// 长名字保留尾部（比保留头部更有信息量：`/very/long/.../name.txt`）。
pub fn truncate_keep_tail(text : String, width : Int32) -> String {
  if width <= 0 {
    return ""
  }
  if display_width(text) <= width {
    return text
  }
  let clusters = graphemes(text).to_array()
  let mut kept = ""
  let mut used = 0
  let mut index = clusters.length() - 1
  while index >= 0 {
    let width_of = display_width(clusters[index])
    if used + width_of > width - 3 {
      break
    }
    kept = "\{clusters[index]}\{kept}"
    used = used + width_of
    index = index - 1
  }
  "...\{kept}"
}

///|
pub extend Frame with @debug.Debug::{to_repr}

///|
/// 编辑器浮层（`e` 打开）：四栏 —— method / url / headers / body，
/// 当前字段标题高亮，光标反白一格。
///
/// 浮层盖在主体区域上（不重算 `Layout`：编辑器是模态的，底下是什么不重要）。
fn draw_editor(
  screen : Screen,
  layout : Layout,
  frame : Frame,
  editor : EditorState,
) -> Unit {
  let height_total = layout.body_bottom - layout.body_top + 1
  if height_total < 4 || layout.cols < 20 {
    return
  }
  let rect : Rect = {
    left: 1,
    top: layout.body_top,
    right: layout.cols - 2,
    bottom: layout.body_bottom,
  }
  let pane : Pane = {
    id: PaneId::Popup,
    rect,
    bordered: true,
    title: "edit request",
    focusable: false,
  }
  clear_pane(screen, pane)
  paint_pane(screen, pane, true)
  let width = pane.inner_width()
  let height = pane.inner_height()
  let left = pane.inner_left()
  let mut row = pane.inner_top()
  let bottom = pane.inner_bottom()
  let fields : Array[EditField] = edit_field_order()
  for field in fields {
    if row > bottom {
      break
    }
    let active = field == editor.active
    let title = (if active { "> " } else { "  " }) + field.label()
    screen.write_text(left, row, truncate_to_width(title, width))
    if active {
      screen.write_styled(
        left,
        row,
        truncate_to_width(title, width),
        style_active,
      )
    }
    row = row + 1
    // 下拉字段：画成 `[ GET ▾ ]`，当前项加粗，不是文本输入所以不落光标
    if field.is_select() {
      if row > bottom {
        break
      }
      let selected = editor.select_value(field)
      let widget = "[ " + selected + " v ]"
      let style = if active { style_active } else { style_default }
      screen.write_styled(left, row, truncate_to_width(widget, width), style)
      if active && width > display_width(widget) + 2 {
        screen.write_styled(
          left + display_width(widget) + 1,
          row,
          truncate_to_width(
            "←→ change",
            max(width - display_width(widget) - 1, 1),
          ),
          style_dim,
        )
      }
      row = row + 1
      continue
    }
    let buffer = editor.buffer(field)
    let lines = match field {
      EditField::Body => buffer.text().split("\n").collect()
      _ => [buffer.text()]
    }
    let shown = if field == EditField::Body {
      max(height - 9, 1)
    } else if field == EditField::Headers {
      4
    } else {
      1
    }
    let (caret_line, caret_col) = caret_line_and_col(buffer)
    let mut shown_lines = 0
    for line_text in lines {
      if row > bottom || shown_lines >= shown {
        break
      }
      let text : String = line_text.to_owned()
      if active && shown_lines == caret_line {
        let chars : Array[Char] = text.to_array()
        let caret = clamp(caret_col, 0, chars.length())
        let before = slice_chars(chars, 0, caret)
        let at = slice_chars(chars, caret, caret + 1)
        let after = slice_chars(chars, caret + 1, chars.length())
        let spans : Array[Span] = []
        if before != "" {
          spans.push(Span::new(before, style_default))
        }
        spans.push(Span::new(if at == "" { " " } else { at }, style_cursor))
        if after != "" {
          spans.push(Span::new(after, style_default))
        }
        write_spans(screen, left, row, width, spans)
      } else {
        screen.write_text(left, row, truncate_to_width(text, width))
      }
      row = row + 1
      shown_lines = shown_lines + 1
    }
  }
  if row <= bottom {
    let hint = "tab next field  ←→ change  ctrl+s save  esc cancel"
    screen.write_styled(left, bottom, truncate_to_width(hint, width), style_dim)
  }
  let _ = frame
}

///|
/// 光标落在第几行、该行第几个字符（body 多行字段用；光标按整段字符下标算）。
fn caret_line_and_col(buffer : TextBuffer) -> (Int32, Int32) {
  let caret = clamp(buffer.caret, 0, buffer.chars.length())
  let mut line = 0
  let mut col = 0
  for i = 0; i < caret; i = i + 1 {
    if buffer.chars[i] == '\n' {
      line = line + 1
      col = 0
    } else {
      col = col + 1
    }
  }
  (line, col)
}

///|
fn slice_chars(chars : Array[Char], start : Int32, end : Int32) -> String {
  let builder = StringBuilder()
  let from = max(start, 0)
  let to = min(end, chars.length())
  for i = from; i < to; i = i + 1 {
    builder.write_char(chars[i])
  }
  builder.to_string()
}
