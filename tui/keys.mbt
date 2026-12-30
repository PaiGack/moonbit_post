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
  /// 展开文件夹 / 进入子项（`→` / `l`）
  Expand
  /// 收起文件夹 / 回到父文件夹（`←` / `h`）
  Collapse
  /// 折叠 / 展开（`Space`，非编辑态已改为发送；折叠归 `←→` / `z` / `Z`）
  Toggle
  /// 全折叠 / 全展开（`z` / `Z`，`Ctrl+Space` 保留为备选）
  ToggleCollapseAll
  FoldAll
  UnfoldAll
  /// 发送当前请求（`Enter` / `Space`，三焦点一致）
  Send
  /// 切到下一个面板（`Tab`）
  NextFocus
  /// 切到上一个面板（`Shift+Tab`）
  PrevFocus
  /// 焦点直达左栏（`1`，工作区请求树）
  FocusList
  /// 焦点直达右栏请求区（`2`）
  FocusDetail
  /// 焦点直达右栏响应区（`3`）
  FocusResponse
  /// 开关帮助浮层（`?`）
  ToggleHelp
  /// 打开路径浮层（`P`）：查看完整路径并切换显示模式
  ShowPaths
  /// 进入请求编辑模式（`i`）：右栏 `request` 面板就地变成表单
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
  /// 编辑 env / 工作区变量（`v`）
  EditEnv
  /// 打开环境管理器（`V`）
  ManageEnvs
  /// 就地进入当前请求编辑态的 settings 标签（`s`，或 req 页 settings 标签下按 `i`）
  EditSettings
  /// 打开 workspace 设置浮层（`S`，或点左侧 workspace 面板底部的 settings 入口）
  EditWorkspaceSettings
  /// 切换响应视图 body / headers / raw（`r`）
  SwitchView
  /// 进入过滤输入（`/`）
  StartFilter
  /// 切到请求内容标签 body / headers / auth / params（`Ctrl+B` / `Ctrl+H` / `Ctrl+T` / `Ctrl+Q` 编辑态；`b` / `H` / `A` / `p` 浏览态）
  RequestTabBody
  RequestTabHeaders
  RequestTabAuth
  RequestTabParams
  /// 展开 / 收起 `curl` 标签（浏览态 `c`）
  RequestTabCurl
  /// 展开 / 收起 `ws` 标签（浏览态 `W`，只有 ws 请求才有这个标签）
  RequestTabWs
  /// 复制当前请求的 curl 命令到剪贴板（浏览态 `y`）
  CopyCurl
  /// 停掉当前这条流（浏览态 `x`）
  StopStream
  /// 查看 / 隐藏请求内置请求头（`B` 浏览态）
  ToggleBuiltinHeaders
  Quit
  /// 最外层按 `Esc` 弹出退出确认
  ConfirmQuit
  /// 没绑定的键
  None
}

///|
/// 把一次按键翻成动作（方案 §4.2）。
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
      @input.KeyCode::Char('b') => Action::RequestTabBody
      @input.KeyCode::Char('h') => Action::RequestTabHeaders
      @input.KeyCode::Char('t') => Action::RequestTabAuth
      @input.KeyCode::Char('q') => Action::RequestTabParams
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
    @input.KeyCode::Char(' ') => Action::Send
    @input.KeyCode::Escape => Action::ConfirmQuit
    @input.KeyCode::Char('q') => Action::Quit
    @input.KeyCode::Char('j') => Action::MoveDown
    @input.KeyCode::Char('k') => Action::MoveUp
    @input.KeyCode::Char('h') => Action::Collapse
    @input.KeyCode::Char('l') => Action::Expand
    @input.KeyCode::Char('g') => Action::Home
    @input.KeyCode::Char('G') => Action::End
    @input.KeyCode::Char('?') => Action::ToggleHelp
    @input.KeyCode::Char('P') => Action::ShowPaths
    @input.KeyCode::Char('a') => Action::NewRequest
    @input.KeyCode::Char('d') => Action::DeleteRequest
    @input.KeyCode::Char('i') => Action::Edit
    @input.KeyCode::Char('o') => Action::ImportFile
    @input.KeyCode::Char('v') => Action::EditEnv
    @input.KeyCode::Char('V') => Action::ManageEnvs
    @input.KeyCode::Char('s') => Action::EditSettings
    @input.KeyCode::Char('S') => Action::EditWorkspaceSettings
    @input.KeyCode::Char('1') => Action::FocusList
    @input.KeyCode::Char('2') => Action::FocusDetail
    @input.KeyCode::Char('3') => Action::FocusResponse
    @input.KeyCode::Char('r') => Action::SwitchView
    @input.KeyCode::Char('w') => Action::ToggleWrap
    @input.KeyCode::Char('m') => Action::LoadMoreResponse
    @input.KeyCode::Char('b') => Action::RequestTabBody
    @input.KeyCode::Char('H') => Action::RequestTabHeaders
    @input.KeyCode::Char('A') => Action::RequestTabAuth
    @input.KeyCode::Char('p') => Action::RequestTabParams
    @input.KeyCode::Char('c') => Action::RequestTabCurl
    @input.KeyCode::Char('W') => Action::RequestTabWs
    @input.KeyCode::Char('y') => Action::CopyCurl
    @input.KeyCode::Char('x') => Action::StopStream
    @input.KeyCode::Char('B') => Action::ToggleBuiltinHeaders
    @input.KeyCode::Char('z') => Action::FoldAll
    @input.KeyCode::Char('Z') => Action::UnfoldAll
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
    Action::ShowPaths => {
      state.open_paths_popup()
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
    Action::EditEnv => {
      state.open_env_editor()
      return false
    }
    Action::ManageEnvs => {
      state.open_env_manager()
      return false
    }
    Action::EditSettings => {
      state.open_request_settings_editor()
      return false
    }
    Action::EditWorkspaceSettings => {
      state.open_settings_editor()
      return false
    }
    Action::SwitchView => {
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
    Action::RequestTabBody => {
      state.request_tab = if state.request_tab == Some(RequestTab::Body) {
        None
      } else {
        Some(RequestTab::Body)
      }
      state.request_cursor = 0
      state.request_scroll.to_top()
      return false
    }
    Action::RequestTabHeaders => {
      state.request_tab = if state.request_tab == Some(RequestTab::Headers) {
        None
      } else {
        Some(RequestTab::Headers)
      }
      state.request_cursor = 0
      state.request_scroll.to_top()
      return false
    }
    Action::RequestTabAuth => {
      state.request_tab = if state.request_tab == Some(RequestTab::Auth) {
        None
      } else {
        Some(RequestTab::Auth)
      }
      state.request_cursor = 0
      state.request_scroll.to_top()
      return false
    }
    Action::RequestTabParams => {
      state.request_tab = if state.request_tab == Some(RequestTab::Params) {
        None
      } else {
        Some(RequestTab::Params)
      }
      state.request_cursor = 0
      state.request_scroll.to_top()
      return false
    }
    Action::RequestTabCurl => {
      state.request_tab = if state.request_tab == Some(RequestTab::Curl) {
        None
      } else {
        Some(RequestTab::Curl)
      }
      state.request_cursor = 0
      state.request_scroll.to_top()
      return false
    }
    Action::RequestTabWs => {
      // 只有 ws 请求才有 `ws` 标签
      let is_ws = match state.details {
        Some(details) =>
          match details.request {
            Some(request) => request.is_websocket()
            None => false
          }
        None => false
      }
      if !is_ws {
        state.set_status("no ws request selected", error=true)
        return false
      }
      state.request_tab = if state.request_tab == Some(RequestTab::Ws) {
        None
      } else {
        Some(RequestTab::Ws)
      }
      state.request_cursor = 0
      state.request_scroll.to_top()
      return false
    }
    Action::CopyCurl => {
      state.copy_current_curl()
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
    Action::ToggleBuiltinHeaders => {
      if state.request_tab == Some(RequestTab::Headers) {
        state.toggle_builtin_headers()
      } else {
        state.request_tab = Some(RequestTab::Headers)
        state.show_builtin_headers = true
        state.request_cursor = 0
        state.request_scroll.to_top()
      }
      return false
    }
    Action::StartFilter => {
      state.filter_input = true
      state.focus = Focus::List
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
    Action::FocusList => {
      state.focus_list_pane()
      state.single_view = Tree
      state.ensure_pane_cursor_visible(focus_pane_id(state.focus))
      return false
    }
    Action::FocusDetail => {
      state.focus_detail_pane()
      return false
    }
    Action::FocusResponse => {
      state.focus_response_pane()
      return false
    }
    Action::Send => {
      state.request_send()
      return false
    }
    _ => ()
  }
  if state.focus.canonical() == Focus::Response {
    // 响应焦点：↑↓ 移响应区光标，←→ / Space 折叠响应区 JSON 节点
    let pane = PaneId::Response
    // 手动滚了就解除「跟到流尾」，不再自动跳到最新一条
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
      Action::Toggle => state.toggle_fold_at_cursor()
      Action::ToggleWrap => {
        state.toggle_response_wrap()
        state.set_status(
          if state.response_wrap {
            "response wrap: on"
          } else {
            "response wrap: off (use ←/→ to scroll)"
          },
        )
      }
      Action::LoadMoreResponse =>
        if !state.load_more_response_bytes() {
          state.set_status("already showing full response")
        }
      Action::FoldAll => state.fold_json_all()
      Action::UnfoldAll => state.unfold_json_all()
      _ => ()
    }
    state.ensure_pane_cursor_visible(pane)
    return false
  }
  if state.focus.canonical() == Focus::Request {
    // 请求焦点：↑↓ 逐行读请求内容，←→ 不动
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
      Action::Collapse | Action::Expand | Action::Toggle =>
        if state.request_tab == Some(RequestTab::Headers) {
          match state.request_header_target_at_cursor() {
            Some(RequestHeaderRowTarget::BuiltinToggle) =>
              state.toggle_builtin_headers()
            Some(RequestHeaderRowTarget::BuiltinRow(key)) =>
              state.toggle_builtin_header_by_name(key)
            Some(RequestHeaderRowTarget::CustomRow(idx)) =>
              state.toggle_custom_header_enabled(idx)
            None => ()
          }
        } else if state.request_cursor_has_fold() {
          ignore(state.toggle_request_fold_at_cursor())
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
  // 退出确认：`cancel` 是默认高亮，支持方向键 / Tab 切换，`Enter` 确认当前选中项，`y` 直接退出，`Esc` / 其他键取消
  if state.confirm_quit {
    match event.code {
      @input.KeyCode::Left | @input.KeyCode::Char('h') => {
        state.confirm_quit_yes = false
        return Some(false)
      }
      @input.KeyCode::Right | @input.KeyCode::Char('l') => {
        state.confirm_quit_yes = true
        return Some(false)
      }
      @input.KeyCode::Up | @input.KeyCode::Down | @input.KeyCode::Tab => {
        state.confirm_quit_yes = !state.confirm_quit_yes
        return Some(false)
      }
      @input.KeyCode::Enter => {
        let confirmed = state.confirm_quit_yes
        state.confirm_quit = false
        state.confirm_quit_yes = false
        return Some(confirmed)
      }
      _ => {
        let confirmed = (
            event.code == @input.KeyCode::Char('y') ||
            event.code == @input.KeyCode::Char('q')
          ) &&
          !event.modifiers.ctrl()
        state.confirm_quit = false
        state.confirm_quit_yes = false
        return Some(confirmed)
      }
    }
  }
  // 删除确认：`cancel` 是默认高亮，`Enter` / `Esc` / 任意非 `y` 键取消
  if state.confirm_delete is Some(_) {
    let confirmed = event.code == @input.KeyCode::Char('y') &&
      !event.modifiers.ctrl()
    state.resolve_delete_confirm(confirmed)
    return Some(false)
  }
  // 路径浮层（`P`）：查看完整路径，`←→` 切换显示模式，`Esc` / `P` 关闭
  if state.workspace_paths.show_paths {
    match event.code {
      @input.KeyCode::Escape | @input.KeyCode::Char('P') =>
        state.close_paths_popup()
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
  // 环境管理器（`V`）：在 env 编辑器之前处理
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
          @input.KeyCode::Escape => state.env_manager = None
          @input.KeyCode::Up | @input.KeyCode::Char('k') =>
            if loaded {
              manager.move_by(-1)
            }
          @input.KeyCode::Down | @input.KeyCode::Char('j') =>
            if loaded {
              manager.move_by(1)
            }
          @input.KeyCode::Enter | @input.KeyCode::Char(' ') =>
            state.activate_env_selected()
          @input.KeyCode::Char('e') =>
            if state.env_busy {
              state.set_status_now("env operation in progress")
            } else if loaded {
              match manager.selected_row() {
                EnvRow::Env(name) => state.open_named_env_editor(name)
                EnvRow::MissingEnv(name) =>
                  state.set_status("env \{name} is missing", error=true)
                EnvRow::NoEnv => ()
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
  // env 编辑器
  if state.env_editor is Some(editor) {
    if event.modifiers.ctrl() && event.code == @input.KeyCode::Char('s') {
      state.confirm_env()
      return Some(false)
    }
    match event.code {
      @input.KeyCode::Escape => state.env_editor = None
      @input.KeyCode::Enter => editor.buf.insert('\n')
      @input.KeyCode::Backspace => editor.buf.backspace()
      @input.KeyCode::Delete => editor.buf.delete()
      @input.KeyCode::Left => editor.buf.move_left()
      @input.KeyCode::Right => editor.buf.move_right()
      @input.KeyCode::Home => editor.buf.move_home()
      @input.KeyCode::End => editor.buf.move_end()
      @input.KeyCode::Char(ch) => editor.buf.insert(ch)
      _ => ()
    }
    return Some(false)
  }
  // workspace 设置浮层：`↑↓` / `Tab` 换字段，数值吃数字、布尔 `Space` / `Enter` / `←→`
  // 切换，`Ctrl+S` 保存，`Esc` 取消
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
      @input.KeyCode::Enter => editor.toggle_active()
      @input.KeyCode::Backspace =>
        if !editor.active_is_bool() {
          editor.active_buffer().backspace()
        }
      @input.KeyCode::Delete =>
        if !editor.active_is_bool() {
          editor.active_buffer().delete()
        }
      @input.KeyCode::Left =>
        if editor.active_is_bool() {
          editor.toggle_active()
        } else {
          editor.active_buffer().move_left()
        }
      @input.KeyCode::Right =>
        if editor.active_is_bool() {
          editor.toggle_active()
        } else {
          editor.active_buffer().move_right()
        }
      @input.KeyCode::Home =>
        if !editor.active_is_bool() {
          editor.active_buffer().move_home()
        }
      @input.KeyCode::End =>
        if !editor.active_is_bool() {
          editor.active_buffer().move_end()
        }
      @input.KeyCode::Char(ch) =>
        if editor.active_is_bool() {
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
          Some(editor) => state.commit_editor(editor)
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
          Some(editor) => editor.toggle_tab(RequestTab::Body)
          None => ()
        }
        return Some(false)
      }
      @input.KeyCode::Char('h') => {
        match state.editor {
          Some(editor) => editor.toggle_tab(RequestTab::Headers)
          None => ()
        }
        return Some(false)
      }
      @input.KeyCode::Char('t') => {
        match state.editor {
          Some(editor) => editor.toggle_tab(RequestTab::Auth)
          None => ()
        }
        return Some(false)
      }
      @input.KeyCode::Char('q') => {
        match state.editor {
          Some(editor) => editor.toggle_tab(RequestTab::Params)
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
              | EditField::HeaderValue => editor.remove_current_header()
              EditField::ParamKey | EditField::ParamValue =>
                editor.remove_current_param()
              EditField::FormKey | EditField::FormKind | EditField::FormValue =>
                editor.remove_current_form_row()
              EditField::WsPreset => editor.remove_current_ws_preset()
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
            if editor.active != EditField::Tab && !editor.active.is_select() {
              editor.active_buffer().move_home()
            }
          None => ()
        }
        return Some(false)
      }
      @input.KeyCode::Char('e') => {
        match state.editor {
          Some(editor) =>
            if editor.active != EditField::Tab && !editor.active.is_select() {
              editor.active_buffer().move_end()
            }
          None => ()
        }
        return Some(false)
      }
      @input.KeyCode::Char('u') => {
        match state.editor {
          Some(editor) =>
            if editor.active != EditField::Tab && !editor.active.is_select() {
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
            if editor.active != EditField::Tab && !editor.active.is_select() {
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
            if editor.active != EditField::Tab && !editor.active.is_select() {
              editor.active_buffer().delete_word_backward()
              sync_editor_url_params(editor)
            }
          None => ()
        }
        return Some(false)
      }
      @input.KeyCode::Char('p') => {
        match state.editor {
          Some(editor) =>
            if editor.active == EditField::Url {
              editor.toggle_url_scheme()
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
        @input.KeyCode::Escape => state.commit_editor(editor)
        @input.KeyCode::Tab =>
          if event.modifiers.shift() {
            editor.prev_field()
          } else {
            editor.next_field()
          }
        // ↑↓ 在标签行 / 请求行 / header 行之间上下移动；body 里上下移动光标行
        @input.KeyCode::Up => editor_move_up(editor)
        @input.KeyCode::Down => editor_move_down(editor)
        // Enter：标签行聚焦时切换当前标签；请求行聚焦时移到标签行；
        // headers k/v 表中新增一条空 header；body 里换行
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
            | EditField::SettingMaxBody => editor_move_down(editor)
            EditField::Name => editor.active = EditField::Method
            EditField::Url => editor.active = EditField::Tab
            EditField::HeaderKey | EditField::HeaderValue => editor.add_header()
            EditField::ParamKey | EditField::ParamValue => editor.add_param()
            EditField::FormKey => editor.add_form_row()
            EditField::FormValue =>
              if editor.can_pick_file() {
                state.open_file_picker()
              } else {
                editor.add_form_row()
              }
            EditField::Body => editor.body.insert('\n')
            EditField::GraphQLQuery => editor.graphql_query.insert('\n')
            EditField::GraphQLVariables => editor.graphql_variables.insert('\n')
            EditField::BodyTree => ignore(editor.tree_activate())
            EditField::BodyFile => state.open_file_picker()
            EditField::AuthField1 | EditField::AuthField2 =>
              editor_move_down(editor)
            EditField::WsMessage => editor.ws_message.insert('\n')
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
        @input.KeyCode::Backspace => {
          editor.active_buffer().backspace()
          sync_editor_url_params(editor)
        }
        @input.KeyCode::Delete => {
          editor.active_buffer().delete()
          sync_editor_url_params(editor)
        }
        @input.KeyCode::Home => editor.active_buffer().move_home()
        @input.KeyCode::End => editor.active_buffer().move_end()
        @input.KeyCode::Char(ch) =>
          if editor.active == EditField::Method {
            if !editor.append_verb_char(ch) {
              state.set_status(
                "invalid method: 只能 tchar 字符且 ≤32 位",
                error=true,
              )
            }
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
              editor.active_buffer().insert(ch)
              sync_editor_url_params(editor)
            }
          }
        _ => ()
      }
      Some(false)
    }
    None =>
      if state.filter_input {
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
    EditField::HeaderCheck | EditField::HeaderKey | EditField::HeaderValue =>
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
      }
    }
    EditField::BuiltinItem =>
      if editor.builtin_index < editor.builtin_header_count() - 1 {
        editor.builtin_index = editor.builtin_index + 1
      } else if !editor.headers.is_empty() {
        editor.header_index = 0
        editor.active = EditField::HeaderKey
      }
    EditField::HeaderCheck | EditField::HeaderKey | EditField::HeaderValue =>
      if editor.header_index < editor.headers.length() - 1 {
        editor.header_index = editor.header_index + 1
      }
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
    @input.KeyCode::Escape => state.commit_editor(editor)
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
