// Derived from PaiGack/moonbit_dive tui/render.mbt
// https://github.com/PaiGack/dive/blob/main/tui/render.mbt
// Apache-2.0 (见仓库根 LICENSE / NOTICE)
// 改写：数据源由 @layer_tree / @image_analysis 换成 collection（请求树 + 请求/响应详情）

///|
/// L2 画一帧。
///
/// 几何全部来自 `Layout`，一块面板交给 `components.mbt` 里的一个组件画；
/// 这一层只负责「按什么顺序画、画什么内容」。
///
/// 视觉骨架（方案 §3.1）：行 0 命令带（版本 + `.mpost` / env 路径 + 编辑态 `[edit]`）、
/// 行 1..22 左栏 `workspace` 直角框（22 列）+ 右侧横线分节的 request / response
/// （57 列，`── response ───` 固定分隔行）、行 23 状态行。
#derive(Debug)
pub(all) struct Frame {
  layout : Layout
  view : ListView
  /// collection 的名字（左栏框标题）
  title : String
  /// 顶部命令带展示的 `.mpost` 目录与激活 env 路径
  workspace_paths : WorkspacePaths
  /// 详情面板数据源；空表示没有选中项
  details : DetailSource?
  /// 上一次响应的状态（由 `responses` 按路径同步）
  response : ResponseState
  /// 当前聚焦的面板
  mut focus : Focus
  /// 请求区（右栏上段）的滚动位置
  request_scroll : Viewport
  /// 响应区（右栏下段）的滚动位置
  response_scroll : Viewport
  /// 兼容旧称：指向 `request_scroll`
  detail_scroll : Viewport
  /// 帮助浮层是否展开（`layout.help_visible` 已经收了「放不下」的情况）
  help_visible : Bool
  /// 响应视图（body / headers / raw）；`None` 表示全部折叠
  response_view : ResponseView?
  /// 请求内容标签（body / headers，支持同时折叠为 None）
  request_tab : RequestTab?
  /// 是否展示内置请求头（默认隐藏）
  show_builtin_headers : Bool
  /// 是否显示 auth 敏感字段（默认隐藏）
  show_auth_secrets : Bool
  /// 折叠的 JSON 节点路径
  folds : Map[String, Unit]
  /// 请求区光标所在行
  request_cursor : Int32
  /// 响应区光标所在行
  response_cursor : Int32
  /// P3：详情面板光标所在行（兼容旧称）
  detail_cursor : Int32
  /// 响应区水平滚动列偏移
  response_hscroll : Int32
  /// 请求区标签行水平滚动偏移
  request_tab_hscroll : Int32
  /// 响应区标签行水平滚动偏移
  response_tab_hscroll : Int32
  /// 预计算的响应区行缓存（为空时由 `draw_response_pane` 现场计算）
  response_lines : Array[DetailLine]?
  /// P3：编辑器（非空时画就地表单）
  editor : EditorState?
  /// P3：过滤输入态
  filter_input : Bool
  /// 状态行的临时消息（保存 / 导入 / 失败原因）
  status : String?
  /// 临时消息是不是错误（标红）
  status_error : Bool
  /// 等待确认删除的请求 id（`y` 确认）
  confirm_delete : String?
  /// 等待确认退出（`y` 确认）
  confirm_quit : Bool
  /// 退出确认当前选中项：`false` 为取消，`true` 为确认退出
  confirm_quit_yes : Bool
  /// 导入文件的选择器
  importer : ImportState?
  /// `file` / `formdata` 文件路径选择器
  file_picker : FilePickerState?
  /// env 编辑器
  env_editor : EnvEditorState?
  /// 环境管理器（`V`）
  env_manager : EnvManagerState?
  /// 环境类 effect 是否在途（管理器底部提示 `working…`）
  env_busy : Bool
  /// workspace 设置浮层（请求限制与 TLS / 重定向选项）
  settings_editor : SettingsEditorState?
}

///|
/// 画一整帧。
pub fn draw(screen : Screen, frame : Frame) -> Unit {
  let layout = frame.layout
  draw_header(screen, layout, frame)
  for pane in layout.panes {
    let focused = if layout.single_column && pane.id == PaneId::List {
      true
    } else {
      is_focused_pane(frame, pane.id)
    }
    paint_pane(screen, pane, focused)
  }
  if layout.single_column {
    match frame.focus.canonical() {
      Focus::Request | Focus::Detail => draw_request_pane(screen, layout, frame)
      Focus::Response => draw_response_pane(screen, layout, frame)
      Focus::List => draw_list_pane(screen, layout, frame)
    }
  } else {
    draw_list_pane(screen, layout, frame)
    draw_request_pane(screen, layout, frame)
    draw_response_pane(screen, layout, frame)
  }
  draw_status_bar(screen, layout, frame)
  if frame.help_visible {
    draw_help(screen, layout, frame)
  }
  match frame.importer {
    Some(importer) => draw_importer(screen, layout, frame, importer)
    None => ()
  }
  match frame.file_picker {
    Some(picker) => draw_file_picker(screen, layout, frame, picker)
    None => ()
  }
  match frame.env_editor {
    Some(editor) => draw_env_editor(screen, layout, frame, editor)
    None => ()
  }
  match frame.env_manager {
    Some(manager) => draw_env_manager(screen, layout, frame, manager)
    None => ()
  }
  match frame.settings_editor {
    Some(editor) => draw_settings_editor(screen, layout, frame, editor)
    None => ()
  }
  if frame.workspace_paths.show_paths {
    draw_paths_popup(screen, layout, frame)
  }
  match frame.confirm_delete {
    Some(_) => draw_delete_confirm(screen, layout, frame)
    None => ()
  }
  if frame.confirm_quit {
    draw_quit_confirm(screen, layout, frame.confirm_quit_yes)
  }
  match frame.editor {
    Some(editor) if editor.method_menu_open =>
      draw_method_dropdown(screen, layout, editor)
    Some(editor) if editor.auth_menu_open =>
      draw_auth_dropdown(screen, layout, editor)
    Some(editor) if editor.body_menu_open =>
      draw_body_dropdown(screen, layout, editor)
    Some(editor) =>
      match editor.body_tree {
        Some(tree) if tree.kind_menu_open =>
          draw_kind_dropdown(
            screen,
            layout,
            editor,
            scroll_offset=frame.request_scroll.offset,
          )
        _ => ()
      }
    _ => ()
  }
}

///|
/// 绘制分节横线：左栏右竖线 `│` 接 `├`（中间分节）或 `┴`（底边收口），右栏横线铺到屏幕右缘。
fn draw_section_rule(
  screen : Screen,
  row : Int32,
  left_end : Int32,
  cols : Int32,
  top~ : Bool,
) -> Unit {
  if left_end >= 0 && left_end < cols {
    screen.set(left_end, row, if top { "├" } else { "┴" })
  }
  for col = left_end + 1; col < cols; col = col + 1 {
    screen.set(col, row, "─")
  }
}

///|
/// 该面板是不是当前焦点所在。编辑态（`i`）下键盘归请求表单，所以请求区算聚焦。
fn is_focused_pane(frame : Frame, id : PaneId) -> Bool {
  match frame.editor {
    Some(_) => id == PaneId::Request
    None => id == focus_pane_id(frame.focus)
  }
}

///|
/// 命令带（行 0）：左为 `mpost v0.1.0` + 用 `│` 分段的 `workspace:` / `env:` 路径，
/// 编辑态右端额外显示小写 `[edit]`；`[SEND]` 在请求顶线末尾（见
/// `draw_request_pane`）。`workspace:` 走 `display_path`（auto/cwd/home/abs，
/// 默认最短优先）；`env:` 只显示激活名。标签青色 / 蓝色、路径默认色、分隔符暗色，
/// 空间不足时在保住标签的前提下保留路径尾部。
pub fn draw_header(screen : Screen, layout : Layout, frame : Frame) -> Unit {
  screen.clear_row(layout.header_row)
  let cols = layout.cols
  let buttons = header_buttons(frame)
  let button_width = display_width(buttons)
  if button_width > 0 && button_width >= cols {
    screen.write_styled(
      0,
      layout.header_row,
      truncate_to_width(buttons, cols),
      style_modified,
    )
    return
  }
  let button_start = cols - button_width
  let budget = if button_width == 0 { cols } else { max(button_start - 2, 0) }
  let shown_budget = min(budget, cols)
  write_spans(
    screen,
    0,
    layout.header_row,
    shown_budget,
    header_left_spans(frame, shown_budget),
  )
  // `[edit]` 用 modified 黄加粗；`[SEND]` 已移到请求顶线末尾
  match frame.editor {
    Some(_) =>
      screen.write_styled(
        button_start,
        layout.header_row,
        "[edit]",
        style_modified,
      )
    None => ()
  }
}

///|
/// 左栏：请求树。光标行左侧 `>`（焦点在树）/ `:`（焦点不在树），
/// 文件夹前带 `-`/`+`（展开/收起），请求行右侧定宽 4 列右对齐方法徽标。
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
  let focused = frame.focus.canonical() == Focus::List
  // 底部固定留出设置入口 + 顶部一条横线，与上方请求树区分开
  // （点击 `[settings]` 打开 workspace 设置，等价于 `S`）
  let footer_rows = if height >= 3 { 2 } else if height >= 2 { 1 } else { 0 }
  let tree_height = height - footer_rows
  if view.has_query() {
    let filter_line = "/ filter: \{view.query}   \{view.visible.length()} matches"
    screen.write_styled(
      origin_col,
      origin_row,
      truncate_to_width(filter_line, width),
      style_active,
    )
    if frame.filter_input {
      screen.set(
        min(
          origin_col + display_width("/ filter: ") + display_width(view.query),
          origin_col + width - 1,
        ),
        origin_row,
        "_",
      )
    }
  }
  for row = (if view.has_query() { 1 } else { 0 })
      row < tree_height
      row = row + 1 {
    let index = view.offset + (if view.has_query() { row - 1 } else { row })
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
    let hint = if view.has_query() { "(no match)" } else { "(empty)" }
    screen.write_styled(
      origin_col,
      origin_row + (if view.has_query() { 1 } else { 0 }),
      truncate_to_width(hint, width),
      style_dim,
    )
  }
  paint_overflow_hint(
    screen,
    pane,
    view.offset + tree_height - (if view.has_query() { 1 } else { 0 }),
    view.visible.length(),
  )
  if footer_rows > 0 {
    let footer_row = origin_row + height - 1
    if footer_rows == 2 {
      let rule_row = footer_row - 1
      for col = origin_col; col < origin_col + width; col = col + 1 {
        screen.set_styled(col, rule_row, "─", style_dim)
      }
    }
    screen.write_styled(
      origin_col,
      footer_row,
      truncate_to_width("[settings]", width),
      style_active,
    )
  }
}

///|
/// 行上色：文件夹用标题色（加粗），请求行默认。光标行不换色。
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
/// 列表行方法徽标的列宽：标准方法仍占 4 列，出现更长的自定义方法
/// （`PROPFIND` / `MKCOL`）时整体放宽到最长那条的宽度，上限 8 列（超长截断），
/// 这样一列里对齐、也不会把窄栏里的请求名挤没。
fn method_badge_width(view : ListView) -> Int32 {
  let mut width : Int32 = 4
  for row in view.visible {
    if row.is_folder {
      continue
    }
    let w = display_width(row.http_method)
    let capped = if w > 8 { 8 } else { w }
    if capped > width {
      width = capped
    }
  }
  width
}

///|
/// 单行文本：`<cursor> <缩进><折叠标记><名称> <定宽方法徽标>`。
fn format_row(
  item : Row,
  view : ListView,
  width : Int32,
  selected : Bool,
  focused : Bool,
) -> String {
  let cursor = if !selected { " " } else if focused { ">" } else { ":" }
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
  // 方法徽标按列宽定宽：`PROPFIND` 这类自定义方法不再把整行挤错位，超长截断加省略
  let tail = if item.is_folder {
    ""
  } else {
    let badge_w = method_badge_width(view)
    pad_to_width(truncate_to_width(item.http_method, badge_w), badge_w)
  }
  let tail_width = display_width(tail)
  let name_budget = max(width - lead_width - tail_width - 1, 1)
  let name = pad_to_width(
    truncate_keep_tail(item.name, name_budget),
    name_budget,
  )
  pad_to_width("\{lead}\{name} \{tail}", width)
}

///|
/// 右栏上段 `request`：请求行 + `[- body] [+ headers (n)]` 标签行 + 横线 +
/// 当前标签内容；编辑态下就地切成结构化表单（响应区仍在下段正常显示）。
fn draw_request_pane(screen : Screen, layout : Layout, frame : Frame) -> Unit {
  let pane = if layout.single_column {
    match layout.pane(PaneId::List) {
      Some(pane) => pane
      None => return
    }
  } else {
    match layout.pane(PaneId::Request) {
      Some(pane) => pane
      None => return
    }
  }
  if layout.single_column {
    clear_pane(screen, pane)
  }
  let height = pane.inner_height()
  let width = pane.inner_width()
  let (origin_col, origin_row) = (pane.inner_left(), pane.inner_top())
  let focused = frame.focus.canonical() == Focus::Request
  let lines = match frame.editor {
    Some(editor) =>
      editor_lines(
        editor,
        max_width=width,
        tab_hscroll=frame.request_tab_hscroll,
        send_reserve=7,
      )
    None =>
      match frame.details {
        Some(details) =>
          request_lines_for(
            details,
            tab=frame.request_tab,
            max_rows=height,
            max_width=width,
            folds=frame.folds,
            show_builtin=frame.show_builtin_headers,
            show_secrets=frame.show_auth_secrets,
            tab_hscroll=frame.request_tab_hscroll,
            send_reserve=7,
          )
        // 一条请求都没有：仍画出 `── request ──` 模板与 `a` / `o` 提示
        None =>
          request_placeholder_lines(
            filtered=!frame.view.all_rows.is_empty(),
            max_width=width,
          )
      }
  }
  let active_tab = match frame.editor {
    Some(editor) => editor.tab
    None => frame.request_tab
  }
  // 占位模板三行全固定，不参与滚动与光标
  let header_rows = if frame.editor is None && frame.details is None {
    3
  } else {
    request_header_rows(active_tab)
  }
  let bottom_rule_rows = if !layout.single_column &&
    layout.pane(PaneId::Response) is None {
    1
  } else {
    0
  }
  let visible_height = max(height - bottom_rule_rows, 0)
  frame.request_scroll.set_content(max(lines.length() - header_rows, 0))
  frame.request_scroll.window = request_scroll_window(
    lines,
    header_rows,
    frame.request_scroll.offset,
    visible_height,
  )
  match frame.editor {
    Some(editor) => {
      let caret_line = editor_caret_line(editor)
      if caret_line >= header_rows {
        let row_in_body = caret_line - header_rows
        if row_in_body < frame.request_scroll.offset {
          frame.request_scroll.offset = row_in_body
        } else if row_in_body >=
          frame.request_scroll.offset + frame.request_scroll.window {
          frame.request_scroll.offset = row_in_body -
            frame.request_scroll.window +
            1
        }
      } else {
        frame.request_scroll.offset = 0
      }
    }
    None =>
      // 吸顶的分组标签挤掉一行内容，光标若被推出窗口就把它拉回来
      if sticky_group_label_rows(
          lines,
          header_rows,
          frame.request_scroll.offset,
        ) ==
        1 {
        let cursor = frame.request_cursor
        if cursor >
          frame.request_scroll.offset + frame.request_scroll.window - 1 {
          frame.request_scroll.offset = cursor - frame.request_scroll.window + 1
        }
      }
  }
  frame.request_scroll.clamp()
  // 偏移刚变过，吸顶行与窗口跟着重算一次
  frame.request_scroll.window = request_scroll_window(
    lines,
    header_rows,
    frame.request_scroll.offset,
    visible_height,
  )
  frame.request_scroll.clamp()
  draw_request_section(
    screen,
    origin_col,
    origin_row,
    width,
    visible_height,
    header_rows,
    lines,
    focused,
    frame.request_cursor,
    frame.request_scroll.offset,
  )
  // `[SEND]` 固定在请求 URL 行末尾（可点击；编辑态点击=保存并发送）
  match send_button_rect(layout, frame.focus.canonical()) {
    Some(rect) =>
      screen.write_styled(rect.left, rect.top, "[SEND]", style_active)
    None => ()
  }
  if !layout.single_column &&
    layout.left_end >= 0 &&
    layout.left_end < layout.cols &&
    visible_height > 0 &&
    lines.length() > 0 &&
    lines[0].text().has_prefix("── ") {
    for col = layout.left_end + 1; col < origin_col; col = col + 1 {
      screen.set_styled(col, origin_row, "─", style_title)
    }
  }
  if !layout.single_column &&
    (
      layout.pane(PaneId::Response) is None ||
      frame.details is None ||
      frame.response == ResponseState::Idle
    ) {
    // 无响应区时由请求区替右栏底边 `└────┴` 收口
    draw_section_rule(
      screen,
      layout.body_bottom,
      layout.left_end,
      layout.cols,
      top=false,
    )
  }
  paint_overflow_hint(
    screen,
    pane,
    frame.request_scroll.offset + frame.request_scroll.window,
    max(lines.length() - header_rows, 0),
  )
}

///|
/// 把一组请求行画到指定区域（浏览态与编辑态共用）。
/// 前 `header_rows` 行（请求行、URI 行、标签行、展开时的横线）固定不滚，其后按 `scroll_offset` 滚动。
fn draw_request_section(
  screen : Screen,
  origin_col : Int32,
  origin_row : Int32,
  width : Int32,
  height : Int32,
  header_rows : Int32,
  lines : Array[DetailLine],
  focused : Bool,
  cursor : Int32,
  scroll_offset : Int32,
) -> Unit {
  for row = 0; row < height; row = row + 1 {
    if origin_row + row >= screen.rows {
      break
    }
    match request_visible_line(lines, header_rows, scroll_offset, row) {
      Some(line_index) => {
        let line = lines[line_index]
        // 吸顶行只是被滚上去的组名副本，光标高亮留在正文那一行
        let is_sticky = row == header_rows &&
          line_index ==
          sticky_group_label_line(lines, header_rows, scroll_offset).unwrap_or(
            -1,
          )
        // `cursor` 是内容行号（`0` 起，不含固定头部），`line_index` 是 `lines` 的绝对下标
        let selected = focused &&
          line_index - header_rows == cursor &&
          row >= header_rows &&
          !is_sticky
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

  // 第 0 行请求行末尾横线延伸到面板右缘
  if height > 0 && lines.length() > 0 && lines[0].text().has_prefix("── ") {
    let mut used = 0
    for span in lines[0].spans {
      used = used + display_width(span.text)
    }
    let rule_style = if lines[0].spans.is_empty() {
      style_title
    } else {
      lines[0].spans[lines[0].spans.length() - 1].style
    }
    for col = origin_col + used; col < origin_col + width; col = col + 1 {
      screen.set_styled(col, origin_row, "─", rule_style)
    }
  }

  // 展开内容时，横线延伸到面板右缘，视觉上把标签与内容隔开
  if header_rows > 3 && height > 3 {
    for col = origin_col; col < origin_col + width; col = col + 1 {
      screen.set(col, origin_row + 3, "─")
    }
  }
}

///|
/// 右栏下段 `response`：第 0 行 `── response ───...` 固定分隔线（铺满右缘），
/// 第 1 行状态行，第 2 行标签行，第 3 行横线，其后是响应内容（独立视口与光标）。
fn draw_response_pane(screen : Screen, layout : Layout, frame : Frame) -> Unit {
  if !layout.single_column &&
    (frame.details is None || frame.response == ResponseState::Idle) {
    return
  }
  let pane = if layout.single_column {
    match layout.pane(PaneId::List) {
      Some(pane) => pane
      None => return
    }
  } else {
    match layout.pane(PaneId::Response) {
      Some(pane) => pane
      None => return
    }
  }
  if layout.single_column {
    clear_pane(screen, pane)
  }
  let height = pane.inner_height()
  let width = pane.inner_width()
  let (origin_col, origin_row) = (pane.inner_left(), pane.inner_top())
  let focused = frame.focus.canonical() == Focus::Response
  let lines = match frame.response_lines {
    Some(cached) => cached
    None =>
      response_lines_for(frame.details, frame.response, {
        view: frame.response_view,
        folds: frame.folds,
      })
  }
  let header_rows = response_header_rows(
    frame.response,
    view=frame.response_view,
  )
  // 标签行在固定头部里的位置：视图展开时第 3 行是横线，折叠时标签就是最后一行
  let tab_row_index = match frame.response_view {
    Some(_) => header_rows - 2
    None => header_rows - 1
  }
  let bottom_rule_rows = if layout.single_column { 0 } else { 1 }
  let visible_height = max(height - bottom_rule_rows, 0)
  let window = max(visible_height - header_rows, 1)
  frame.response_scroll.set_content(max(lines.length() - header_rows, 0))
  frame.response_scroll.window = window
  frame.response_scroll.clamp()
  for row = 0; row < visible_height; row = row + 1 {
    if origin_row + row >= screen.rows {
      break
    }
    let line_index = if row < header_rows {
      row
    } else {
      frame.response_scroll.offset + row
    }
    if line_index < lines.length() {
      let line = if line_index == tab_row_index {
        response_tab_row(frame, width)
      } else {
        lines[line_index]
      }
      let selected = focused &&
        line_index - header_rows == frame.response_cursor &&
        row >= header_rows
      // 固定头部（分隔线 / 状态行 / 标签行 / 横线）不跟着正文水平滚动
      let offset = if row < header_rows { 0 } else { frame.response_hscroll }
      if selected {
        let marker : Array[Span] = [Span::new("> ", style_title), ..line.spans]
        write_spans_offset(
          screen,
          origin_col,
          origin_row + row,
          width,
          offset,
          marker,
        )
      } else {
        write_spans_offset(
          screen,
          origin_col,
          origin_row + row,
          width,
          offset,
          line.spans,
        )
      }
    }
  }
  if height > 0 && lines.length() > 0 {
    if !layout.single_column &&
      layout.left_end >= 0 &&
      layout.left_end < layout.cols {
      screen.set(layout.left_end, origin_row, "├")
      for col = layout.left_end + 1; col < origin_col; col = col + 1 {
        screen.set_styled(col, origin_row, "─", style_title)
      }
    }
    let mut used = 0
    for span in lines[0].spans {
      used = used + display_width(span.text)
    }
    for col = origin_col + used; col < origin_col + width; col = col + 1 {
      screen.set_styled(col, origin_row, "─", style_title)
    }
  }
  if !layout.single_column {
    // 底边 `└────┴` 收口
    draw_section_rule(
      screen,
      pane.rect.bottom,
      layout.left_end,
      layout.cols,
      top=false,
    )
  }
  if frame.response_view is Some(_) && height >= header_rows {
    for col = origin_col; col < origin_col + width; col = col + 1 {
      screen.set(col, origin_row + header_rows - 1, "─")
    }
  }
  paint_overflow_hint(
    screen,
    pane,
    frame.response_scroll.offset + window,
    max(lines.length() - header_rows, 0),
  )
}

///|
/// 响应区标签行：按当前面板宽与滚动偏移现算（走缓存会把箭头和偏移冻住）。
fn response_tab_row(frame : Frame, width : Int32) -> DetailLine {
  let tabs = response_tab_labels(frame.response, frame.response_view).map(fn(
    t,
  ) {
    (t.1, frame.response_view == Some(t.0))
  })
  tab_row_line(tabs, width, frame.response_tab_hscroll)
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
    Streaming(outcome) =>
      if outcome.status >= 200 && outcome.status < 300 {
        style_added
      } else {
        style_removed
      }
    Ws(outcome) =>
      if outcome.status == 101 {
        style_added
      } else {
        style_removed
      }
    Failed(_) => style_removed
    Idle | Sending => style_default
  }
}

///|
/// 状态行（行 23）：5~6 组焦点相关提示 + 消息前缀 + 右侧位置计数。
/// 80 列内完整可读，消息出现时不抹掉全部键位。
fn draw_status_bar(screen : Screen, layout : Layout, frame : Frame) -> Unit {
  screen.clear_row(layout.status_row)
  let hints = status_hint_spans(frame)
  let position = status_position(frame)
  let right = if frame.focus.canonical() == Focus::List {
    position + "  " + status_method_badge(frame)
  } else if frame.focus.canonical() == Focus::Response {
    position + "  " + status_code_badge(frame)
  } else {
    position + "  " + status_method_badge(frame)
  }
  let right_width = display_width(right)
  let left_budget = max(layout.cols - right_width - 2, 1)
  // 先画右侧固定信息
  if right_width < layout.cols {
    screen.write_styled(
      layout.cols - right_width,
      layout.status_row,
      right,
      style_dim,
    )
  }
  // 临时消息占前缀、替换 1~2 组低优先提示，不整行抹掉键位
  match frame.status {
    Some(message) => {
      let (prefix, style) = if frame.status_error {
        ("✗ ", style_removed)
      } else {
        ("✓ ", style_added)
      }
      let msg = truncate_to_width(prefix + message, left_budget)
      screen.write_styled(0, layout.status_row, msg, style)
      let used = display_width(msg) + 2
      if used < left_budget {
        write_spans(screen, used, layout.status_row, left_budget - used, hints)
      }
    }
    None => write_spans(screen, 0, layout.status_row, left_budget, hints)
  }
}

///|
/// 把 `(按键, 操作说明)` 列表拼成带颜色的片段：`Tip: 按键1 说明1  按键2 说明2 ...`。
fn build_hint_spans(pairs : Array[(String, String)]) -> Array[Span] {
  let spans : Array[Span] = [Span::new("Tip: ", style_title)]
  for i, pair in pairs {
    let (key, desc) = pair
    if i > 0 {
      spans.push(Span::new("  ", style_default))
    }
    if key != "" {
      spans.push(Span::new(key, style_key))
      if desc != "" {
        spans.push(Span::new(" ", style_default))
      }
    }
    if desc != "" {
      spans.push(Span::new(desc, style_default))
    }
  }
  spans
}

///|
/// 编辑态状态行提示，按激活字段与标签页切换（80 列内完整可读）。
fn editor_hint_pairs(editor : EditorState) -> Array[(String, String)] {
  let kind_menu_open = match editor.body_tree {
    Some(tree) => tree.kind_menu_open
    None => false
  }
  if editor.method_menu_open ||
    editor.auth_menu_open ||
    editor.body_menu_open ||
    kind_menu_open {
    return [("↑↓", "pick"), ("enter", "apply"), ("esc", "close")]
  }
  if editor.can_pick_file() {
    return [
      ("enter", "pick file/{{var}}"),
      ("tab", "move"),
      ("esc", "save"),
      ("ctrl+enter", "send"),
    ]
  }
  match editor.tab {
    Some(RequestTab::Body) =>
      match editor.body_mode {
        BodyMode::FormData =>
          if editor.form_index >= 0 &&
            editor.form_index < editor.formdata.length() &&
            editor.formdata[editor.form_index].kind == FormFieldKind::File {
            [
              ("space", "[text]/[file]"),
              ("tab→val", "pick file"),
              ("ctrl+d", "del"),
              ("esc", "save"),
            ]
          } else if editor.formdata.is_empty() {
            [
              ("enter/tab", "add row"),
              ("←→", "mode"),
              ("esc", "save"),
              ("ctrl+enter", "send"),
            ]
          } else if editor.active == EditField::FormKind {
            [
              ("space/←→", "[text]/[file]"),
              ("tab", "move"),
              ("ctrl+d", "del"),
              ("esc", "save"),
            ]
          } else {
            [
              ("click/tab", "edit"),
              ("ctrl+d", "del"),
              ("esc", "save"),
              ("ctrl+enter", "send"),
            ]
          }
        BodyMode::UrlEncoded =>
          if editor.urlencoded.is_empty() {
            [
              ("enter/tab", "add row"),
              ("←→", "mode"),
              ("esc", "save"),
              ("ctrl+enter", "send"),
            ]
          } else {
            [
              ("click/tab", "edit"),
              ("ctrl+d", "del"),
              ("esc", "save"),
              ("ctrl+enter", "send"),
            ]
          }
        BodyMode::Raw =>
          if editor.active == EditField::Body {
            [
              ("type", "body/{{var}}"),
              ("tab", "move"),
              ("esc", "save"),
              ("ctrl+enter", "send"),
            ]
          } else {
            [
              ("←→/space", "pick"),
              ("tab", "move"),
              ("esc", "save"),
              ("ctrl+enter", "send"),
            ]
          }
        BodyMode::Json | BodyMode::Xml =>
          if editor.active == EditField::BodyTree {
            let editing = editor.tree_editing_active()
            if editing {
              [("type", "value"), ("enter", "apply"), ("esc", "cancel")]
            } else {
              [
                ("↑↓", "node"),
                ("←→", "cell"),
                ("enter", "edit"),
                ("t", "type"),
                ("a", "add"),
                ("esc", "save"),
              ]
            }
          } else {
            [
              ("←→/space", "pick"),
              ("tab", "move"),
              ("esc", "save"),
              ("ctrl+enter", "send"),
            ]
          }
        BodyMode::GraphQL =>
          if editor.active == EditField::GraphQLQuery ||
            editor.active == EditField::GraphQLVariables {
            [
              ("type", "query/{{var}}"),
              ("tab", "move"),
              ("esc", "save"),
              ("ctrl+enter", "send"),
            ]
          } else {
            [
              ("←→/space", "pick"),
              ("tab", "move"),
              ("esc", "save"),
              ("ctrl+enter", "send"),
            ]
          }
        BodyMode::File | BodyMode::None =>
          [
            ("←→/space", "pick"),
            ("tab", "move"),
            ("esc", "save"),
            ("ctrl+enter", "send"),
          ]
      }
    Some(RequestTab::Headers) =>
      match editor.active {
        EditField::BuiltinHeaders =>
          [("space/enter", "built-in"), ("tab", "move"), ("esc", "save")]
        EditField::BuiltinItem =>
          [("space", "toggle"), ("↓", "custom"), ("esc", "save")]
        EditField::HeaderCheck
        | EditField::HeaderKey
        | EditField::HeaderValue =>
          [
            ("click/tab", "edit"),
            ("space", "toggle"),
            ("ctrl+d", "del"),
            ("esc", "save"),
          ]
        _ =>
          [
            ("tab", "move"),
            ("esc", "save"),
            ("ctrl+enter", "send"),
            ("ctrl+q/b/t/h", "tab"),
          ]
      }
    Some(RequestTab::Ws) =>
      match editor.active {
        EditField::WsMessage =>
          [
            ("type", "message/{{var}}"),
            ("tab", "move"),
            ("esc", "save"),
            ("ctrl+enter", "send"),
          ]
        EditField::WsPreset =>
          [
            ("enter", "load/save"),
            ("ctrl+d", "del"),
            ("esc", "save"),
            ("ctrl+enter", "send"),
          ]
        _ =>
          [
            ("tab", "move"),
            ("esc", "save"),
            ("ctrl+enter", "send"),
            ("ctrl+q/b/t/h", "tab"),
          ]
      }
    Some(RequestTab::Params) =>
      match editor.active {
        EditField::ParamKey | EditField::ParamValue =>
          [
            ("click/tab", "edit"),
            ("ctrl+d", "del"),
            ("esc", "save"),
            ("ctrl+enter", "send"),
          ]
        _ =>
          [
            ("tab", "move"),
            ("esc", "save"),
            ("ctrl+enter", "send"),
            ("ctrl+q/b/t/h", "tab"),
          ]
      }
    Some(RequestTab::Settings) =>
      if editor.active.is_bool_setting() {
        [
          ("space/enter/←→", "toggle"),
          ("↑↓/tab", "field"),
          ("esc", "save"),
          ("ctrl+enter", "send"),
        ]
      } else {
        [
          ("digits", "value"),
          ("↑↓/tab", "field"),
          ("esc", "save"),
          ("ctrl+enter", "send"),
        ]
      }
    _ =>
      if editor.active == EditField::Method {
        [
          ("type", "method"),
          ("space", "pick"),
          ("tab", "move"),
          ("esc", "save"),
        ]
      } else if editor.active.is_select() {
        [
          ("←→/space", "pick"),
          ("tab", "move"),
          ("esc", "save"),
          ("ctrl+enter", "send"),
        ]
      } else if editor.active == EditField::Url {
        [
          ("ctrl+p", "http/s"),
          ("tab", "move"),
          ("esc", "save"),
          ("ctrl+enter", "send"),
        ]
      } else {
        [
          ("tab", "move"),
          ("esc", "save"),
          ("ctrl+enter", "send"),
          ("ctrl+q/b/t/h", "tab"),
        ]
      }
  }
}

///|
/// 状态行左侧的上下文提示（按模式、编辑字段与焦点切换，按键着色，80 列内完整可读）。
fn status_hint_spans(frame : Frame) -> Array[Span] {
  let pairs : Array[(String, String)] = if frame.workspace_paths.show_paths {
    [("←→", "mode"), ("esc", "close")]
  } else if frame.env_manager is Some(manager) {
    match manager.mode {
      EnvManagerMode::NewName(_) => [("enter", "create"), ("esc", "cancel")]
      EnvManagerMode::ConfirmDelete(_) => [("y", "delete"), ("esc", "cancel")]
      EnvManagerMode::Browse =>
        if manager.envs.loaded {
          [("↑↓", "pick"), ("enter", "activate"), ("esc", "close")]
        } else {
          [("esc", "close")]
        }
    }
  } else if frame.file_picker is Some(_) {
    [
      ("type", "filter"),
      ("↑↓", "pick"),
      ("enter", "select"),
      ("esc", "cancel"),
    ]
  } else if frame.importer is Some(_) {
    [("↑↓", "pick"), ("enter", "import"), ("esc", "cancel")]
  } else if frame.env_editor is Some(_) {
    [("tab", "move"), ("enter", "edit"), ("ctrl+s", "save"), ("esc", "close")]
  } else if frame.settings_editor is Some(_) {
    [("↑↓/tab", "move"), ("ctrl+s", "save"), ("esc", "cancel")]
  } else {
    match frame.editor {
      Some(editor) => editor_hint_pairs(editor)
      None =>
        if frame.confirm_quit {
          [
            ("←→", "select"),
            ("enter", "confirm"),
            ("y/q", "quit"),
            ("esc", "cancel"),
          ]
        } else if frame.confirm_delete is Some(_) {
          [("y", "delete"), ("enter/esc", "cancel")]
        } else if frame.filter_input {
          [("type", "filter"), ("enter", "keep"), ("esc", "clear")]
        } else if frame.view.has_query() {
          [
            ("/", "filter: \{frame.view.query}"),
            ("esc", "clear"),
            ("?", "keys"),
          ]
        } else if layout_is_single(frame.layout) {
          [
            ("1", "tree"),
            ("2", "req"),
            ("3", "resp"),
            ("↵/space", "send"),
            ("/", "find"),
            ("?", "keys"),
          ]
        } else {
          match frame.focus.canonical() {
            Focus::List =>
              [
                ("↵/space", "send"),
                ("/", "find"),
                ("i", "edit"),
                ("a", "new"),
                ("?", "keys"),
              ]
            Focus::Request =>
              match frame.request_tab {
                Some(RequestTab::Headers)
                | Some(RequestTab::Params)
                | Some(RequestTab::Body)
                | Some(RequestTab::Settings) =>
                  [
                    ("click/i", "edit"),
                    ("←→", "tab"),
                    ("z", "fold"),
                    ("↵/space", "send"),
                  ]
                Some(RequestTab::Curl) =>
                  [
                    ("c", "copy"),
                    ("←→", "tab"),
                    ("↵/space", "send"),
                    ("1", "tree"),
                  ]
                Some(RequestTab::Ws) =>
                  [
                    ("click/i", "edit"),
                    ("↵/space", "send msg"),
                    ("x", "disconnect"),
                    ("W", "tab"),
                  ]
                _ =>
                  [
                    ("↑↓", "move"),
                    ("i", "edit"),
                    ("↵/space", "send"),
                    ("1", "tree"),
                    ("3", "resp"),
                  ]
              }
            Focus::Response =>
              if frame.response is Streaming(outcome) && outcome.running {
                [
                  ("x", "stop"),
                  ("↑↓", "move"),
                  ("r", "view"),
                  ("↵/space", "send"),
                ]
              } else if frame.response is Ws(outcome) && outcome.running {
                [
                  ("x", "disconnect"),
                  ("↵/space", "send msg"),
                  ("↑↓", "move"),
                  ("r", "view"),
                ]
              } else {
                [
                  ("↑↓", "move"),
                  ("←→", "fold"),
                  ("r", "view"),
                  ("↵/space", "send"),
                  ("1", "tree"),
                ]
              }
            Focus::Detail =>
              [
                ("↵/space", "send"),
                ("/", "find"),
                ("i", "edit"),
                ("a", "new"),
                ("?", "keys"),
              ]
          }
        }
    }
  }
  build_hint_spans(pairs)
}

///|
fn layout_is_single(layout : Layout) -> Bool {
  layout.single_column
}

///|
fn status_position(frame : Frame) -> String {
  let length = match frame.focus.canonical() {
    Focus::List =>
      if frame.view.visible.is_empty() {
        0
      } else {
        frame.view.cursor + 1
      }
    Focus::Request | Focus::Detail => frame.request_cursor + 1
    Focus::Response => frame.response_cursor + 1
  }
  let total = match frame.focus.canonical() {
    Focus::List => frame.view.visible.length()
    Focus::Request | Focus::Detail => frame.pane_content_len(PaneId::Request)
    Focus::Response => frame.pane_content_len(PaneId::Response)
  }
  "[\{length}/\{total}]"
}

///|
fn Frame::pane_content_len(self : Frame, pane : PaneId) -> Int32 {
  match pane {
    PaneId::Request => {
      let header_rows = request_header_rows(
        match self.editor {
          Some(editor) => editor.tab
          None => self.request_tab
        },
      )
      let total = match self.editor {
        Some(editor) => editor_lines(editor).length()
        None =>
          match self.details {
            Some(details) =>
              request_lines_for(
                details,
                tab=self.request_tab,
                max_rows=self.layout.request_rows,
                folds=self.folds,
                show_builtin=self.show_builtin_headers,
                show_secrets=self.show_auth_secrets,
              ).length()
            // 占位模板（空工作区 / 过滤没命中）：全是固定行，没有可滚内容
            None => header_rows
          }
      }
      max(total - header_rows, 0)
    }
    PaneId::Response => {
      let total = response_lines_for(self.details, self.response, {
        view: self.response_view,
        folds: self.folds,
      }).length()
      let header_rows = response_header_rows(
        self.response,
        view=self.response_view,
      )
      max(total - header_rows, 0)
    }
    _ => 1
  }
}

///|
fn status_method_badge(frame : Frame) -> String {
  match frame.details {
    Some(details) =>
      match details.request {
        Some(request) => "[\{request.http_method.to_upper()}]"
        None => ""
      }
    None => ""
  }
}

///|
fn status_code_badge(frame : Frame) -> String {
  match frame.response {
    Received(outcome) => "[\{outcome.status}]"
    Streaming(outcome) => "[\{outcome.status}…]"
    Ws(outcome) => if outcome.running { "[ws]" } else { "[ws·]" }
    Failed(_) => "[!]"
    Idle | Sending => ""
  }
}

///|
/// 帮助浮层：分组两列（请求树 / 请求区 / 响应区 / 工作区 / 全局 / 鼠标），
/// 顶部一行「Esc 关闭（不退出）」。
fn draw_help(screen : Screen, layout : Layout, frame : Frame) -> Unit {
  let pane = match layout.pane(PaneId::Help) {
    Some(pane) => pane
    None => return
  }
  clear_pane(screen, pane)
  let lines = [
    "esc close (never quits)   ? toggle help", "tree     ↑↓/jk move  ←→/hl fold  z/Z fold all  / filter",
    "request  2 focus  i edit  p/b/A/H tab  c curl  W ws  y copy curl  B builtin  ↵/space send",
    "response 3 focus  ↑↓ move  ←→ fold/hscroll  w wrap  m more  r view  x stop stream/ws",
    "work     a new  d delete  o import  v env  V envs  s settings", "global   1/2/3 pane  tab rotate  ↵/space send  q quit  P paths",
    "edit     tab field  ←→ pick  esc save  ctrl+enter send", "mouse    click tab  wheel scroll  ctrl+click focus",
  ]
  let height = pane.inner_height()
  let width = pane.inner_width()
  let (origin_col, origin_row) = (pane.inner_left(), pane.inner_top())
  for index, line in lines {
    if index >= height {
      break
    }
    screen.write_text(
      origin_col,
      origin_row + index,
      truncate_to_width(line, width),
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
/// 共用下拉菜单框绘制（请求方法 / auth 类型 / body 模式共用）。
fn draw_dropdown_box(
  screen : Screen,
  rect : Rect,
  options : Array[String],
  current : String,
  menu_index : Int32,
) -> Unit {
  let inner_w = rect.width() - 2
  let hline = StringBuilder()
  for _i = 0; _i < inner_w; _i = _i + 1 {
    hline.write_char('─')
  }
  let rule = hline.to_string()
  screen.write_styled(rect.left, rect.top, "┌\{rule}┐", style_title)
  for i, option in options {
    let row = rect.top + 1 + i
    let selected = i == menu_index
    let mark = if selected {
      "> "
    } else if option == current {
      "* "
    } else {
      "  "
    }
    let item_style = if selected {
      style_cursor
    } else if option == current {
      style_active
    } else {
      style_default
    }
    screen.write_styled(rect.left, row, "│", style_title)
    screen.write_styled(
      rect.left + 1,
      row,
      pad_to_width("\{mark}\{option}", inner_w),
      item_style,
    )
    screen.write_styled(rect.right, row, "│", style_title)
  }
  screen.write_styled(rect.left, rect.bottom, "└\{rule}┘", style_title)
}

///|
/// 请求方法下拉框在屏幕上的矩形区域（0-based）。
pub fn method_dropdown_rect(layout : Layout) -> Rect? {
  let pane = if layout.single_column {
    layout.pane(PaneId::List)
  } else {
    layout.pane(PaneId::Request)
  }
  let pane = match pane {
    Some(p) => p
    None => return None
  }
  let options = http_method_options()
  let left = pane.inner_left()
  let top = pane.inner_top() + 2
  let width : Int32 = 13
  let height : Int32 = options.length() + 2
  if top + height > layout.rows || left + width > layout.cols {
    return None
  }
  Some({ left, top, right: left + width - 1, bottom: top + height - 1, })
}

///|
/// 在 `[METHOD v]` 下方绘制请求方法下拉选择框。
fn draw_method_dropdown(
  screen : Screen,
  layout : Layout,
  editor : EditorState,
) -> Unit {
  match method_dropdown_rect(layout) {
    Some(rect) =>
      draw_dropdown_box(
        screen,
        rect,
        http_method_options(),
        editor.verb(),
        editor.method_menu_index,
      )
    None => ()
  }
}

///|
/// auth 类型下拉框在屏幕上的矩形区域（0-based）。
pub fn auth_dropdown_rect(layout : Layout) -> Rect? {
  let pane = if layout.single_column {
    layout.pane(PaneId::List)
  } else {
    layout.pane(PaneId::Request)
  }
  let pane = match pane {
    Some(p) => p
    None => return None
  }
  let options = auth_type_options()
  let left = pane.inner_left() + 2
  let top = pane.inner_top() + 5
  let width : Int32 = 12
  let height : Int32 = options.length() + 2
  if top + height > layout.rows || left + width > layout.cols {
    return None
  }
  Some({ left, top, right: left + width - 1, bottom: top + height - 1, })
}

///|
/// 在 `[none v]` 下方绘制 auth 类型下拉选择框。
fn draw_auth_dropdown(
  screen : Screen,
  layout : Layout,
  editor : EditorState,
) -> Unit {
  match auth_dropdown_rect(layout) {
    Some(rect) =>
      draw_dropdown_box(
        screen,
        rect,
        auth_type_options(),
        editor.auth_type.label(),
        editor.auth_menu_index,
      )
    None => ()
  }
}

///|
/// body 模式下拉框在屏幕上的矩形区域（0-based）。
pub fn body_dropdown_rect(layout : Layout) -> Rect? {
  let pane = if layout.single_column {
    layout.pane(PaneId::List)
  } else {
    layout.pane(PaneId::Request)
  }
  let pane = match pane {
    Some(p) => p
    None => return None
  }
  let options = body_mode_options()
  let left = pane.inner_left() + 2
  let top = pane.inner_top() + 5
  let width : Int32 = 16
  let height : Int32 = options.length() + 2
  if top + height > layout.rows || left + width > layout.cols {
    return None
  }
  Some({ left, top, right: left + width - 1, bottom: top + height - 1, })
}

///|
/// 在 `[raw]` 下方绘制 body 模式下拉选择框。
fn draw_body_dropdown(
  screen : Screen,
  layout : Layout,
  editor : EditorState,
) -> Unit {
  match body_dropdown_rect(layout) {
    Some(rect) =>
      draw_dropdown_box(
        screen,
        rect,
        body_mode_options(),
        editor.body_mode.label(),
        editor.body_menu_index,
      )
    None => ()
  }
}

///|
/// JSON 节点类型下拉框在屏幕上的矩形区域（0-based）。
/// 锚定当前选中节点的类型徽标列，优先画在行下方，底部放不下时改画在行上方。
pub fn kind_dropdown_rect(
  layout : Layout,
  editor : EditorState,
  scroll_offset~ : Int32 = 0,
) -> Rect? {
  let tree = match editor.body_tree {
    Some(tree) if tree.kind_menu_open => tree
    _ => return None
  }
  let pane = match
    layout.pane(
      if layout.single_column {
        PaneId::List
      } else {
        PaneId::Request
      },
    ) {
    Some(pane) => pane
    None => return None
  }
  let rows = tree.rows()
  let row_index = match row_index_of(rows, tree.selected) {
    Some(index) => index
    None => return None
  }
  let row_depth = rows[row_index].depth
  let anchor_x = match (tree.selected, tree.data) {
    (JsonNodeRow(path), JsonTree(Some(root))) =>
      match json_key_and_node(root, path) {
        Some((key_opt, _)) => {
          let mut x = 4 + row_depth * 2
          match key_opt {
            Some(key) => x = x + display_width(json_escape_string(key)) + 4
            None => ()
          }
          x
        }
        None => 4
      }
    _ => 4
  }
  let line_index = 5 + row_index
  let row_screen = pane.inner_top() + line_index - scroll_offset
  let options = json_kind_options()
  let width : Int32 = 12
  let height : Int32 = options.length() + 2
  let mut left = pane.inner_left() + anchor_x
  if left + width > layout.cols {
    left = layout.cols - width
  }
  if left < 0 {
    left = 0
  }
  if left + width > layout.cols {
    return None
  }
  let below = row_screen + 1
  let top = if below + height <= layout.rows {
    below
  } else {
    let above = row_screen - height
    if above >= 0 {
      above
    } else {
      return None
    }
  }
  Some({ left, top, right: left + width - 1, bottom: top + height - 1, })
}

///|
/// 在选中 JSON 节点的类型徽标下方（或上方）绘制类型选择框。
fn draw_kind_dropdown(
  screen : Screen,
  layout : Layout,
  editor : EditorState,
  scroll_offset~ : Int32 = 0,
) -> Unit {
  match kind_dropdown_rect(layout, editor, scroll_offset~) {
    Some(rect) => {
      let tree = match editor.body_tree {
        Some(tree) => tree
        None => return
      }
      let current = match tree.selected_json_kind() {
        Some(kind) => kind.label()
        None => "string"
      }
      draw_dropdown_box(
        screen,
        rect,
        json_kind_options(),
        current,
        tree.kind_menu_index,
      )
    }
    None => ()
  }
}

///|
pub extend Frame with @debug.Debug::{to_repr}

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

///|

///|
/// 命令带左侧的分段 spans：`mpost v0.1.0  │  workspace: <path>  │  env: <path|(none)>`。
/// 一次性文件入口只显示版本号；窄到放不下标签时同样退回只显示版本号。
fn header_left_spans(frame : Frame, budget : Int32) -> Array[Span] {
  let version = "mpost v0.1.0"
  let spans : Array[Span] = [Span::new(version, style_title)]
  match frame.workspace_paths.config {
    None => spans
    Some(config) => {
      let sep = "  │  "
      let ws_label = "workspace:"
      let env_label = "env:"
      let fixed = display_width(version) +
        display_width(sep) * 2 +
        display_width(ws_label) +
        1 +
        display_width(env_label) +
        1
      let avail = budget - fixed
      if avail < 16 {
        return spans
      }
      let env_active = frame.workspace_paths.env is Some(_)
      let env_text = match frame.workspace_paths.env {
        Some(path) => env_display_name(path)
        None => "(none)"
      }
      let config_shown = display_path(
        config,
        cwd=frame.workspace_paths.cwd,
        home=frame.workspace_paths.home,
        mode=frame.workspace_paths.mode,
      )
      let full_paths = display_width(config_shown) + display_width(env_text)
      let cfg = if full_paths <= avail {
        config_shown
      } else {
        let env_cap = max(min(display_width(env_text), avail / 2), 8)
        let config_cap = max(avail - env_cap - 1, 8)
        truncate_keep_tail(config_shown, config_cap)
      }
      let env_s = if full_paths <= avail {
        env_text
      } else {
        let env_cap = max(min(display_width(env_text), avail / 2), 8)
        truncate_keep_tail(env_text, env_cap)
      }
      spans.push(Span::new(sep, style_dim))
      spans.push(Span::new(ws_label, style_key))
      spans.push(Span::new(" ", style_dim))
      spans.push(Span::new(cfg, style_default))
      spans.push(Span::new(sep, style_dim))
      if env_active {
        spans.push(Span::new(env_label, style_active))
        spans.push(Span::new(" ", style_dim))
        spans.push(Span::new(env_s, style_default))
      } else {
        spans.push(Span::new(env_label, style_dim))
        spans.push(Span::new(" ", style_dim))
        spans.push(Span::new(env_s, style_dim))
      }
      spans
    }
  }
}

///|
/// 命令带右侧的按钮串：仅编辑态显示 `[edit]`；`[SEND]` 在请求顶线末尾。
fn header_buttons(frame : Frame) -> String {
  match frame.editor {
    Some(_) => "[edit]"
    None => ""
  }
}

///|
/// 请求 URL 行末尾 `[SEND]` 按钮的矩形（0-based，含首尾）；请求面板不可见或
/// 高度不够时为 None。行号是请求面板内容第 2 行（标题行下一行）。
pub fn send_button_rect(layout : Layout, focus : Focus) -> Rect? {
  if layout.single_column && focus.canonical() != Focus::Request {
    return None
  }
  let pane = if layout.single_column {
    layout.pane(PaneId::List)
  } else {
    layout.pane(PaneId::Request)
  }
  let pane = match pane {
    Some(pane) => pane
    None => return None
  }
  if pane.inner_width() < 6 || pane.inner_height() < 2 {
    return None
  }
  let right = pane.inner_right()
  let row = pane.inner_top() + 1
  Some({ left: right - 5, top: row, right, bottom: row, })
}

///|
/// 终端光标的停放格（`(row, col)`，0 基）：把闪烁光标落在当前主操作上，
/// 而不是停在左上角的 `mpost` 标题上。
///
/// - 空工作区（还没有任何请求）：停在请求占位提示 `[a] new request` 的 `a` 上；
/// - 其余情况：停在请求 URL 行末尾 `[SEND]` 的 `S` 上（编辑态同样）。
///
/// 占位提示没画在屏幕上（窄屏单栏且不在请求视图、过滤零命中、有浮层）或屏幕
/// 太小放不下按钮时退回命令带右侧；坐标总会被夹进屏幕内。
pub fn cursor_cell_for(layout : Layout, frame : Frame) -> (Int32, Int32) {
  let overlay_open = frame.help_visible ||
    frame.workspace_paths.show_paths ||
    frame.importer is Some(_) ||
    frame.file_picker is Some(_) ||
    frame.env_editor is Some(_) ||
    frame.env_manager is Some(_) ||
    frame.settings_editor is Some(_) ||
    frame.confirm_delete is Some(_) ||
    frame.confirm_quit
  let empty_hint = !overlay_open &&
    frame.editor is None &&
    frame.details is None &&
    frame.view.all_rows.is_empty()
  if empty_hint {
    let request_visible = !layout.single_column ||
      frame.focus.canonical() == Focus::Request
    let pane = if layout.single_column {
      layout.pane(PaneId::List)
    } else {
      layout.pane(PaneId::Request)
    }
    match pane {
      Some(pane) if request_visible && pane.inner_height() >= 3 =>
        // 占位模板：行 0 标题、行 1 `(no request yet)`、行 2 `[a] new request ...`
        return (
          clamp(pane.inner_top() + 2, 0, layout.rows - 1),
          clamp(pane.inner_left() + 1, 0, layout.cols - 1),
        )
      _ => ()
    }
  }
  match send_button_rect(layout, frame.focus.canonical()) {
    Some(rect) =>
      (
        clamp(rect.top, 0, layout.rows - 1),
        clamp(rect.left + 1, 0, layout.cols - 1),
      )
    None =>
      (
        clamp(layout.header_row, 0, layout.rows - 1),
        clamp(max(layout.cols - 1, 0), 0, layout.cols - 1),
      )
  }
}
