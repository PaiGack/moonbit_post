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
  layout.rows >= 6 && layout.cols >= 20
}

///|
/// 按首选宽高并执行 §5 响应式钳位生成居中弹窗。
fn centered_popup_pane(
  layout : Layout,
  title : String,
  pref_w : Int32,
  pref_h : Int32,
) -> Pane? {
  if !popup_fits(layout) {
    return None
  }
  Some({
    id: PaneId::Popup,
    rect: clamp_overlay_rect(layout.cols, layout.rows, pref_w, pref_h),
    bordered: true,
    title,
    focusable: false,
  })
}

///|
/// 浮层矩形（默认 70×16，自适应终端钳位）。
fn popup_pane(layout : Layout, title : String) -> Pane? {
  centered_popup_pane(layout, title, 70, 16)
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
/// 结构化 env / globals 变量编辑器（Key / Value / [secret] 表格，70×14 自适应钳位）。
fn draw_env_editor(
  screen : Screen,
  layout : Layout,
  frame : Frame,
  editor : EnvEditorState,
) -> Unit {
  let title = match editor.target {
    EnvTarget::Workspace => "Workspace Globals"
    EnvTarget::EnvFile(name) => "Variables · " + name
  }
  let pane = match centered_popup_pane(layout, title, 70, 14) {
    Some(pane) => pane
    None => return
  }
  clear_pane(screen, pane)
  paint_pane_styled(screen, pane, true, ascii=frame.accessible)
  let width = pane.inner_width()
  let left = pane.inner_left()
  let top = pane.inner_top()
  let bottom = pane.inner_bottom()
  if width < 10 || bottom < top {
    return
  }
  let sec_label = if editor.show_secrets {
    "[hide secrets]"
  } else {
    "[show secrets]"
  }
  screen.write_styled(left, top, "Key", style_dim)
  let val_col = left + max(min(width / 3, 20), 10)
  screen.write_styled(val_col, top, "Value", style_dim)
  let sec_w = display_width(sec_label)
  if width > sec_w + 18 {
    screen.write_styled(left + width - sec_w, top, sec_label, style_title)
  }
  let list_top = top + 1
  let list_last = max(bottom - 1, list_top)
  let vis_h = max(list_last - list_top + 1, 1)
  let total_rows = editor.rows.length() + 1
  let start = if editor.cursor >= vis_h { editor.cursor - vis_h + 1 } else { 0 }
  let key_budget = max(val_col - left - 3, 4)
  let sec_badge_col = left + width - 10
  let val_budget = max(sec_badge_col - val_col - 1, 4)
  let mut row = list_top
  let mut idx = start
  while row <= list_last && idx < total_rows {
    let selected = idx == editor.cursor
    if idx < editor.rows.length() {
      let item = editor.rows[idx]
      let mark = if selected {
        if frame.accessible {
          "> "
        } else {
          "▸ "
        }
      } else {
        "  "
      }
      let key_text = item.key.text()
      let val_text = if item.secret &&
        !editor.show_secrets &&
        !(selected && editor.editing_cell && editor.col == 1) {
        let len = item.value.text().length()
        if len > 4 {
          let chars = item.value.text().to_array()
          "****" + slice_chars(chars, chars.length() - 4, chars.length())
        } else {
          "****"
        }
      } else {
        item.value.text()
      }
      let key_style = if selected && editor.col == 0 {
        if editor.editing_cell {
          style_cursor
        } else {
          style_selected
        }
      } else {
        style_key
      }
      let val_style = if selected && editor.col == 1 {
        if editor.editing_cell {
          style_cursor
        } else {
          style_selected
        }
      } else {
        style_default
      }
      screen.write_styled(
        left,
        row,
        mark + truncate_to_width(key_text, key_budget, ascii=frame.accessible),
        key_style,
      )
      screen.write_styled(
        val_col,
        row,
        truncate_to_width(val_text, val_budget, ascii=frame.accessible),
        val_style,
      )
      if sec_badge_col > val_col {
        let sec_tag = if item.secret { "[secret]" } else { "[plain] " }
        let sec_style = if selected && editor.col == 2 {
          style_cursor
        } else if item.secret {
          style_modified
        } else {
          style_dim
        }
        screen.write_styled(sec_badge_col, row, sec_tag, sec_style)
      }
    } else {
      let add_mark = if selected { "> " } else { "  " }
      screen.write_styled(
        left,
        row,
        add_mark + "+ add variable",
        if selected {
          style_title
        } else {
          style_dim
        },
      )
    }
    row = row + 1
    idx = idx + 1
  }
  if bottom > top {
    let hint = if editor.editing_cell {
      "type edit  enter/tab commit  ctrl+s save  esc stop"
    } else {
      "enter edit/add  tab col  space secret  m mask  ctrl+d del  ctrl+s save  esc close"
    }
    screen.write_styled(
      left,
      bottom,
      truncate_to_width(hint, width, ascii=frame.accessible),
      style_dim,
    )
  }
}

///|
/// 环境与全局变量分栏管理器（`v`，70×14 自适应钳位）：
/// 左栏 `▸` 标预览行、`(active)` 标生效环境；右栏实时预览环境变量、Workspace Globals
/// 覆盖状态与动态内置变量；`tab` 切左右栏焦点，`m` 显隐 Secret。
fn draw_env_manager(
  screen : Screen,
  layout : Layout,
  frame : Frame,
  manager : EnvManagerState,
) -> Unit {
  let pane = match centered_popup_pane(layout, "Environments", 70, 14) {
    Some(pane) => pane
    None => return
  }
  clear_pane(screen, pane)
  paint_pane_styled(screen, pane, true, ascii=frame.accessible)
  let width = pane.inner_width()
  let left = pane.inner_left()
  let top = pane.inner_top()
  let bottom = pane.inner_bottom()
  match manager.mode {
    EnvManagerMode::NewName(buf) => {
      screen.write_styled(
        left,
        top,
        truncate_to_width(
          "New env name: " + buf.text() + "_",
          width,
          ascii=frame.accessible,
        ),
        style_active,
      )
      if top + 1 <= bottom {
        match manager.error {
          Some(message) =>
            screen.write_styled(
              left,
              top + 1,
              truncate_to_width(message, width, ascii=frame.accessible),
              style_removed,
            )
          None => ()
        }
      }
      if bottom > top {
        screen.write_styled(
          left,
          bottom,
          truncate_to_width(
            "enter create  esc cancel",
            width,
            ascii=frame.accessible,
          ),
          style_dim,
        )
      }
    }
    EnvManagerMode::ConfirmDelete(name) => {
      screen.write_text(
        left,
        top,
        truncate_to_width(
          "Delete env \"\{name}\"?",
          width,
          ascii=frame.accessible,
        ),
      )
      if top + 1 <= bottom {
        screen.write_styled(
          left,
          top + 1,
          truncate_to_width(
            "y delete  esc cancel",
            width,
            ascii=frame.accessible,
          ),
          style_dim,
        )
      }
    }
    EnvManagerMode::Browse =>
      if !manager.envs.loaded {
        screen.write_styled(
          left,
          top,
          truncate_to_width(
            "loading environments...",
            width,
            ascii=frame.accessible,
          ),
          style_dim,
        )
        if bottom > top {
          screen.write_styled(
            left,
            bottom,
            truncate_to_width("esc close", width, ascii=frame.accessible),
            style_dim,
          )
        }
      } else {
        let rows = manager.rows()
        let footer_rows = if manager.error is Some(_) { 2 } else { 1 }
        let last = max(bottom - footer_rows, top)
        let split_col = if width >= 46 {
          left + min(max(width * 2 / 5, 22), 28)
        } else {
          left + width
        }
        let left_w = max(split_col - left - 1, 8)
        let right_left = split_col + 2
        let right_w = max(left + width - right_left, 0)
        // 左栏标题
        screen.write_styled(
          left,
          top,
          truncate_to_width("Environments", left_w, ascii=frame.accessible),
          if !manager.focus_globals {
            style_title
          } else {
            style_dim
          },
        )
        if right_w >= 14 {
          for r = top; r <= last; r = r + 1 {
            screen.set_styled(split_col, r, "│", style_dim)
          }
          let preview_title = match manager.selected_row() {
            EnvRow::Env(name) | EnvRow::MissingEnv(name) =>
              "Variables in \"\{name}\""
            EnvRow::NoEnv => "Environment (none)"
          }
          let mask_btn = if manager.show_secrets {
            "[hide secrets]"
          } else {
            "[show secrets]"
          }
          let mb_w = display_width(mask_btn)
          let title_cap = max(right_w - mb_w - 1, 4)
          screen.write_styled(
            right_left,
            top,
            truncate_to_width(preview_title, title_cap, ascii=frame.accessible),
            style_title,
          )
          if right_w > mb_w + 6 {
            screen.write_styled(
              right_left + right_w - mb_w,
              top,
              mask_btn,
              style_key,
            )
          }
        }
        let list_top = top + 1
        let visible_h = max(last - list_top + 1, 1)
        let start = manager.visible_start(visible_h)
        let mut row = list_top
        let mut index = start
        while row <= last && index < rows.length() {
          let selected = index == manager.cursor
          let mark = if selected {
            if frame.accessible {
              "> "
            } else {
              "▸ "
            }
          } else {
            "  "
          }
          let (label, suffix) = match rows[index] {
            EnvRow::NoEnv => ("(none)", "")
            EnvRow::MissingEnv(name) => (name, " (active) [missing]")
            EnvRow::Env(name) => {
              let active = if manager.envs.active == Some(name) {
                " (active)"
              } else {
                ""
              }
              let bad = match manager.envs.entry_for(name) {
                Some(entry) =>
                  match entry.load_error {
                    Some(_) => " [error]"
                    None => ""
                  }
                None => ""
              }
              (name, active + bad)
            }
          }
          let text = "\{mark}\{label}\{suffix}"
          screen.write_styled(
            left,
            row,
            truncate_to_width(text, left_w, ascii=frame.accessible),
            if selected {
              style_selected
            } else {
              style_default
            },
          )
          row = row + 1
          index = index + 1
        }
        // 右栏预览变量、Workspace Globals 与动态变量
        if right_w >= 14 {
          let preview_lines : Array[Array[Span]] = []
          let preview_keys : Map[String, Unit] = Map([])
          match manager.preview_entry() {
            Some(entry) =>
              if entry.values.is_empty() {
                preview_lines.push([Span::new("  (no variables)", style_dim)])
              } else {
                for pair in entry.values {
                  let (k, v) = pair
                  preview_keys[k] = ()
                  let is_sec = entry.is_secret(k)
                  let shown_v = if is_sec && !manager.show_secrets {
                    let chars = v.to_array()
                    if chars.length() > 4 {
                      "****" +
                      slice_chars(chars, chars.length() - 4, chars.length())
                    } else {
                      "****"
                    }
                  } else {
                    v
                  }
                  let spans : Array[Span] = [
                    Span::new(
                      "  " +
                      pad_to_width(
                        truncate_to_width(k, 12, ascii=frame.accessible),
                        12,
                      ) +
                      " ",
                      style_key,
                    ),
                    Span::new(
                      shown_v,
                      if is_sec && !manager.show_secrets {
                        style_dim
                      } else {
                        style_default
                      },
                    ),
                  ]
                  if is_sec {
                    spans.push(Span::new("  (secret)", style_modified))
                  }
                  preview_lines.push(spans)
                }
              }
            None =>
              preview_lines.push([
                Span::new("  (no active environment)", style_dim),
              ])
          }
          preview_lines.push([])
          preview_lines.push([
            Span::new(
              if manager.focus_globals {
                "▸ Workspace Globals"
              } else {
                "Workspace Globals"
              },
              if manager.focus_globals {
                style_title
              } else {
                style_active
              },
            ),
          ])
          if manager.globals.is_empty() {
            preview_lines.push([Span::new("  (none)", style_dim)])
          } else {
            for gi, pair in manager.globals {
              let (gk, gv) = pair
              let gsel = manager.focus_globals && gi == manager.globals_cursor
              let gmark = if gsel { "▸ " } else { "  " }
              if preview_keys.contains(gk) {
                preview_lines.push([
                  Span::new(
                    gmark +
                    pad_to_width(
                      truncate_to_width(gk, 12, ascii=frame.accessible),
                      12,
                    ) +
                    " ",
                    style_dim,
                  ),
                  Span::new("(overridden by env)", style_dim),
                ])
              } else {
                preview_lines.push([
                  Span::new(
                    gmark +
                    pad_to_width(
                      truncate_to_width(gk, 12, ascii=frame.accessible),
                      12,
                    ) +
                    " ",
                    if gsel {
                      style_selected
                    } else {
                      style_key
                    },
                  ),
                  Span::new(gv, style_default),
                ])
              }
            }
          }
          preview_lines.push([])
          preview_lines.push([
            Span::new("Dynamic Builtins (read-only)", style_dim),
          ])
          preview_lines.push([
            Span::new("  {{$guid}}  {{$timestamp}}  {{$randomInt}}", style_dim),
          ])
          for ri = 0
              list_top + ri <= last && ri < preview_lines.length()
              ri = ri + 1 {
            write_spans(
              screen,
              right_left,
              list_top + ri,
              right_w,
              preview_lines[ri],
            )
          }
        }
        match manager.error {
          Some(message) =>
            if bottom > top {
              screen.write_styled(
                left,
                bottom - 1,
                truncate_to_width(message, width, ascii=frame.accessible),
                style_removed,
              )
            }
          None => ()
        }
        if bottom >= top {
          let hint = if frame.env_busy {
            "working..."
          } else {
            "↑↓/jk preview  enter activate  e edit  a new  d del  tab globals  m secrets  esc close"
          }
          screen.write_styled(
            left,
            bottom,
            truncate_to_width(hint, width, ascii=frame.accessible),
            style_dim,
          )
        }
      }
  }
}

///|
/// 删除确认：居中 `44×6` 确认框，默认高亮 `[ Cancel ]`，禁止穿透。
fn draw_delete_confirm(screen : Screen, layout : Layout, frame : Frame) -> Unit {
  let pane = match centered_popup_pane(layout, "Delete Request", 44, 6) {
    Some(p) => p
    None => return
  }
  clear_pane(screen, pane)
  paint_pane_styled(screen, pane, true, ascii=frame.accessible)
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
    truncate_to_width(
      "Delete \"\{name}\" from workspace?",
      inner,
      ascii=frame.accessible,
    ),
  )
  if pane.inner_height() >= 3 {
    screen.write_styled(x + 2, y + 2, "[y] Delete", style_dim)
    screen.write_styled(x + 18, y + 2, "[ Cancel ]", style_selected)
  }
  if pane.inner_height() >= 4 {
    screen.write_styled(
      x,
      y + 3,
      truncate_to_width(
        "y delete   enter/n/esc cancel",
        inner,
        ascii=frame.accessible,
      ),
      style_dim,
    )
  }
}

///|
/// 退出确认：居中 `44×6` 确认框，默认高亮 `[ Cancel ]`。
fn draw_quit_confirm(
  screen : Screen,
  layout : Layout,
  quit_selected : Bool,
) -> Unit {
  let pane = match centered_popup_pane(layout, "Quit mpost", 44, 6) {
    Some(p) => p
    None => return
  }
  clear_pane(screen, pane)
  paint_pane(screen, pane, true)
  let x = pane.inner_left()
  let y = pane.inner_top()
  let inner = pane.inner_width()
  screen.write_text(x, y, truncate_to_width("Exit mpost?", inner))
  if pane.inner_height() >= 3 {
    if quit_selected {
      screen.write_styled(x + 2, y + 2, "[ Cancel ]", style_dim)
      screen.write_styled(x + 18, y + 2, "[ Quit ]", style_selected)
    } else {
      screen.write_styled(x + 2, y + 2, "[ Cancel ]", style_selected)
      screen.write_styled(x + 18, y + 2, "[ Quit ]", style_dim)
    }
  }
  if pane.inner_height() >= 4 {
    screen.write_styled(
      x,
      y + 3,
      truncate_to_width(
        "←→/tab pick   enter confirm   y/q quit   esc cancel", inner,
      ),
      style_dim,
    )
  }
}

///|
/// 未保存修改确认框（`44×6`）：默认高亮 `[ Cancel ]`，`s` 保存 / `d` 放弃 / `esc` 取消。
fn draw_unsaved_confirm(
  screen : Screen,
  layout : Layout,
  prompt : UnsavedPrompt,
) -> Unit {
  let pane = match centered_popup_pane(layout, "Unsaved Changes", 44, 6) {
    Some(p) => p
    None => return
  }
  clear_pane(screen, pane)
  paint_pane(screen, pane, true)
  let x = pane.inner_left()
  let y = pane.inner_top()
  let inner = pane.inner_width()
  screen.write_text(
    x,
    y,
    truncate_to_width("Save changes before leaving?", inner),
  )
  if pane.inner_height() >= 3 {
    screen.write_styled(
      x + 2,
      y + 2,
      "[Save]",
      if prompt.focus == 0 {
        style_selected
      } else {
        style_dim
      },
    )
    screen.write_styled(
      x + 12,
      y + 2,
      "[Discard]",
      if prompt.focus == 1 {
        style_selected
      } else {
        style_dim
      },
    )
    screen.write_styled(
      x + 25,
      y + 2,
      "[ Cancel ]",
      if prompt.focus == 2 {
        style_selected
      } else {
        style_dim
      },
    )
  }
  if pane.inner_height() >= 4 {
    screen.write_styled(
      x,
      y + 3,
      truncate_to_width(
        "s save   d discard   ←→/tab pick   esc cancel", inner,
      ),
      style_dim,
    )
  }
}

///|
/// Workspace Settings 浮层（`s`，60×13）：合并全局策略 + `Path Display` 模式 + 完整路径。
fn draw_settings_editor(
  screen : Screen,
  layout : Layout,
  frame : Frame,
  editor : SettingsEditorState,
) -> Unit {
  let pane = match centered_popup_pane(layout, "Workspace Settings", 60, 13) {
    Some(pane) => pane
    None => return
  }
  clear_pane(screen, pane)
  paint_pane_styled(screen, pane, true, ascii=frame.accessible)
  let width = pane.inner_width()
  let left = pane.inner_left()
  let top = pane.inner_top()
  let bottom = pane.inner_bottom()
  let last = max(bottom - 1, top)
  let mut row = top
  for i = 0; i < settings_field_count; i = i + 1 {
    if row > last {
      break
    }
    let selected = i == editor.active
    let prefix = if selected {
      if frame.accessible {
        "> "
      } else {
        "▸ "
      }
    } else {
      "  "
    }
    if settings_field_is_path_mode(i) {
      if row < last {
        for col = left; col < left + width; col = col + 1 {
          screen.set_styled(col, row, "─", style_dim)
        }
        row = row + 1
      }
      if row <= last {
        let spans : Array[Span] = [
          Span::new(prefix, if selected { style_title } else { style_dim }),
          Span::new(
            "Path Display   ",
            if selected {
              style_active
            } else {
              style_key
            },
          ),
        ]
        for
          mode in [
            PathDisplayMode::Auto,
            PathDisplayMode::Cwd,
            PathDisplayMode::Home,
            PathDisplayMode::Absolute,
          ] {
          let active_mode = mode == editor.path_mode
          let tag = if active_mode {
            "[" + mode.label() + "]"
          } else {
            mode.label()
          }
          spans.push(
            Span::new(tag, if active_mode { style_title } else { style_dim }),
          )
          spans.push(Span::new("  ", style_default))
        }
        write_spans(screen, left, row, width, spans)
        row = row + 1
      }
      if row <= last {
        let raw_ws = match frame.workspace_paths.config {
          Some(c) => absolute_display(c)
          None => "(none)"
        }
        let path_spans : Array[Span] = [
          Span::new("  Workspace      ", style_dim),
          Span::new(
            truncate_keep_tail(raw_ws, max(width - 17, 6)),
            style_default,
          ),
        ]
        write_spans(screen, left, row, width, path_spans)
        row = row + 1
      }
    } else {
      let label = settings_field_name(i)
      let buf = editor.fields[i]
      let unit = if i < 2 { " ms" } else if i == 2 { " B" } else { "" }
      let text = prefix + pad_to_width(label, 20) + buf.text() + unit
      if selected {
        write_spans(screen, left, row, width, [
          Span::new(
            truncate_to_width(text, width, ascii=frame.accessible),
            style_selected,
          ),
        ])
      } else {
        screen.write_text(
          left,
          row,
          truncate_to_width(text, width, ascii=frame.accessible),
        )
      }
      row = row + 1
    }
  }
  match editor.error {
    Some(message) =>
      screen.write_styled(
        left,
        bottom,
        truncate_to_width(message, width, ascii=frame.accessible),
        style_removed,
      )
    None =>
      screen.write_styled(
        left,
        bottom,
        truncate_to_width(
          "↑↓/jk field  ←→/space toggle  ctrl+s save  esc cancel",
          width,
          ascii=frame.accessible,
        ),
        style_dim,
      )
  }
}

///|
/// 全新空工作区引导卡（56×13，单字母全小写）。
fn draw_welcome_card(screen : Screen, layout : Layout, frame : Frame) -> Unit {
  let pane = match
    centered_popup_pane(layout, "Welcome to mpost v" + app_version, 56, 13) {
    Some(p) => p
    None => return
  }
  clear_pane(screen, pane)
  paint_pane_styled(screen, pane, true, ascii=frame.accessible)
  let x = pane.inner_left() + 1
  let y = pane.inner_top()
  let w = max(pane.inner_width() - 2, 1)
  let h = pane.inner_height()
  if h < 3 {
    return
  }
  screen.write_styled(
    x,
    y + 1,
    truncate_to_width(
      "This workspace has no requests yet.",
      w,
      ascii=frame.accessible,
    ),
    style_default,
  )
  let rows : Array[(String, String)] = [
    ("o", "Import Postman / OpenAPI / cURL"),
    ("a", "New Request"),
    ("v", "Environments & Globals"),
    ("s", "Workspace Settings"),
    ("ctrl+p", "Command Palette"),
    ("?", "Help"),
    ("q", "Quit"),
  ]
  for i, item in rows {
    let r = y + 3 + i
    if r > pane.inner_bottom() {
      break
    }
    let (k, desc) = item
    write_spans(screen, x + 2, r, max(w - 2, 1), [
      Span::new(pad_to_width(k, 8), style_key),
      Span::new(desc, style_default),
    ])
  }
}

///|
/// 导入完成摘要报告浮层（46×9）。
fn draw_import_summary(
  screen : Screen,
  layout : Layout,
  frame : Frame,
  state : ImportSummaryState,
) -> Unit {
  let pane = match centered_popup_pane(layout, "Import Completed", 46, 9) {
    Some(p) => p
    None => return
  }
  clear_pane(screen, pane)
  paint_pane_styled(screen, pane, true, ascii=frame.accessible)
  let x = pane.inner_left() + 1
  let y = pane.inner_top()
  let w = max(pane.inner_width() - 2, 1)
  let bottom = pane.inner_bottom()
  let s = state.summary
  if state.show_details {
    screen.write_styled(x, y, "Warnings (\{s.warnings.length()}):", style_warn)
    let mut row = y + 1
    let mut idx = state.scroll
    while row < bottom && idx < s.warnings.length() {
      screen.write_text(
        x,
        row,
        truncate_to_width("  ! " + s.warnings[idx], w, ascii=frame.accessible),
      )
      row = row + 1
      idx = idx + 1
    }
    if s.warnings.is_empty() && y + 1 < bottom {
      screen.write_styled(x, y + 1, "  (no warnings)", style_dim)
    }
  } else {
    write_spans(screen, x, y, w, [
      Span::new("✓ ", style_added),
      Span::new(pad_to_width("Imported", 14), style_default),
      Span::new("\{s.requests} requests", style_active),
    ])
    if y + 1 < bottom {
      screen.write_text(
        x + 2,
        y + 1,
        truncate_to_width(
          pad_to_width("Folders", 14) + "\{s.folders}",
          w,
          ascii=frame.accessible,
        ),
      )
    }
    if y + 2 < bottom {
      screen.write_text(
        x + 2,
        y + 2,
        truncate_to_width(
          pad_to_width("Environments", 14) + "\{s.environments}",
          w,
          ascii=frame.accessible,
        ),
      )
    }
    if y + 3 < bottom {
      let warn_text = if s.warnings.is_empty() {
        "0"
      } else {
        "\{s.warnings.length()} (\{s.warnings[0]})"
      }
      write_spans(screen, x, y + 3, w, [
        Span::new(
          if s.warnings.is_empty() {
            "  "
          } else {
            "! "
          },
          if s.warnings.is_empty() {
            style_dim
          } else {
            style_warn
          },
        ),
        Span::new(pad_to_width("Warnings", 14), style_default),
        Span::new(
          warn_text,
          if s.warnings.is_empty() {
            style_dim
          } else {
            style_warn
          },
        ),
      ])
    }
  }
  if bottom - 1 >= y {
    let btn_row = bottom - 1
    screen.write_styled(
      x + 6,
      btn_row,
      "[View Details]",
      if state.focus_details {
        style_selected
      } else {
        style_dim
      },
    )
    screen.write_styled(
      x + 24,
      btn_row,
      "[Close]",
      if !state.focus_details {
        style_selected
      } else {
        style_dim
      },
    )
  }
  screen.write_styled(
    x,
    bottom,
    truncate_to_width(
      "enter confirm  tab switch  esc/q close",
      w,
      ascii=frame.accessible,
    ),
    style_dim,
  )
}

///|
/// 居中只读 cURL 预览浮层（`c`，70×15），默认脱敏 Auth 与 Secret 变量。
fn draw_curl_preview(
  screen : Screen,
  layout : Layout,
  frame : Frame,
  preview : CurlPreviewState,
) -> Unit {
  let pane = match centered_popup_pane(layout, "cURL Preview", 70, 15) {
    Some(p) => p
    None => return
  }
  clear_pane(screen, pane)
  paint_pane_styled(screen, pane, true, ascii=frame.accessible)
  let x = pane.inner_left()
  let y = pane.inner_top()
  let w = pane.inner_width()
  let bottom = pane.inner_bottom()
  let badge = if preview.show_secrets {
    "[secrets visible]"
  } else {
    "[secrets redacted]"
  }
  screen.write_styled(
    x,
    y,
    truncate_to_width(
      badge + "   [show secrets (m)]",
      w,
      ascii=frame.accessible,
    ),
    if preview.show_secrets {
      style_warn
    } else {
      style_title
    },
  )
  let text = match frame.details {
    Some(d) =>
      if preview.show_secrets {
        d.curl_text.unwrap_or("(no request)")
      } else {
        match d.masked_curl_text {
          Some(m) => m
          None => d.curl_text.unwrap_or("(no request)")
        }
      }
    None => "(no request selected)"
  }
  let raw_lines : Array[String] = text
    .split("\n")
    .map(fn(l) { l.to_owned() })
    .collect()
  let start = clamp(preview.scroll, 0, max(raw_lines.length() - 1, 0))
  let mut row = y + 1
  let mut idx = start
  while row < bottom && idx < raw_lines.length() {
    screen.write_text(
      x,
      row,
      truncate_to_width(raw_lines[idx], w, ascii=frame.accessible),
    )
    row = row + 1
    idx = idx + 1
  }
  screen.write_styled(
    x,
    bottom,
    truncate_to_width(
      "y copy (wysiwyg)  m show secrets  ↑↓ scroll  esc/q close",
      w,
      ascii=frame.accessible,
    ),
    style_dim,
  )
}

///|
/// 命令面板浮层（`ctrl+p`，60×14），支持实时模糊匹配与快捷执行。
fn draw_command_palette(
  screen : Screen,
  layout : Layout,
  frame : Frame,
  palette : CommandPaletteState,
) -> Unit {
  let pane = match centered_popup_pane(layout, "Command Palette", 60, 14) {
    Some(p) => p
    None => return
  }
  clear_pane(screen, pane)
  paint_pane_styled(screen, pane, true, ascii=frame.accessible)
  let x = pane.inner_left()
  let y = pane.inner_top()
  let w = pane.inner_width()
  let bottom = pane.inner_bottom()
  screen.write_styled(
    x,
    y,
    truncate_to_width("> " + palette.query.text(), w, ascii=frame.accessible),
    style_active,
  )
  if y + 1 < bottom {
    for col = x; col < x + w; col = col + 1 {
      screen.set_styled(col, y + 1, "─", style_dim)
    }
  }
  let list_top = y + 2
  let list_last = max(bottom - 1, list_top)
  let vis_h = max(list_last - list_top + 1, 1)
  let entries = palette_entries_for_frame(frame, palette.query.text())
  let cur = clamp(palette.cursor, 0, max(entries.length() - 1, 0))
  let start = if cur >= vis_h { cur - vis_h + 1 } else { 0 }
  let mut row = list_top
  let mut idx = start
  while row <= list_last && idx < entries.length() {
    let entry = entries[idx]
    let selected = idx == cur
    let mark = if selected {
      if frame.accessible {
        "> "
      } else {
        "▸ "
      }
    } else {
      "  "
    }
    let cat = pad_to_width(
      truncate_to_width(entry.category, 8, ascii=frame.accessible),
      8,
    )
    let sc_w = display_width(entry.shortcut)
    let label_budget = max(w - 12 - sc_w - 1, 4)
    let label = pad_to_width(
      truncate_to_width(entry.label, label_budget, ascii=frame.accessible),
      label_budget,
    )
    let spans : Array[Span] = [
      Span::new(mark, if selected { style_title } else { style_dim }),
      Span::new(cat + " ", style_dim),
      Span::new(label, if selected { style_selected } else { style_default }),
    ]
    if entry.shortcut != "" {
      spans.push(Span::new(" " + entry.shortcut, style_key))
    }
    write_spans(screen, x, row, w, spans)
    row = row + 1
    idx = idx + 1
  }
  if entries.is_empty() && list_top <= list_last {
    screen.write_styled(x + 2, list_top, "(no matching commands)", style_dim)
  }
  screen.write_styled(
    x,
    bottom,
    truncate_to_width(
      "type search  ↑↓ pick  enter run  esc cancel",
      w,
      ascii=frame.accessible,
    ),
    style_dim,
  )
}

///|
/// 从 Frame 构造命令面板可搜条目（与 `palette_entries_for(AppState, ...)` 对齐）。
fn palette_entries_for_frame(
  frame : Frame,
  query : String,
) -> Array[PaletteEntry] {
  let base : Array[PaletteEntry] = [
    {
      category: "Action",
      label: "Send Request",
      shortcut: "enter",
      action: RunAction(Action::Send),
    },
    {
      category: "Action",
      label: "Edit Request",
      shortcut: "i",
      action: RunAction(Action::Edit),
    },
    {
      category: "Action",
      label: "New Request",
      shortcut: "a",
      action: RunAction(Action::NewRequest),
    },
    {
      category: "Action",
      label: "Duplicate Current Request",
      shortcut: "",
      action: DuplicateRequest,
    },
    {
      category: "Action",
      label: "Toggle http / https",
      shortcut: "",
      action: ToggleHttpHttps,
    },
    {
      category: "Action",
      label: "Copy cURL (redacted)",
      shortcut: "y",
      action: RunAction(Action::CopyContext),
    },
    {
      category: "Action",
      label: "Copy cURL (include secrets)",
      shortcut: "",
      action: CopyCurlIncludeSecrets,
    },
    {
      category: "Action",
      label: "Open cURL Preview",
      shortcut: "c",
      action: RunAction(Action::OpenCurlPreview),
    },
    {
      category: "View",
      label: "Switch Response View",
      shortcut: "r",
      action: RunAction(Action::SwitchView),
    },
    {
      category: "View",
      label: "Toggle Response Wrap",
      shortcut: "w",
      action: RunAction(Action::ToggleWrap),
    },
    {
      category: "Modal",
      label: "Environments & Globals",
      shortcut: "v",
      action: RunAction(Action::ManageEnvs),
    },
    {
      category: "Modal",
      label: "Workspace Settings",
      shortcut: "s",
      action: RunAction(Action::EditWorkspaceSettings),
    },
    {
      category: "Modal",
      label: "Import Collection / File",
      shortcut: "o",
      action: RunAction(Action::ImportFile),
    },
    {
      category: "Modal",
      label: "Help",
      shortcut: "?",
      action: RunAction(Action::ToggleHelp),
    },
    {
      category: "Theme",
      label: "Theme: Dark",
      shortcut: "",
      action: SetTheme(ThemeMode::Dark),
    },
    {
      category: "Theme",
      label: "Theme: Light",
      shortcut: "",
      action: SetTheme(ThemeMode::Light),
    },
    {
      category: "Theme",
      label: "Theme: High Contrast",
      shortcut: "",
      action: SetTheme(ThemeMode::HighContrast),
    },
    {
      category: "Accessibility",
      label: "Toggle Accessible Cursor",
      shortcut: "",
      action: ToggleAccessibleCursor,
    },
  ]
  for i, row in frame.view.all_rows {
    if !row.is_folder {
      base.push({
        category: "Request",
        label: "\{row.http_method} /\{row.path}",
        shortcut: "",
        action: JumpRow(i),
      })
    }
  }
  let q = query.trim().to_lower()
  if q == "" {
    return base
  }
  base.filter(fn(e) {
    e.label.to_lower().contains(q) || e.category.to_lower().contains(q)
  })
}
