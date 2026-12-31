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
  /// 未保存修改确认框（`44×6`）
  confirm_unsaved : UnsavedPrompt?
  /// 等待确认退出（`y` 确认）
  confirm_quit : Bool
  /// 退出确认当前选中项：`false` 为取消，`true` 为确认退出
  confirm_quit_yes : Bool
  /// 导入文件的选择器
  importer : ImportState?
  /// 导入完成摘要浮层
  import_summary : ImportSummaryState?
  /// `file` / `formdata` 文件路径选择器
  file_picker : FilePickerState?
  /// env 编辑器
  env_editor : EnvEditorState?
  /// 环境管理器（`v`）
  env_manager : EnvManagerState?
  /// 环境类 effect 是否在途（管理器底部提示 `working…`）
  env_busy : Bool
  /// workspace 设置浮层（请求限制与 TLS / 重定向选项）
  settings_editor : SettingsEditorState?
  /// Cookie 管理器浮层（`b`）
  cookie_manager : CookieManagerState?
  /// 命令面板（`ctrl+p`）
  command_palette : CommandPaletteState?
  /// 只读 cURL 预览浮层（`c`）
  curl_preview : CurlPreviewState?
  /// 当前请求的历史浮层（`Ctrl+H`）及条目
  history_view : HistoryViewState?
  history_entries : Array[@history.HistoryEntry]
  /// Response 面板历史下拉与只读查看状态
  response_history : ResponseHistoryFrame?
  /// 响应区响应是否已过期（env / 请求配置变化）
  response_stale : Bool
  /// 当前激活环境名
  active_env : String?
  /// 当前活跃后台流 request_key 列表
  active_streams : Array[String]
  /// 响应区自动折行开关
  response_wrap : Bool
  /// 请求区自动折行开关
  request_wrap : Bool
  /// 响应区 `/` 搜索输入态
  response_search_input : Bool
  /// 响应区 `/` 搜索词
  response_search_query : String
  /// 是否展示全新空工作区引导卡
  show_welcome : Bool
  /// 是否只读模式（`mpost <file>` / `mpost -`）
  read_only : Bool
  /// 是否开启无障碍 / ASCII 回退模式
  accessible : Bool
  /// 颜色主题
  theme : ThemeMode
  /// 加载中 Spinner 帧计数
  spinner_tick : Int32
}

///|
/// 画一整帧。
pub fn draw(screen : Screen, frame : Frame) -> Unit {
  let layout = frame.layout
  if layout.panes.is_empty() {
    screen.clear_row(0)
    screen.write_styled(
      0,
      0,
      truncate_to_width(
        "Terminal too small (\{layout.cols}x\{layout.rows})",
        max(layout.cols, 1),
        ascii=frame.accessible,
      ),
      style_dim,
    )
    return
  }
  draw_header(screen, layout, frame)
  if layout.single_column {
    match frame.focus.canonical() {
      Request | Detail => draw_request_pane(screen, layout, frame)
      Response => draw_response_pane(screen, layout, frame)
      List => draw_list_pane(screen, layout, frame)
    }
  } else {
    draw_list_pane(screen, layout, frame)
    draw_request_pane(screen, layout, frame)
    draw_response_pane(screen, layout, frame)
  }
  match frame.response_history {
    Some(history) if history.menu_open =>
      draw_response_history_menu(screen, layout, frame, history)
    _ => ()
  }
  draw_status_bar(screen, layout, frame)
  if frame.show_welcome {
    draw_welcome_card(screen, layout, frame)
  }
  if frame.help_visible {
    draw_help(screen, layout, frame)
  }
  match frame.importer {
    Some(importer) => draw_importer(screen, layout, frame, importer)
    None => ()
  }
  match frame.import_summary {
    Some(summary) => draw_import_summary(screen, layout, frame, summary)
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
  match frame.cookie_manager {
    Some(manager) => draw_cookie_manager(screen, layout, frame, manager)
    None => ()
  }
  match frame.curl_preview {
    Some(preview) => draw_curl_preview(screen, layout, frame, preview)
    None => ()
  }
  match frame.command_palette {
    Some(palette) => draw_command_palette(screen, layout, frame, palette)
    None => ()
  }
  match frame.history_view {
    Some(view) =>
      draw_history_overlay(screen, layout, frame, view, frame.history_entries)
    None => ()
  }
  match frame.confirm_delete {
    Some(_) => draw_delete_confirm(screen, layout, frame)
    None => ()
  }
  match frame.confirm_unsaved {
    Some(prompt) => draw_unsaved_confirm(screen, layout, prompt)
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
/// 该面板是不是当前焦点所在。编辑态（`i`）下键盘归请求表单，所以请求区算聚焦。
fn is_focused_pane(frame : Frame, id : PaneId) -> Bool {
  match frame.editor {
    Some(_) => id == Request
    None => id == focus_pane_id(frame.focus)
  }
}

///|
/// 命令带（行 0）：左为 `mpost v<version>` + 用 `│` 分段的 `workspace:` / `env:` 路径，
/// 编辑态右端额外显示小写 `[edit]`；`[SEND]` 在请求顶线末尾（见
/// `draw_request_pane`）。`workspace:` 走 `display_path`（auto/cwd/home/abs，
/// 默认最短优先）；`env:` 只显示激活名。标签青色 / 蓝色、路径默认色、分隔符暗色，
/// 空间不足时在保住标签的前提下保留路径尾部。
pub fn draw_header(screen : Screen, layout : Layout, frame : Frame) -> Unit {
  if layout.hide_header || layout.header_row < 0 {
    return
  }
  screen.clear_row(layout.header_row)
  let cols = layout.cols
  let buttons = header_buttons(frame)
  let button_width = display_width(buttons)
  if button_width > 0 && button_width >= cols {
    screen.write_styled(
      0,
      layout.header_row,
      truncate_to_width(buttons, cols, ascii=frame.accessible),
      style_key,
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
  if buttons != "" {
    screen.write_styled(
      button_start,
      layout.header_row,
      buttons,
      if frame.read_only {
        style_dim
      } else {
        style_key
      },
    )
  }
}

///|
/// 左栏：Workspace 请求树（圆角独立面板 + 右边框滚动条，无底部设置条目）。
fn draw_list_pane(screen : Screen, layout : Layout, frame : Frame) -> Unit {
  let pane = match layout.pane(List) {
    Some(pane) => pane
    None => return
  }
  let view = frame.view
  let width = pane.inner_width()
  let height = pane.inner_height()
  let (origin_col, origin_row) = (pane.inner_left(), pane.inner_top())
  let focused = if layout.single_column {
    true
  } else {
    frame.focus.canonical() == List && frame.editor is None
  }
  let filter_rows = if view.has_query() || frame.filter_input { 1 } else { 0 }
  let tree_height = max(height - filter_rows, 0)
  paint_pane_styled(
    screen,
    pane,
    focused,
    scroll_offset=view.offset,
    scroll_total=view.visible.length(),
    scroll_window=tree_height,
    ascii=frame.accessible,
  )
  clear_pane(screen, pane)
  if filter_rows > 0 {
    let filter_line = "/ \{view.query}   \{view.matched_request_count()} matches"
    screen.write_styled(
      origin_col,
      origin_row,
      truncate_to_width(filter_line, width, ascii=frame.accessible),
      style_active,
    )
    if frame.filter_input {
      screen.set(
        min(
          origin_col + display_width("/ ") + display_width(view.query),
          origin_col + width - 1,
        ),
        origin_row,
        "_",
      )
    }
  }
  for row = filter_rows; row < height; row = row + 1 {
    let index = view.offset + (row - filter_rows)
    if index < 0 || index >= view.visible.length() {
      continue
    }
    let item = view.visible[index]
    let selected = index == view.cursor
    let is_ws = view.ws_paths.contains(item.stable_key())
    let has_stream = frame.active_streams.contains(row_request_key(item))
    let spans = format_row_spans(
      item,
      view,
      width,
      selected,
      focused,
      is_ws~,
      has_stream~,
      ascii=frame.accessible,
    )
    write_spans(screen, origin_col, origin_row + row, width, spans)
  }
  if view.visible.length() == 0 {
    let hint = if view.has_query() { "(no match)" } else { "(empty)" }
    screen.write_styled(
      origin_col,
      origin_row + filter_rows,
      truncate_to_width(hint, width, ascii=frame.accessible),
      style_dim,
    )
  }
}

///|
fn method_badge_style(badge : String) -> Style {
  match badge.to_upper() {
    "GET" => style_added
    "POST" | "PUT" | "PATCH" => style_modified
    "DELETE" => style_removed
    "WS" | "OPTIONS" | "HEAD" => style_title
    _ => style_default
  }
}

///|
/// 列表行方法徽标的列宽：标准方法仍占 4 列，自定义方法上限 8 列（超长截断）。
fn method_badge_width(view : ListView) -> Int32 {
  let mut width : Int32 = 4
  for row in view.visible {
    if row.is_folder {
      continue
    }
    let badge = if view.ws_paths.contains(row.stable_key()) {
      "WS"
    } else {
      row.http_method
    }
    let w = display_width(badge)
    let capped = if w > 8 { 8 } else { w }
    if capped > width {
      width = capped
    }
  }
  width
}

///|
/// 列表单行 spans：
/// - 文件夹：`<光标><缩进><折叠标记><名称>`
/// - 请求：`<光标/流标记><定宽彩色方法徽标> <缩进><名称>`（方法徽标统一紧贴左侧光标列对齐，层级缩进体现在名称前，缩进封顶 3 层）。
fn format_row_spans(
  item : Row,
  view : ListView,
  width : Int32,
  selected : Bool,
  focused : Bool,
  is_ws~ : Bool = false,
  has_stream~ : Bool = false,
  ascii~ : Bool = false,
) -> Array[Span] {
  let indent_level = min(max(item.depth - 1, 0), 2)
  let indent = spaces(indent_level * 2)
  let name_style = if selected && focused {
    style_selected
  } else if selected {
    style_active
  } else if item.is_folder {
    style_title
  } else {
    style_default
  }
  if item.is_folder {
    let cursor = if !selected { " " } else if focused { ">" } else { " " }
    let marker = if view.collapsed.contains(item.path) {
      if ascii {
        "+ "
      } else {
        "▸ "
      }
    } else if ascii {
      "- "
    } else {
      "▾ "
    }
    let lead = "\{cursor}\{indent}\{marker}"
    let lead_width = display_width(lead)
    let name_budget = max(width - lead_width, 1)
    let name = pad_to_width(
      truncate_keep_tail(item.name, name_budget),
      name_budget,
    )
    return [
      Span::new(
        lead,
        if selected && focused {
          style_selected
        } else {
          style_dim
        },
      ),
      Span::new(name, name_style),
    ]
  }
  let lead = if selected && focused {
    ">"
  } else if has_stream {
    if ascii {
      "*"
    } else {
      "◍"
    }
  } else {
    " "
  }
  let lead_width = display_width(lead)
  let badge_raw = if is_ws { "WS" } else { item.http_method }
  let badge_w = method_badge_width(view)
  let badge = pad_to_width(
    truncate_to_width(badge_raw, badge_w, ascii~),
    badge_w,
  )
  let badge_width = display_width(badge)
  let sep_width : Int32 = 1
  let indent_width = display_width(indent)
  let name_budget = max(
    width - lead_width - badge_width - sep_width - indent_width,
    1,
  )
  let name = pad_to_width(
    truncate_keep_tail(item.name, name_budget),
    name_budget,
  )
  [
    Span::new(
      lead,
      if selected && focused {
        style_selected
      } else if has_stream {
        style_added
      } else {
        style_dim
      },
    ),
    Span::new(badge, method_badge_style(badge_raw)),
    Span::new(" " + indent, style_default),
    Span::new(name, name_style),
  ]
}

///|
/// Request 边框标题中 `Name` 编辑片段的起始列（0-based）。
fn request_title_name_col(pane : Pane, focused : Bool, ascii : Bool) -> Int32 {
  let lead = if focused { if ascii { "> " } else { "▸ " } } else { "" }
  pane.rect.left + 3 + display_width(lead) + display_width("Request · ")
}

///|
/// 右栏上段 `Request` 圆角卡片：内行 0 为 `[Method] URL [Send]`，内行 1 为 Tab 栏，
/// 内行 2+ 为正文；编辑态边框高亮黄色并附 `* (editing)`。
fn draw_request_pane(screen : Screen, layout : Layout, frame : Frame) -> Unit {
  let pane = if layout.single_column {
    match layout.pane(List) {
      Some(pane) =>
        Pane::{
          title: "Request",
          id: Request,
          rect: pane.rect,
          bordered: pane.bordered,
          focusable: true,
        }
      None => return
    }
  } else {
    match layout.pane(Request) {
      Some(pane) => pane
      None => return
    }
  }
  clear_pane(screen, pane)
  let height = pane.inner_height()
  let width = pane.inner_width()
  let (origin_col, origin_row) = (pane.inner_left(), pane.inner_top())
  let focused = if layout.single_column {
    true
  } else {
    is_focused_pane(frame, Request)
  }
  let editing = frame.editor is Some(_)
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
            wrap_width=if frame.request_wrap {
              req_wrap_width(width)
            } else {
              0
            },
          )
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
  let header_rows = if frame.editor is None && frame.details is None {
    0
  } else {
    request_header_rows(active_tab)
  }
  frame.request_scroll.set_content(max(lines.length() - header_rows, 0))
  frame.request_scroll.window = request_scroll_window(
    lines,
    header_rows,
    frame.request_scroll.offset,
    height,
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
  frame.request_scroll.window = request_scroll_window(
    lines,
    header_rows,
    frame.request_scroll.offset,
    height,
  )
  frame.request_scroll.clamp()
  let editing_name = match frame.editor {
    Some(editor) => editor.active == Name
    None => false
  }
  let title_suffix = match frame.editor {
    Some(editor) =>
      if editing_name {
        ""
      } else {
        let nm = if editor.name.is_empty() {
          "(unnamed)"
        } else {
          editor.name.text()
        }
        let dirty = if editor.is_dirty() { " *" } else { "" }
        " · \{nm}\{dirty} (editing)"
      }
    None =>
      match frame.details {
        Some(details) =>
          if details.path != "" {
            " · /" + details.path
          } else if details.name != "" {
            " · " + details.name
          } else {
            ""
          }
        None => ""
      }
  }
  let undef_count = match frame.details {
    Some(details) if frame.editor is None => details.undefined_vars.length()
    _ => 0
  }
  let has_request_pane = match frame.details {
    Some(details) => details.request is Some(_)
    None => false
  }
  let (right_sum, right_sum_style) = if frame.editor is Some(_) ||
    has_request_pane {
    (
      request_pane_summary(undef_count, frame.request_wrap, width),
      if undef_count > 0 {
        style_warn
      } else if frame.request_wrap {
        style_title
      } else {
        style_dim
      },
    )
  } else if undef_count > 0 {
    ("! \{undef_count} undef", style_warn)
  } else {
    ("", style_default)
  }
  paint_pane_styled(
    screen,
    pane,
    focused,
    editing~,
    title_suffix~,
    right_summary=right_sum,
    right_summary_style=right_sum_style,
    scroll_offset=frame.request_scroll.offset,
    scroll_total=max(lines.length() - header_rows, 0),
    scroll_window=frame.request_scroll.window,
    ascii=frame.accessible,
  )
  match frame.editor {
    Some(editor) if editor.active == Name => {
      let name_col = request_title_name_col(pane, focused, frame.accessible)
      let right_limit = pane.rect.right - 1
      if name_col < right_limit {
        let avail = max(right_limit - name_col, 1)
        let dirty = if editor.is_dirty() { " *" } else { "" }
        let suffix_text = dirty + " (editing) "
        let suffix_w = display_width(suffix_text)
        let name_budget = max(avail - suffix_w, 1)
        let chars = editor.name.text().to_array()
        let caret = clamp(editor.name.caret, 0, chars.length())
        let (win_start, win_end) = uri_window(chars, caret, name_budget)
        let spans : Array[Span] = []
        if win_start > 0 {
          spans.push(Span::new("‹", style_dim))
        }
        let before = slice_chars(chars, win_start, caret)
        let at = slice_chars(chars, caret, caret + 1)
        let after = slice_chars(chars, caret + 1, win_end)
        if before != "" {
          spans.push(Span::new(before, style_modified))
        }
        spans.push(Span::new(if at == "" { " " } else { at }, style_cursor))
        if after != "" {
          spans.push(Span::new(after, style_modified))
        }
        if win_end < chars.length() {
          spans.push(Span::new("›", style_dim))
        }
        spans.push(Span::new(suffix_text, style_modified))
        screen.write_styled(name_col - 2, pane.rect.top, "· ", style_modified)
        write_spans(screen, name_col, pane.rect.top, avail, spans)
      }
    }
    _ => ()
  }
  draw_request_section(
    screen,
    origin_col,
    origin_row,
    width,
    height,
    header_rows,
    lines,
    focused && !editing,
    frame.request_cursor,
    frame.request_scroll.offset,
    frame.editor is None && frame.details is Some(_),
  )
  if frame_has_send_button(frame) {
    match send_button_rect(layout, frame.focus.canonical()) {
      Some(rect) =>
        screen.write_styled(
          rect.left,
          rect.top,
          "[Send]",
          send_button_style(frame.response),
        )
      None => ()
    }
  }
}

///|
/// 标签行右上角的折行徽标（`wrap:on` / `wrap:off`）：Request / Response 面板共用同一份画法。
fn draw_wrap_badge(
  screen : Screen,
  origin_col : Int32,
  row : Int32,
  width : Int32,
  on : Bool,
) -> Unit {
  if wrap_badge_reserve(width) <= 0 {
    return
  }
  let badge = wrap_badge_label(on, width)
  let bw = display_width(badge)
  screen.write_styled(
    origin_col + width - bw,
    row,
    badge,
    if on {
      style_title
    } else {
      style_dim
    },
  )
}

///|
/// 内容区正文统一从左侧固定 2 列光标槽之后开始：选中只在槽内画 `> `，
/// 不把正文整体右移，避免切换选中行时 JSON 缩进 / 列位置左右跳动。
fn draw_detail_content_row(
  screen : Screen,
  origin_col : Int32,
  row : Int32,
  width : Int32,
  line : DetailLine,
  selected : Bool,
  offset : Int32,
) -> Unit {
  if selected && !line.group_label {
    screen.write_styled(origin_col, row, "> ", style_title)
  }
  let content_col = origin_col + 2
  let content_width = max(width - 2, 1)
  if selected && line.group_label {
    // 分组折叠行自身已带 `▸`/`▾`，聚焦时用光标样式高亮而不叠加 `> `
    let highlighted = line.spans.map(fn(s) { Span::new(s.text, style_cursor) })
    write_spans(screen, content_col, row, content_width, highlighted)
  } else {
    write_spans_offset(
      screen,
      content_col,
      row,
      content_width,
      offset,
      line.spans,
    )
  }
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
  gutter : Bool,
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
        if gutter && row >= header_rows {
          draw_detail_content_row(
            screen,
            origin_col,
            origin_row + row,
            width,
            line,
            selected,
            0,
          )
        } else if selected {
          if line.group_label {
            // 分组折叠行自身已带 `▸`/`▾`，聚焦时用光标样式高亮而不叠加 `> `
            let highlighted = line.spans.map(fn(s) {
              Span::new(s.text, style_cursor)
            })
            write_spans(
              screen,
              origin_col,
              origin_row + row,
              width,
              highlighted,
            )
          } else {
            let marker : Array[Span] = [
              Span::new("> ", style_title),
              ..line.spans,
            ]
            write_spans(screen, origin_col, origin_row + row, width, marker)
          }
        } else {
          write_spans(screen, origin_col, origin_row + row, width, line.spans)
        }
      }
      None => ()
    }
  }
}

///|
/// 请求区软折行宽度：为选中行前缀 `> ` 留 2 列。
fn req_wrap_width(width : Int32) -> Int32 {
  max(width - 2, 1)
}

///|
fn spinner_glyph(tick : Int32, ascii : Bool) -> String {
  if ascii {
    let frames = ["|", "/", "-", "\\"]
    let idx = (tick % 4 + 4) % 4
    frames[idx]
  } else {
    let frames = [
      "⠋", "⠙", "⠹", "⠸", "⠼", "⠴", "⠦", "⠧", "⠇", "⠏",
    ]
    let idx = (tick % 10 + 10) % 10
    frames[idx]
  }
}

///|
fn response_border_summary(frame : Frame) -> (String, Style) {
  match frame.response_history {
    Some(history) =>
      match history.selected {
        Some(entry) => {
          let outcome = entry.outcome()
          let icon = if outcome == @history.HistoryResult::Ok {
            "✓ "
          } else if outcome == @history.HistoryResult::Fail {
            "✗ "
          } else {
            "! "
          }
          let status = match entry.status {
            Some(code) =>
              match entry.reason {
                Some(reason) if reason != "" => " · \{code} \{reason}"
                _ => " · \{code}"
              }
            None => " · no response"
          }
          let text = "\{icon}History · \{outcome.badge()}\{status} · \{entry.elapsed_ms}ms"
          let style = if outcome == @history.HistoryResult::Ok {
            style_added
          } else {
            style_removed
          }
          return (text, style)
        }
        None => ()
      }
    None => ()
  }
  let stale = if frame.response_stale { " (stale)" } else { "" }
  let env_tag = match frame.active_env {
    Some(e) if e != "" => " · " + e
    _ => ""
  }
  match frame.response {
    Idle => ("", style_default)
    Sending =>
      (
        spinner_glyph(frame.spinner_tick, frame.accessible) + " Sending...",
        style_modified,
      )
    Failed(msg) => ("✗ Failed: " + msg + stale, style_removed)
    Received(outcome) => {
      let badge = if outcome.status >= 200 && outcome.status < 300 {
        "✓ "
      } else {
        "✗ "
      }
      (
        "\{badge}\{outcome.status} \{outcome.reason} · \{outcome.elapsed_ms}ms · \{human_size(outcome.size())}\{env_tag}\{stale}",
        response_style(frame.response),
      )
    }
    Streaming(outcome) => {
      let icon = if outcome.running { "◍ " } else { "✓ " }
      let suffix = if outcome.running { " (streaming)" } else { "" }
      (
        "\{icon}SSE · \{outcome.events.length()} ev · \{human_size(outcome.bytes)}\{suffix}\{stale}",
        response_style(frame.response),
      )
    }
    Ws(outcome) => {
      let icon = if outcome.running { "◍ " } else { "● " }
      let suffix = if outcome.running { " (connected)" } else { " (closed)" }
      (
        "\{icon}WS · \{outcome.frames.length()} msg · \{human_size(outcome.bytes)}\{suffix}\{stale}",
        response_style(frame.response),
      )
    }
  }
}

///|
/// 右栏下段 `Response` 圆角卡片：顶边框展示状态摘要，内行 0 为 Tab + `wrap:on`，
/// `Idle` 时紧凑单行显示 `Idle`。
fn draw_response_pane(screen : Screen, layout : Layout, frame : Frame) -> Unit {
  let pane = if layout.single_column {
    match layout.pane(List) {
      Some(pane) =>
        Pane::{
          title: "Response",
          id: Response,
          rect: pane.rect,
          bordered: pane.bordered,
          focusable: true,
        }
      None => return
    }
  } else {
    match layout.pane(Response) {
      Some(pane) => pane
      None => return
    }
  }
  clear_pane(screen, pane)
  let height = pane.inner_height()
  let width = pane.inner_width()
  let (origin_col, origin_row) = (pane.inner_left(), pane.inner_top())
  let focused = if layout.single_column {
    true
  } else {
    frame.focus.canonical() == Response && frame.editor is None
  }
  let base_lines = match frame.response_lines {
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
  let lines : Array[DetailLine] = if frame.response_search_query != "" &&
    frame.response != Idle &&
    base_lines.length() > header_rows {
    let filtered : Array[DetailLine] = []
    for i = 0; i < header_rows && i < base_lines.length(); i = i + 1 {
      filtered.push(base_lines[i])
    }
    let needle = frame.response_search_query.to_lower()
    for i = header_rows; i < base_lines.length(); i = i + 1 {
      if base_lines[i].text().to_lower().contains(needle) {
        filtered.push(base_lines[i])
      }
    }
    if filtered.length() == header_rows {
      filtered.push(DetailLine::plain("(no match)", style_dim))
    }
    filtered
  } else {
    base_lines
  }
  let tab_row_index = if frame.response == Idle {
    -1
  } else {
    match frame.response_view {
      Some(_) => 0
      None => -1
    }
  }
  let window = max(height - header_rows, 1)
  frame.response_scroll.set_content(max(lines.length() - header_rows, 0))
  frame.response_scroll.window = window
  frame.response_scroll.clamp()
  let (right_sum, right_sum_style) = response_border_summary(frame)
  paint_pane_styled(
    screen,
    pane,
    focused,
    right_summary=right_sum,
    right_summary_style=right_sum_style,
    scroll_offset=frame.response_scroll.offset,
    scroll_total=max(lines.length() - header_rows, 0),
    scroll_window=window,
    ascii=frame.accessible,
  )
  for row = 0; row < height; row = row + 1 {
    if origin_row + row >= screen.rows {
      break
    }
    let line_index = if row < header_rows {
      row
    } else {
      frame.response_scroll.offset + row
    }
    if line_index < lines.length() {
      if line_index == tab_row_index {
        let history_btn_visible = frame.response != Idle &&
          frame.response_view is Some(_)
        let reserve = wrap_badge_reserve(width)
        let history_reserve = if history_btn_visible {
          response_history_button_reserve(width)
        } else {
          0
        }
        let tab_w = max(width - reserve - history_reserve, 1)
        let tab_line = response_tab_row(frame, tab_w)
        write_spans(screen, origin_col, origin_row + row, tab_w, tab_line.spans)
        if history_btn_visible {
          match response_history_button_rect(layout, true) {
            Some(rect) => {
              let (open, active) = match frame.response_history {
                Some(history) =>
                  (history.menu_open, history.selected is Some(_))
                None => (false, false)
              }
              let label = response_history_button_label(open, frame.accessible)
              let style = if open {
                style_active
              } else if active {
                style_title
              } else {
                style_key
              }
              screen.write_styled(
                rect.left,
                rect.top,
                truncate_to_width(label, rect.width(), ascii=frame.accessible),
                style,
              )
            }
            None => ()
          }
        }
        draw_wrap_badge(
          screen,
          origin_col,
          origin_row + row,
          width,
          frame.response_wrap,
        )
      } else {
        let line = lines[line_index]
        let selected = focused &&
          line_index - header_rows == frame.response_cursor &&
          row >= header_rows
        if row >= header_rows {
          draw_detail_content_row(
            screen,
            origin_col,
            origin_row + row,
            width,
            line,
            selected,
            frame.response_hscroll,
          )
        } else {
          write_spans_offset(
            screen,
            origin_col,
            origin_row + row,
            width,
            0,
            line.spans,
          )
        }
      }
    }
  }
}

///|
/// 响应区标签行：按当前面板宽与滚动偏移现算（走缓存会把箭头和偏移冻住）。
fn response_tab_row(frame : Frame, width : Int32) -> DetailLine {
  let history_active = match frame.response_history {
    Some(history) => history.selected is Some(_)
    None => false
  }
  let tabs = response_tab_labels(frame.response, frame.response_view).map(fn(
    t,
  ) {
    (t.1, !history_active && frame.response_view == Some(t.0))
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
/// 状态行（底行）：`Tip: ` 提示（无末尾 method/status 徽标），右侧显示简洁计数 `2/7`。
fn draw_status_bar(screen : Screen, layout : Layout, frame : Frame) -> Unit {
  if layout.status_row < 0 || layout.status_row >= layout.rows {
    return
  }
  screen.clear_row(layout.status_row)
  let hints = status_hint_spans(frame)
  let right = status_position(frame)
  let right_width = display_width(right)
  let left_budget = max(layout.cols - right_width - 2, 1)
  if right_width > 0 && right_width < layout.cols {
    screen.write_styled(
      layout.cols - right_width,
      layout.status_row,
      right,
      style_dim,
    )
  }
  match frame.status {
    Some(message) => {
      let (prefix, style) = if frame.status_error {
        ("✗ ", style_removed)
      } else {
        ("✓ ", style_added)
      }
      let msg = truncate_to_width(
        prefix + message,
        left_budget,
        ascii=frame.accessible,
      )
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
      spans.push(Span::new(keycap_label(key), style_key))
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
      ("enter", "pick file"),
      ("tab", "next"),
      ("ctrl+s", "save"),
      ("ctrl+enter", "send"),
      ("esc", "exit"),
    ]
  }
  if editor.cell_editing {
    match editor.tab {
      Some(Headers) | Some(Params) =>
        return [
          ("tab", "next"),
          ("ctrl+n", "add"),
          ("ctrl+d", "del"),
          ("ctrl+s", "save"),
          ("ctrl+enter", "send"),
          ("esc", "exit"),
        ]
      _ =>
        return [
          ("tab", "next"),
          ("ctrl+s", "save"),
          ("ctrl+enter", "send"),
          ("esc", "exit cell"),
        ]
    }
  }
  match editor.tab {
    Some(Settings) =>
      [
        ("space", "toggle"),
        ("ctrl+d", "reset"),
        ("ctrl+s", "save"),
        ("esc", "exit"),
      ]
    Some(Headers) =>
      [
        ("tab", "move"),
        ("ctrl+n", "add"),
        ("enter", "edit"),
        ("space", "toggle"),
        ("ctrl+d", "del"),
        ("ctrl+s", "save"),
      ]
    Some(Params) =>
      [
        ("tab", "move"),
        ("ctrl+n", "add"),
        ("enter", "edit/add"),
        ("ctrl+d", "del"),
        ("ctrl+s", "save"),
        ("esc", "exit"),
      ]
    _ =>
      [
        ("tab", "move"),
        ("[ ]", "tab"),
        ("ctrl+s", "save"),
        ("ctrl+enter", "send"),
        ("esc", "exit"),
      ]
  }
}

///|
/// 状态行左侧的上下文提示（按模式、编辑字段与焦点切换，全小写，80 列内完整可读）。
fn status_hint_spans(frame : Frame) -> Array[Span] {
  let pairs : Array[(String, String)] = if frame.confirm_quit {
    [
      ("←→/tab", "pick"),
      ("enter", "confirm"),
      ("y/q", "quit"),
      ("esc", "cancel"),
    ]
  } else if frame.confirm_unsaved is Some(_) {
    [("s", "save"), ("d", "discard"), ("←→/tab", "pick"), ("esc", "cancel")]
  } else if frame.confirm_delete is Some(_) {
    [("y", "delete"), ("enter/n/esc", "cancel")]
  } else if frame.response_history is Some(history) && history.menu_open {
    [("↑↓", "pick"), ("enter", "view"), ("esc", "close")]
  } else if frame.command_palette is Some(_) {
    [("type", "search"), ("↑↓", "pick"), ("enter", "run"), ("esc", "close")]
  } else if frame.curl_preview is Some(_) {
    [("y", "copy"), ("m", "secrets"), ("↑↓", "scroll"), ("esc/q", "close")]
  } else if frame.history_view is Some(_) {
    [
      ("↑↓", "pick"),
      ("pgup/pgdn", "scroll"),
      ("tab", "detail"),
      ("y", "copy"),
      ("esc/q", "close"),
    ]
  } else if frame.import_summary is Some(_) {
    [("tab", "switch"), ("enter", "confirm"), ("esc/q", "close")]
  } else if frame.cookie_manager is Some(manager) {
    match manager.mode {
      Edit(_) =>
        [
          ("type", "edit"),
          ("tab/↑↓", "field"),
          ("ctrl+s", "save"),
          ("esc", "cancel"),
        ]
      ConfirmDelete(_, _, _) | ConfirmClear =>
        [("y", "confirm"), ("esc", "cancel")]
      Browse =>
        [
          ("↑↓", "pick"),
          ("a", "new"),
          ("e", "edit"),
          ("d", "del"),
          ("X", "clear"),
          ("m", "mask"),
          ("esc", "close"),
        ]
    }
  } else if frame.env_manager is Some(manager) {
    match manager.mode {
      NewName(_) => [("enter", "create"), ("esc", "cancel")]
      ConfirmDelete(_) => [("y", "delete"), ("esc", "cancel")]
      Browse =>
        if frame.env_busy {
          [("", "working...")]
        } else {
          [
            ("↑↓", "pick"),
            ("enter", "activate"),
            ("e", "edit"),
            ("a", "new"),
            ("d", "del"),
            ("tab", "globals"),
            ("m", "mask"),
            ("esc", "close"),
          ]
        }
    }
  } else if frame.file_picker is Some(_) {
    [
      ("type", "path"),
      ("↑↓", "pick"),
      ("enter", "open/pick"),
      ("esc", "cancel"),
    ]
  } else if frame.importer is Some(importer) {
    if importer.is_curl_input() {
      [("enter", "import curl"), ("esc", "cancel")]
    } else {
      [
        ("↑↓", "pick"),
        ("enter", "open/import"),
        ("esc", "cancel"),
        ("", "paste curl"),
      ]
    }
  } else if frame.env_editor is Some(editor) {
    if editor.editing_cell {
      [
        ("type", "edit"),
        ("enter/tab", "commit"),
        ("ctrl+s", "save"),
        ("esc", "stop"),
      ]
    } else {
      [
        ("a", "add"),
        ("enter", "edit"),
        ("tab", "col"),
        ("space", "sec"),
        ("ctrl+d", "del"),
        ("ctrl+s", "save"),
        ("esc", "close"),
      ]
    }
  } else if frame.settings_editor is Some(_) {
    [
      ("↑↓/jk", "field"),
      ("←→/space", "toggle"),
      ("ctrl+s", "save"),
      ("esc", "cancel"),
    ]
  } else if frame.help_visible {
    [("esc/q/?", "close help"), ("ctrl+c", "force quit")]
  } else {
    match frame.editor {
      Some(editor) => editor_hint_pairs(editor)
      None =>
        if frame.show_welcome {
          [("esc", "dismiss")]
        } else if frame.response_search_input {
          [("type", "search response"), ("enter", "keep"), ("esc", "clear")]
        } else if frame.filter_input {
          [("type", "filter tree"), ("enter", "keep"), ("esc", "clear")]
        } else if frame.view.has_query() {
          [
            ("/", "filter: \{frame.view.query}"),
            ("esc", "clear"),
            ("ctrl+p", "palette"),
            ("?", "help"),
          ]
        } else {
          match frame.focus.canonical() {
            List =>
              [
                ("enter/space", "send/fold"),
                ("/", "search"),
                ("i", "edit"),
                ("ctrl+p", "palette"),
                ("?", "help"),
              ]
            Request | Detail =>
              [
                ("tab", "pane"),
                ("[ ]", "tab"),
                ("i", "edit"),
                ("c", "curl"),
                ("enter", "send"),
                ("?", "help"),
              ]
            Response =>
              if frame.response is Streaming(outcome) && outcome.running {
                [
                  ("tab", "pane"),
                  ("[ ]", "tab"),
                  ("x", "stop"),
                  ("w", "wrap"),
                  ("/", "search"),
                  ("?", "help"),
                ]
              } else if frame.response is Ws(outcome) && outcome.running {
                [
                  ("tab", "pane"),
                  ("enter", "send msg"),
                  ("x", "disconnect"),
                  ("w", "wrap"),
                  ("?", "help"),
                ]
              } else if frame.response is Failed(_) {
                [
                  ("ctrl+r", "retry"),
                  ("i", "edit"),
                  ("v", "env"),
                  ("r", "view"),
                  ("?", "help"),
                ]
              } else {
                [
                  ("tab", "pane"),
                  ("[ ]", "tab"),
                  ("r", "view"),
                  ("w", "wrap"),
                  ("y", "copy"),
                  ("/", "search"),
                ]
              }
          }
        }
    }
  }
  build_hint_spans(pairs)
}

///|
fn status_position(frame : Frame) -> String {
  let length = match frame.focus.canonical() {
    List =>
      if frame.view.visible.is_empty() {
        0
      } else {
        frame.view.cursor + 1
      }
    Request | Detail => frame.request_cursor + 1
    Response => frame.response_cursor + 1
  }
  let total = match frame.focus.canonical() {
    List => frame.view.visible.length()
    Request | Detail => frame.pane_content_len(Request)
    Response => frame.pane_content_len(Response)
  }
  "\{length}/\{total}"
}

///|
fn Frame::pane_content_len(self : Frame, pane : PaneId) -> Int32 {
  match pane {
    Request => {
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
    Response => {
      let total = match self.response_history {
        Some(history) =>
          match history.selected {
            Some(entry) => history_response_lines(entry).length()
            None =>
              response_lines_for(self.details, self.response, {
                view: self.response_view,
                folds: self.folds,
              }).length()
          }
        None =>
          response_lines_for(self.details, self.response, {
            view: self.response_view,
            folds: self.folds,
          }).length()
      }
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
/// 帮助浮层：全小写快捷键分组对照（70×15 自适应钳位）。
fn draw_help(screen : Screen, layout : Layout, frame : Frame) -> Unit {
  let pane : Pane = match layout.pane(Help) {
    Some(p) => p
    None =>
      {
        title: "Help",
        id: Help,
        rect: clamp_overlay_rect(layout.cols, layout.rows, 70, 15),
        bordered: true,
        focusable: false,
      }
  }
  paint_pane_styled(screen, pane, true, ascii=frame.accessible)
  clear_pane(screen, pane)
  let lines = [
    "global       Tab/Shift+Tab pane   Ctrl+p palette   o import", "             v env & globals   s settings   c curl preview",
    "workspace    ↑↓/jk move   ←→/hl fold   z fold all   / search", "             a new   d delete   i edit   Enter/Space send/fold",
    "request      [ ] switch tab   y copy curl   Ctrl+r retry", "history      Ctrl+h request history   ↑↓ pick   y copy",
    "response     [ ] switch tab   r cycle view   w wrap   m more", "             / search body   y copy view   x stop stream/ws",
    "edit         Tab cell   Enter edit/add   Space toggle   Ctrl+d del", "             Ctrl+s save (stay)   Ctrl+Enter save & send   Esc back",
    "mouse        click tab/row   wheel scroll   Ctrl+click focus",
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
      truncate_to_width(line, width, ascii=frame.accessible),
    )
  }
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
    layout.pane(List)
  } else {
    layout.pane(Request)
  }
  let pane = match pane {
    Some(p) => p
    None => return None
  }
  let options = http_method_options()
  let left = pane.inner_left()
  let top = pane.inner_top() + 1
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
    layout.pane(List)
  } else {
    layout.pane(Request)
  }
  let pane = match pane {
    Some(p) => p
    None => return None
  }
  let options = auth_type_options()
  let left = pane.inner_left() + 2
  let top = pane.inner_top() + 3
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
    layout.pane(List)
  } else {
    layout.pane(Request)
  }
  let pane = match pane {
    Some(p) => p
    None => return None
  }
  let options = body_mode_options()
  let left = pane.inner_left() + 2
  let top = pane.inner_top() + 3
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
    layout.pane(if layout.single_column { List } else { Request }) {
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
  let line_index = 3 + row_index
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
/// Top Bar 左侧 spans 与 `env: <name>` 的精确列区间 `[start, end)`（渲染与鼠标命中共用）。
fn header_left_layout(
  cols : Int32,
  budget : Int32,
  paths : WorkspacePaths,
  active_env : String?,
  read_only : Bool,
  accessible : Bool,
) -> (Array[Span], (Int32, Int32)?) {
  let brand = if cols >= 80 { "mpost v" + app_version } else { "mpost" }
  let spans : Array[Span] = [Span::new(brand, style_title)]
  match paths.config {
    None => {
      if read_only && budget >= display_width(brand) + 14 {
        spans.push(Span::new("   [read-only]", style_dim))
      }
      (spans, None)
    }
    Some(config) => {
      let sep = "   "
      let env_label = "env: "
      let env_text = match active_env {
        Some(name) => name
        None =>
          match paths.env {
            Some(path) => env_display_name(path)
            None => "(none)"
          }
      }
      let fixed = display_width(brand) +
        display_width(sep) * 2 +
        display_width(env_label)
      let avail = budget - fixed
      if avail < 10 {
        return (spans, None)
      }
      let config_shown = display_path(
        config,
        cwd=paths.cwd,
        home=paths.home,
        mode=paths.mode,
      )
      let env_w = min(display_width(env_text), max(avail / 3, 6))
      let cfg_cap = max(avail - env_w, 6)
      let cfg = if display_width(config_shown) + display_width(env_text) <=
        avail {
        config_shown
      } else {
        truncate_keep_tail(config_shown, cfg_cap)
      }
      let env_s = if display_width(config_shown) + display_width(env_text) <=
        avail {
        env_text
      } else {
        truncate_to_width(env_text, env_w, ascii=accessible)
      }
      let env_start = display_width(brand) +
        display_width(sep) +
        display_width(cfg) +
        display_width(sep)
      let env_end = min(
        env_start + display_width(env_label) + display_width(env_s),
        budget,
      )
      spans.push(Span::new(sep, style_dim))
      spans.push(Span::new(cfg, style_default))
      spans.push(Span::new(sep, style_dim))
      spans.push(Span::new(env_label, style_dim))
      let env_active = active_env is Some(_) || paths.env is Some(_)
      spans.push(
        Span::new(env_s, if env_active { style_title } else { style_dim }),
      )
      (spans, Some((env_start, env_end)))
    }
  }
}

///|
/// Top Bar 左侧 spans：`mpost v0.2.0   ~/repo/.mpost   env: dev`（窄屏 <80 列省版本号）。
fn header_left_spans(frame : Frame, budget : Int32) -> Array[Span] {
  let (spans, _) = header_left_layout(
    frame.layout.cols,
    budget,
    frame.workspace_paths,
    frame.active_env,
    frame.read_only,
    frame.accessible,
  )
  spans
}

///|
/// Top Bar 右侧按钮：`[Settings]`（只读模式仍显示但弱化）。
fn header_buttons(frame : Frame) -> String {
  ignore(frame)
  "[History] [Settings]"
}

///|
/// Request 面板是否处于「有请求」状态：编辑表单（含新建）打开，或选中项确实
/// 载入了请求（`details.request` 为 `Some`）。空工作区占位、文件夹行都不算，
/// 此时不显示 `[Send]`。
fn frame_has_send_button(frame : Frame) -> Bool {
  match frame.editor {
    Some(_) => true
    None =>
      match frame.details {
        Some(details) => details.request is Some(_)
        None => false
      }
  }
}

///|
/// 请求 URL 行末尾 `[Send]` 按钮矩形（0-based，内行 0 右侧）。
pub fn send_button_rect(layout : Layout, focus : Focus) -> Rect? {
  if layout.single_column && focus.canonical() != Request {
    return None
  }
  let pane = if layout.single_column {
    layout.pane(List)
  } else {
    layout.pane(Request)
  }
  let pane = match pane {
    Some(pane) => pane
    None => return None
  }
  if pane.inner_width() < 6 || pane.inner_height() < 1 {
    return None
  }
  let right = pane.inner_right()
  let row = pane.inner_top()
  Some({ left: right - 5, top: row, right, bottom: row, })
}

///|
/// `[Send]` 按钮样式：发送中置暗（不可点击），其余时候亮绿加粗。
fn send_button_style(response : ResponseState) -> Style {
  match response {
    Sending => style_dim
    _ => style_send
  }
}

///|
/// 当前帧是否需要显示终端硬件光标：
/// 仅在真实文本输入（IME 定位）或无障碍模式下显示，常态浏览隐藏光标以免压在 `[Send]` 的 `S` 上。
pub fn should_show_cursor(frame : Frame) -> Bool {
  if frame.command_palette is Some(_) ||
    frame.importer is Some(_) ||
    frame.filter_input ||
    frame.response_search_input ||
    frame.accessible {
    return true
  }
  match frame.env_editor {
    Some(editor) if editor.editing_cell => return true
    _ => ()
  }
  match frame.editor {
    Some(editor) if editor.active == Name => return true
    _ => ()
  }
  false
}

///|
/// 终端物理光标位置（0-based `(row, col)`）：
/// - 文本输入 / 搜索 / 命令面板 / Env 单元格编辑时跟随实时 IME 插入点；
/// - `--accessible` 无障碍模式下浏览态落在当前激活行；
/// - 其余情况落在 `[Send]` 或欢迎卡。
pub fn cursor_cell_for(layout : Layout, frame : Frame) -> (Int32, Int32) {
  let max_r = max(layout.rows - 1, 0)
  let max_c = max(layout.cols - 1, 0)
  match frame.command_palette {
    Some(palette) => {
      let rect = clamp_overlay_rect(layout.cols, layout.rows, 60, 14)
      let row = clamp(rect.top + 1, 0, max_r)
      let col = clamp(
        rect.left + 4 + display_width(palette.query.before_caret()),
        0,
        max_c,
      )
      return (row, col)
    }
    None => ()
  }
  match frame.importer {
    Some(importer) => {
      let rect = clamp_overlay_rect(layout.cols, layout.rows, 70, 16)
      return (
        clamp(rect.top + 1, 0, max_r),
        clamp(
          rect.left + 7 + display_width(importer.query.before_caret()),
          0,
          max_c,
        ),
      )
    }
    None => ()
  }
  match frame.env_editor {
    Some(editor) if editor.editing_cell =>
      match editor.active_cell_buffer() {
        Some(buf) => {
          let title = match editor.target {
            Workspace => "Workspace Globals"
            EnvFile(name) => "Variables · " + name
          }
          match centered_popup_pane(layout, title, 70, 14) {
            Some(pane) => {
              let (left, _, _, _, val_col, sec_badge_col, _, list_top, _, vis_h) = env_editor_inner_layout(
                pane,
              )
              let start = if editor.cursor >= vis_h {
                editor.cursor - vis_h + 1
              } else {
                0
              }
              let row = list_top + (editor.cursor - start)
              let (base_col, budget) = if editor.col == 1 {
                (val_col, max(sec_badge_col - val_col - 1, 4))
              } else {
                (left + 2, max(val_col - left - 3, 4))
              }
              let chars = buf.text().to_array()
              let pos = clamp(buf.caret, 0, chars.length())
              let (win_start, _) = uri_window(chars, pos, budget)
              let before = slice_chars(chars, win_start, pos)
              let lead_arrow : Int32 = if win_start > 0 { 1 } else { 0 }
              return (
                clamp(row, 0, max_r),
                clamp(base_col + lead_arrow + display_width(before), 0, max_c),
              )
            }
            None => ()
          }
        }
        None => ()
      }
    _ => ()
  }
  if frame.filter_input {
    match layout.pane(List) {
      Some(pane) =>
        return (
          clamp(pane.inner_top(), 0, max_r),
          clamp(
            pane.inner_left() + 2 + display_width(frame.view.query),
            0,
            max_c,
          ),
        )
      None => ()
    }
  }
  if frame.response_search_input {
    let pane = if layout.single_column {
      layout.pane(List)
    } else {
      layout.pane(Response)
    }
    match pane {
      Some(p) =>
        return (
          clamp(p.inner_top(), 0, max_r),
          clamp(
            p.inner_left() + 2 + display_width(frame.response_search_query),
            0,
            max_c,
          ),
        )
      None => ()
    }
  }
  match frame.editor {
    Some(editor) if editor.active == Name => {
      let pane = if layout.single_column {
        layout.pane(List)
      } else {
        layout.pane(Request)
      }
      match pane {
        Some(p) => {
          let focused = if layout.single_column {
            true
          } else {
            is_focused_pane(frame, Request)
          }
          let name_col = request_title_name_col(p, focused, frame.accessible)
          let right_limit = p.rect.right - 1
          let avail = max(right_limit - name_col, 1)
          let dirty = if editor.is_dirty() { " *" } else { "" }
          let suffix_w = display_width(dirty + " (editing) ")
          let name_budget = max(avail - suffix_w, 1)
          let chars = editor.name.text().to_array()
          let caret = clamp(editor.name.caret, 0, chars.length())
          let (win_start, _) = uri_window(chars, caret, name_budget)
          let before = slice_chars(chars, win_start, caret)
          let lead_arrow : Int32 = if win_start > 0 { 1 } else { 0 }
          return (
            clamp(p.rect.top, 0, max_r),
            clamp(name_col + lead_arrow + display_width(before), 0, max_c),
          )
        }
        None => ()
      }
    }
    _ => ()
  }
  if frame.accessible {
    match frame.focus.canonical() {
      List =>
        match layout.pane(List) {
          Some(p) => {
            let rel = frame.view.cursor - frame.view.offset
            let filter_off = if frame.view.has_query() || frame.filter_input {
              1
            } else {
              0
            }
            return (
              clamp(p.inner_top() + filter_off + max(rel, 0), 0, max_r),
              clamp(p.inner_left(), 0, max_c),
            )
          }
          None => ()
        }
      Request | Detail =>
        match layout.pane(Request) {
          Some(p) =>
            return (
              clamp(p.inner_top() + 2, 0, max_r),
              clamp(p.inner_left(), 0, max_c),
            )
          None => ()
        }
      Response =>
        match layout.pane(Response) {
          Some(p) =>
            return (
              clamp(p.inner_top() + 1, 0, max_r),
              clamp(p.inner_left(), 0, max_c),
            )
          None => ()
        }
    }
  }
  if frame_has_send_button(frame) {
    match send_button_rect(layout, frame.focus.canonical()) {
      Some(rect) =>
        return (clamp(rect.top, 0, max_r), clamp(rect.left + 1, 0, max_c))
      None => ()
    }
  }
  (clamp(max(layout.header_row, 0), 0, max_r), clamp(max_c, 0, max_c))
}
