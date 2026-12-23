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
}

///|
/// 该面板是不是当前焦点所在。
fn is_focused_pane(frame : Frame, id : PaneId) -> Bool {
  id == focus_pane_id(frame.focus)
}

///|
/// 标题行：左对齐 collection 名，右对齐光标位置与当前响应状态。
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
  let title = "postman  \{frame.title}"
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
      "\{outcome.status}  \{outcome.elapsed_ms}ms  \{human_size(outcome.body.length())}"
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
      truncate_to_width("(empty collection)", width),
    )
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
/// 详情面板的一行：文本 + 样式。
priv struct DetailLine {
  text : String
  style : Style
}

///|
/// 右栏：选中项 + 插值后的请求 + 响应，按 `frame.detail_scroll` 滚动。
///
/// 样式跟着**行**走（而不是按下标猜「响应从第几行开始」）：请求区与响应区的
/// 分界由 `detail_lines` 自己决定，加行减行都不会让颜色错位。
fn draw_detail_pane(screen : Screen, layout : Layout, frame : Frame) -> Unit {
  let pane = match layout.pane(PaneId::Detail) {
    Some(pane) => pane
    None => return
  }
  clear_pane(screen, pane)
  let lines = match frame.details {
    Some(details) => detail_lines(details, frame.response)
    None => [{ text: "(no selection)", style: style_default, }]
  }
  frame.detail_scroll.set_content(lines.length())
  let height = pane.inner_height()
  let (origin_col, origin_row) = (pane.inner_left(), pane.inner_top())
  for row = 0; row < height; row = row + 1 {
    match frame.detail_scroll.line_at(row) {
      Some(index) => {
        let line = lines[index]
        screen.write_styled(
          origin_col,
          origin_row + row,
          truncate_to_width(line.text, pane.inner_width()),
          line.style,
        )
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
/// 详情面板的文本行（带样式）。
///
/// 排版：上半是请求（方法 + URL / 说明 / 未定义变量 / header / body），
/// 中间一条 `--- response ---` 分界，下半是响应（状态行 / header / body）。
/// 请求区的未定义变量标红（`style_warn`），响应区按状态码上色。
fn detail_lines(
  details : DetailSource,
  response : ResponseState,
) -> Array[DetailLine] {
  let lines : Array[DetailLine] = []
  let warn = if details.undefined_vars.is_empty() {
    style_default
  } else {
    style_warn
  }
  match details.request {
    Some(request) => {
      lines.push({ text: "\{request.http_method} \{request.url}", style: warn, })
      match request.description {
        Some(description) if description != "" =>
          lines.push({
            text: truncate_to_width(description, 200),
            style: style_default,
          })
        _ => lines.push({ text: "", style: style_default, })
      }
      if details.undefined_vars.is_empty() {
        lines.push({ text: "", style: style_default, })
      } else {
        lines.push({
          text: "undefined vars: \{details.undefined_vars.join(", ")}",
          style: style_warn,
        })
      }
      lines.push({ text: "", style: style_default, })
      for (key, value) in request.headers {
        lines.push({ text: "\{key}: \{value}", style: header_style(value), })
      }
      match request.body {
        Some(body) => {
          lines.push({ text: "", style: style_default, })
          for body_line in body.split("\n") {
            lines.push({ text: body_line.to_owned(), style: style_default, })
          }
        }
        None => ()
      }
    }
    None =>
      match details.message {
        Some(message) => {
          lines.push({ text: details.name, style: style_title, })
          lines.push({ text: "", style: style_default, })
          lines.push({ text: message, style: style_dim, })
          lines.push({ text: "", style: style_default, })
        }
        None => {
          lines.push({ text: details.name, style: style_title, })
          lines.push({ text: "", style: style_default, })
          lines.push({ text: "", style: style_default, })
          lines.push({ text: "", style: style_default, })
        }
      }
  }
  lines.push({ text: "--- response ---", style: style_title, })
  let response_style = response_style(response)
  match response {
    Idle => lines.push({ text: "(press Enter to send)", style: style_dim, })
    Sending => lines.push({ text: "sending...", style: style_default, })
    Failed(message) =>
      lines.push({ text: "failed: \{message}", style: style_removed, })
    Received(outcome) => {
      lines.push({
        text: "\{outcome.status} \{outcome.reason}  \{outcome.elapsed_ms}ms  \{human_size(outcome.body.length())}",
        style: response_style,
      })
      lines.push({ text: "", style: style_default, })
      for (key, value) in outcome.headers {
        lines.push({ text: "\{key}: \{value}", style: response_style, })
      }
      lines.push({ text: "", style: style_default, })
      for line in outcome.body.split("\n") {
        lines.push({
          text: truncate_to_width(line.to_owned(), 300),
          style: response_style,
        })
      }
    }
  }
  lines
}

///|
/// header 行样式：值里还留着 `{{var}}`（未定义变量原样保留）就标红。
fn header_style(value : String) -> Style {
  if value.contains("{{") {
    style_warn
  } else {
    style_default
  }
}

///|
/// 状态行：按键提示 + 光标位置。
fn draw_status_bar(screen : Screen, layout : Layout, frame : Frame) -> Unit {
  screen.clear_row(layout.status_row)
  let hint = match frame.focus {
    Focus::List =>
      "↑↓ move  enter send  space fold  tab focus  ? keys  q quit"
    Focus::Detail => "↑↓ scroll  tab focus  ? keys  q quit"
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
  let hint_limit = if position_start <= 0 {
    position_start
  } else {
    position_start
  }
  screen.write_text(
    0,
    layout.status_row,
    truncate_to_width(hint, max(hint_limit - 1, 1)),
  )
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
    "list     ↑↓/jk move  space/enter fold  ctrl+space fold all", "list     ←→/hl fold-unfold  g/G top-bottom  pgup/pgdn page",
    "request  enter send  tab next focus  shift+tab prev focus", "detail   ↑↓ scroll  pgup/pgdn page  g/G top-bottom",
    "global   ? help  q/esc quit  ctrl+c quit", "mouse    click select  right click fold  wheel scroll",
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
