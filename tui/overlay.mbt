///|
/// 三块模态浮层：导入文件选择器（`i`）、env 编辑器（`v`）、删除确认（`d`）。
///
/// 与请求编辑器（`render.mbt` 的 `draw_editor`）同款：盖在主体区域上、不重算
/// 布局，模态态下鼠标与常规键位都不穿透。

///|
/// 这块终端放不放得下一块模态浮层（铺满主体区，至少 4 行 × 20 列）。
///
/// 放不下时浮层画不出来——所以「进模态态」之前就得问这一句，否则会变成
/// 「进去了但看不见」：画面一动不动，之后所有键都被文本态吃掉，整个 TUI
/// 像是死了（按 `o` / `a` / `i` / `v` 毫无反应）。宁可在状态行说一句。
fn popup_fits(layout : Layout) -> Bool {
  let height_total = layout.body_bottom - layout.body_top + 1
  height_total >= 4 && layout.cols >= 20
}

///|
/// 浮层矩形：铺满主体区（与 `draw_editor` 一个口径）。
fn popup_pane(layout : Layout, title : String) -> Pane? {
  if !popup_fits(layout) {
    return None
  }
  Some({
    id: PaneId::Popup,
    rect: {
      left: 1,
      top: layout.body_top,
      right: layout.cols - 2,
      bottom: layout.body_bottom,
    },
    bordered: true,
    title,
    focusable: false,
  })
}

///|
/// 选择器标题：优先显示后端给出的当前目录绝对路径；没有绝对路径时退回相对目录。
fn picker_popup_title(base : String, dir : String, abs_dir : String) -> String {
  if abs_dir != "" {
    base + " · " + abs_dir
  } else if dir != "" {
    base + " · " + dir + "/"
  } else {
    base
  }
}

///|
/// 导入选择器与 `file` / `formdata` 文件选择器的共用绘制骨架。
fn draw_file_selector_popup(
  screen : Screen,
  layout : Layout,
  title : String,
  prompt : String,
  preview : String,
  files : Array[String],
  cursor : Int32,
  offset : Int32,
  error : String?,
  hint : String,
) -> Unit {
  let pane = match popup_pane(layout, title) {
    Some(pane) => pane
    None => return
  }
  clear_pane(screen, pane)
  paint_pane(screen, pane, true)
  let width = pane.inner_width()
  let left = pane.inner_left()
  let top = pane.inner_top()
  let bottom = pane.inner_bottom()
  screen.write_text(left, top, truncate_to_width(prompt, width))
  let line = if preview == "" { "_" } else { preview + "_" }
  screen.write_styled(
    left,
    top,
    truncate_to_width(
      prompt + truncate_keep_tail(line, max(width - display_width(prompt), 1)),
      width,
    ),
    style_active,
  )
  let mut row = top + 1
  if files.is_empty() {
    if row <= bottom {
      screen.write_styled(
        left,
        row,
        truncate_to_width("(no candidate files: type a path)", width),
        style_dim,
      )
    }
  } else {
    let mut index = offset
    while row <= bottom - 1 && index < files.length() {
      let selected = index == cursor
      let mark = if selected { ">" } else { " " }
      let text = "\{mark} \{files[index]}"
      screen.write_styled(
        left,
        row,
        truncate_to_width(text, width),
        if selected {
          style_title
        } else {
          style_default
        },
      )
      row = row + 1
      index = index + 1
    }
  }
  if row <= bottom {
    match error {
      Some(message) =>
        screen.write_styled(
          left,
          bottom,
          truncate_to_width(message, width),
          style_removed,
        )
      None =>
        screen.write_styled(
          left,
          bottom,
          truncate_to_width(hint, width),
          style_dim,
        )
    }
  }
}

///|
/// 导入选择器：上面一行路径输入框，下面是候选文件（`↑↓` 选、`Enter` 确认）。
fn draw_importer(
  screen : Screen,
  layout : Layout,
  frame : Frame,
  importer : ImportState,
) -> Unit {
  let title = picker_popup_title("import file", importer.dir, importer.abs_dir)
  if !importer.files.is_empty() {
    match popup_pane(layout, title) {
      Some(pane) => importer.ensure_visible(max(pane.inner_height() - 3, 1))
      None => return
    }
  }
  let curl_mode = importer.is_curl_input()
  let prompt = if curl_mode { "curl: " } else { "path: " }
  let hint = if curl_mode {
    "enter import curl  esc cancel"
  } else {
    "↑↓ pick  enter open/import  esc cancel  (paste a curl command to import it)"
  }
  draw_file_selector_popup(
    screen,
    layout,
    title,
    prompt,
    importer.query_preview(),
    importer.files,
    importer.cursor,
    importer.offset,
    importer.error,
    hint,
  )
  let _ = frame
}

///|
/// `file` / `formdata` 文件路径选择器：支持手输路径、`{{var}}` 与相对路径，或从候选列表挑选。
fn draw_file_picker(
  screen : Screen,
  layout : Layout,
  frame : Frame,
  picker : FilePickerState,
) -> Unit {
  let title = picker_popup_title("pick file", picker.dir, picker.abs_dir)
  if !picker.files.is_empty() {
    match popup_pane(layout, title) {
      Some(pane) => picker.ensure_visible(max(pane.inner_height() - 3, 1))
      None => return
    }
  }
  draw_file_selector_popup(
    screen,
    layout,
    title,
    "path: ",
    picker.query.text(),
    picker.files,
    picker.cursor,
    picker.offset,
    picker.error,
    "↑↓ pick  enter open dir/select file  esc cancel  (relative path & {{var}})",
  )
  let _ = frame
}

///|
/// env 编辑器：一整块多行文本（`KEY=VALUE`），`Ctrl+S` 写回工作区。
fn draw_env_editor(
  screen : Screen,
  layout : Layout,
  frame : Frame,
  editor : EnvEditorState,
) -> Unit {
  let title = match editor.target {
    EnvTarget::Workspace => "env / workspace variables"
    EnvTarget::EnvFile(name) => "env / " + name
  }
  let pane = match popup_pane(layout, title) {
    Some(pane) => pane
    None => return
  }
  clear_pane(screen, pane)
  paint_pane(screen, pane, true)
  let width = pane.inner_width()
  let left = pane.inner_left()
  let mut row = pane.inner_top()
  let bottom = pane.inner_bottom()
  let last = max(bottom - 1, row)
  let lines : Array[String] = editor.buf
    .text()
    .split("\n")
    .map(fn(line) { line.to_owned() })
    .collect()
  let (caret_line, caret_col) = caret_line_and_col(editor.buf)
  // 光标行要能看见：装不下就把前几行滚掉
  let mut start = 0
  if caret_line >= last - row + 1 {
    start = caret_line - (last - row)
  }
  let mut line_index = start
  while row <= last && line_index < lines.length() {
    let text : String = lines[line_index]
    if line_index == caret_line {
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
    line_index = line_index + 1
  }
  if bottom >= pane.inner_top() {
    screen.write_styled(
      left,
      bottom,
      truncate_to_width("KEY=VALUE  ctrl+s save  esc cancel", width),
      style_dim,
    )
  }
  let _ = frame
}

///|
/// 环境管理器（`V`）：列表 / 新建名字输入 / 删除确认三种模式。
fn draw_env_manager(
  screen : Screen,
  layout : Layout,
  frame : Frame,
  manager : EnvManagerState,
) -> Unit {
  let pane = match popup_pane(layout, "env") {
    Some(pane) => pane
    None => return
  }
  clear_pane(screen, pane)
  paint_pane(screen, pane, true)
  let width = pane.inner_width()
  let left = pane.inner_left()
  let top = pane.inner_top()
  let bottom = pane.inner_bottom()
  match manager.mode {
    EnvManagerMode::NewName(buf) => {
      screen.write_styled(
        left,
        top,
        truncate_to_width("name: " + buf.text() + "_", width),
        style_active,
      )
      if top + 1 <= bottom {
        match manager.error {
          Some(message) =>
            screen.write_styled(
              left,
              top + 1,
              truncate_to_width(message, width),
              style_removed,
            )
          None => ()
        }
      }
      if bottom > top {
        screen.write_styled(
          left,
          bottom,
          truncate_to_width("enter create  esc cancel", width),
          style_dim,
        )
      }
    }
    EnvManagerMode::ConfirmDelete(name) => {
      screen.write_text(
        left,
        top,
        truncate_to_width("delete env \{name}?", width),
      )
      if top + 1 <= bottom {
        screen.write_styled(
          left,
          top + 1,
          truncate_to_width("y delete  esc cancel", width),
          style_dim,
        )
      }
    }
    EnvManagerMode::Browse =>
      if !manager.envs.loaded {
        screen.write_styled(
          left,
          top,
          truncate_to_width("loading environments…", width),
          style_dim,
        )
        if bottom > top {
          screen.write_styled(
            left,
            bottom,
            truncate_to_width("esc close", width),
            style_dim,
          )
        }
      } else {
        let rows = manager.rows()
        let footer = if manager.error is Some(_) { 2 } else { 1 }
        let last = max(bottom - footer, top)
        let visible_h = max(last - top + 1, 1)
        let start = manager.visible_start(visible_h)
        let mut row = top
        let mut index = start
        while row <= last && index < rows.length() {
          let selected = index == manager.cursor
          let mark = if selected { ">" } else { " " }
          let (label, suffix) = match rows[index] {
            EnvRow::NoEnv => ("(none)", "")
            EnvRow::MissingEnv(name) => (name, "  [active] [missing]")
            EnvRow::Env(name) => {
              let active = if manager.envs.active == Some(name) {
                "  [active]"
              } else {
                ""
              }
              let bad = match manager.envs.entry_for(name) {
                Some(entry) =>
                  match entry.load_error {
                    Some(_) => "  [error]"
                    None => ""
                  }
                None => ""
              }
              (name, active + bad)
            }
          }
          let text = "\{mark} \{label}\{suffix}"
          screen.write_styled(
            left,
            row,
            truncate_to_width(text, width),
            if selected {
              style_title
            } else {
              style_default
            },
          )
          row = row + 1
          index = index + 1
        }
        match manager.error {
          Some(message) =>
            if bottom > top {
              screen.write_styled(
                left,
                bottom - 1,
                truncate_to_width(message, width),
                style_removed,
              )
            }
          None => ()
        }
        if bottom >= top {
          let hint = if frame.env_busy {
            "working…"
          } else {
            "↑↓ pick  enter activate  e edit  a new  d delete  esc close"
          }
          screen.write_styled(
            left,
            bottom,
            truncate_to_width(hint, width),
            style_dim,
          )
        }
      }
  }
  let _ = frame
}

///|
/// 删除确认：小型居中确认框（宽 `min(48, cols-4)`、高 5），默认高亮 `cancel`。
/// `Enter` / `Esc` / 任意非 `y` 键取消，只有明确按 `y` 才删除（方案 §3.9）。
fn draw_delete_confirm(screen : Screen, layout : Layout, frame : Frame) -> Unit {
  let width = min(48, layout.cols - 4)
  if width < 16 || layout.body_bottom - layout.body_top + 1 < 5 {
    return
  }
  let box_width = width + 2
  let left = (layout.cols - box_width) / 2
  let top = (layout.body_top + layout.body_bottom) / 2 - 2
  let pane : Pane = {
    id: PaneId::Popup,
    rect: { left, top, right: left + box_width - 1, bottom: top + 4, },
    bordered: true,
    title: "delete request",
    focusable: false,
  }
  clear_pane(screen, pane)
  paint_pane(screen, pane, true)
  let inner = pane.inner_width()
  let x = pane.inner_left()
  let y = pane.inner_top()
  let name = match frame.details {
    Some(details) => details.name
    None => ""
  }
  screen.write_text(
    x,
    y,
    truncate_to_width("delete \"\{name}\" from the workspace?", inner),
  )
  screen.write_styled(x, y + 1, "[cancel]", style_active)
  screen.write_styled(x + 10, y + 1, "  y delete", style_dim)
  screen.write_styled(
    x,
    y + 2,
    truncate_to_width("enter / esc cancels", inner),
    style_dim,
  )
}

///|
/// 退出确认：小型居中确认框（宽 `min(38, cols-4)`、高 4），默认高亮 `cancel`。
/// 上方留 1 行空行，支持方向键 / `Tab` 在 `[cancel]` 与 `[quit]` 间切换；两个选项始终带 `[]` 外框，仅高亮不同。`Enter` 执行选中项，`y` 直接退出，`Esc` 取消。
fn draw_quit_confirm(
  screen : Screen,
  layout : Layout,
  quit_selected : Bool,
) -> Unit {
  let width = min(38, layout.cols - 4)
  if width < 16 || layout.body_bottom - layout.body_top + 1 < 4 {
    return
  }
  let box_width = width + 2
  let left = (layout.cols - box_width) / 2
  let top = (layout.body_top + layout.body_bottom) / 2 - 2
  let pane : Pane = {
    id: PaneId::Popup,
    rect: { left, top, right: left + box_width - 1, bottom: top + 3, },
    bordered: true,
    title: "quit",
    focusable: false,
  }
  clear_pane(screen, pane)
  paint_pane(screen, pane, true)
  let inner = pane.inner_width()
  let pad = if inner >= 24 { 2 } else if inner >= 20 { 1 } else { 0 }
  let gap = if inner >= 26 { 6 } else if inner >= 18 { 4 } else { 2 }
  let x = pane.inner_left() + pad
  let y = pane.inner_top()
  let quit_x = x + 8 + gap
  if quit_selected {
    screen.write_styled(x, y + 1, "[cancel]", style_dim)
    screen.write_styled(quit_x, y + 1, "[quit]", style_active)
  } else {
    screen.write_styled(x, y + 1, "[cancel]", style_active)
    screen.write_styled(quit_x, y + 1, "[quit]", style_dim)
  }
}

///|
/// 路径浮层（`P`）：显示 `workspace` / `env` 的完整绝对路径，并可在
/// `[auto] [cwd] [home] [abs]` 四种命令带显示模式间切换（`←→` / `Tab`，`Esc` 关闭）。
fn draw_paths_popup(screen : Screen, layout : Layout, frame : Frame) -> Unit {
  let paths = frame.workspace_paths
  let pane = match popup_pane(layout, "paths · " + paths.mode.label()) {
    Some(pane) => pane
    None => return
  }
  clear_pane(screen, pane)
  paint_pane(screen, pane, true)
  let width = pane.inner_width()
  let left = pane.inner_left()
  let top = pane.inner_top()
  let bottom = pane.inner_bottom()
  let mode_spans : Array[Span] = [Span::new("mode: ", style_title)]
  for
    mode in [
      PathDisplayMode::Auto,
      PathDisplayMode::Cwd,
      PathDisplayMode::Home,
      PathDisplayMode::Absolute,
    ] {
    let text = "[" + mode.label() + "]"
    mode_spans.push(
      Span::new(text, if mode == paths.mode { style_active } else { style_dim }),
    )
    mode_spans.push(Span::new("  ", style_default))
  }
  write_spans(screen, left, top, width, mode_spans)
  let ws_row = top + 2
  if ws_row <= bottom {
    let raw_ws = match paths.config {
      Some(config) => absolute_display(config)
      None => "(none)"
    }
    let label = "workspace: "
    let spans : Array[Span] = [
      Span::new(label, style_key),
      Span::new(
        truncate_keep_tail(raw_ws, max(width - display_width(label), 1)),
        style_default,
      ),
    ]
    write_spans(screen, left, ws_row, width, spans)
  }
  let env_row = top + 3
  if env_row <= bottom {
    let label = "env: "
    let (raw_env, env_style) = match paths.env {
      Some(path) => (absolute_display(path), style_default)
      None => ("(none)", style_dim)
    }
    let spans : Array[Span] = [
      Span::new(
        label,
        if paths.env is Some(_) {
          style_active
        } else {
          style_dim
        },
      ),
      Span::new(
        truncate_keep_tail(raw_env, max(width - display_width(label), 1)),
        env_style,
      ),
    ]
    write_spans(screen, left, env_row, width, spans)
  }
  if bottom > top {
    screen.write_styled(
      left,
      bottom,
      truncate_to_width("←→ change mode  esc close", width),
      style_dim,
    )
  }
}

///|
/// 设置浮层：五行字段（总超时 / 连接超时 / 响应体上限 / 是否校验 TLS / 是否跟随重定向），
/// `↑↓` 换行、数字输入 / 布尔开关切换、`Ctrl+S` 保存、`Esc` 取消。
/// 光标行用 `style_cursor` 标出，非法值在底部一行红字。
fn draw_settings_editor(
  screen : Screen,
  layout : Layout,
  frame : Frame,
  editor : SettingsEditorState,
) -> Unit {
  let pane = match popup_pane(layout, editor.title()) {
    Some(pane) => pane
    None => return
  }
  clear_pane(screen, pane)
  paint_pane(screen, pane, true)
  let width = pane.inner_width()
  let left = pane.inner_left()
  let top = pane.inner_top()
  let bottom = pane.inner_bottom()
  let last = max(bottom - 1, top)
  let mut row = top
  for i, buf in editor.fields {
    if row > last {
      break
    }
    let label = settings_field_name(i)
    let selected = i == editor.active
    let prefix = if selected { "> " } else { "  " }
    let text = prefix + label + ": " + buf.text()
    if selected {
      let chars : Array[Char] = text.to_array()
      let caret = clamp(
        display_width(text) - buf.length() + buf.caret,
        0,
        chars.length(),
      )
      let before = slice_chars(chars, 0, caret)
      let at = slice_chars(chars, caret, caret + 1)
      let after = slice_chars(chars, caret + 1, chars.length())
      let spans : Array[Span] = []
      if before != "" {
        spans.push(Span::new(before, style_active))
      }
      spans.push(Span::new(if at == "" { " " } else { at }, style_cursor))
      if after != "" {
        spans.push(Span::new(after, style_active))
      }
      write_spans(screen, left, row, width, spans)
    } else {
      screen.write_text(left, row, truncate_to_width(text, width))
    }
    row = row + 1
  }
  match editor.error {
    Some(message) =>
      screen.write_styled(
        left,
        bottom,
        truncate_to_width(message, width),
        style_removed,
      )
    None =>
      screen.write_styled(
        left,
        bottom,
        truncate_to_width(
          if editor.target is SettingsTarget::Request(_, _) {
            "↑↓ field  space/digits  ctrl+s save  esc cancel  (per-request)"
          } else {
            "↑↓ field  space/digits  ctrl+s save  esc cancel  (env MPOST_* wins)"
          },
          width,
        ),
        style_dim,
      )
  }
  let _ = frame
}
