// Derived from PaiGack/moonbit_dive tui/keys.mbt
// https://github.com/PaiGack/moonbit_dive/blob/main/tui/keys.mbt
// Apache-2.0 (见仓库根 LICENSE / NOTICE)
// 改写：动作表换成请求树语义（Enter / Space = 发送），三焦点统一

///|
/// L3 键盘动作：把 tty 的原始按键翻译成「看请求树、发请求」这一个语义层。
///
/// 抽这一层是为了能测：`Tty::read_event` 要真终端，但「哪颗键 → 哪个动作」
/// 是纯函数，单测直接喂 `KeyEvent` 就行，不用起伪终端。
#derive(Eq, Debug)
pub(all) enum Action {
  MoveUp
  MoveDown
  PageUp
  PageDown
  Home
  End
  /// 展开节点（`→` / `l`）
  Expand
  /// 收起节点（`←` / `h`）
  Collapse
  /// 空格动作：请求行/不可折叠行发送，可折叠容器行切换折叠（`Space`）
  Toggle
  /// 全折叠 / 全展开（`z` / `Ctrl+Space`）
  ToggleCollapseAll
  FoldAll
  UnfoldAll
  /// 发送当前请求（`Enter`）
  Send
  /// 切到下一个面板（`Tab`）
  NextFocus
  /// 切到上一个面板（`Shift+Tab`）
  PrevFocus
  /// 当前面板切到上一个标签（`[`）
  PrevTab
  /// 当前面板切到下一个标签（`]`）
  NextTab
  /// 开关帮助浮层（`?`）
  ToggleHelp
  /// 进入请求编辑模式（`i`）：右栏 `Request` 面板就地变成表单
  Edit
  /// 新建请求（`a`）
  NewRequest
  /// 删除当前请求（`d`）
  DeleteRequest
  /// 导入文件（`o`）
  ImportFile
  /// 切换响应区软折行（`w`）
  ToggleWrap
  /// 收起/展开 Workspace 左栏（`\`）
  ToggleWorkspace
  /// 加载更多响应体字节（`m`）
  LoadMoreResponse
  /// 打开环境与全局变量管理器（`v`）
  ManageEnvs
  /// 打开 Cookie 管理器（`b`）
  ManageCookies
  /// 打开 workspace 设置浮层（`s`）
  EditWorkspaceSettings
  /// 切换响应视图 Body / Headers / Raw / Timeline（`r`）
  SwitchView
  /// 重试/重发当前请求（`Ctrl+R`）
  RetryRequest
  /// 进入搜索输入（`/`）
  StartFilter
  /// 打开只读 cURL 预览浮层（`c`）
  OpenCurlPreview
  /// 打开当前请求的历史浮层（`e`）
  OpenHistory
  /// 打开 Response 面板的历史下拉（命令面板入口）
  OpenResponseHistory
  /// 唤出命令面板（`Ctrl+P`）
  OpenPalette
  /// 复制当前上下文（`y`）
  CopyContext
  /// 停掉当前这条流（`x`）
  StopStream
  Quit
  /// 最外层按 `Esc` 弹出退出确认
  ConfirmQuit
  /// 没绑定的键
  None
}

///|
/// 把一次按键翻成动作（统一全小写快捷键）。
pub fn action_of_key(event : @input.KeyEvent) -> Action {
  match event.kind {
    Press | Repeat => ()
    Release => return None
  }
  if event.code == Tab {
    if event.modifiers.shift() {
      return PrevFocus
    }
    return NextFocus
  }
  if event.modifiers.ctrl() {
    return match event.code {
      Char('c') => Quit
      Char(' ') => ToggleCollapseAll
      Char('p') => OpenPalette
      Char('r') => RetryRequest
      Char('\\') => ToggleWorkspace
      _ => None
    }
  }
  match event.code {
    Up => MoveUp
    Down => MoveDown
    PageUp => PageUp
    PageDown => PageDown
    Home => Home
    End => End
    Left => Collapse
    Right => Expand
    Enter => Send
    Char(' ') => Toggle
    Escape => ConfirmQuit
    Char('q') => Quit
    Char('j') => MoveDown
    Char('k') => MoveUp
    Char('h') => Collapse
    Char('l') => Expand
    Char('g') => Home
    Char('?') => ToggleHelp
    Char('a') => NewRequest
    Char('d') => DeleteRequest
    Char('i') => Edit
    Char('e') => OpenHistory
    Char('o') => ImportFile
    Char('v') => ManageEnvs
    Char('b') => ManageCookies
    Char('s') => EditWorkspaceSettings
    Char('r') => SwitchView
    Char('w') => ToggleWrap
    Char('\\') => ToggleWorkspace
    Char('m') => LoadMoreResponse
    Char('[') => PrevTab
    Char(']') => NextTab
    Char('c') => OpenCurlPreview
    Char('y') => CopyContext
    Char('x') => StopStream
    Char('z') => ToggleCollapseAll
    Char('/') => StartFilter
    _ => None
  }
}

///|
/// 把动作施加到状态上；返回是否要退出主循环。
///
/// `Enter` / `Space` 三焦点统一发送；`Esc` 层级化（先由文本态消费，栈空弹确认退出）。
pub fn apply_action(action : Action, state : AppState) -> Bool {
  state.status = None
  state.status_error = false
  state.last_header_click_index = None
  if state.help_visible {
    match action {
      Quit | ConfirmQuit | ToggleHelp => {
        state.help_visible = false
        return false
      }
      NextFocus => {
        state.focus = state.focus.next()
        return false
      }
      PrevFocus => {
        state.focus = state.focus.prev()
        return false
      }
      _ => state.help_visible = false
    }
  }
  match action {
    Quit => return true
    ConfirmQuit => {
      if state.last_layout is Some(layout) &&
        layout.single_column &&
        state.focus != List {
        state.focus = List
      } else {
        state.confirm_quit = true
        state.confirm_quit_yes = false
      }
      return false
    }
    ToggleHelp => {
      state.help_visible = !state.help_visible
      return false
    }
    Edit => {
      state.open_editor()
      return false
    }
    NewRequest => {
      state.open_new_editor()
      return false
    }
    DeleteRequest => {
      state.request_delete()
      return false
    }
    ImportFile => {
      state.open_importer()
      return false
    }
    ManageEnvs => {
      state.open_env_manager()
      return false
    }
    ManageCookies => {
      state.open_cookie_manager()
      return false
    }
    EditWorkspaceSettings => {
      state.open_settings_editor()
      return false
    }
    OpenCurlPreview => {
      state.open_curl_preview()
      return false
    }
    OpenResponseHistory => {
      state.open_history()
      return false
    }
    OpenHistory => {
      state.open_history()
      return false
    }
    OpenPalette => {
      state.open_command_palette()
      return false
    }
    SwitchView => {
      if state.focus.canonical() == Response && state.response is Failed(_) {
        state.retry_request()
        return false
      }
      state.response_view = match state.response_view {
        Some(view) => Some(view.next())
        None => Some(Body)
      }
      state.folds.clear()
      state.folds_version = state.folds_version + 1
      state.response_cursor = 0
      state.response_hscroll = 0
      state.response_scroll.to_top()
      return false
    }
    RetryRequest => {
      state.retry_request()
      return false
    }
    ToggleWorkspace => {
      state.toggle_workspace_collapsed()
      return false
    }
    ToggleWrap => {
      if state.toggle_active_wrap() {
        state.set_status(
          if state.response_wrap {
            "response wrap: on"
          } else {
            "response wrap: off (use ←/→ to scroll)"
          },
        )
      } else {
        state.set_status(
          if state.request_wrap {
            "request wrap: on"
          } else {
            "request wrap: off"
          },
        )
      }
      return false
    }
    LoadMoreResponse => {
      if !state.load_more_response_bytes() {
        state.set_status("already showing full response")
      }
      return false
    }
    PrevTab => {
      state.step_active_panel_tab(-1)
      return false
    }
    NextTab => {
      state.step_active_panel_tab(1)
      return false
    }
    CopyContext => {
      if state.focus.canonical() == Response {
        state.copy_response_context()
      } else {
        state.copy_current_curl()
      }
      return false
    }
    StopStream => {
      if state.stream_is_running() {
        state.stop_stream()
      } else {
        state.set_status("no running stream")
      }
      return false
    }
    StartFilter => {
      if state.focus.canonical() == Response {
        state.response_search_input = true
      } else {
        state.workspace_collapsed = false
        state.filter_input = true
        state.focus = List
      }
      return false
    }
    NextFocus => {
      state.focus = state.focus.next()
      if state.focus == List {
        state.workspace_collapsed = false
      }
      state.single_view = single_view_of_focus(state.focus)
      state.ensure_pane_cursor_visible(focus_pane_id(state.focus))
      return false
    }
    PrevFocus => {
      state.focus = state.focus.prev()
      if state.focus == List {
        state.workspace_collapsed = false
      }
      state.single_view = single_view_of_focus(state.focus)
      state.ensure_pane_cursor_visible(focus_pane_id(state.focus))
      return false
    }
    Send => {
      if state.focus.canonical() == List {
        match state.view.cursor_row() {
          Some(row) if row.is_folder => state.view.toggle()
          _ => state.request_send()
        }
      } else {
        state.request_send()
      }
      return false
    }
    Toggle =>
      if state.focus.canonical() == List {
        match state.view.cursor_row() {
          Some(row) if row.is_folder => state.view.toggle()
          _ => state.request_send()
        }
        return false
      } else if state.focus.canonical() == Response {
        if state.response_cursor_has_fold() {
          state.toggle_fold_at_cursor()
          state.ensure_pane_cursor_visible(Response)
        } else {
          state.request_send()
        }
        return false
      } else if state.focus.canonical() == Request {
        if state.request_tab == Some(Headers) {
          match state.request_header_target_at_cursor() {
            Some(BuiltinToggle) => {
              state.toggle_builtin_headers()
              return false
            }
            Some(BuiltinRow(key)) => {
              state.toggle_builtin_header_by_name(key)
              return false
            }
            Some(CustomRow(idx)) => {
              state.toggle_custom_header_enabled(idx)
              return false
            }
            Some(AddHeader) => {
              state.open_editor_on_new_header()
              return false
            }
            None => ()
          }
        }
        if state.request_cursor_has_fold() {
          ignore(state.toggle_request_fold_at_cursor())
          state.ensure_pane_cursor_visible(Request)
        } else {
          state.request_send()
        }
        return false
      }
    _ => ()
  }
  if state.focus.canonical() == Response {
    // 响应焦点：↑↓ 移响应区光标，←→ 折叠响应区 JSON/XML 节点或水平滚
    let pane = PaneId::Response
    match action {
      MoveUp | MoveDown | PageUp | PageDown | Home =>
        state.stream_follow = false
      _ => ()
    }
    match action {
      MoveUp => state.move_pane_cursor(pane, -1)
      MoveDown => state.move_pane_cursor(pane, 1)
      PageUp =>
        state.move_pane_cursor(
          pane,
          -max(state.pane_viewport(pane).window - 1, 1),
        )
      PageDown =>
        state.move_pane_cursor(
          pane,
          max(state.pane_viewport(pane).window - 1, 1),
        )
      Home => state.set_pane_cursor(pane, 0)
      End =>
        state.set_pane_cursor(pane, max(state.pane_content_length(pane) - 1, 0))
      Collapse =>
        if state.response_cursor_has_fold() {
          state.toggle_fold_at_cursor()
        } else {
          state.scroll_response_horizontal(-8)
        }
      Expand =>
        if state.response_cursor_has_fold() {
          state.toggle_fold_at_cursor()
        } else {
          state.scroll_response_horizontal(8)
        }
      ToggleCollapseAll =>
        if state.folds.is_empty() {
          state.fold_json_all()
        } else {
          state.unfold_json_all()
        }
      FoldAll => state.fold_json_all()
      UnfoldAll => state.unfold_json_all()
      _ => ()
    }
    state.ensure_pane_cursor_visible(pane)
    return false
  }
  if state.focus.canonical() == Request {
    // 请求焦点：↑↓ 逐行读请求内容，←→ 折叠正文节点或 builtin 分组
    let pane = PaneId::Request
    match action {
      MoveUp => state.move_pane_cursor(pane, -1)
      MoveDown => state.move_pane_cursor(pane, 1)
      PageUp =>
        state.move_pane_cursor(
          pane,
          -max(state.pane_viewport(pane).window - 1, 1),
        )
      PageDown =>
        state.move_pane_cursor(
          pane,
          max(state.pane_viewport(pane).window - 1, 1),
        )
      Home => state.set_pane_cursor(pane, 0)
      End =>
        state.set_pane_cursor(pane, max(state.pane_content_length(pane) - 1, 0))
      Collapse | Expand =>
        if state.request_tab == Some(Headers) {
          match state.request_header_target_at_cursor() {
            Some(BuiltinToggle) => state.toggle_builtin_headers()
            Some(BuiltinRow(key)) => state.toggle_builtin_header_by_name(key)
            Some(CustomRow(idx)) => state.toggle_custom_header_enabled(idx)
            Some(AddHeader) => state.open_editor_on_new_header()
            None => ()
          }
        } else if state.request_cursor_has_fold() {
          ignore(state.toggle_request_fold_at_cursor())
        }
      ToggleCollapseAll =>
        if state.folds.is_empty() {
          state.fold_request_all()
        } else {
          state.unfold_request_all()
        }
      FoldAll => state.fold_request_all()
      UnfoldAll => state.unfold_request_all()
      _ => ()
    }
    state.ensure_pane_cursor_visible(pane)
    return false
  }
  let view = state.view
  let page = max(view.page_size(), 1)
  match action {
    MoveUp => view.move_up()
    MoveDown => view.move_down()
    PageUp => view.page_up(page)
    PageDown => view.page_down(page)
    Home => view.move_to_home()
    End => view.move_to_end()
    Expand => view.expand()
    Collapse => view.collapse()
    Toggle => view.toggle()
    ToggleCollapseAll | FoldAll => view.toggle_collapse_all()
    UnfoldAll => {
      view.collapsed = Map([])
      view.refresh()
    }
    _ => ()
  }
  false
}

///|
pub extend Action with Eq::{equal, not_equal}

///|
pub extend Action with @debug.Debug::{to_repr}

///|
/// 文本输入态（编辑器 / 过滤 / 导入选择器 / env 编辑器 / 删除确认 / 退出确认）的按键处理。
///
/// 返回 `Some(是否退出主循环)` 表示这一下被文本态吃掉（不再走 `action_of_key`）；
/// `None` 表示不在任何文本态，按常规动作表走。
///
/// `Esc` 层级化：退出确认 / 删除确认 / env / 导入 / 编辑 / 过滤各只退一层；栈空时
/// `action_of_key(Escape) = ConfirmQuit` 弹确认框。
pub fn handle_text_mode(event : @input.KeyEvent, state : AppState) -> Bool? {
  match event.kind {
    Press | Repeat => ()
    Release => return Some(false)
  }
  state.last_header_click_index = None
  if event.modifiers.ctrl() {
    match event.code {
      Char('c') => return Some(true)
      _ => ()
    }
  }
  // 退出确认：`Cancel` 是默认高亮，第 1 层全权截获，禁止穿透到全局快捷键
  if state.confirm_quit {
    match event.code {
      Left | Char('h') => state.confirm_quit_yes = false
      Right | Char('l') => state.confirm_quit_yes = true
      Up | Down | Tab => state.confirm_quit_yes = !state.confirm_quit_yes
      Enter => {
        let confirmed = state.confirm_quit_yes
        state.confirm_quit = false
        state.confirm_quit_yes = false
        return Some(confirmed)
      }
      Char('y') | Char('q') if !event.modifiers.ctrl() => {
        state.confirm_quit = false
        state.confirm_quit_yes = false
        return Some(true)
      }
      Char('n') | Escape if !event.modifiers.ctrl() => {
        state.confirm_quit = false
        state.confirm_quit_yes = false
      }
      _ => ()
    }
    return Some(false)
  }
  // 未保存确认框（`44×6`）：默认焦点 `[ Cancel ]`（2），禁止穿透到全局 `s`/`d`/`y`
  if state.confirm_unsaved is Some(prompt) {
    match event.code {
      Left | Char('h') => prompt.move_focus(-1)
      Right | Char('l') => prompt.move_focus(1)
      Tab =>
        if event.modifiers.shift() {
          prompt.move_focus(-1)
        } else {
          prompt.move_focus(1)
        }
      Char('s') if !event.modifiers.ctrl() => state.resolve_unsaved_confirm(0)
      Char('d') if !event.modifiers.ctrl() => state.resolve_unsaved_confirm(1)
      Char('n') | Escape if !event.modifiers.ctrl() =>
        state.resolve_unsaved_confirm(2)
      Enter => state.resolve_unsaved_confirm(prompt.focus)
      _ => ()
    }
    return Some(false)
  }
  // 删除确认：`[ Cancel ]` 是默认高亮，`y` 确认，`Enter` / `Esc` / `n` 取消，其余全吞
  if state.confirm_delete is Some(_) {
    match event.code {
      Char('y') if !event.modifiers.ctrl() => state.resolve_delete_confirm(true)
      Enter | Escape | Char('n') => state.resolve_delete_confirm(false)
      _ => ()
    }
    return Some(false)
  }
  // 历史浮层（`e` 打开）：模态拦截，Esc/q/e 关闭
  if state.history_view is Some(view) {
    let entries = state.history_entries_for_view()
    if event.modifiers.ctrl() {
      return Some(false)
    }
    match event.code {
      Escape | Char('q') | Char('e') => state.close_history()
      Up | Char('k') =>
        if view.detail_focus {
          view.scroll_detail(-1)
        } else {
          view.move_selection(entries.length(), -1)
        }
      Down | Char('j') =>
        if view.detail_focus {
          view.scroll_detail(1)
        } else {
          view.move_selection(entries.length(), 1)
        }
      PageUp =>
        if view.detail_focus {
          view.scroll_detail(-8)
        } else {
          view.move_selection(entries.length(), -8)
        }
      PageDown =>
        if view.detail_focus {
          view.scroll_detail(8)
        } else {
          view.move_selection(entries.length(), 8)
        }
      Home =>
        if view.detail_focus {
          view.detail_scroll = 0
        } else {
          view.move_selection(entries.length(), -entries.length())
        }
      End =>
        if view.detail_focus {
          // 详情总行数由绘制按视口夹紧；给一个足够大的偏移量即可落到底部。
          view.detail_scroll = 100000
        } else {
          view.move_selection(entries.length(), entries.length())
        }
      Left | Char('h') =>
        if view.detail_focus {
          view.scroll_detail_horizontal(-8)
        }
      Right | Char('l') =>
        if view.detail_focus {
          view.scroll_detail_horizontal(8)
        }
      Tab => view.detail_focus = !view.detail_focus
      Enter => view.detail_focus = true
      Char('w') => view.toggle_detail_wrap()
      Char('y') => state.copy_history_detail()
      _ => ()
    }
    return Some(false)
  }
  // 文件夹操作单行输入（新建 / 重命名 / 移动）
  if state.folder_prompt is Some(prompt) {
    if event.modifiers.ctrl() {
      match event.code {
        Char('c') => return Some(true)
        Char('u') => prompt.text.kill_to_start()
        Char('k') => prompt.text.kill_to_end()
        Char('w') => prompt.text.delete_word_backward()
        Char('a') => prompt.text.move_home()
        Char('e') => prompt.text.move_end()
        _ => ()
      }
      state.set_status_now(prompt.status_line())
      return Some(false)
    }
    match event.code {
      Escape => state.cancel_folder_prompt()
      Enter => state.submit_folder_prompt()
      Backspace => {
        prompt.text.backspace()
        state.set_status_now(prompt.status_line())
      }
      Delete => {
        prompt.text.delete()
        state.set_status_now(prompt.status_line())
      }
      Left => {
        prompt.text.move_left()
        state.set_status_now(prompt.status_line())
      }
      Right => {
        prompt.text.move_right()
        state.set_status_now(prompt.status_line())
      }
      Home => {
        prompt.text.move_home()
        state.set_status_now(prompt.status_line())
      }
      End => {
        prompt.text.move_end()
        state.set_status_now(prompt.status_line())
      }
      Char(ch) => {
        let n = ch.to_int()
        if n >= 32 && n != 127 {
          prompt.text.insert(ch)
          state.set_status_now(prompt.status_line())
        }
      }
      _ => ()
    }
    return Some(false)
  }
  // 导入完成摘要浮层（`46×9`）：只读浮层，`Esc` / `q` 关闭，`Tab`/`←→` 切按钮，`Enter` 激活
  if state.import_summary is Some(summary) {
    match event.code {
      Escape | Char('q') if !event.modifiers.ctrl() =>
        state.import_summary = None
      Tab | Left | Right | Char('h') | Char('l') =>
        summary.focus_details = !summary.focus_details
      Up | Char('k') => summary.scroll = max(summary.scroll - 1, 0)
      Down | Char('j') => summary.scroll = summary.scroll + 1
      Enter =>
        if summary.focus_details {
          summary.show_details = !summary.show_details
        } else {
          state.import_summary = None
        }
      _ => ()
    }
    return Some(false)
  }
  // cURL 预览浮层（`c` 打开）：`Esc` / `q` 关闭，`m` 显隐密钥，`y` 所见即所得复制
  if state.curl_preview is Some(preview) {
    match event.code {
      Escape | Char('q') | Char('c') if !event.modifiers.ctrl() =>
        state.curl_preview = None
      Char('m') if !event.modifiers.ctrl() =>
        preview.show_secrets = !preview.show_secrets
      Char('y') if !event.modifiers.ctrl() =>
        if preview.show_secrets {
          state.copy_curl_include_secrets()
        } else {
          state.copy_current_curl()
        }
      Up | Char('k') => preview.scroll = max(preview.scroll - 1, 0)
      Down | Char('j') => preview.scroll = preview.scroll + 1
      PageUp => preview.scroll = max(preview.scroll - 8, 0)
      PageDown => preview.scroll = preview.scroll + 8
      _ => ()
    }
    return Some(false)
  }
  // 命令面板（`Ctrl+P`）：`Esc` 取消关闭，`q` 作为搜索字符输入
  if state.command_palette is Some(palette) {
    let entries = palette_entries_for(state, palette.query.text())
    if event.modifiers.ctrl() {
      match event.code {
        Char('p') | Char('k') =>
          if !entries.is_empty() {
            palette.cursor = max(palette.cursor - 1, 0)
          }
        Char('n') | Char('j') =>
          if !entries.is_empty() {
            palette.cursor = min(palette.cursor + 1, entries.length() - 1)
          }
        Char('a') => palette.query.move_home()
        Char('e') => palette.query.move_end()
        Char('u') => {
          palette.query.kill_to_start()
          palette.cursor = 0
          palette.offset = 0
        }
        Char('w') => {
          palette.query.delete_word_backward()
          palette.cursor = 0
          palette.offset = 0
        }
        _ => ()
      }
      return Some(false)
    }
    match event.code {
      Escape => state.command_palette = None
      Up =>
        if !entries.is_empty() {
          palette.cursor = max(palette.cursor - 1, 0)
        }
      Down =>
        if !entries.is_empty() {
          palette.cursor = min(palette.cursor + 1, entries.length() - 1)
        }
      Enter =>
        if !entries.is_empty() {
          let idx = clamp(palette.cursor, 0, entries.length() - 1)
          let entry = entries[idx]
          state.command_palette = None
          ignore(state.execute_palette_entry(entry))
        } else {
          state.command_palette = None
        }
      Backspace => {
        palette.query.backspace()
        palette.cursor = 0
        palette.offset = 0
      }
      Delete => {
        palette.query.delete()
        palette.cursor = 0
        palette.offset = 0
      }
      Left => palette.query.move_left()
      Right => palette.query.move_right()
      Home => palette.query.move_home()
      End => palette.query.move_end()
      Char(ch) => {
        palette.query.insert(ch)
        palette.cursor = 0
        palette.offset = 0
      }
      _ => ()
    }
    return Some(false)
  }
  // 路径浮层（若由命令面板等内部入口打开）：`Esc` 关闭
  if state.workspace_paths.show_paths {
    match event.code {
      Escape => state.close_paths_popup()
      Left | Char('h') | Up | Char('k') => state.cycle_path_mode(-1)
      Right | Char('l') | Down | Char('j') | Enter | Char(' ') | Tab =>
        state.cycle_path_mode(1)
      _ => ()
    }
    return Some(false)
  }
  // Cookie 管理器（`b`）：浏览 / 编辑 / 确认，模态接管全部按键
  if state.cookie_manager is Some(manager) {
    match manager.mode {
      Edit(editor) => {
        if event.modifiers.ctrl() {
          match event.code {
            Char('s') => manager.save_edit(state.cookie_jar, @async.now())
            Char('a') =>
              if !editor.active_is_bool() {
                editor.active_buffer().move_home()
              }
            Char('e') =>
              if !editor.active_is_bool() {
                editor.active_buffer().move_end()
              }
            Char('u') =>
              if !editor.active_is_bool() {
                editor.active_buffer().kill_to_start()
                editor.error = None
              }
            Char('k') =>
              if !editor.active_is_bool() {
                editor.active_buffer().kill_to_end()
                editor.error = None
              }
            Char('w') =>
              if !editor.active_is_bool() {
                editor.active_buffer().delete_word_backward()
                editor.error = None
              }
            _ => ()
          }
          manager.mode = Edit(editor)
          return Some(false)
        }
        match event.code {
          Escape => manager.cancel_mode()
          Tab => editor.move_field(if event.modifiers.shift() { -1 } else { 1 })
          Up => editor.move_field(-1)
          Down => editor.move_field(1)
          Enter => if editor.active_is_bool() { editor.toggle_active() }
          Backspace =>
            if !editor.active_is_bool() {
              editor.active_buffer().backspace()
              editor.error = None
            }
          Delete =>
            if !editor.active_is_bool() {
              editor.active_buffer().delete()
              editor.error = None
            }
          Left =>
            if !editor.active_is_bool() {
              editor.active_buffer().move_left()
            }
          Right =>
            if !editor.active_is_bool() {
              editor.active_buffer().move_right()
            }
          Home =>
            if !editor.active_is_bool() {
              editor.active_buffer().move_home()
            }
          End =>
            if !editor.active_is_bool() {
              editor.active_buffer().move_end()
            }
          Char(ch) =>
            if editor.active_is_bool() {
              match ch {
                ' ' | 't' | 'T' | 'y' | 'Y' | '1' =>
                  editor.set_active_bool(true)
                'f' | 'F' | 'n' | 'N' | '0' => editor.set_active_bool(false)
                _ => ()
              }
            } else {
              let n = ch.to_int()
              if n >= 32 && n != 127 {
                if editor.active == 4 {
                  if ch >= '0' && ch <= '9' {
                    editor.active_buffer().insert(ch)
                    editor.error = None
                  }
                } else {
                  editor.active_buffer().insert(ch)
                  editor.error = None
                }
              }
            }
          _ => ()
        }
        manager.mode = Edit(editor)
      }
      ConfirmDelete(_, _, _) =>
        if event.code == Char('y') && !event.modifiers.ctrl() {
          manager.confirm_delete(state.cookie_jar)
        } else {
          manager.cancel_mode()
        }
      ConfirmClear =>
        if event.code == Char('y') && !event.modifiers.ctrl() {
          manager.confirm_clear(state.cookie_jar)
        } else {
          manager.cancel_mode()
        }
      Browse =>
        match event.code {
          Escape => state.cookie_manager = None
          Up | Char('k') => manager.move_by(-1)
          Down | Char('j') => manager.move_by(1)
          Char('a') => manager.begin_new()
          Char('e') | Enter => manager.begin_edit()
          Char('d') => manager.begin_delete()
          Char('X') => manager.begin_clear()
          Char('m') => manager.toggle_values()
          _ => ()
        }
    }
    return Some(false)
  }
  // 环境管理器（`v`）：带选择/输入语义，统一用 `Esc` 关闭；在 env 编辑器之前处理
  if state.env_manager is Some(manager) {
    match manager.mode {
      NewName(buf) => {
        if event.modifiers.ctrl() {
          match event.code {
            Char('a') => buf.move_home()
            Char('e') => buf.move_end()
            Char('u') => {
              buf.kill_to_start()
              manager.error = None
            }
            Char('k') => {
              buf.kill_to_end()
              manager.error = None
            }
            Char('w') => {
              buf.delete_word_backward()
              manager.error = None
            }
            _ => ()
          }
          return Some(false)
        }
        match event.code {
          Escape => manager.cancel_mode()
          Enter =>
            if state.env_busy {
              state.set_status_now("env operation in progress")
            } else {
              let name = buf.text()
              match manager.env_name_error(name) {
                Some(message) => manager.error = Some(message)
                None => state.new_env_editor(name)
              }
            }
          Backspace => {
            buf.backspace()
            manager.error = None
          }
          Delete => buf.delete()
          Left => buf.move_left()
          Right => buf.move_right()
          Home => buf.move_home()
          End => buf.move_end()
          Char(ch) => {
            buf.insert(ch)
            manager.error = None
          }
          _ => ()
        }
      }
      ConfirmDelete(name) => {
        let confirmed = event.code == Char('y') && !event.modifiers.ctrl()
        if confirmed {
          state.confirm_env_delete(name)
        } else {
          manager.cancel_mode()
        }
      }
      Browse => {
        let loaded = manager.envs.loaded
        match event.code {
          Escape => {
            manager.show_secrets = false
            state.env_manager = None
          }
          Tab => if loaded { manager.toggle_focus_pane() }
          Char('m') if !event.modifiers.ctrl() => manager.toggle_secrets()
          Up | Char('k') =>
            if loaded {
              if manager.focus_globals {
                manager.globals_cursor = max(manager.globals_cursor - 1, 0)
              } else {
                manager.move_by(-1)
              }
            }
          Down | Char('j') =>
            if loaded {
              if manager.focus_globals {
                manager.globals_cursor = manager.globals_cursor + 1
              } else {
                manager.move_by(1)
              }
            }
          Enter | Char(' ') =>
            if !manager.focus_globals {
              state.activate_env_selected()
            }
          Char('e') =>
            if state.env_busy {
              state.set_status_now("env operation in progress")
            } else if loaded {
              if manager.focus_globals {
                state.open_globals_editor()
              } else {
                match manager.selected_row() {
                  Env(name) => state.open_named_env_editor(name)
                  MissingEnv(name) =>
                    state.set_status("env \{name} is missing", error=true)
                  NoEnv => ()
                }
              }
            }
          Char('a') =>
            if state.env_busy {
              state.set_status_now("env operation in progress")
            } else if loaded {
              manager.begin_new()
            }
          Char('d') =>
            if state.env_busy {
              state.set_status_now("env operation in progress")
            } else if loaded {
              match manager.selected_row() {
                Env(name) | MissingEnv(name) => manager.begin_delete(name)
                NoEnv => ()
              }
            }
          _ => ()
        }
      }
    }
    return Some(false)
  }
  // 结构化 env / globals 变量表编辑器（Key / Value / [secret]）
  if state.env_editor is Some(editor) {
    if event.modifiers.ctrl() {
      match event.code {
        Char('s') => state.confirm_env()
        Char('d') => editor.delete_current_row()
        Char('a') if editor.editing_cell =>
          match editor.active_cell_buffer() {
            Some(buf) => buf.move_home()
            None => ()
          }
        Char('e') if editor.editing_cell =>
          match editor.active_cell_buffer() {
            Some(buf) => buf.move_end()
            None => ()
          }
        Char('u') if editor.editing_cell => {
          match editor.active_cell_buffer() {
            Some(buf) => buf.kill_to_start()
            None => ()
          }
          editor.sync_buf_from_rows()
        }
        Char('k') if editor.editing_cell => {
          match editor.active_cell_buffer() {
            Some(buf) => buf.kill_to_end()
            None => ()
          }
          editor.sync_buf_from_rows()
        }
        Char('w') if editor.editing_cell => {
          match editor.active_cell_buffer() {
            Some(buf) => buf.delete_word_backward()
            None => ()
          }
          editor.sync_buf_from_rows()
        }
        _ => ()
      }
      return Some(false)
    }
    if editor.editing_cell {
      match event.code {
        Escape | Enter => {
          editor.editing_cell = false
          editor.sync_buf_from_rows()
        }
        Tab => {
          editor.editing_cell = false
          editor.sync_buf_from_rows()
          editor.cycle_col(if event.modifiers.shift() { -1 } else { 1 })
        }
        Backspace => {
          match editor.active_cell_buffer() {
            Some(buf) => buf.backspace()
            None => ()
          }
          editor.sync_buf_from_rows()
        }
        Delete => {
          match editor.active_cell_buffer() {
            Some(buf) => buf.delete()
            None => ()
          }
          editor.sync_buf_from_rows()
        }
        Left =>
          match editor.active_cell_buffer() {
            Some(buf) => buf.move_left()
            None => ()
          }
        Right =>
          match editor.active_cell_buffer() {
            Some(buf) => buf.move_right()
            None => ()
          }
        Home =>
          match editor.active_cell_buffer() {
            Some(buf) => buf.move_home()
            None => ()
          }
        End =>
          match editor.active_cell_buffer() {
            Some(buf) => buf.move_end()
            None => ()
          }
        Char(ch) => {
          if ch == '\n' {
            editor.editing_cell = false
          } else {
            match editor.active_cell_buffer() {
              Some(buf) => buf.insert(ch)
              None => ()
            }
          }
          editor.sync_buf_from_rows()
        }
        _ => ()
      }
      return Some(false)
    }
    match event.code {
      Escape => state.env_editor = None
      Tab => editor.cycle_col(if event.modifiers.shift() { -1 } else { 1 })
      Up | Char('k') => editor.move_row(-1)
      Down | Char('j') => editor.move_row(1)
      Left | Char('h') => editor.cycle_col(-1)
      Right | Char('l') => editor.cycle_col(1)
      Char('m') => editor.show_secrets = !editor.show_secrets
      Char('a') => editor.add_row()
      Char(' ') =>
        if editor.cursor < editor.rows.length() && editor.col == 3 {
          editor.delete_current_row()
        } else {
          editor.toggle_current_secret()
        }
      Enter =>
        if editor.cursor >= editor.rows.length() {
          editor.add_row()
        } else if editor.col == 2 {
          editor.toggle_current_secret()
        } else if editor.col == 3 {
          editor.delete_current_row()
        } else {
          editor.editing_cell = true
        }
      _ => ()
    }
    return Some(false)
  }
  // workspace 设置浮层（含 Path Display）：`↑↓` / `Tab` 换字段，数值吃数字、
  // 布尔/路径模式 `Space` / `Enter` / `←→` 切换，`Ctrl+S` 保存，`Esc` 取消
  if state.settings_editor is Some(editor) {
    if event.modifiers.ctrl() && event.code == Char('s') {
      state.confirm_settings()
      return Some(false)
    }
    if event.code == Tab && event.modifiers.shift() {
      editor.move_field(-1)
      return Some(false)
    }
    match event.code {
      Escape => state.settings_editor = None
      Up | Char('k') => editor.move_field(-1)
      Down | Char('j') | Tab => editor.move_field(1)
      Enter =>
        if editor.active_is_path_mode() {
          editor.cycle_path_mode(1)
        } else {
          editor.toggle_active()
        }
      Backspace =>
        if !editor.active_is_bool() && !editor.active_is_path_mode() {
          editor.active_buffer().backspace()
        }
      Delete =>
        if !editor.active_is_bool() && !editor.active_is_path_mode() {
          editor.active_buffer().delete()
        }
      Left | Char('h') =>
        if editor.active_is_path_mode() {
          editor.cycle_path_mode(-1)
        } else if editor.active_is_bool() {
          editor.toggle_active()
        } else if event.code == Left {
          editor.active_buffer().move_left()
        }
      Right | Char('l') =>
        if editor.active_is_path_mode() {
          editor.cycle_path_mode(1)
        } else if editor.active_is_bool() {
          editor.toggle_active()
        } else if event.code == Right {
          editor.active_buffer().move_right()
        }
      Home =>
        if !editor.active_is_bool() && !editor.active_is_path_mode() {
          editor.active_buffer().move_home()
        }
      End =>
        if !editor.active_is_bool() && !editor.active_is_path_mode() {
          editor.active_buffer().move_end()
        }
      Char(ch) =>
        if editor.active_is_path_mode() {
          if ch == ' ' {
            editor.cycle_path_mode(1)
          }
        } else if editor.active_is_bool() {
          match ch {
            ' ' => editor.toggle_active()
            't' | 'T' | 'y' | 'Y' | '1' => editor.set_active_bool(true)
            'f' | 'F' | 'n' | 'N' | '0' => editor.set_active_bool(false)
            _ => ()
          }
        } else {
          editor.insert_digits(ch.to_string())
        }
      _ => ()
    }
    return Some(false)
  }
  // 文件选择器浮层（编辑态 `file` / `formdata [file]`）
  if state.file_picker is Some(picker) {
    if event.modifiers.ctrl() {
      match event.code {
        Char('a') => picker.query.move_home()
        Char('e') => picker.query.move_end()
        Char('u') => {
          picker.query.kill_to_start()
          picker.prefer_selected = false
          picker.error = None
        }
        Char('k') => {
          picker.query.kill_to_end()
          picker.prefer_selected = false
          picker.error = None
        }
        Char('w') => {
          picker.query.delete_word_backward()
          picker.prefer_selected = false
          picker.error = None
        }
        _ => ()
      }
      return Some(false)
    }
    match event.code {
      Escape => state.file_picker = None
      Enter => state.confirm_file_picker()
      Up => picker.move_by(-1)
      Down => picker.move_by(1)
      Backspace => picker.backspace()
      Delete => picker.delete()
      Left => picker.query.move_left()
      Right => picker.query.move_right()
      Home => picker.query.move_home()
      End => picker.query.move_end()
      Char(ch) => picker.insert(ch)
      _ => ()
    }
    return Some(false)
  }
  // 导入选择器
  if state.importer is Some(importer) {
    if event.modifiers.ctrl() {
      match event.code {
        Char('a') => importer.query.move_home()
        Char('e') => importer.query.move_end()
        Char('u') => {
          importer.query.kill_to_start()
          importer.error = None
        }
        Char('k') => {
          importer.query.kill_to_end()
          importer.error = None
        }
        Char('w') => {
          importer.query.delete_word_backward()
          importer.error = None
        }
        _ => ()
      }
      return Some(false)
    }
    match event.code {
      Escape => state.importer = None
      Enter => state.confirm_import()
      Up => importer.move_by(-1)
      Down => importer.move_by(1)
      Backspace => importer.query.backspace()
      Delete => importer.query.delete()
      Left => importer.query.move_left()
      Right => importer.query.move_right()
      Home => importer.query.move_home()
      End => importer.query.move_end()
      Char(ch) => importer.query.insert(ch)
      _ => ()
    }
    return Some(false)
  }
  // Help 浮层：只读浮层，`Esc` / `?` / `q` 关闭，`Tab` 不穿透，其余业务键先关浮层再执行
  if state.help_visible {
    match event.code {
      Escape | Char('?') | Char('q') if !event.modifiers.ctrl() => {
        state.help_visible = false
        return Some(false)
      }
      Tab => return Some(false)
      _ =>
        if action_of_key(event) != None {
          state.help_visible = false
          return None
        }
    }
    return Some(false)
  }
  // 空工作区引导卡（Welcome 56×13）：第 1 层接管所有按键
  if state.show_welcome {
    if event.modifiers.ctrl() && event.code == Char('p') {
      state.show_welcome = false
      state.open_command_palette()
      return Some(false)
    }
    if event.modifiers.ctrl() {
      return Some(false)
    }
    match event.code {
      Char('o') => {
        state.show_welcome = false
        state.open_importer()
      }
      Char('a') => {
        state.show_welcome = false
        state.open_new_editor()
      }
      Char('v') => {
        state.show_welcome = false
        state.open_env_manager()
      }
      Char('s') => {
        state.show_welcome = false
        state.open_settings_editor()
      }
      Char('?') => state.help_visible = true
      Char('q') => return Some(true)
      Escape => state.show_welcome = false
      _ => ()
    }
    return Some(false)
  }
  // 兼容：部分 Windows 终端把 Ctrl+Enter 压成与普通 Enter 相同的 CR，
  // 事件里没有 ctrl 修饰位。此刻 Ctrl 物理键仍按着，用 Win32 异步键状态补判。
  if event.code == Enter && !event.modifiers.ctrl() && ctrl_key_held() {
    if state.editor is Some(editor) {
      state.commit_editor(editor, then_send=true)
      return Some(false)
    }
  }
  if state.editor is Some(_) && event.modifiers.ctrl() {
    match event.code {
      Char('s') => {
        match state.editor {
          Some(editor) => ignore(state.save_editor_stay(editor))
          None => ()
        }
        return Some(false)
      }
      Char('p') => {
        match state.editor {
          Some(_) => state.open_command_palette()
          None => ()
        }
        return Some(false)
      }
      Char('\\') => {
        ignore(apply_action(ToggleWorkspace, state))
        return Some(false)
      }
      Char('v') => {
        ignore(apply_action(ManageEnvs, state))
        return Some(false)
      }
      Char('x') => {
        ignore(apply_action(StopStream, state))
        return Some(false)
      }
      // Windows Terminal 未被 win32-input-mode 覆盖时，Ctrl+Enter 发 LF，
      // 解码器把 0x0A 映射成 Ctrl+J；请求编辑态里等同 Ctrl+Enter。
      Enter | Char('j') => {
        match state.editor {
          Some(editor) => state.commit_editor(editor, then_send=true)
          None => ()
        }
        return Some(false)
      }
      Char('b') => {
        match state.editor {
          Some(editor) => {
            editor.cell_editing = false
            editor.toggle_tab(Body)
          }
          None => ()
        }
        return Some(false)
      }
      Char('h') => {
        match state.editor {
          Some(editor) => {
            editor.cell_editing = false
            editor.toggle_tab(Headers)
          }
          None => ()
        }
        return Some(false)
      }
      Char('t') => {
        match state.editor {
          Some(editor) => {
            editor.cell_editing = false
            editor.toggle_tab(Auth)
          }
          None => ()
        }
        return Some(false)
      }
      Char('q') => {
        match state.editor {
          Some(editor) => {
            editor.cell_editing = false
            editor.toggle_tab(Params)
          }
          None => ()
        }
        return Some(false)
      }
      Char('n') => {
        match state.editor {
          Some(editor) => editor.add_current_table_row()
          None => ()
        }
        return Some(false)
      }
      Char('d') => {
        match state.editor {
          Some(editor) =>
            match editor.active {
              HeaderCheck | HeaderKey | HeaderValue | HeaderDelete => {
                editor.cell_editing = false
                editor.remove_current_header()
              }
              ParamKey | ParamValue => {
                editor.cell_editing = false
                editor.remove_current_param()
              }
              FormKey | FormKind | FormValue => {
                editor.cell_editing = false
                editor.remove_current_form_row()
              }
              WsPreset => editor.remove_current_ws_preset()
              SettingTimeout
              | SettingConnectTimeout
              | SettingMaxBody
              | SettingVerifyTls
              | SettingFollowRedirects =>
                if editor.reset_current_setting() {
                  editor.cell_editing = false
                  state.set_status("reset setting to inherited")
                }
              BodyTree =>
                if editor.tree_editing_active() {
                  match editor.tree_editing_buffer() {
                    Some(buf) => buf.delete()
                    None => ()
                  }
                } else {
                  ignore(editor.tree_delete())
                }
              _ => ()
            }
          None => ()
        }
        return Some(false)
      }
      Char('a') => {
        match state.editor {
          Some(editor) =>
            if editor.active != Tab &&
              editor.active != HeaderAdd &&
              editor.active != HeaderDelete &&
              editor.active != ParamAdd &&
              !editor.active.is_select() {
              editor.active_buffer().move_home()
            }
          None => ()
        }
        return Some(false)
      }
      Char('e') => {
        match state.editor {
          Some(editor) =>
            if editor.active != Tab &&
              editor.active != HeaderAdd &&
              editor.active != HeaderDelete &&
              editor.active != ParamAdd &&
              !editor.active.is_select() {
              editor.active_buffer().move_end()
            }
          None => ()
        }
        return Some(false)
      }
      Char('u') => {
        match state.editor {
          Some(editor) =>
            if editor.active != Tab &&
              editor.active != HeaderAdd &&
              editor.active != HeaderDelete &&
              editor.active != ParamAdd &&
              !editor.active.is_select() {
              editor.active_buffer().kill_to_start()
              sync_editor_url_params(editor)
            }
          None => ()
        }
        return Some(false)
      }
      Char('k') => {
        match state.editor {
          Some(editor) =>
            if editor.active != Tab &&
              editor.active != HeaderAdd &&
              editor.active != HeaderDelete &&
              editor.active != ParamAdd &&
              !editor.active.is_select() {
              editor.active_buffer().kill_to_end()
              sync_editor_url_params(editor)
            }
          None => ()
        }
        return Some(false)
      }
      Char('w') => {
        match state.editor {
          Some(editor) =>
            if editor.active != Tab &&
              editor.active != HeaderAdd &&
              editor.active != HeaderDelete &&
              editor.active != ParamAdd &&
              !editor.active.is_select() {
              editor.active_buffer().delete_word_backward()
              sync_editor_url_params(editor)
            }
          None => ()
        }
        return Some(false)
      }
      Char('o') => {
        match state.editor {
          Some(editor) => if editor.can_pick_file() { state.open_file_picker() }
          None => ()
        }
        return Some(false)
      }
      Char('r') => {
        match state.editor {
          Some(editor) =>
            if editor.active == BodyTree ||
              (
                editor.active == Body &&
                (editor.body_mode == Json || editor.body_mode == Xml)
              ) {
              ignore(editor.tree_reparse())
            }
          None => ()
        }
        return Some(false)
      }
      _ => return Some(false)
    }
  }
  match state.editor {
    Some(editor) => {
      if editor.method_menu_open {
        match event.code {
          Escape => editor.close_method_menu()
          Tab => {
            editor.close_method_menu()
            editor.active = Url
          }
          // 只认 ↑↓：`j` / `k` 是方法名里的合法字母，不能当导航键抢走
          Up => editor.move_method_menu(-1)
          Down => editor.move_method_menu(1)
          Enter | Char(' ') =>
            editor.select_method_index(editor.method_menu_index)
          Backspace => {
            editor.close_method_menu()
            editor.backspace_verb()
          }
          // 菜单开着直接键入字符：关掉菜单并把字符插进方法缓冲（不再整键吞掉）
          Char(ch) => {
            editor.close_method_menu()
            if !editor.append_verb_char(ch) {
              state.set_status(
                "invalid method: 只能 tchar 字符且 ≤32 位",
                error=true,
              )
            }
          }
          _ => ()
        }
        return Some(false)
      }
      if editor.auth_menu_open {
        match event.code {
          Escape | Tab => editor.close_auth_menu()
          Up | Char('k') => editor.move_auth_menu(-1)
          Down | Char('j') => editor.move_auth_menu(1)
          Enter | Char(' ') => editor.select_auth_index(editor.auth_menu_index)
          _ => ()
        }
        return Some(false)
      }
      if editor.body_menu_open {
        match event.code {
          Escape | Tab => editor.close_body_menu()
          Up | Char('k') => editor.move_body_menu(-1)
          Down | Char('j') => editor.move_body_menu(1)
          Enter | Char(' ') => editor.select_body_index(editor.body_menu_index)
          _ => ()
        }
        return Some(false)
      }
      match editor.body_tree {
        Some(tree) if tree.kind_menu_open => {
          match event.code {
            Escape | Tab => editor.tree_close_kind_menu()
            Up | Char('k') => editor.tree_move_kind_menu(-1)
            Down | Char('j') => editor.tree_move_kind_menu(1)
            Enter | Char(' ') =>
              ignore(editor.tree_select_kind_index(tree.kind_menu_index))
            _ => ()
          }
          return Some(false)
        }
        _ => ()
      }
      if editor.active == BodyTree {
        return handle_body_tree_key(event, state, editor)
      }
      if event.modifiers.alt() {
        match event.code {
          Left => editor.prev_field()
          Right => editor.next_field()
          _ => ()
        }
        return Some(false)
      }
      match event.code {
        Escape =>
          if editor.cell_editing {
            editor.cell_editing = false
          } else {
            state.try_close_editor()
          }
        Tab =>
          if event.modifiers.shift() {
            editor.prev_field()
          } else {
            editor.next_field()
          }
        // ↑↓ 在标签行 / 请求行 / header 行之间上下移动；body 里上下移动光标行
        Up => {
          editor.cell_editing = false
          editor_move_up(editor)
        }
        Down => {
          editor.cell_editing = false
          editor_move_down(editor)
        }
        // Enter：标签行切换标签；文本单元格先进入第 2 层编辑（已编辑则退出格）；body 里换行
        Enter =>
          match editor.active {
            Tab =>
              match editor.tab {
                Some(_) => editor.tab = None
                None => editor.set_tab(Body)
              }
            Method => editor.open_method_menu()
            BodyMode => editor.open_body_menu()
            AuthType => editor.open_auth_menu()
            AuthIn
            | FormKind
            | BuiltinHeaders
            | BuiltinItem
            | HeaderCheck
            | SettingVerifyTls
            | SettingFollowRedirects => editor.cycle_next()
            SettingTimeout | SettingConnectTimeout | SettingMaxBody =>
              if editor.cell_editing {
                editor.cell_editing = false
                editor_move_down(editor)
              } else {
                editor.cell_editing = true
              }
            Name =>
              if editor.cell_editing {
                editor.cell_editing = false
                editor.active = Method
              } else {
                editor.cell_editing = true
              }
            Url =>
              if editor.cell_editing {
                editor.cell_editing = false
                editor.active = Tab
              } else {
                editor.cell_editing = true
              }
            HeaderAdd => editor.add_header()
            HeaderDelete => editor.remove_current_header()
            ParamAdd => editor.add_param()
            HeaderKey | HeaderValue =>
              if editor.cell_editing {
                editor.cell_editing = false
              } else {
                editor.cell_editing = true
              }
            ParamKey | ParamValue =>
              if editor.cell_editing {
                editor.cell_editing = false
              } else {
                editor.cell_editing = true
              }
            FormKey =>
              if editor.cell_editing {
                editor.cell_editing = false
              } else {
                editor.cell_editing = true
              }
            FormValue =>
              if editor.can_pick_file() {
                state.open_file_picker()
              } else if editor.cell_editing {
                editor.cell_editing = false
              } else {
                editor.cell_editing = true
              }
            Body => {
              editor.cell_editing = true
              editor.body.insert('\n')
            }
            GraphQLQuery => {
              editor.cell_editing = true
              editor.graphql_query.insert('\n')
            }
            GraphQLVariables => {
              editor.cell_editing = true
              editor.graphql_variables.insert('\n')
            }
            BodyTree => ignore(editor.tree_activate())
            BodyFile => state.open_file_picker()
            AuthField1 | AuthField2 =>
              if editor.cell_editing {
                editor.cell_editing = false
                editor_move_down(editor)
              } else {
                editor.cell_editing = true
              }
            WsMessage => {
              editor.cell_editing = true
              editor.ws_message.insert('\n')
            }
            WsPreset =>
              if editor.ws_preset_index >= editor.ws_presets.length() {
                editor.save_ws_preset()
              } else {
                ignore(editor.load_current_ws_preset())
              }
          }
        Left =>
          if !editor.cell_editing && editor.move_row_side(-1) {
            ()
          } else if editor.active.is_select() {
            editor.cycle_prev()
          } else if editor.active == HeaderAdd ||
            editor.active == HeaderDelete ||
            editor.active == ParamAdd {
            ()
          } else if editor.active == Tab {
            editor.tab = match editor.tab {
              Some(Params) => Some(Settings)
              Some(Body) => Some(Params)
              Some(Auth) => Some(Body)
              Some(Headers) => Some(Auth)
              Some(Ws) => Some(Headers)
              Some(Settings) =>
                if is_websocket_url(editor.url_text()) {
                  Some(Ws)
                } else {
                  Some(Headers)
                }
              Some(Curl) | None => Some(Settings)
            }
          } else {
            editor.active_buffer().move_left()
          }
        Right =>
          if !editor.cell_editing && editor.move_row_side(1) {
            ()
          } else if editor.active.is_select() {
            editor.cycle_next()
          } else if editor.active == HeaderAdd ||
            editor.active == HeaderDelete ||
            editor.active == ParamAdd {
            ()
          } else if editor.active == Tab {
            editor.tab = match editor.tab {
              Some(Params) => Some(Body)
              Some(Body) => Some(Auth)
              Some(Auth) => Some(Headers)
              Some(Headers) =>
                if is_websocket_url(editor.url_text()) {
                  Some(Ws)
                } else {
                  Some(Settings)
                }
              Some(Ws) => Some(Settings)
              Some(Settings) => Some(Params)
              Some(Curl) | None => Some(Params)
            }
          } else {
            editor.active_buffer().move_right()
          }
        Char(' ') =>
          if editor.active == Method {
            editor.open_method_menu()
          } else if editor.active == BodyMode {
            editor.open_body_menu()
          } else if editor.active == AuthType {
            editor.open_auth_menu()
          } else if editor.active.is_select() {
            editor.cycle_next()
          } else if editor.active.is_numeric_setting() {
            ()
          } else if editor.active == HeaderAdd {
            editor.add_header()
          } else if editor.active == ParamAdd {
            editor.add_param()
          } else if editor.active == HeaderDelete {
            editor.remove_current_header()
          } else if editor.active == Tab {
            match editor.tab {
              Some(_) => editor.tab = None
              None => editor.set_tab(Body)
            }
          } else if editor.active != Url ||
            editor.url.text().trim_start().has_prefix("curl") {
            editor.active_buffer().insert(' ')
            sync_editor_url_params(editor)
          }
        Backspace =>
          if editor.active != HeaderAdd &&
            editor.active != HeaderDelete &&
            editor.active != ParamAdd {
            if editor.is_text_cell() {
              editor.cell_editing = true
            }
            editor.active_buffer().backspace()
            sync_editor_url_params(editor)
          }
        Delete =>
          if editor.active != HeaderAdd &&
            editor.active != HeaderDelete &&
            editor.active != ParamAdd {
            if editor.is_text_cell() {
              editor.cell_editing = true
            }
            editor.active_buffer().delete()
            sync_editor_url_params(editor)
          }
        Home =>
          if editor.active != HeaderAdd &&
            editor.active != HeaderDelete &&
            editor.active != ParamAdd {
            editor.active_buffer().move_home()
          }
        End =>
          if editor.active != HeaderAdd &&
            editor.active != HeaderDelete &&
            editor.active != ParamAdd {
            editor.active_buffer().move_end()
          }
        Char(ch) =>
          if !editor.cell_editing && (ch == '[' || ch == ']') {
            let delta = if ch == '[' { -1 } else { 1 }
            let tabs : Array[RequestTab] = [Params, Body, Auth, Headers]
            if is_websocket_url(editor.url_text()) {
              tabs.push(Ws)
            }
            tabs.push(Settings)
            let cur = match editor.tab {
              Some(t) => tabs.search_by(fn(x) { x == t }).unwrap_or(0)
              None => 0
            }
            let next = ((cur + delta) % tabs.length() + tabs.length()) %
              tabs.length()
            editor.tab = Some(tabs[next])
          } else if editor.active == Method {
            if !editor.append_verb_char(ch) {
              state.set_status(
                "invalid method: 只能 tchar 字符且 ≤32 位",
                error=true,
              )
            }
          } else if editor.active == HeaderAdd ||
            editor.active == HeaderDelete ||
            editor.active == ParamAdd {
            ()
          } else if editor.active != Tab && !editor.active.is_select() {
            let is_single_line = match editor.active {
              Body | GraphQLQuery | GraphQLVariables | WsMessage => false
              _ => true
            }
            let allowed = if editor.active.is_numeric_setting() {
              ch >= '0' && ch <= '9'
            } else {
              true
            }
            if allowed &&
              (!is_single_line || (ch != '\n' && ch != '\r' && ch != '\t')) {
              editor.cell_editing = true
              editor.active_buffer().insert(ch)
              sync_editor_url_params(editor)
            }
          }
        _ => ()
      }
      Some(false)
    }
    None =>
      if state.response_search_input {
        if event.modifiers.ctrl() && event.code == Char('u') {
          state.set_response_search("")
          return Some(false)
        }
        match event.code {
          Escape => {
            state.response_search_input = false
            state.set_response_search("")
          }
          Enter => {
            state.response_search_input = false
            if state.response_search_query.trim() == "" {
              state.set_response_search("")
            }
          }
          Backspace => {
            let chars = state.response_search_query.to_array()
            if !chars.is_empty() {
              let next = slice_chars(chars, 0, chars.length() - 1)
              state.set_response_search(next)
            }
          }
          Char(ch) =>
            state.set_response_search(
              state.response_search_query + ch.to_string(),
            )
          _ => ()
        }
        Some(false)
      } else if state.filter_input {
        match event.code {
          Escape => {
            state.filter_input = false
            state.view.set_query("")
            state.refresh_details()
          }
          Enter => state.filter_input = false
          Backspace => {
            state.view.backspace_query()
            state.refresh_details()
          }
          Char(ch) => {
            state.view.append_query(ch.to_string())
            state.refresh_details()
          }
          _ => ()
        }
        Some(false)
      } else {
        None
      }
  }
}

///|
fn sync_editor_url_params(editor : EditorState) -> Unit {
  match editor.active {
    Url => editor.sync_params_from_url()
    ParamKey | ParamValue => editor.sync_url_from_params()
    _ => ()
  }
}

///|
/// 多行文本框内 `↑`：不在首行就上移一行的行首，在首行则回到 `up` 指定的字段。
fn editor_move_multiline_up(
  buffer : TextBuffer,
  editor : EditorState,
  up : EditField,
) -> Unit {
  let caret = buffer.caret
  let mut has_prev_newline = false
  for i = 0; i < caret; i = i + 1 {
    if buffer.chars[i] == '\n' {
      has_prev_newline = true
      break
    }
  }
  if !has_prev_newline {
    editor.active = up
    return
  }
  let mut pos = caret - 1
  while pos > 0 && buffer.chars[pos] != '\n' {
    pos = pos - 1
  }
  if buffer.chars[pos] == '\n' {
    pos = pos + 1
  }
  buffer.caret = pos
}

///|
/// 多行文本框内 `↓`：还在中间行就下移一行的行首，到末行则落到 `down` 字段；
/// `down == self` 表示末行就到头（不动）。
fn editor_move_multiline_down(
  buffer : TextBuffer,
  editor : EditorState,
  down : EditField,
) -> Unit {
  let len = buffer.chars.length()
  let mut pos = buffer.caret
  while pos < len && buffer.chars[pos] != '\n' {
    pos = pos + 1
  }
  if pos < len {
    buffer.caret = pos + 1
  } else if editor.active == down {
    // 同一个字段（末行到头）：光标贴到末尾，与 raw 正文的老行为一致
    buffer.caret = len
  } else {
    editor.active = down
  }
}

///|
/// 编辑态 `↑`：标签行 → 请求行；内容区 → 标签行；
/// headers / params / form 表内上下移动行；body 内上移光标行。
fn editor_move_up(editor : EditorState) -> Unit {
  match editor.active {
    Name => ()
    WsMessage => editor.active = Tab
    WsPreset =>
      if editor.ws_preset_index > 0 {
        editor.ws_preset_index = editor.ws_preset_index - 1
      } else {
        editor.active = WsMessage
      }
    // 请求行（method / url 同行）↑ 回到标题行的 name
    Method | Url => editor.active = Name
    Tab => editor.active = Url
    BodyMode => editor.active = Tab
    BodyTree => editor.tree_move_row(-1)
    BodyFile => editor.active = BodyMode
    GraphQLQuery =>
      editor_move_multiline_up(editor.graphql_query, editor, BodyMode)
    GraphQLVariables =>
      editor_move_multiline_up(editor.graphql_variables, editor, GraphQLQuery)
    FormKey | FormKind | FormValue =>
      if editor.form_index > 0 {
        editor.form_index = editor.form_index - 1
      } else {
        editor.active = BodyMode
      }
    AuthType => editor.active = Tab
    AuthField1 => editor.active = AuthType
    AuthField2 => editor.active = AuthField1
    AuthIn => editor.active = AuthField2
    BuiltinHeaders => editor.active = Tab
    BuiltinItem =>
      if editor.builtin_index > 0 {
        editor.builtin_index = editor.builtin_index - 1
      } else {
        editor.active = BuiltinHeaders
      }
    HeaderAdd =>
      if !editor.headers.is_empty() {
        editor.header_index = editor.headers.length() - 1
        editor.active = HeaderKey
      } else if editor.show_builtin_headers && editor.builtin_header_count() > 0 {
        editor.builtin_index = editor.builtin_header_count() - 1
        editor.active = BuiltinItem
      } else if editor.builtin_header_count() > 0 {
        editor.active = BuiltinHeaders
      } else {
        editor.active = Tab
      }
    HeaderCheck | HeaderKey | HeaderValue | HeaderDelete =>
      if editor.header_index > 0 {
        editor.header_index = editor.header_index - 1
      } else if editor.show_builtin_headers && editor.builtin_header_count() > 0 {
        editor.builtin_index = editor.builtin_header_count() - 1
        editor.active = BuiltinItem
      } else if editor.builtin_header_count() > 0 {
        editor.active = BuiltinHeaders
      } else {
        editor.active = Tab
      }
    ParamAdd =>
      if !editor.params.is_empty() {
        editor.param_index = editor.params.length() - 1
        editor.active = ParamValue
      } else {
        editor.active = Tab
      }
    ParamKey | ParamValue =>
      if editor.param_index > 0 {
        editor.param_index = editor.param_index - 1
      } else {
        editor.active = Tab
      }
    Body =>
      // 在首行时往上回到 BodyMode；否则跳到上一行的行首
      editor_move_multiline_up(editor.body, editor, BodyMode)
    SettingTimeout => editor.active = Tab
    SettingConnectTimeout => editor.active = SettingTimeout
    SettingMaxBody => editor.active = SettingConnectTimeout
    SettingVerifyTls => editor.active = SettingMaxBody
    SettingFollowRedirects => editor.active = SettingVerifyTls
  }
}

///|
/// 编辑态 `↓`：请求行 → URI → 标签行 → 内容区；
/// headers / params / form 表内下移行；body 内下移光标行。
fn editor_move_down(editor : EditorState) -> Unit {
  match editor.active {
    Name => editor.active = Method
    WsMessage => {
      editor.ws_preset_index = 0
      editor.active = WsPreset
    }
    WsPreset =>
      if editor.ws_preset_index < editor.ws_presets.length() {
        editor.ws_preset_index = editor.ws_preset_index + 1
      }
    Method => editor.open_method_menu()
    Url => editor.active = Tab
    Tab =>
      match editor.tab {
        Some(Headers) =>
          if editor.builtin_header_count() > 0 {
            editor.active = BuiltinHeaders
          } else if editor.headers.is_empty() {
            editor.add_header()
          } else {
            editor.active = HeaderKey
          }
        Some(Params) =>
          if editor.params.is_empty() {
            editor.add_param()
          } else {
            editor.active = ParamKey
          }
        Some(Body) => editor.active = BodyMode
        Some(Auth) => editor.active = AuthType
        Some(Ws) => editor.active = WsMessage
        Some(Settings) => editor.active = SettingTimeout
        Some(Curl) | None => ()
      }
    BodyMode =>
      match editor.body_mode {
        None => ()
        Raw => editor.active = Body
        Json | Xml => editor.active = editor.body_content_field()
        File => editor.active = BodyFile
        GraphQL => editor.active = GraphQLQuery
        UrlEncoded | FormData =>
          if editor.active_form_rows().is_empty() {
            editor.add_form_row()
          } else {
            editor.form_index = clamp(
              editor.form_index,
              0,
              editor.active_form_rows().length() - 1,
            )
            editor.active = FormKey
          }
      }
    GraphQLQuery =>
      editor_move_multiline_down(editor.graphql_query, editor, GraphQLVariables)
    GraphQLVariables =>
      editor_move_multiline_down(
        editor.graphql_variables,
        editor,
        GraphQLVariables,
      )
    BodyTree => editor.tree_move_row(1)
    BodyFile => ()
    FormKey | FormKind | FormValue =>
      editor.form_index = min(
        editor.form_index + 1,
        max(editor.active_form_rows().length() - 1, 0),
      )
    AuthType =>
      match editor.auth_type {
        NoAuth => ()
        Bearer | Basic | ApiKey => editor.active = AuthField1
      }
    AuthField1 =>
      match editor.auth_type {
        Basic | ApiKey => editor.active = AuthField2
        NoAuth | Bearer => ()
      }
    AuthField2 =>
      match editor.auth_type {
        ApiKey => editor.active = AuthIn
        NoAuth | Bearer | Basic => ()
      }
    AuthIn => ()
    BuiltinHeaders => {
      let builtin_count = editor.builtin_header_count()
      if editor.show_builtin_headers && builtin_count > 0 {
        editor.builtin_index = 0
        editor.active = BuiltinItem
      } else if !editor.headers.is_empty() {
        editor.header_index = 0
        editor.active = HeaderKey
      } else {
        editor.active = HeaderAdd
      }
    }
    BuiltinItem =>
      if editor.builtin_index < editor.builtin_header_count() - 1 {
        editor.builtin_index = editor.builtin_index + 1
      } else if !editor.headers.is_empty() {
        editor.header_index = 0
        editor.active = HeaderKey
      } else {
        editor.active = HeaderAdd
      }
    HeaderCheck | HeaderKey | HeaderValue | HeaderDelete =>
      if editor.header_index < editor.headers.length() - 1 {
        editor.header_index = editor.header_index + 1
      } else {
        editor.active = HeaderAdd
      }
    HeaderAdd => ()
    ParamKey | ParamValue =>
      if editor.param_index < editor.params.length() - 1 {
        editor.param_index = editor.param_index + 1
      } else {
        editor.active = ParamAdd
      }
    ParamAdd => ()
    SettingTimeout => editor.active = SettingConnectTimeout
    SettingConnectTimeout => editor.active = SettingMaxBody
    SettingMaxBody => editor.active = SettingVerifyTls
    SettingVerifyTls => editor.active = SettingFollowRedirects
    SettingFollowRedirects => ()
    Body => editor_move_multiline_down(editor.body, editor, Body)
  }
}

///|
/// Windows 上某些终端（经典 conhost、未协商增强键盘协议的宿主）把
/// Ctrl+Enter 编码成与 Enter 相同的 CR，事件里丢失 Ctrl 修饰位。
/// 这时读取物理键状态补判：Ctrl 仍按着就把这条 Enter 当 Ctrl+Enter。
extern "C" fn ctrl_key_held_raw() -> Int32 = "mpost_ctrl_key_held"

///|
/// `win_ctrl_key.c` returns `GetAsyncKeyState(VK_CONTROL)` on Windows and 0
/// elsewhere, so no platform-specific link flag is needed.
fn ctrl_key_held() -> Bool {
  (ctrl_key_held_raw() & 0x8000) != 0
}

///|
fn handle_body_tree_key(
  event : @input.KeyEvent,
  state : AppState,
  editor : EditorState,
) -> Bool? {
  if editor.tree_editing_active() {
    match event.code {
      Escape => editor.tree_cancel_edit()
      Enter => ignore(editor.tree_commit_edit())
      Tab =>
        if editor.tree_commit_edit() {
          if event.modifiers.shift() {
            editor.prev_field()
          } else {
            editor.next_field()
          }
        }
      Up => if editor.tree_commit_edit() { editor.tree_move_row(-1) }
      Down => if editor.tree_commit_edit() { editor.tree_move_row(1) }
      Left =>
        match editor.tree_editing_buffer() {
          Some(buf) => buf.move_left()
          None => ()
        }
      Right =>
        match editor.tree_editing_buffer() {
          Some(buf) => buf.move_right()
          None => ()
        }
      Home =>
        match editor.tree_editing_buffer() {
          Some(buf) => buf.move_home()
          None => ()
        }
      End =>
        match editor.tree_editing_buffer() {
          Some(buf) => buf.move_end()
          None => ()
        }
      Backspace =>
        match editor.tree_editing_buffer() {
          Some(buf) => buf.backspace()
          None => ()
        }
      Delete =>
        match editor.tree_editing_buffer() {
          Some(buf) => buf.delete()
          None => ()
        }
      Char(ch) =>
        if ch != '\n' && ch != '\r' && ch != '\t' {
          match editor.tree_editing_buffer() {
            Some(buf) => buf.insert(ch)
            None => ()
          }
        }
      _ => ()
    }
    return Some(false)
  }
  match event.code {
    Escape => state.try_close_editor()
    Tab =>
      if event.modifiers.shift() {
        editor.prev_field()
      } else {
        editor.next_field()
      }
    Up => editor.tree_move_row(-1)
    Down => editor.tree_move_row(1)
    Left => editor.tree_cycle_cell(-1)
    Right => editor.tree_cycle_cell(1)
    Enter => ignore(editor.tree_activate())
    Char('t') =>
      match editor.body_tree {
        Some(tree) => {
          let cells = tree.cells_for(tree.selected)
          if cells.contains(KindCell) {
            tree.set_cell(KindCell)
            tree.open_kind_menu()
          }
        }
        None => ()
      }
    Char(' ') => {
      let foldable = match editor.body_tree {
        Some(tree) =>
          match tree.selected_row() {
            Some(row) => row.foldable
            None => false
          }
        None => false
      }
      if foldable {
        editor.tree_toggle_fold()
      } else {
        ignore(editor.tree_activate())
      }
    }
    Char('a') => ignore(editor.tree_add())
    _ => ()
  }
  Some(false)
}
