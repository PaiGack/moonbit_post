// Derived from PaiGack/moonbit_dive tui/keys_test.mbt
// https://github.com/PaiGack/dive/blob/main/tui/keys_test.mbt
// Apache-2.0 (见仓库根 LICENSE / NOTICE)

///|
/// 造一个按键事件（默认 Press）。
fn key(
  code : @input.KeyCode,
  ctrl~ : Bool = false,
  shift~ : Bool = false,
) -> @input.KeyEvent {
  @input.KeyEvent::KeyEvent(
    code,
    modifiers=@input.KeyModifiers::KeyModifiers(ctrl~, shift~),
  )
}

///|
/// 导航键：方向上走、`j/k` 等价、翻页 / 到顶到底。
async test "action_of_key maps navigation keys" {
  assert_eq(action_of_key(key(@input.KeyCode::Up)), Action::MoveUp)
  assert_eq(action_of_key(key(@input.KeyCode::Down)), Action::MoveDown)
  assert_eq(action_of_key(key(@input.KeyCode::Char('j'))), Action::MoveDown)
  assert_eq(action_of_key(key(@input.KeyCode::Char('k'))), Action::MoveUp)
  assert_eq(action_of_key(key(@input.KeyCode::PageDown)), Action::PageDown)
  assert_eq(action_of_key(key(@input.KeyCode::PageUp)), Action::PageUp)
  assert_eq(action_of_key(key(@input.KeyCode::Home)), Action::Home)
  assert_eq(action_of_key(key(@input.KeyCode::Char('g'))), Action::Home)
  assert_eq(action_of_key(key(@input.KeyCode::End)), Action::End)
  assert_eq(action_of_key(key(@input.KeyCode::Char('G'))), Action::End)
}

///|
/// 折叠 / 展开 / 发送 / 焦点 / 退出：`Enter` 与 `Space` 三焦点统一发送。
async test "action_of_key maps fold, send and focus keys" {
  assert_eq(action_of_key(key(@input.KeyCode::Left)), Action::Collapse)
  assert_eq(action_of_key(key(@input.KeyCode::Char('h'))), Action::Collapse)
  assert_eq(action_of_key(key(@input.KeyCode::Right)), Action::Expand)
  assert_eq(action_of_key(key(@input.KeyCode::Char('l'))), Action::Expand)
  assert_eq(action_of_key(key(@input.KeyCode::Char('z'))), Action::FoldAll)
  assert_eq(action_of_key(key(@input.KeyCode::Char('Z'))), Action::UnfoldAll)
  assert_eq(action_of_key(key(@input.KeyCode::Enter)), Action::Send)
  assert_eq(action_of_key(key(@input.KeyCode::Char(' '))), Action::Send)
  assert_eq(action_of_key(key(@input.KeyCode::Tab)), Action::NextFocus)
  assert_eq(
    action_of_key(key(@input.KeyCode::Tab, shift=true)),
    Action::PrevFocus,
  )
  assert_eq(action_of_key(key(@input.KeyCode::Char('?'))), Action::ToggleHelp)
  assert_eq(action_of_key(key(@input.KeyCode::Char('q'))), Action::Quit)
  assert_eq(action_of_key(key(@input.KeyCode::Escape)), Action::ConfirmQuit)
  assert_eq(
    action_of_key(key(@input.KeyCode::Char('c'), ctrl=true)),
    Action::Quit,
  )
  assert_eq(
    action_of_key(key(@input.KeyCode::Char(' '), ctrl=true)),
    Action::ToggleCollapseAll,
  )
  assert_eq(
    action_of_key(key(@input.KeyCode::Char('b'), ctrl=true)),
    Action::RequestTabBody,
  )
  assert_eq(
    action_of_key(key(@input.KeyCode::Char('h'), ctrl=true)),
    Action::RequestTabHeaders,
  )
  assert_eq(
    action_of_key(key(@input.KeyCode::Char('q'), ctrl=true)),
    Action::RequestTabParams,
  )
  assert_eq(
    action_of_key(key(@input.KeyCode::Char('p'))),
    Action::RequestTabParams,
  )
}

///|
/// 松开（Release）不重复触发；没绑定的键给 None。
async test "action_of_key ignores releases and unbound keys" {
  let release = @input.KeyEvent::KeyEvent(
    @input.KeyCode::Char('q'),
    kind=@input.KeyEventKind::Release,
  )
  assert_eq(action_of_key(release), Action::None)
  assert_eq(action_of_key(key(@input.KeyCode::F5)), Action::None)
}

///|
/// 帮助浮层开着时：`?` / `Esc` 关浮层，`Esc` 只关浮层不退出。
async test "help overlay closes on escape and toggle only" {
  let state = test_state()
  assert_false(apply_action(Action::ToggleHelp, state))
  assert_true(state.help_visible)
  assert_false(apply_action(Action::Quit, state))
  assert_false(state.help_visible)
}

///|
/// 浮层开着时按别的键：先关浮层，这一下照常生效——不能静默吃掉。
async test "keys other than escape also close the help overlay" {
  let state = test_state()
  assert_false(apply_action(Action::ToggleHelp, state))
  assert_true(state.help_visible)
  let before = state.view.cursor
  assert_false(apply_action(Action::MoveDown, state))
  assert_false(state.help_visible)
  assert_eq(state.view.cursor, before + 1)
  let ws = workspace_state()
  assert_false(apply_action(Action::ToggleHelp, ws))
  assert_true(ws.help_visible)
  assert_false(apply_action(Action::ImportFile, ws))
  assert_false(ws.help_visible)
  assert_true(ws.importer is Some(_))
}

///|
/// 数字键直达面板：`1` 请求树、`2` 请求区、`3` 响应区。
async test "action_of_key maps digit keys to panel focus" {
  assert_eq(action_of_key(key(@input.KeyCode::Char('1'))), Action::FocusList)
  assert_eq(action_of_key(key(@input.KeyCode::Char('2'))), Action::FocusDetail)
  assert_eq(
    action_of_key(key(@input.KeyCode::Char('3'))),
    Action::FocusResponse,
  )
  assert_eq(
    action_of_key(key(@input.KeyCode::Char('2'), ctrl=true)),
    Action::None,
  )
}

///|
/// `2` 从请求树切到请求区：树上光标不动，请求区光标保留原位。
async test "2 moves focus from the list to the detail pane" {
  let state = test_state()
  state.view.move_to(1)
  state.refresh_details_after_action()
  let cursor = state.view.cursor
  assert_eq(state.focus, Focus::List)
  assert_false(apply_action(Action::FocusDetail, state))
  assert_eq(state.focus, Focus::Request)
  assert_eq(state.view.cursor, cursor)
  assert_eq(state.request_cursor, 0)
  assert_true(state.status is None)
}

///|
/// 请求区焦点下按 `2` 是空操作：不重置光标、不重置滚动。
async test "2 in the detail pane is idempotent" {
  let state = test_state()
  ignore(apply_action(Action::FocusDetail, state))
  state.request_scroll.window = 4
  state.request_scroll.set_content(40)
  ignore(apply_action(Action::MoveDown, state))
  ignore(apply_action(Action::MoveDown, state))
  let cursor = state.request_cursor
  let offset = state.request_scroll.offset
  assert_false(apply_action(Action::FocusDetail, state))
  assert_eq(state.focus, Focus::Request)
  assert_eq(state.request_cursor, cursor)
  assert_eq(state.request_scroll.offset, offset)
}

///|
/// `1` 从右栏回请求树，树上光标不变。
async test "1 moves focus back to the request tree" {
  let state = test_state()
  state.view.move_to(1)
  state.refresh_details_after_action()
  ignore(apply_action(Action::FocusDetail, state))
  ignore(apply_action(Action::MoveDown, state))
  let cursor = state.view.cursor
  assert_false(apply_action(Action::FocusList, state))
  assert_eq(state.focus, Focus::List)
  assert_eq(state.view.cursor, cursor)
  assert_false(apply_action(Action::FocusList, state))
  assert_eq(state.focus, Focus::List)
}

///|
/// 帮助浮层开着时按 `2`：先关浮层，再切焦点（沿「不吞键」口径）。
async test "2 closes the help overlay and then focuses the detail pane" {
  let state = test_state()
  state.view.move_to(1)
  state.refresh_details_after_action()
  ignore(apply_action(Action::ToggleHelp, state))
  assert_true(state.help_visible)
  assert_false(apply_action(Action::FocusDetail, state))
  assert_false(state.help_visible)
  assert_eq(state.focus, Focus::Request)
}

///|
/// 单栏（右栏退化）按 `2` / `3`：切到请求 / 全屏响应三视图，不再只报红字。
async test "single column digit keys switch three views" {
  let state = test_state()
  state.view.move_to(1)
  state.refresh_details_after_action()
  state.last_layout = Some(Layout::compute(40, 20))
  assert_true(state.last_layout.unwrap().single_column)
  assert_false(apply_action(Action::FocusDetail, state))
  assert_eq(state.focus, Focus::Request)
  assert_eq(state.single_view, Request)
  assert_true(state.status is None)
  assert_false(apply_action(Action::FocusResponse, state))
  assert_eq(state.focus, Focus::Response)
  assert_eq(state.single_view, Response)
  assert_false(apply_action(Action::FocusList, state))
  assert_eq(state.focus, Focus::List)
  assert_eq(state.single_view, Tree)
}

///|
/// 模态态里 `1` / `2` 是普通输入字符：编辑器里插进文本，不切焦点。
async test "digit keys are plain input inside the editor" {
  let state = workspace_state()
  state.view.move_to(0)
  state.refresh_details_after_action()
  ignore(apply_action(Action::Edit, state))
  assert_true(state.editor is Some(_))
  let editor = state.editor.unwrap()
  ignore(handle_text_mode(key(@input.KeyCode::Char('2')), state))
  assert_true(editor.active_buffer().text().contains("2"))
  assert_eq(state.focus, Focus::List)
}

///|
/// 三焦点 `Enter` / `Space` 统一发送（发送当前选中的请求）。
async test "enter and space send from all three focus panes" {
  for focus in [Focus::List, Focus::Request, Focus::Response] {
    let state = test_state()
    state.view.move_to(1)
    state.refresh_details_after_action()
    state.focus = focus
    ignore(apply_action(Action::Send, state))
    assert_eq(state.response, ResponseState::Sending)
    let request = state.pending_request().unwrap()
    assert_eq(request.url, "http://127.0.0.1:8080/auth/login")
  }
}

///|
/// `Esc` 层级化：有浮层 / 过滤 / 编辑 / 确认框时只退最内层，不退出程序。
async test "esc unwinds one layer at a time" {
  let state = workspace_state()
  // 删除确认
  ignore(apply_action(Action::DeleteRequest, state))
  assert_true(state.confirm_delete is Some(_))
  assert_eq(handle_text_mode(key(@input.KeyCode::Escape), state), Some(false))
  assert_true(state.confirm_delete is None)
  // 过滤
  ignore(apply_action(Action::StartFilter, state))
  ignore(handle_text_mode(key(@input.KeyCode::Escape), state))
  assert_false(state.filter_input)
  // 编辑
  ignore(apply_action(Action::Edit, state))
  assert_true(state.editor is Some(_))
  ignore(handle_text_mode(key(@input.KeyCode::Escape), state))
  assert_true(state.editor is None)
  // 帮助浮层
  ignore(apply_action(Action::ToggleHelp, state))
  assert_false(apply_action(Action::ConfirmQuit, state))
  assert_false(state.help_visible)
  assert_false(state.confirm_quit)
  // 栈空按 Esc 弹退出确认；默认选中 cancel，支持方向键/Tab 切换，Enter 执行选中项，y 直接退出
  assert_false(apply_action(Action::ConfirmQuit, state))
  assert_true(state.confirm_quit)
  assert_false(state.confirm_quit_yes)
  assert_eq(handle_text_mode(key(@input.KeyCode::Right), state), Some(false))
  assert_true(state.confirm_quit)
  assert_true(state.confirm_quit_yes)
  assert_eq(handle_text_mode(key(@input.KeyCode::Left), state), Some(false))
  assert_false(state.confirm_quit_yes)
  // 默认 cancel 时按 Enter 取消
  assert_eq(handle_text_mode(key(@input.KeyCode::Enter), state), Some(false))
  assert_false(state.confirm_quit)
  // 切到 quit 后按 Enter 退出
  assert_false(apply_action(Action::ConfirmQuit, state))
  assert_eq(handle_text_mode(key(@input.KeyCode::Down), state), Some(false))
  assert_true(state.confirm_quit_yes)
  assert_eq(handle_text_mode(key(@input.KeyCode::Enter), state), Some(true))
  assert_false(state.confirm_quit)
  assert_false(state.confirm_quit_yes)
  // 按 Esc 取消，按 y 或 q 直接退出
  assert_false(apply_action(Action::ConfirmQuit, state))
  assert_eq(handle_text_mode(key(@input.KeyCode::Escape), state), Some(false))
  assert_false(state.confirm_quit)
  assert_false(apply_action(Action::ConfirmQuit, state))
  assert_eq(handle_text_mode(key(@input.KeyCode::Char('y')), state), Some(true))
  assert_false(state.confirm_quit)
  assert_false(apply_action(Action::ConfirmQuit, state))
  assert_eq(handle_text_mode(key(@input.KeyCode::Char('q')), state), Some(true))
  assert_false(state.confirm_quit)
  // q / Ctrl+C 直接退出
  assert_true(apply_action(Action::Quit, state))
}

///|
/// 响应区行光标只落在正文行内，不能穿透到最后一行之后。
async test "response cursor clamps to the last body line" {
  let state = test_state()
  state.view.move_to(1)
  state.refresh_details_after_action()
  state.on_send_done(Some(test_outcome()), None)
  ignore(apply_action(Action::FocusResponse, state))
  let body_len = state.pane_content_length(PaneId::Response)
  assert_true(body_len > 0)
  for _ in 0..<(body_len + 10) {
    ignore(apply_action(Action::MoveDown, state))
  }
  assert_eq(state.response_cursor, body_len - 1)
  ignore(apply_action(Action::Home, state))
  assert_eq(state.response_cursor, 0)
  ignore(apply_action(Action::End, state))
  assert_eq(state.response_cursor, body_len - 1)
}

///|
/// `B` 与请求区切换行 `←→` 均可查看/隐藏内置请求头，默认隐藏且切换请求后重置隐藏。
async test "B key and cursor toggle builtin headers in browse mode" {
  let state = test_state()
  state.view.move_to(1)
  state.refresh_details_after_action()
  assert_false(state.show_builtin_headers)
  // `B` 直接切到 headers 并展开内置请求头
  assert_eq(
    action_of_key(key(@input.KeyCode::Char('B'))),
    Action::ToggleBuiltinHeaders,
  )
  ignore(apply_action(Action::ToggleBuiltinHeaders, state))
  assert_eq(state.request_tab, Some(RequestTab::Headers))
  assert_true(state.show_builtin_headers)
  // 再按 `B` 隐藏内置请求头
  ignore(apply_action(Action::ToggleBuiltinHeaders, state))
  assert_false(state.show_builtin_headers)
  // 焦点在请求区且光标落在第 0 行 `[+ builtin (7)]` 时，`←`/`→` 可展开与收起
  ignore(apply_action(Action::FocusDetail, state))
  assert_true(state.request_cursor_is_builtin_toggle())
  ignore(apply_action(Action::Expand, state))
  assert_true(state.show_builtin_headers)
  ignore(apply_action(Action::Collapse, state))
  assert_false(state.show_builtin_headers)
  // 切到另一条请求时默认重新隐藏内置请求头
  ignore(apply_action(Action::ToggleBuiltinHeaders, state))
  assert_true(state.show_builtin_headers)
  state.view.move_to(3)
  state.refresh_details_after_action()
  assert_false(state.show_builtin_headers)
}
