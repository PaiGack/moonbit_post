// Derived from PaiGack/moonbit_dive tui/keys.mbt
// https://github.com/PaiGack/dive/blob/main/tui/keys.mbt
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
  /// 加载更多响应体字节（`m`）
  LoadMoreResponse
  /// 打开环境与全局变量管理器（`v`）
  ManageEnvs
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
/// 把一次按键翻成动作（§6.2 统一全小写快捷键）。
pub fn action_of_key(event : @input.KeyEvent) -> Action {
  match event.kind {
    @input.KeyEventKind::Press | @input.KeyEventKind::Repeat => ()
    @input.KeyEventKind::Release => return Action::None
  }
  if event.code == @input.KeyCode::Tab {
    if event.modifiers.shift() {
      return Action::PrevFocus
    }
    return Action::NextFocus
  }
  if event.modifiers.ctrl() {
    return match event.code {
      @input.KeyCode::Char('c') => Action::Quit
      @input.KeyCode::Char(' ') => Action::ToggleCollapseAll
      @input.KeyCode::Char('p') => Action::OpenPalette
      @input.KeyCode::Char('r') => Action::RetryRequest
      _ => Action::None
    }
  }
  match event.code {
    @input.KeyCode::Up => Action::MoveUp
    @input.KeyCode::Down => Action::MoveDown
    @input.KeyCode::PageUp => Action::PageUp
    @input.KeyCode::PageDown => Action::PageDown
    @input.KeyCode::Home => Action::Home
    @input.KeyCode::End => Action::End
    @input.KeyCode::Left => Action::Collapse
    @input.KeyCode::Right => Action::Expand
    @input.KeyCode::Enter => Action::Send
    @input.KeyCode::Char(' ') => Action::Toggle
    @input.KeyCode::Escape => Action::ConfirmQuit
    @input.KeyCode::Char('q') => Action::Quit
    @input.KeyCode::Char('j') => Action::MoveDown
    @input.KeyCode::Char('k') => Action::MoveUp
    @input.KeyCode::Char('h') => Action::Collapse
    @input.KeyCode::Char('l') => Action::Expand
    @input.KeyCode::Char('g') => Action::Home
    @input.KeyCode::Char('?') => Action::ToggleHelp
    @input.KeyCode::Char('a') => Action::NewRequest
    @input.KeyCode::Char('d') => Action::DeleteRequest
    @input.KeyCode::Char('i') => Action::Edit
    @input.KeyCode::Char('o') => Action::ImportFile
    @input.KeyCode::Char('v') => Action::ManageEnvs
    @input.KeyCode::Char('s') => Action::EditWorkspaceSettings
    @input.KeyCode::Char('r') => Action::SwitchView
    @input.KeyCode::Char('w') => Action::ToggleWrap
    @input.KeyCode::Char('m') => Action::LoadMoreResponse
    @input.KeyCode::Char('[') => Action::PrevTab
    @input.KeyCode::Char(']') => Action::NextTab
    @input.KeyCode::Char('c') => Action::OpenCurlPreview
    @input.KeyCode::Char('y') => Action::CopyContext
    @input.KeyCode::Char('x') => Action::StopStream
    @input.KeyCode::Char('z') => Action::ToggleCollapseAll
    @input.KeyCode::Char('/') => Action::StartFilter
    _ => Action::None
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
      Action::Quit | Action::ConfirmQuit | Action::ToggleHelp => {
        state.help_visible = false
        return false
      }
      Action::NextFocus => {
        state.focus = state.focus.next()
        return false
      }
      Action::PrevFocus => {
        state.focus = state.focus.prev()
        return false
      }
      _ => state.help_visible = false
    }
  }
  match action {
    Action::Quit => return true
    Action::ConfirmQuit => {
      if state.last_layout is Some(layout) &&
        layout.single_column &&
        state.focus != Focus::List {
        state.focus = Focus::List
      } else {
        state.confirm_quit = true
        state.confirm_quit_yes = false
      }
      return false
    }
    Action::ToggleHelp => {
      state.help_visible = !state.help_visible
      return false
    }
    Action::Edit => {
      state.open_editor()
      return false
    }
    Action::NewRequest => {
      state.open_new_editor()
      return false
    }
    Action::DeleteRequest => {
      state.request_delete()
      return false
    }
    Action::ImportFile => {
      state.open_importer()
      return false
    }
    Action::ManageEnvs => {
      state.open_env_manager()
      return false
    }
    Action::EditWorkspaceSettings => {
      state.open_settings_editor()
      return false
    }
    Action::OpenCurlPreview => {
      state.open_curl_preview()
      return false
    }
    Action::OpenPalette => {
      state.open_command_palette()
      return false
    }
    Action::SwitchView => {
      if state.focus.canonical() == Focus::Response &&
        state.response is ResponseState::Failed(_) {
        state.retry_request()
        return false
      }
      state.response_view = match state.response_view {
        Some(view) => Some(view.next())
        None => Some(ResponseView::Body)
      }
      state.folds.clear()
      state.folds_version = state.folds_version + 1
      state.response_cursor = 0
      state.response_hscroll = 0
      state.response_scroll.to_top()
      return false
    }
    Action::RetryRequest => {
      state.retry_request()
      return false
    }
    Action::ToggleWrap => {
      state.toggle_response_wrap()
      state.set_status(
        if state.response_wrap {
          "response wrap: on"
        } else {
          "response wrap: off (use ←/→ to scroll)"
        },
      )
      return false
    }
    Action::LoadMoreResponse => {
      if !state.load_more_response_bytes() {
        state.set_status("already showing full response")
      }
      return false
    }
    Action::PrevTab => {
      state.step_active_panel_tab(-1)
      return false
    }
    Action::NextTab => {
      state.step_active_panel_tab(1)
      return false
    }
    Action::CopyContext => {
      if state.focus.canonical() == Focus::Response {
        state.copy_response_context()
      } else {
        state.copy_current_curl()
      }
      return false
    }
    Action::StopStream => {
      if state.stream_is_running() {
        state.stop_stream()
      } else {
        state.set_status("no running stream")
      }
      return false
    }
    Action::StartFilter => {
      if state.focus.canonical() == Focus::Response {
        state.response_search_input = true
      } else {
        state.filter_input = true
        state.focus = Focus::List
      }
      return false
    }
    Action::NextFocus => {
      state.focus = state.focus.next()
      state.single_view = single_view_of_focus(state.focus)
      state.ensure_pane_cursor_visible(focus_pane_id(state.focus))
      return false
    }
    Action::PrevFocus => {
      state.focus = state.focus.prev()
      state.single_view = single_view_of_focus(state.focus)
      state.ensure_pane_cursor_visible(focus_pane_id(state.focus))
      return false
    }
    Action::Send => {
      if state.focus.canonical() == Focus::List {
        match state.view.cursor_row() {
          Some(row) if row.is_folder => state.view.toggle()
          _ => state.request_send()
        }
      } else {
        state.request_send()
      }
      return false
    }
    Action::Toggle =>
      if state.focus.canonical() == Focus::List {
        match state.view.cursor_row() {
          Some(row) if row.is_folder => state.view.toggle()
          _ => state.request_send()
        }
        return false
      } else if state.focus.canonical() == Focus::Response {
        if state.response_cursor_has_fold() {
          state.toggle_fold_at_cursor()
          state.ensure_pane_cursor_visible(PaneId::Response)
        } else {
          state.request_send()
        }
        return false
      } else if state.focus.canonical() == Focus::Request {
        if state.request_tab == Some(RequestTab::Headers) {
          match state.request_header_target_at_cursor() {
            Some(RequestHeaderRowTarget::BuiltinToggle) => {
              state.toggle_builtin_headers()
              return false
            }
            Some(RequestHeaderRowTarget::BuiltinRow(key)) => {
              state.toggle_builtin_header_by_name(key)
              return false
            }
            Some(RequestHeaderRowTarget::CustomRow(idx)) => {
              state.toggle_custom_header_enabled(idx)
              return false
            }
            Some(RequestHeaderRowTarget::AddHeader) => {
              state.open_editor_on_new_header()
              return false
            }
            None => ()
          }
        }
        if state.request_cursor_has_fold() {
          ignore(state.toggle_request_fold_at_cursor())
          state.ensure_pane_cursor_visible(PaneId::Request)
        } else {
          state.request_send()
        }
        return false
      }
    _ => ()
  }
  if state.focus.canonical() == Focus::Response {
    // 响应焦点：↑↓ 移响应区光标，←→ 折叠响应区 JSON/XML 节点或水平滚
    let pane = PaneId::Response
    match action {
      Action::MoveUp
      | Action::MoveDown
      | Action::PageUp
      | Action::PageDown
      | Action::Home => state.stream_follow = false
      _ => ()
    }
    match action {
      Action::MoveUp => state.move_pane_cursor(pane, -1)
      Action::MoveDown => state.move_pane_cursor(pane, 1)
      Action::PageUp =>
        state.move_pane_cursor(
          pane,
          -max(state.pane_viewport(pane).window - 1, 1),
        )
      Action::PageDown =>
        state.move_pane_cursor(
          pane,
          max(state.pane_viewport(pane).window - 1, 1),
        )
      Action::Home => state.set_pane_cursor(pane, 0)
      Action::End =>
        state.set_pane_cursor(pane, max(state.pane_content_length(pane) - 1, 0))
      Action::Collapse =>
        if state.response_cursor_has_fold() {
          state.toggle_fold_at_cursor()
        } else {
          state.scroll_response_horizontal(-8)
        }
      Action::Expand =>
        if state.response_cursor_has_fold() {
          state.toggle_fold_at_cursor()
        } else {
          state.scroll_response_horizontal(8)
        }
      Action::ToggleCollapseAll =>
        if state.folds.is_empty() {
          state.fold_json_all()
        } else {
          state.unfold_json_all()
        }
      Action::FoldAll => state.fold_json_all()
      Action::UnfoldAll => state.unfold_json_all()
      _ => ()
    }
    state.ensure_pane_cursor_visible(pane)
    return false
  }
  if state.focus.canonical() == Focus::Request {
    // 请求焦点：↑↓ 逐行读请求内容，←→ 折叠正文节点或 builtin 分组
    let pane = PaneId::Request
    match action {
      Action::MoveUp => state.move_pane_cursor(pane, -1)
      Action::MoveDown => state.move_pane_cursor(pane, 1)
      Action::PageUp =>
        state.move_pane_cursor(
          pane,
          -max(state.pane_viewport(pane).window - 1, 1),
        )
      Action::PageDown =>
        state.move_pane_cursor(
          pane,
          max(state.pane_viewport(pane).window - 1, 1),
        )
      Action::Home => state.set_pane_cursor(pane, 0)
      Action::End =>
        state.set_pane_cursor(pane, max(state.pane_content_length(pane) - 1, 0))
      Action::Collapse | Action::Expand =>
        if state.request_tab == Some(RequestTab::Headers) {
          match state.request_header_target_at_cursor() {
            Some(RequestHeaderRowTarget::BuiltinToggle) =>
              state.toggle_builtin_headers()
            Some(RequestHeaderRowTarget::BuiltinRow(key)) =>
              state.toggle_builtin_header_by_name(key)
            Some(RequestHeaderRowTarget::CustomRow(idx)) =>
              state.toggle_custom_header_enabled(idx)
            Some(RequestHeaderRowTarget::AddHeader) =>
              state.open_editor_on_new_header()
            None => ()
          }
        } else if state.request_cursor_has_fold() {
          ignore(state.toggle_request_fold_at_cursor())
        }
      Action::ToggleCollapseAll =>
        if state.folds.is_empty() {
          state.fold_request_all()
        } else {
          state.unfold_request_all()
        }
      Action::FoldAll => state.fold_request_all()
      Action::UnfoldAll => state.unfold_request_all()
      _ => ()
    }
    state.ensure_pane_cursor_visible(pane)
    return false
  }
  let view = state.view
  let page = max(view.page_size(), 1)
  match action {
    Action::MoveUp => view.move_up()
    Action::MoveDown => view.move_down()
    Action::PageUp => view.page_up(page)
    Action::PageDown => view.page_down(page)
    Action::Home => view.move_to_home()
    Action::End => view.move_to_end()
    Action::Expand => view.expand()
    Action::Collapse => view.collapse()
    Action::Toggle => view.toggle()
    Action::ToggleCollapseAll | Action::FoldAll => view.toggle_collapse_all()
    Action::UnfoldAll => {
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
    @input.KeyEventKind::Press | @input.KeyEventKind::Repeat => ()
    @input.KeyEventKind::Release => return Some(false)
  }
  state.last_header_click_index = None
  if event.modifiers.ctrl() {
    match event.code {
      @input.KeyCode::Char('c') => return Some(true)
      _ => ()
    }
  }
  // 退出确认：`Cancel` 是默认高亮，第 1 层全权截获，禁止穿透到全局快捷键
  if state.confirm_quit {
    match event.code {
      @input.KeyCode::Left | @input.KeyCode::Char('h') =>
        state.confirm_quit_yes = false
      @input.KeyCode::Right | @input.KeyCode::Char('l') =>
        state.confirm_quit_yes = true
      @input.KeyCode::Up | @input.KeyCode::Down | @input.KeyCode::Tab =>
        state.confirm_quit_yes = !state.confirm_quit_yes
      @input.KeyCode::Enter => {
        let confirmed = state.confirm_quit_yes
        state.confirm_quit = false
        state.confirm_quit_yes = false
        return Some(confirmed)
      }
      @input.KeyCode::Char('y') | @input.KeyCode::Char('q') if !event.modifiers.ctrl() => {
        state.confirm_quit = false
        state.confirm_quit_yes = false
        return Some(true)
      }
      @input.KeyCode::Char('n') | @input.KeyCode::Escape if !event.modifiers.ctrl() => {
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
      @input.KeyCode::Left | @input.KeyCode::Char('h') => prompt.move_focus(-1)
      @input.KeyCode::Right | @input.KeyCode::Char('l') => prompt.move_focus(1)
      @input.KeyCode::Tab =>
        if event.modifiers.shift() {
          prompt.move_focus(-1)
        } else {
          prompt.move_focus(1)
        }
      @input.KeyCode::Char('s') if !event.modifiers.ctrl() =>
        state.resolve_unsaved_confirm(0)
      @input.KeyCode::Char('d') if !event.modifiers.ctrl() =>
        state.resolve_unsaved_confirm(1)
      @input.KeyCode::Char('n') | @input.KeyCode::Escape if !event.modifiers.ctrl() =>
        state.resolve_unsaved_confirm(2)
      @input.KeyCode::Enter => state.resolve_unsaved_confirm(prompt.focus)
      _ => ()
    }
    return Some(false)
  }
  // 删除确认：`[ Cancel ]` 是默认高亮，`y` 确认，`Enter` / `Esc` / `n` 取消，其余全吞
  if state.confirm_delete is Some(_) {
    match event.code {
      @input.KeyCode::Char('y') if !event.modifiers.ctrl() =>
        state.resolve_delete_confirm(true)
      @input.KeyCode::Enter
      | @input.KeyCode::Escape
      | @input.KeyCode::Char('n') => state.resolve_delete_confirm(false)
      _ => ()
    }
    return Some(false)
  }
  // 导入完成摘要浮层（`46×9`）：只读浮层，`Esc` / `q` 关闭，`Tab`/`←→` 切按钮，`Enter` 激活
  if state.import_summary is Some(summary) {
    match event.code {
      @input.KeyCode::Escape | @input.KeyCode::Char('q') if !event.modifiers.ctrl() =>
        state.import_summary = None
      @input.KeyCode::Tab
      | @input.KeyCode::Left
      | @input.KeyCode::Right
      | @input.KeyCode::Char('h')
      | @input.KeyCode::Char('l') =>
        summary.focus_details = !summary.focus_details
      @input.KeyCode::Up | @input.KeyCode::Char('k') =>
        summary.scroll = max(summary.scroll - 1, 0)
      @input.KeyCode::Down | @input.KeyCode::Char('j') =>
        summary.scroll = summary.scroll + 1
      @input.KeyCode::Enter =>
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
      @input.KeyCode::Escape
      | @input.KeyCode::Char('q')
      | @input.KeyCode::Char('c') if !event.modifiers.ctrl() =>
        state.curl_preview = None
      @input.KeyCode::Char('m') if !event.modifiers.ctrl() =>
        preview.show_secrets = !preview.show_secrets
      @input.KeyCode::Char('y') if !event.modifiers.ctrl() =>
        if preview.show_secrets {
          state.copy_curl_include_secrets()
        } else {
          state.copy_current_curl()
        }
      @input.KeyCode::Up | @input.KeyCode::Char('k') =>
        preview.scroll = max(preview.scroll - 1, 0)
      @input.KeyCode::Down | @input.KeyCode::Char('j') =>
        preview.scroll = preview.scroll + 1
      @input.KeyCode::PageUp => preview.scroll = max(preview.scroll - 8, 0)
      @input.KeyCode::PageDown => preview.scroll = preview.scroll + 8
      _ => ()
    }
    return Some(false)
  }
  // 命令面板（`Ctrl+P`）：`Esc` 取消关闭，`q` 作为搜索字符输入
  if state.command_palette is Some(palette) {
    let entries = palette_entries_for(state, palette.query.text())
    if event.modifiers.ctrl() {
      match event.code {
        @input.KeyCode::Char('p') | @input.KeyCode::Char('k') =>
          if !entries.is_empty() {
            palette.cursor = max(palette.cursor - 1, 0)
          }
        @input.KeyCode::Char('n') | @input.KeyCode::Char('j') =>
          if !entries.is_empty() {
            palette.cursor = min(palette.cursor + 1, entries.length() - 1)
          }
        @input.KeyCode::Char('a') => palette.query.move_home()
        @input.KeyCode::Char('e') => palette.query.move_end()
        @input.KeyCode::Char('u') => {
          palette.query.kill_to_start()
          palette.cursor = 0
          palette.offset = 0
        }
        @input.KeyCode::Char('w') => {
          palette.query.delete_word_backward()
          palette.cursor = 0
          palette.offset = 0
        }
        _ => ()
      }
      return Some(false)
    }
    match event.code {
      @input.KeyCode::Escape => state.command_palette = None
      @input.KeyCode::Up =>
        if !entries.is_empty() {
          palette.cursor = max(palette.cursor - 1, 0)
        }
      @input.KeyCode::Down =>
        if !entries.is_empty() {
          palette.cursor = min(palette.cursor + 1, entries.length() - 1)
        }
      @input.KeyCode::Enter =>
        if !entries.is_empty() {
          let idx = clamp(palette.cursor, 0, entries.length() - 1)
          let entry = entries[idx]
          state.command_palette = None
          ignore(state.execute_palette_entry(entry))
        } else {
          state.command_palette = None
        }
      @input.KeyCode::Backspace => {
        palette.query.backspace()
        palette.cursor = 0
        palette.offset = 0
      }
      @input.KeyCode::Delete => {
        palette.query.delete()
        palette.cursor = 0
        palette.offset = 0
      }
      @input.KeyCode::Left => palette.query.move_left()
      @input.KeyCode::Right => palette.query.move_right()
      @input.KeyCode::Home => palette.query.move_home()
      @input.KeyCode::End => palette.query.move_end()
      @input.KeyCode::Char(ch) => {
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
      @input.KeyCode::Escape => state.close_paths_popup()
      @input.KeyCode::Left
      | @input.KeyCode::Char('h')
      | @input.KeyCode::Up
      | @input.KeyCode::Char('k') => state.cycle_path_mode(-1)
      @input.KeyCode::Right
      | @input.KeyCode::Char('l')
      | @input.KeyCode::Down
      | @input.KeyCode::Char('j')
      | @input.KeyCode::Enter
      | @input.KeyCode::Char(' ')
      | @input.KeyCode::Tab => state.cycle_path_mode(1)
      _ => ()
    }
    return Some(false)
  }
  // 环境管理器（`v`）：带选择/输入语义，统一用 `Esc` 关闭；在 env 编辑器之前处理
  if state.env_manager is Some(manager) {
    match manager.mode {
      EnvManagerMode::NewName(buf) => {
        if event.modifiers.ctrl() {
          return Some(false)
        }
        match event.code {
          @input.KeyCode::Escape => manager.cancel_mode()
          @input.KeyCode::Enter =>
            if state.env_busy {
              state.set_status_now("env operation in progress")
            } else {
              let name = buf.text()
              match manager.env_name_error(name) {
                Some(message) => manager.error = Some(message)
                None => state.new_env_editor(name)
              }
            }
          @input.KeyCode::Backspace => {
            buf.backspace()
            manager.error = None
          }
          @input.KeyCode::Delete => buf.delete()
          @input.KeyCode::Left => buf.move_left()
          @input.KeyCode::Right => buf.move_right()
          @input.KeyCode::Home => buf.move_home()
          @input.KeyCode::End => buf.move_end()
          @input.KeyCode::Char(ch) => {
            buf.insert(ch)
            manager.error = None
          }
          _ => ()
        }
      }
      EnvManagerMode::ConfirmDelete(name) => {
        let confirmed = event.code == @input.KeyCode::Char('y') &&
          !event.modifiers.ctrl()
        if confirmed {
          state.confirm_env_delete(name)
        } else {
          manager.cancel_mode()
        }
      }
      EnvManagerMode::Browse => {
        let loaded = manager.envs.loaded
        match event.code {
          @input.KeyCode::Escape => {
            manager.show_secrets = false
            state.env_manager = None
          }
          @input.KeyCode::Tab => if loaded { manager.toggle_focus_pane() }
          @input.KeyCode::Char('m') if !event.modifiers.ctrl() =>
            manager.toggle_secrets()
          @input.KeyCode::Up | @input.KeyCode::Char('k') =>
            if loaded {
              if manager.focus_globals {
                manager.globals_cursor = max(manager.globals_cursor - 1, 0)
              } else {
                manager.move_by(-1)
              }
            }
          @input.KeyCode::Down | @input.KeyCode::Char('j') =>
            if loaded {
              if manager.focus_globals {
                manager.globals_cursor = manager.globals_cursor + 1
              } else {
                manager.move_by(1)
              }
            }
          @input.KeyCode::Enter | @input.KeyCode::Char(' ') =>
            if !manager.focus_globals {
              state.activate_env_selected()
            }
          @input.KeyCode::Char('e') =>
            if state.env_busy {
              state.set_status_now("env operation in progress")
            } else if loaded {
              if manager.focus_globals {
                state.open_globals_editor()
              } else {
                match manager.selected_row() {
                  EnvRow::Env(name) => state.open_named_env_editor(name)
                  EnvRow::MissingEnv(name) =>
                    state.set_status("env \{name} is missing", error=true)
                  EnvRow::NoEnv => ()
                }
              }
            }
          @input.KeyCode::Char('a') =>
            if state.env_busy {
              state.set_status_now("env operation in progress")
            } else if loaded {
              manager.begin_new()
            }
          @input.KeyCode::Char('d') =>
            if state.env_busy {
              state.set_status_now("env operation in progress")
            } else if loaded {
              match manager.selected_row() {
                EnvRow::Env(name) | EnvRow::MissingEnv(name) =>
                  manager.begin_delete(name)
                EnvRow::NoEnv => ()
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
        @input.KeyCode::Char('s') => state.confirm_env()
        @input.KeyCode::Char('d') => editor.delete_current_row()
        _ => ()
      }
      return Some(false)
    }
    if editor.editing_cell {
      match event.code {
        @input.KeyCode::Escape | @input.KeyCode::Enter => {
          editor.editing_cell = false
          editor.sync_buf_from_rows()
        }
        @input.KeyCode::Tab => {
          editor.editing_cell = false
          editor.sync_buf_from_rows()
          editor.cycle_col(if event.modifiers.shift() { -1 } else { 1 })
        }
        @input.KeyCode::Backspace => {
          match editor.active_cell_buffer() {
            Some(buf) => buf.backspace()
            None => ()
          }
          editor.sync_buf_from_rows()
        }
        @input.KeyCode::Delete => {
          match editor.active_cell_buffer() {
            Some(buf) => buf.delete()
            None => ()
          }
          editor.sync_buf_from_rows()
        }
        @input.KeyCode::Left =>
          match editor.active_cell_buffer() {
            Some(buf) => buf.move_left()
            None => ()
          }
        @input.KeyCode::Right =>
          match editor.active_cell_buffer() {
            Some(buf) => buf.move_right()
            None => ()
          }
        @input.KeyCode::Home =>
          match editor.active_cell_buffer() {
            Some(buf) => buf.move_home()
            None => ()
          }
        @input.KeyCode::End =>
          match editor.active_cell_buffer() {
            Some(buf) => buf.move_end()
            None => ()
          }
        @input.KeyCode::Char(ch) => {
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
      @input.KeyCode::Escape => state.env_editor = None
      @input.KeyCode::Tab =>
        editor.cycle_col(if event.modifiers.shift() { -1 } else { 1 })
      @input.KeyCode::Up | @input.KeyCode::Char('k') => editor.move_row(-1)
      @input.KeyCode::Down | @input.KeyCode::Char('j') => editor.move_row(1)
      @input.KeyCode::Left | @input.KeyCode::Char('h') => editor.cycle_col(-1)
      @input.KeyCode::Right | @input.KeyCode::Char('l') => editor.cycle_col(1)
      @input.KeyCode::Char('m') => editor.show_secrets = !editor.show_secrets
      @input.KeyCode::Char('a') => editor.add_row()
      @input.KeyCode::Char(' ') =>
        if editor.cursor < editor.rows.length() && editor.col == 3 {
          editor.delete_current_row()
        } else {
          editor.toggle_current_secret()
        }
      @input.KeyCode::Enter =>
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
    if event.modifiers.ctrl() && event.code == @input.KeyCode::Char('s') {
      state.confirm_settings()
      return Some(false)
    }
    if event.code == @input.KeyCode::Tab && event.modifiers.shift() {
      editor.move_field(-1)
      return Some(false)
    }
    match event.code {
      @input.KeyCode::Escape => state.settings_editor = None
      @input.KeyCode::Up | @input.KeyCode::Char('k') => editor.move_field(-1)
      @input.KeyCode::Down | @input.KeyCode::Char('j') | @input.KeyCode::Tab =>
        editor.move_field(1)
      @input.KeyCode::Enter =>
        if editor.active_is_path_mode() {
          editor.cycle_path_mode(1)
        } else {
          editor.toggle_active()
        }
      @input.KeyCode::Backspace =>
        if !editor.active_is_bool() && !editor.active_is_path_mode() {
          editor.active_buffer().backspace()
        }
      @input.KeyCode::Delete =>
        if !editor.active_is_bool() && !editor.active_is_path_mode() {
          editor.active_buffer().delete()
        }
      @input.KeyCode::Left | @input.KeyCode::Char('h') =>
        if editor.active_is_path_mode() {
          editor.cycle_path_mode(-1)
        } else if editor.active_is_bool() {
          editor.toggle_active()
        } else if event.code == @input.KeyCode::Left {
          editor.active_buffer().move_left()
        }
      @input.KeyCode::Right | @input.KeyCode::Char('l') =>
        if editor.active_is_path_mode() {
          editor.cycle_path_mode(1)
        } else if editor.active_is_bool() {
          editor.toggle_active()
        } else if event.code == @input.KeyCode::Right {
          editor.active_buffer().move_right()
        }
      @input.KeyCode::Home =>
        if !editor.active_is_bool() && !editor.active_is_path_mode() {
          editor.active_buffer().move_home()
        }
      @input.KeyCode::End =>
        if !editor.active_is_bool() && !editor.active_is_path_mode() {
          editor.active_buffer().move_end()
        }
      @input.KeyCode::Char(ch) =>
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
        @input.KeyCode::Char('a') => picker.query.move_home()
        @input.KeyCode::Char('e') => picker.query.move_end()
        @input.KeyCode::Char('u') => {
          picker.query.kill_to_start()
          picker.prefer_selected = false
          picker.error = None
        }
        @input.KeyCode::Char('k') => {
          picker.query.kill_to_end()
          picker.prefer_selected = false
          picker.error = None
        }
        @input.KeyCode::Char('w') => {
          picker.query.delete_word_backward()
          picker.prefer_selected = false
          picker.error = None
        }
        _ => ()
      }
      return Some(false)
    }
    match event.code {
      @input.KeyCode::Escape => state.file_picker = None
      @input.KeyCode::Enter => state.confirm_file_picker()
      @input.KeyCode::Up => picker.move_by(-1)
      @input.KeyCode::Down => picker.move_by(1)
      @input.KeyCode::Backspace => picker.backspace()
      @input.KeyCode::Delete => picker.delete()
      @input.KeyCode::Left => picker.query.move_left()
      @input.KeyCode::Right => picker.query.move_right()
      @input.KeyCode::Home => picker.query.move_home()
      @input.KeyCode::End => picker.query.move_end()
      @input.KeyCode::Char(ch) => picker.insert(ch)
      _ => ()
    }
    return Some(false)
  }
  // 导入选择器
  if state.importer is Some(importer) {
    if event.modifiers.ctrl() {
      return Some(false)
    }
    match event.code {
      @input.KeyCode::Escape => state.importer = None
      @input.KeyCode::Enter => state.confirm_import()
      @input.KeyCode::Up => importer.move_by(-1)
      @input.KeyCode::Down => importer.move_by(1)
      @input.KeyCode::Backspace => importer.query.backspace()
      @input.KeyCode::Left => importer.query.move_left()
      @input.KeyCode::Right => importer.query.move_right()
      @input.KeyCode::Home => importer.query.move_home()
      @input.KeyCode::End => importer.query.move_end()
      @input.KeyCode::Char(ch) => importer.query.insert(ch)
      _ => ()
    }
    return Some(false)
  }
  // Help 浮层：只读浮层，`Esc` / `?` / `q` 关闭，`Tab` 不穿透
  if state.help_visible {
    match event.code {
      @input.KeyCode::Escape
      | @input.KeyCode::Char('?')
      | @input.KeyCode::Char('q') if !event.modifiers.ctrl() =>
        state.help_visible = false
      _ => ()
    }
    return Some(false)
  }
  // 空工作区引导卡（Welcome 56×13）：第 1 层接管所有按键
  if state.show_welcome {
    if event.modifiers.ctrl() && event.code == @input.KeyCode::Char('p') {
      state.show_welcome = false
      state.open_command_palette()
      return Some(false)
    }
    if event.modifiers.ctrl() {
      return Some(false)
    }
    match event.code {
      @input.KeyCode::Char('o') => {
        state.show_welcome = false
        state.open_importer()
      }
      @input.KeyCode::Char('a') => {
        state.show_welcome = false
        state.open_new_editor()
      }
      @input.KeyCode::Char('v') => {
        state.show_welcome = false
        state.open_env_manager()
      }
      @input.KeyCode::Char('s') => {
        state.show_welcome = false
        state.open_settings_editor()
      }
      @input.KeyCode::Char('?') => state.help_visible = true
      @input.KeyCode::Char('q') => return Some(true)
      @input.KeyCode::Escape => state.show_welcome = false
      _ => ()
    }
    return Some(false)
  }
  // 兼容：部分 Windows 终端把 Ctrl+Enter 压成与普通 Enter 相同的 CR，
  // 事件里没有 ctrl 修饰位。此刻 Ctrl 物理键仍按着，用 Win32 异步键状态补判。
  if event.code == @input.KeyCode::Enter &&
    !event.modifiers.ctrl() &&
    ctrl_key_held() {
    if state.editor is Some(editor) {
      state.commit_editor(editor, then_send=true)
      return Some(false)
    }
  }
  if event.modifiers.ctrl() {
    match event.code {
      @input.KeyCode::Char('s') => {
        match state.editor {
          Some(editor) => ignore(state.save_editor_stay(editor))
          None => ()
        }
        return Some(false)
      }
      @input.KeyCode::Char('p') => {
        match state.editor {
          Some(_) => state.open_command_palette()
          None => ()
        }
        return Some(false)
      }
      // Windows Terminal 未被 win32-input-mode 覆盖时，Ctrl+Enter 发 LF，
      // 解码器把 0x0A 映射成 Ctrl+J；请求编辑态里等同 Ctrl+Enter。
      @input.KeyCode::Enter | @input.KeyCode::Char('j') => {
        match state.editor {
          Some(editor) => state.commit_editor(editor, then_send=true)
          None => ()
        }
        return Some(false)
      }
      @input.KeyCode::Char('b') => {
        match state.editor {
          Some(editor) => {
            editor.cell_editing = false
            editor.toggle_tab(RequestTab::Body)
          }
          None => ()
        }
        return Some(false)
      }
      @input.KeyCode::Char('h') => {
        match state.editor {
          Some(editor) => {
            editor.cell_editing = false
            editor.toggle_tab(RequestTab::Headers)
          }
          None => ()
        }
        return Some(false)
      }
      @input.KeyCode::Char('t') => {
        match state.editor {
          Some(editor) => {
            editor.cell_editing = false
            editor.toggle_tab(RequestTab::Auth)
          }
          None => ()
        }
        return Some(false)
      }
      @input.KeyCode::Char('q') => {
        match state.editor {
          Some(editor) => {
            editor.cell_editing = false
            editor.toggle_tab(RequestTab::Params)
          }
          None => ()
        }
        return Some(false)
      }
      @input.KeyCode::Char('d') => {
        match state.editor {
          Some(editor) =>
            match editor.active {
              EditField::HeaderCheck
              | EditField::HeaderKey
              | EditField::HeaderValue
              | EditField::HeaderDelete => {
                editor.cell_editing = false
                editor.remove_current_header()
              }
              EditField::ParamKey | EditField::ParamValue => {
                editor.cell_editing = false
                editor.remove_current_param()
              }
              EditField::FormKey | EditField::FormKind | EditField::FormValue => {
                editor.cell_editing = false
                editor.remove_current_form_row()
              }
              EditField::WsPreset => editor.remove_current_ws_preset()
              EditField::SettingTimeout
              | EditField::SettingConnectTimeout
              | EditField::SettingMaxBody
              | EditField::SettingVerifyTls
              | EditField::SettingFollowRedirects =>
                if editor.reset_current_setting() {
                  editor.cell_editing = false
                  state.set_status("reset setting to inherited")
                }
              EditField::BodyTree =>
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
      @input.KeyCode::Char('a') => {
        match state.editor {
          Some(editor) =>
            if editor.active != EditField::Tab &&
              editor.active != EditField::HeaderAdd &&
              editor.active != EditField::HeaderDelete &&
              !editor.active.is_select() {
              editor.active_buffer().move_home()
            }
          None => ()
        }
        return Some(false)
      }
      @input.KeyCode::Char('e') => {
        match state.editor {
          Some(editor) =>
            if editor.active != EditField::Tab &&
              editor.active != EditField::HeaderAdd &&
              editor.active != EditField::HeaderDelete &&
              !editor.active.is_select() {
              editor.active_buffer().move_end()
            }
          None => ()
        }
        return Some(false)
      }
      @input.KeyCode::Char('u') => {
        match state.editor {
          Some(editor) =>
            if editor.active != EditField::Tab &&
              editor.active != EditField::HeaderAdd &&
              editor.active != EditField::HeaderDelete &&
              !editor.active.is_select() {
              editor.active_buffer().kill_to_start()
              sync_editor_url_params(editor)
            }
          None => ()
        }
        return Some(false)
      }
      @input.KeyCode::Char('k') => {
        match state.editor {
          Some(editor) =>
            if editor.active != EditField::Tab &&
              editor.active != EditField::HeaderAdd &&
              editor.active != EditField::HeaderDelete &&
              !editor.active.is_select() {
              editor.active_buffer().kill_to_end()
              sync_editor_url_params(editor)
            }
          None => ()
        }
        return Some(false)
      }
      @input.KeyCode::Char('w') => {
        match state.editor {
          Some(editor) =>
            if editor.active != EditField::Tab &&
              editor.active != EditField::HeaderAdd &&
              editor.active != EditField::HeaderDelete &&
              !editor.active.is_select() {
              editor.active_buffer().delete_word_backward()
              sync_editor_url_params(editor)
            }
          None => ()
        }
        return Some(false)
      }
      @input.KeyCode::Char('o') => {
        match state.editor {
          Some(editor) => if editor.can_pick_file() { state.open_file_picker() }
          None => ()
        }
        return Some(false)
      }
      @input.KeyCode::Char('r') => {
        match state.editor {
          Some(editor) =>
            if editor.active == EditField::BodyTree ||
              (
                editor.active == EditField::Body &&
                (
                  editor.body_mode == BodyMode::Json ||
                  editor.body_mode == BodyMode::Xml
                )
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
          @input.KeyCode::Escape => editor.close_method_menu()
          @input.KeyCode::Tab => {
            editor.close_method_menu()
            editor.active = EditField::Url
          }
          // 只认 ↑↓：`j` / `k` 是方法名里的合法字母，不能当导航键抢走
          @input.KeyCode::Up => editor.move_method_menu(-1)
          @input.KeyCode::Down => editor.move_method_menu(1)
          @input.KeyCode::Enter | @input.KeyCode::Char(' ') =>
            editor.select_method_index(editor.method_menu_index)
          @input.KeyCode::Backspace => {
            editor.close_method_menu()
            editor.backspace_verb()
          }
          // 菜单开着直接键入字符：关掉菜单并把字符插进方法缓冲（不再整键吞掉）
          @input.KeyCode::Char(ch) => {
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
          @input.KeyCode::Escape | @input.KeyCode::Tab =>
            editor.close_auth_menu()
          @input.KeyCode::Up | @input.KeyCode::Char('k') =>
            editor.move_auth_menu(-1)
          @input.KeyCode::Down | @input.KeyCode::Char('j') =>
            editor.move_auth_menu(1)
          @input.KeyCode::Enter | @input.KeyCode::Char(' ') =>
            editor.select_auth_index(editor.auth_menu_index)
          _ => ()
        }
        return Some(false)
      }
      if editor.body_menu_open {
        match event.code {
          @input.KeyCode::Escape | @input.KeyCode::Tab =>
            editor.close_body_menu()
          @input.KeyCode::Up | @input.KeyCode::Char('k') =>
            editor.move_body_menu(-1)
          @input.KeyCode::Down | @input.KeyCode::Char('j') =>
            editor.move_body_menu(1)
          @input.KeyCode::Enter | @input.KeyCode::Char(' ') =>
            editor.select_body_index(editor.body_menu_index)
          _ => ()
        }
        return Some(false)
      }
      match editor.body_tree {
        Some(tree) if tree.kind_menu_open => {
          match event.code {
            @input.KeyCode::Escape | @input.KeyCode::Tab =>
              editor.tree_close_kind_menu()
            @input.KeyCode::Up | @input.KeyCode::Char('k') =>
              editor.tree_move_kind_menu(-1)
            @input.KeyCode::Down | @input.KeyCode::Char('j') =>
              editor.tree_move_kind_menu(1)
            @input.KeyCode::Enter | @input.KeyCode::Char(' ') =>
              ignore(editor.tree_select_kind_index(tree.kind_menu_index))
            _ => ()
          }
          return Some(false)
        }
        _ => ()
      }
      if editor.active == EditField::BodyTree {
        return handle_body_tree_key(event, state, editor)
      }
      if event.modifiers.alt() {
        match event.code {
          @input.KeyCode::Left => editor.prev_field()
          @input.KeyCode::Right => editor.next_field()
          _ => ()
        }
        return Some(false)
      }
      match event.code {
        @input.KeyCode::Escape =>
          if editor.cell_editing {
            editor.cell_editing = false
          } else {
            state.try_close_editor()
          }
        @input.KeyCode::Tab =>
          if event.modifiers.shift() {
            editor.prev_field()
          } else {
            editor.next_field()
          }
        // ↑↓ 在标签行 / 请求行 / header 行之间上下移动；body 里上下移动光标行
        @input.KeyCode::Up => {
          editor.cell_editing = false
          editor_move_up(editor)
        }
        @input.KeyCode::Down => {
          editor.cell_editing = false
          editor_move_down(editor)
        }
        // Enter：标签行切换标签；文本单元格先进入第 2 层编辑（已编辑则退出格）；body 里换行
        @input.KeyCode::Enter =>
          match editor.active {
            EditField::Tab =>
              match editor.tab {
                Some(_) => editor.tab = None
                None => editor.set_tab(RequestTab::Body)
              }
            EditField::Method => editor.open_method_menu()
            EditField::BodyMode => editor.open_body_menu()
            EditField::AuthType => editor.open_auth_menu()
            EditField::AuthIn
            | EditField::FormKind
            | EditField::BuiltinHeaders
            | EditField::BuiltinItem
            | EditField::HeaderCheck
            | EditField::SettingVerifyTls
            | EditField::SettingFollowRedirects => editor.cycle_next()
            EditField::SettingTimeout
            | EditField::SettingConnectTimeout
            | EditField::SettingMaxBody =>
              if editor.cell_editing {
                editor.cell_editing = false
                editor_move_down(editor)
              } else {
                editor.cell_editing = true
              }
            EditField::Name =>
              if editor.cell_editing {
                editor.cell_editing = false
                editor.active = EditField::Method
              } else {
                editor.cell_editing = true
              }
            EditField::Url =>
              if editor.cell_editing {
                editor.cell_editing = false
                editor.active = EditField::Tab
              } else {
                editor.cell_editing = true
              }
            EditField::HeaderAdd => editor.add_header()
            EditField::HeaderDelete => editor.remove_current_header()
            EditField::HeaderKey | EditField::HeaderValue =>
              if editor.cell_editing {
                editor.cell_editing = false
              } else {
                editor.cell_editing = true
              }
            EditField::ParamKey | EditField::ParamValue =>
              if editor.cell_editing {
                editor.cell_editing = false
              } else {
                editor.cell_editing = true
              }
            EditField::FormKey =>
              if editor.cell_editing {
                editor.cell_editing = false
              } else {
                editor.cell_editing = true
              }
            EditField::FormValue =>
              if editor.can_pick_file() {
                state.open_file_picker()
              } else if editor.cell_editing {
                editor.cell_editing = false
              } else {
                editor.cell_editing = true
              }
            EditField::Body => {
              editor.cell_editing = true
              editor.body.insert('\n')
            }
            EditField::GraphQLQuery => {
              editor.cell_editing = true
              editor.graphql_query.insert('\n')
            }
            EditField::GraphQLVariables => {
              editor.cell_editing = true
              editor.graphql_variables.insert('\n')
            }
            EditField::BodyTree => ignore(editor.tree_activate())
            EditField::BodyFile => state.open_file_picker()
            EditField::AuthField1 | EditField::AuthField2 =>
              if editor.cell_editing {
                editor.cell_editing = false
                editor_move_down(editor)
              } else {
                editor.cell_editing = true
              }
            EditField::WsMessage => {
              editor.cell_editing = true
              editor.ws_message.insert('\n')
            }
            EditField::WsPreset =>
              if editor.ws_preset_index >= editor.ws_presets.length() {
                editor.save_ws_preset()
              } else {
                ignore(editor.load_current_ws_preset())
              }
          }
        @input.KeyCode::Left =>
          if editor.active.is_select() {
            editor.cycle_prev()
          } else if editor.active == EditField::HeaderAdd ||
            editor.active == EditField::HeaderDelete {
            ()
          } else if editor.active == EditField::Tab {
            editor.tab = match editor.tab {
              Some(RequestTab::Params) => Some(RequestTab::Settings)
              Some(RequestTab::Body) => Some(RequestTab::Params)
              Some(RequestTab::Auth) => Some(RequestTab::Body)
              Some(RequestTab::Headers) => Some(RequestTab::Auth)
              Some(RequestTab::Ws) => Some(RequestTab::Headers)
              Some(RequestTab::Settings) =>
                if is_websocket_url(editor.url_text()) {
                  Some(RequestTab::Ws)
                } else {
                  Some(RequestTab::Headers)
                }
              Some(RequestTab::Curl) | None => Some(RequestTab::Settings)
            }
          } else {
            editor.active_buffer().move_left()
          }
        @input.KeyCode::Right =>
          if editor.active.is_select() {
            editor.cycle_next()
          } else if editor.active == EditField::HeaderAdd ||
            editor.active == EditField::HeaderDelete {
            ()
          } else if editor.active == EditField::Tab {
            editor.tab = match editor.tab {
              Some(RequestTab::Params) => Some(RequestTab::Body)
              Some(RequestTab::Body) => Some(RequestTab::Auth)
              Some(RequestTab::Auth) => Some(RequestTab::Headers)
              Some(RequestTab::Headers) =>
                if is_websocket_url(editor.url_text()) {
                  Some(RequestTab::Ws)
                } else {
                  Some(RequestTab::Settings)
                }
              Some(RequestTab::Ws) => Some(RequestTab::Settings)
              Some(RequestTab::Settings) => Some(RequestTab::Params)
              Some(RequestTab::Curl) | None => Some(RequestTab::Params)
            }
          } else {
            editor.active_buffer().move_right()
          }
        @input.KeyCode::Char(' ') =>
          if editor.active == EditField::Method {
            editor.open_method_menu()
          } else if editor.active == EditField::BodyMode {
            editor.open_body_menu()
          } else if editor.active == EditField::AuthType {
            editor.open_auth_menu()
          } else if editor.active.is_select() {
            editor.cycle_next()
          } else if editor.active.is_numeric_setting() {
            ()
          } else if editor.active == EditField::HeaderAdd {
            editor.add_header()
          } else if editor.active == EditField::HeaderDelete {
            editor.remove_current_header()
          } else if editor.active == EditField::Tab {
            match editor.tab {
              Some(_) => editor.tab = None
              None => editor.set_tab(RequestTab::Body)
            }
          } else if editor.active != EditField::Url ||
            editor.url.text().trim_start().has_prefix("curl") {
            editor.active_buffer().insert(' ')
            sync_editor_url_params(editor)
          }
        @input.KeyCode::Backspace =>
          if editor.active != EditField::HeaderAdd &&
            editor.active != EditField::HeaderDelete {
            if editor.is_text_cell() {
              editor.cell_editing = true
            }
            editor.active_buffer().backspace()
            sync_editor_url_params(editor)
          }
        @input.KeyCode::Delete =>
          if editor.active != EditField::HeaderAdd &&
            editor.active != EditField::HeaderDelete {
            if editor.is_text_cell() {
              editor.cell_editing = true
            }
            editor.active_buffer().delete()
            sync_editor_url_params(editor)
          }
        @input.KeyCode::Home =>
          if editor.active != EditField::HeaderAdd &&
            editor.active != EditField::HeaderDelete {
            editor.active_buffer().move_home()
          }
        @input.KeyCode::End =>
          if editor.active != EditField::HeaderAdd &&
            editor.active != EditField::HeaderDelete {
            editor.active_buffer().move_end()
          }
        @input.KeyCode::Char(ch) =>
          if !editor.cell_editing && (ch == '[' || ch == ']') {
            let delta = if ch == '[' { -1 } else { 1 }
            let tabs : Array[RequestTab] = [
              RequestTab::Params,
              RequestTab::Body,
              RequestTab::Auth,
              RequestTab::Headers,
            ]
            if is_websocket_url(editor.url_text()) {
              tabs.push(RequestTab::Ws)
            }
            tabs.push(RequestTab::Settings)
            let cur = match editor.tab {
              Some(t) => tabs.search_by(fn(x) { x == t }).unwrap_or(0)
              None => 0
            }
            let next = ((cur + delta) % tabs.length() + tabs.length()) %
              tabs.length()
            editor.tab = Some(tabs[next])
          } else if editor.active == EditField::Method {
            if !editor.append_verb_char(ch) {
              state.set_status(
                "invalid method: 只能 tchar 字符且 ≤32 位",
                error=true,
              )
            }
          } else if editor.active == EditField::HeaderAdd {
            if ch == 'a' {
              editor.add_header()
            }
          } else if editor.active == EditField::HeaderDelete {
            ()
          } else if editor.active != EditField::Tab &&
            !editor.active.is_select() {
            let is_single_line = match editor.active {
              EditField::Body
              | EditField::GraphQLQuery
              | EditField::GraphQLVariables
              | EditField::WsMessage => false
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
        match event.code {
          @input.KeyCode::Escape => {
            state.response_search_input = false
            state.set_response_search("")
          }
          @input.KeyCode::Enter => state.response_search_input = false
          @input.KeyCode::Backspace => {
            let chars = state.response_search_query.to_array()
            if !chars.is_empty() {
              let next = slice_chars(chars, 0, chars.length() - 1)
              state.set_response_search(next)
            }
          }
          @input.KeyCode::Char(ch) =>
            state.set_response_search(
              state.response_search_query + ch.to_string(),
            )
          _ => ()
        }
        Some(false)
      } else if state.filter_input {
        match event.code {
          @input.KeyCode::Escape => {
            state.filter_input = false
            state.view.set_query("")
            state.refresh_details()
          }
          @input.KeyCode::Enter => state.filter_input = false
          @input.KeyCode::Backspace => {
            state.view.backspace_query()
            state.refresh_details()
          }
          @input.KeyCode::Char(ch) => {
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
    EditField::Url => editor.sync_params_from_url()
    EditField::ParamKey | EditField::ParamValue => editor.sync_url_from_params()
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
    EditField::Name => ()
    EditField::WsMessage => editor.active = EditField::Tab
    EditField::WsPreset =>
      if editor.ws_preset_index > 0 {
        editor.ws_preset_index = editor.ws_preset_index - 1
      } else {
        editor.active = EditField::WsMessage
      }
    // 请求行（method / url 同行）↑ 回到标题行的 name
    EditField::Method | EditField::Url => editor.active = EditField::Name
    EditField::Tab => editor.active = EditField::Url
    EditField::BodyMode => editor.active = EditField::Tab
    EditField::BodyTree => editor.tree_move_row(-1)
    EditField::BodyFile => editor.active = EditField::BodyMode
    EditField::GraphQLQuery =>
      editor_move_multiline_up(
        editor.graphql_query,
        editor,
        EditField::BodyMode,
      )
    EditField::GraphQLVariables =>
      editor_move_multiline_up(
        editor.graphql_variables,
        editor,
        EditField::GraphQLQuery,
      )
    EditField::FormKey | EditField::FormKind | EditField::FormValue =>
      if editor.form_index > 0 {
        editor.form_index = editor.form_index - 1
      } else {
        editor.active = EditField::BodyMode
      }
    EditField::AuthType => editor.active = EditField::Tab
    EditField::AuthField1 => editor.active = EditField::AuthType
    EditField::AuthField2 => editor.active = EditField::AuthField1
    EditField::AuthIn => editor.active = EditField::AuthField2
    EditField::BuiltinHeaders => editor.active = EditField::Tab
    EditField::BuiltinItem =>
      if editor.builtin_index > 0 {
        editor.builtin_index = editor.builtin_index - 1
      } else {
        editor.active = EditField::BuiltinHeaders
      }
    EditField::HeaderAdd =>
      if !editor.headers.is_empty() {
        editor.header_index = editor.headers.length() - 1
        editor.active = EditField::HeaderKey
      } else if editor.show_builtin_headers && editor.builtin_header_count() > 0 {
        editor.builtin_index = editor.builtin_header_count() - 1
        editor.active = EditField::BuiltinItem
      } else if editor.builtin_header_count() > 0 {
        editor.active = EditField::BuiltinHeaders
      } else {
        editor.active = EditField::Tab
      }
    EditField::HeaderCheck
    | EditField::HeaderKey
    | EditField::HeaderValue
    | EditField::HeaderDelete =>
      if editor.header_index > 0 {
        editor.header_index = editor.header_index - 1
      } else if editor.show_builtin_headers && editor.builtin_header_count() > 0 {
        editor.builtin_index = editor.builtin_header_count() - 1
        editor.active = EditField::BuiltinItem
      } else if editor.builtin_header_count() > 0 {
        editor.active = EditField::BuiltinHeaders
      } else {
        editor.active = EditField::Tab
      }
    EditField::ParamKey | EditField::ParamValue =>
      if editor.param_index > 0 {
        editor.param_index = editor.param_index - 1
      } else {
        editor.active = EditField::Tab
      }
    EditField::Body =>
      // 在首行时往上回到 BodyMode；否则跳到上一行的行首
      editor_move_multiline_up(editor.body, editor, EditField::BodyMode)
    EditField::SettingTimeout => editor.active = EditField::Tab
    EditField::SettingConnectTimeout =>
      editor.active = EditField::SettingTimeout
    EditField::SettingMaxBody =>
      editor.active = EditField::SettingConnectTimeout
    EditField::SettingVerifyTls => editor.active = EditField::SettingMaxBody
    EditField::SettingFollowRedirects =>
      editor.active = EditField::SettingVerifyTls
  }
}

///|
/// 编辑态 `↓`：请求行 → URI → 标签行 → 内容区；
/// headers / params / form 表内下移行；body 内下移光标行。
fn editor_move_down(editor : EditorState) -> Unit {
  match editor.active {
    EditField::Name => editor.active = EditField::Method
    EditField::WsMessage => {
      editor.ws_preset_index = 0
      editor.active = EditField::WsPreset
    }
    EditField::WsPreset =>
      if editor.ws_preset_index < editor.ws_presets.length() {
        editor.ws_preset_index = editor.ws_preset_index + 1
      }
    EditField::Method => editor.open_method_menu()
    EditField::Url => editor.active = EditField::Tab
    EditField::Tab =>
      match editor.tab {
        Some(RequestTab::Headers) =>
          if editor.builtin_header_count() > 0 {
            editor.active = EditField::BuiltinHeaders
          } else if editor.headers.is_empty() {
            editor.add_header()
          } else {
            editor.active = EditField::HeaderKey
          }
        Some(RequestTab::Params) =>
          if editor.params.is_empty() {
            editor.add_param()
          } else {
            editor.active = EditField::ParamKey
          }
        Some(RequestTab::Body) => editor.active = EditField::BodyMode
        Some(RequestTab::Auth) => editor.active = EditField::AuthType
        Some(RequestTab::Ws) => editor.active = EditField::WsMessage
        Some(RequestTab::Settings) => editor.active = EditField::SettingTimeout
        Some(RequestTab::Curl) | None => ()
      }
    EditField::BodyMode =>
      match editor.body_mode {
        BodyMode::None => ()
        BodyMode::Raw => editor.active = EditField::Body
        BodyMode::Json | BodyMode::Xml =>
          editor.active = editor.body_content_field()
        BodyMode::File => editor.active = EditField::BodyFile
        BodyMode::GraphQL => editor.active = EditField::GraphQLQuery
        BodyMode::UrlEncoded | BodyMode::FormData =>
          if editor.active_form_rows().is_empty() {
            editor.add_form_row()
          } else {
            editor.form_index = clamp(
              editor.form_index,
              0,
              editor.active_form_rows().length() - 1,
            )
            editor.active = EditField::FormKey
          }
      }
    EditField::GraphQLQuery =>
      editor_move_multiline_down(
        editor.graphql_query,
        editor,
        EditField::GraphQLVariables,
      )
    EditField::GraphQLVariables =>
      editor_move_multiline_down(
        editor.graphql_variables,
        editor,
        EditField::GraphQLVariables,
      )
    EditField::BodyTree => editor.tree_move_row(1)
    EditField::BodyFile => ()
    EditField::FormKey | EditField::FormKind | EditField::FormValue =>
      editor.form_index = min(
        editor.form_index + 1,
        max(editor.active_form_rows().length() - 1, 0),
      )
    EditField::AuthType =>
      match editor.auth_type {
        NoAuth => ()
        Bearer | Basic | ApiKey => editor.active = EditField::AuthField1
      }
    EditField::AuthField1 =>
      match editor.auth_type {
        Basic | ApiKey => editor.active = EditField::AuthField2
        NoAuth | Bearer => ()
      }
    EditField::AuthField2 =>
      match editor.auth_type {
        ApiKey => editor.active = EditField::AuthIn
        NoAuth | Bearer | Basic => ()
      }
    EditField::AuthIn => ()
    EditField::BuiltinHeaders => {
      let builtin_count = editor.builtin_header_count()
      if editor.show_builtin_headers && builtin_count > 0 {
        editor.builtin_index = 0
        editor.active = EditField::BuiltinItem
      } else if !editor.headers.is_empty() {
        editor.header_index = 0
        editor.active = EditField::HeaderKey
      } else {
        editor.active = EditField::HeaderAdd
      }
    }
    EditField::BuiltinItem =>
      if editor.builtin_index < editor.builtin_header_count() - 1 {
        editor.builtin_index = editor.builtin_index + 1
      } else if !editor.headers.is_empty() {
        editor.header_index = 0
        editor.active = EditField::HeaderKey
      } else {
        editor.active = EditField::HeaderAdd
      }
    EditField::HeaderCheck
    | EditField::HeaderKey
    | EditField::HeaderValue
    | EditField::HeaderDelete =>
      if editor.header_index < editor.headers.length() - 1 {
        editor.header_index = editor.header_index + 1
      } else {
        editor.active = EditField::HeaderAdd
      }
    EditField::HeaderAdd => ()
    EditField::ParamKey | EditField::ParamValue =>
      editor.param_index = min(
        editor.param_index + 1,
        max(editor.params.length() - 1, 0),
      )
    EditField::SettingTimeout =>
      editor.active = EditField::SettingConnectTimeout
    EditField::SettingConnectTimeout =>
      editor.active = EditField::SettingMaxBody
    EditField::SettingMaxBody => editor.active = EditField::SettingVerifyTls
    EditField::SettingVerifyTls =>
      editor.active = EditField::SettingFollowRedirects
    EditField::SettingFollowRedirects => ()
    EditField::Body =>
      editor_move_multiline_down(editor.body, editor, EditField::Body)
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
      @input.KeyCode::Escape => editor.tree_cancel_edit()
      @input.KeyCode::Enter => ignore(editor.tree_commit_edit())
      @input.KeyCode::Tab =>
        if editor.tree_commit_edit() {
          if event.modifiers.shift() {
            editor.prev_field()
          } else {
            editor.next_field()
          }
        }
      @input.KeyCode::Up =>
        if editor.tree_commit_edit() {
          editor.tree_move_row(-1)
        }
      @input.KeyCode::Down =>
        if editor.tree_commit_edit() {
          editor.tree_move_row(1)
        }
      @input.KeyCode::Left =>
        match editor.tree_editing_buffer() {
          Some(buf) => buf.move_left()
          None => ()
        }
      @input.KeyCode::Right =>
        match editor.tree_editing_buffer() {
          Some(buf) => buf.move_right()
          None => ()
        }
      @input.KeyCode::Home =>
        match editor.tree_editing_buffer() {
          Some(buf) => buf.move_home()
          None => ()
        }
      @input.KeyCode::End =>
        match editor.tree_editing_buffer() {
          Some(buf) => buf.move_end()
          None => ()
        }
      @input.KeyCode::Backspace =>
        match editor.tree_editing_buffer() {
          Some(buf) => buf.backspace()
          None => ()
        }
      @input.KeyCode::Delete =>
        match editor.tree_editing_buffer() {
          Some(buf) => buf.delete()
          None => ()
        }
      @input.KeyCode::Char(ch) =>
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
    @input.KeyCode::Escape => state.try_close_editor()
    @input.KeyCode::Tab =>
      if event.modifiers.shift() {
        editor.prev_field()
      } else {
        editor.next_field()
      }
    @input.KeyCode::Up => editor.tree_move_row(-1)
    @input.KeyCode::Down => editor.tree_move_row(1)
    @input.KeyCode::Left => editor.tree_cycle_cell(-1)
    @input.KeyCode::Right => editor.tree_cycle_cell(1)
    @input.KeyCode::Enter => ignore(editor.tree_activate())
    @input.KeyCode::Char('t') =>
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
    @input.KeyCode::Char(' ') => {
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
    @input.KeyCode::Char('a') => ignore(editor.tree_add())
    _ => ()
  }
  Some(false)
}
