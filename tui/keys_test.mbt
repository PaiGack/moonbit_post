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
  KeyEvent(code, modifiers=KeyModifiers(ctrl~, shift~))
}

///|
/// 导航键：方向上走、`j/k` 等价、翻页 / 到顶到底。
async test "action_of_key maps navigation keys" {
  assert_eq(action_of_key(key(Up)), MoveUp)
  assert_eq(action_of_key(key(Down)), MoveDown)
  assert_eq(action_of_key(key(Char('j'))), MoveDown)
  assert_eq(action_of_key(key(Char('k'))), MoveUp)
  assert_eq(action_of_key(key(PageDown)), PageDown)
  assert_eq(action_of_key(key(PageUp)), PageUp)
  assert_eq(action_of_key(key(Home)), Home)
  assert_eq(action_of_key(key(Char('g'))), Home)
  assert_eq(action_of_key(key(End)), End)
  assert_eq(action_of_key(key(Char('G'))), None)
}

///|
/// 折叠 / 展开 / 发送 / 空格 / 焦点 / 退出。
async test "action_of_key maps fold, send and focus keys" {
  assert_eq(action_of_key(key(Left)), Collapse)
  assert_eq(action_of_key(key(Char('h'))), Collapse)
  assert_eq(action_of_key(key(Right)), Expand)
  assert_eq(action_of_key(key(Char('l'))), Expand)
  assert_eq(action_of_key(key(Char('z'))), ToggleCollapseAll)
  assert_eq(action_of_key(key(Char('Z'))), None)
  assert_eq(action_of_key(key(Enter)), Send)
  assert_eq(action_of_key(key(Char(' '))), Toggle)
  assert_eq(action_of_key(key(Tab)), NextFocus)
  assert_eq(action_of_key(key(Tab, shift=true)), PrevFocus)
  assert_eq(action_of_key(key(Char('?'))), ToggleHelp)
  assert_eq(action_of_key(key(Char('q'))), Quit)
  assert_eq(action_of_key(key(Escape)), ConfirmQuit)
  assert_eq(action_of_key(key(Char('c'), ctrl=true)), Quit)
  assert_eq(action_of_key(key(Char(' '), ctrl=true)), ToggleCollapseAll)
  assert_eq(action_of_key(key(Char('['))), PrevTab)
  assert_eq(action_of_key(key(Char(']'))), NextTab)
  assert_eq(action_of_key(key(Char('p'), ctrl=true)), OpenPalette)
  assert_eq(action_of_key(key(Char('r'), ctrl=true)), RetryRequest)
}

///|
/// 松开（Release）不重复触发；没绑定的键给 None。
async test "action_of_key ignores releases and unbound keys" {
  let release = @input.KeyEvent::KeyEvent(Char('q'), kind=Release)
  assert_eq(action_of_key(release), None)
  assert_eq(action_of_key(key(F5)), None)
}

///|
/// 帮助浮层开着时：`?` / `Esc` / `q` 关浮层，且不穿透到全局快捷键。
async test "help overlay closes cleanly without penetrating" {
  let state = test_state()
  assert_false(apply_action(ToggleHelp, state))
  assert_true(state.help_visible)
  assert_eq(handle_text_mode(key(Escape), state), Some(false))
  assert_false(state.help_visible)
}

///|
/// Removed legacy keys (1/2/3, V/S/P/B/W/A/H/p/G/Z) are unbound (Action::None).
async test "legacy uppercase and digit panel keys are unbound" {
  let state = test_state()
  for ch in ['1', '2', '3', 'V', 'S', 'P', 'B', 'W', 'A', 'H', 'p', 'G', 'Z'] {
    assert_eq(action_of_key(key(Char(ch))), None)
  }
  assert_eq(state.focus, List)
}

///|
/// focus_detail_pane 切到请求区，树上光标保留原位。
async test "focus_detail_pane moves focus from the list to the detail pane" {
  let state = test_state()
  state.view.move_to(1)
  state.refresh_details_after_action()
  let cursor = state.view.cursor
  assert_eq(state.focus, List)
  state.focus_detail_pane()
  assert_eq(state.focus, Request)
  assert_eq(state.view.cursor, cursor)
  assert_eq(state.request_cursor, 0)
  assert_true(state.status is None)
}

///|
/// 请求区焦点下重复 focus_detail_pane 保留当前光标与滚动。
async test "focus_detail_pane in the detail pane is idempotent" {
  let state = test_state()
  state.focus_detail_pane()
  state.request_scroll.window = 4
  state.request_scroll.set_content(40)
  ignore(apply_action(MoveDown, state))
  ignore(apply_action(MoveDown, state))
  let cursor = state.request_cursor
  let offset = state.request_scroll.offset
  state.focus_detail_pane()
  assert_eq(state.focus, Request)
  assert_eq(state.request_cursor, cursor)
  assert_eq(state.request_scroll.offset, offset)
}

///|
/// focus_list_pane 从右栏回请求树，树上光标不变。
async test "focus_list_pane moves focus back to the request tree" {
  let state = test_state()
  state.view.move_to(1)
  state.refresh_details_after_action()
  state.focus_detail_pane()
  ignore(apply_action(MoveDown, state))
  let cursor = state.view.cursor
  state.focus_list_pane()
  assert_eq(state.focus, List)
  assert_eq(state.view.cursor, cursor)
  state.focus_list_pane()
  assert_eq(state.focus, List)
}

///|
/// Tab 在左栏/请求/响应三面板间轮转焦点（单栏下同步切换 single_view）。
async test "tab cycles focus across list, request, response in both wide and single column" {
  let state = test_state()
  state.view.move_to(1)
  state.refresh_details_after_action()
  state.last_layout = Some(Layout::compute(40, 20))
  assert_true(state.last_layout.unwrap().single_column)
  assert_false(apply_action(NextFocus, state))
  assert_eq(state.focus, Request)
  assert_eq(state.single_view, Request)
  assert_false(apply_action(NextFocus, state))
  assert_eq(state.focus, Response)
  assert_eq(state.single_view, Response)
  assert_false(apply_action(NextFocus, state))
  assert_eq(state.focus, List)
  assert_eq(state.single_view, Tree)
}

///|
/// 模态态里 `1` / `2` 是普通输入字符：编辑器里插进文本，不切焦点。
async test "digit keys are plain input inside the editor" {
  let state = workspace_state()
  state.view.move_to(0)
  state.refresh_details_after_action()
  ignore(apply_action(Edit, state))
  assert_true(state.editor is Some(_))
  let editor = state.editor.unwrap()
  ignore(handle_text_mode(key(Char('2')), state))
  assert_true(editor.active_buffer().text().contains("2"))
  assert_eq(state.focus, List)
}

///|
/// 三焦点 `Enter` / `Space` 统一发送（发送当前选中的请求）。
async test "enter and space send from all three focus panes" {
  for focus in [Focus::List, Request, Response] {
    let state = test_state()
    state.view.move_to(1)
    state.refresh_details_after_action()
    state.focus = focus
    ignore(apply_action(Send, state))
    assert_eq(state.response, Sending)
    let request = state.pending_request().unwrap()
    assert_eq(request.url, "http://127.0.0.1:8080/auth/login")
  }
}

///|
/// `Esc` 层级化：有浮层 / 过滤 / 编辑 / 确认框时只退最内层，不退出程序。
async test "esc unwinds one layer at a time" {
  let state = workspace_state()
  // 删除确认
  ignore(apply_action(DeleteRequest, state))
  assert_true(state.confirm_delete is Some(_))
  assert_eq(handle_text_mode(key(Escape), state), Some(false))
  assert_true(state.confirm_delete is None)
  // 过滤
  ignore(apply_action(StartFilter, state))
  ignore(handle_text_mode(key(Escape), state))
  assert_false(state.filter_input)
  // 编辑
  ignore(apply_action(Edit, state))
  assert_true(state.editor is Some(_))
  ignore(handle_text_mode(key(Escape), state))
  assert_true(state.editor is None)
  // 帮助浮层
  ignore(apply_action(ToggleHelp, state))
  assert_false(apply_action(ConfirmQuit, state))
  assert_false(state.help_visible)
  assert_false(state.confirm_quit)
  // 栈空按 Esc 弹退出确认；默认选中 cancel，支持方向键/Tab 切换，Enter 执行选中项，y 直接退出
  assert_false(apply_action(ConfirmQuit, state))
  assert_true(state.confirm_quit)
  assert_false(state.confirm_quit_yes)
  assert_eq(handle_text_mode(key(Right), state), Some(false))
  assert_true(state.confirm_quit)
  assert_true(state.confirm_quit_yes)
  assert_eq(handle_text_mode(key(Left), state), Some(false))
  assert_false(state.confirm_quit_yes)
  // 默认 cancel 时按 Enter 取消
  assert_eq(handle_text_mode(key(Enter), state), Some(false))
  assert_false(state.confirm_quit)
  // 切到 quit 后按 Enter 退出
  assert_false(apply_action(ConfirmQuit, state))
  assert_eq(handle_text_mode(key(Down), state), Some(false))
  assert_true(state.confirm_quit_yes)
  assert_eq(handle_text_mode(key(Enter), state), Some(true))
  assert_false(state.confirm_quit)
  assert_false(state.confirm_quit_yes)
  // 按 Esc 取消，按 y 或 q 直接退出
  assert_false(apply_action(ConfirmQuit, state))
  assert_eq(handle_text_mode(key(Escape), state), Some(false))
  assert_false(state.confirm_quit)
  assert_false(apply_action(ConfirmQuit, state))
  assert_eq(handle_text_mode(key(Char('y')), state), Some(true))
  assert_false(state.confirm_quit)
  assert_false(apply_action(ConfirmQuit, state))
  assert_eq(handle_text_mode(key(Char('q')), state), Some(true))
  assert_false(state.confirm_quit)
  // q / Ctrl+C 直接退出
  assert_true(apply_action(Quit, state))
}

///|
/// 响应区行光标只落在正文行内，不能穿透到最后一行之后。
async test "response cursor clamps to the last body line" {
  let state = test_state()
  state.view.move_to(1)
  state.refresh_details_after_action()
  state.on_send_done(Some(test_outcome()), None)
  state.focus_response_pane()
  let body_len = state.pane_content_length(Response)
  assert_true(body_len > 0)
  for _ in 0..<(body_len + 10) {
    ignore(apply_action(MoveDown, state))
  }
  assert_eq(state.response_cursor, body_len - 1)
  ignore(apply_action(Home, state))
  assert_eq(state.response_cursor, 0)
  ignore(apply_action(End, state))
  assert_eq(state.response_cursor, body_len - 1)
}

///|
/// 浏览态 `Headers` 标签光标落在 `builtin` 切换行时，`←`/`→` 可展开与收起内置头，切换请求后重置隐藏。
async test "cursor toggles builtin headers in browse mode and resets on row switch" {
  let state = test_state()
  state.view.move_to(1)
  state.refresh_details_after_action()
  assert_false(state.show_builtin_headers)
  state.request_tab = Some(Headers)
  state.focus_detail_pane()
  assert_true(state.request_cursor_is_builtin_toggle())
  ignore(apply_action(Expand, state))
  assert_true(state.show_builtin_headers)
  ignore(apply_action(Collapse, state))
  assert_false(state.show_builtin_headers)
  // 切到另一条请求时默认重新隐藏内置请求头
  state.show_builtin_headers = true
  state.view.move_to(3)
  state.refresh_details_after_action()
  assert_false(state.show_builtin_headers)
}

///|
/// §8.5 `ctrl+s` 保存并留在编辑态；未保存改动按 `esc` 弹 `UnsavedPrompt`（`s`/`d`/`esc` 闭环）。
async test "Ctrl+s saves and stays in editor while dirty esc opens UnsavedPrompt" {
  let state = test_state()
  state.view.move_to(1)
  state.refresh_details_after_action()
  ignore(apply_action(Edit, state))
  let editor = state.editor.unwrap()
  editor.url.move_end()
  editor.url.insert_text("?stay=1")
  assert_true(editor.is_dirty())
  // ctrl+s 保存但留在编辑态，且清掉脏标志
  ignore(handle_text_mode(key(Char('s'), ctrl=true), state))
  assert_true(state.editor is Some(_))
  assert_false(state.editor.unwrap().is_dirty())
  assert_true(state.details.unwrap().request.unwrap().url.contains("?stay=1"))
  // 再改脏，按 esc 弹 UnsavedPrompt，按 esc 取消弹窗仍保留编辑态，按 d 放弃并退出
  state.editor.unwrap().url.insert_text("&a=2")
  ignore(handle_text_mode(key(Escape), state))
  assert_true(state.confirm_unsaved is Some(_))
  ignore(handle_text_mode(key(Escape), state))
  assert_true(state.confirm_unsaved is None)
  assert_true(state.editor is Some(_))
  ignore(handle_text_mode(key(Escape), state))
  assert_true(state.confirm_unsaved is Some(_))
  ignore(handle_text_mode(key(Char('d')), state))
  assert_true(state.confirm_unsaved is None)
  assert_true(state.editor is None)
}

///|
/// §8.5 `[` / `]` 切换标签、全局 `z` 全折/全展、`c` 打开 cURL 预览、`ctrl+p` 命令面板切主题与无障碍。
async test "tabs brackets, global z fold, curl preview c, and ctrl+p palette work" {
  let state = test_state()
  state.view.move_to(1)
  state.refresh_details_after_action()
  // `[` / `]` 切 Request Tab
  state.focus_detail_pane()
  assert_eq(state.request_tab, Some(Body))
  ignore(apply_action(action_of_key(key(Char(']'))), state))
  assert_eq(state.request_tab, Some(Auth))
  ignore(apply_action(action_of_key(key(Char('['))), state))
  assert_eq(state.request_tab, Some(Body))
  // `z` 全部折叠再按 `z` 全部展开
  state.focus_list_pane()
  assert_false(state.view.collapsed.contains("auth"))
  ignore(apply_action(action_of_key(key(Char('z'))), state))
  assert_true(state.view.collapsed.contains("auth"))
  ignore(apply_action(action_of_key(key(Char('z'))), state))
  assert_false(state.view.collapsed.contains("auth"))
  // `c` 打开 cURL 预览，`m` 切换 secret 遮蔽，`esc` 关闭不穿透
  ignore(apply_action(action_of_key(key(Char('c'))), state))
  assert_true(state.curl_preview is Some(_))
  assert_false(state.curl_preview.unwrap().show_secrets)
  ignore(handle_text_mode(key(Char('m')), state))
  assert_true(state.curl_preview.unwrap().show_secrets)
  ignore(handle_text_mode(key(Escape), state))
  assert_true(state.curl_preview is None)
  // `ctrl+p` 打开命令面板并按回车执行 `Toggle Accessible Cursor`
  ignore(apply_action(action_of_key(key(Char('p'), ctrl=true)), state))
  assert_true(state.command_palette is Some(_))
  state.command_palette.unwrap().query.set_text("Accessible")
  ignore(handle_text_mode(key(Enter), state))
  assert_true(state.command_palette is None)
  assert_true(state.accessible)
}

///|
/// §8.5 Response 处于 Failed 时按 `r` / `ctrl+r` 重试发送。
async test "failed response retries on r and ctrl+r" {
  let state = test_state()
  state.view.move_to(1)
  state.refresh_details_after_action()
  state.on_send_done(None, Some("connect refused"))
  state.focus_response_pane()
  assert_true(state.response is Failed(_))
  ignore(apply_action(action_of_key(key(Char('r'))), state))
  assert_true(state.pending_request() is Some(_))
}

///|
/// 浏览态全局 `Ctrl` 快捷键不被 `handle_text_mode` 吞掉，能落到 `action_of_key`：
/// `Ctrl+P` 命令面板、`Ctrl+H` 历史浮层、`Ctrl+R` 重试、`Ctrl+Space` 全折/全展；
/// 编辑态则仍由 `handle_text_mode` 接管（`Ctrl+H` 切 Headers 标签而非开历史）。
async test "browse mode ctrl shortcuts reach action_of_key" {
  let state = test_state()
  state.view.move_to(1)
  state.refresh_details_after_action()
  assert_true(state.editor is None)

  // Ctrl+P：命令面板
  let palette_ev = key(Char('p'), ctrl=true)
  assert_eq(handle_text_mode(palette_ev, state), None)
  assert_eq(action_of_key(palette_ev), OpenPalette)
  ignore(apply_action(action_of_key(palette_ev), state))
  assert_true(state.command_palette is Some(_))
  ignore(handle_text_mode(key(Escape), state))
  assert_true(state.command_palette is None)

  // Ctrl+H：历史浮层
  let history_ev = key(Char('h'), ctrl=true)
  assert_eq(handle_text_mode(history_ev, state), None)
  assert_eq(action_of_key(history_ev), OpenHistory)
  ignore(apply_action(action_of_key(history_ev), state))
  assert_true(state.history_view is Some(_))
  ignore(handle_text_mode(key(Escape), state))
  assert_true(state.history_view is None)

  // Ctrl+R：重试当前请求
  let retry_ev = key(Char('r'), ctrl=true)
  assert_eq(handle_text_mode(retry_ev, state), None)
  assert_eq(action_of_key(retry_ev), RetryRequest)
  ignore(apply_action(action_of_key(retry_ev), state))
  assert_true(state.pending_request() is Some(_))
  state.pending_send = false

  // Ctrl+Space：全折叠 / 全展开
  let fold_ev = key(Char(' '), ctrl=true)
  assert_eq(handle_text_mode(fold_ev, state), None)
  assert_eq(action_of_key(fold_ev), ToggleCollapseAll)
  ignore(apply_action(action_of_key(fold_ev), state))
  assert_true(state.view.collapsed.contains("auth"))
  ignore(apply_action(action_of_key(fold_ev), state))
  assert_false(state.view.collapsed.contains("auth"))

  // 编辑态对比：Ctrl+H 被文本态吃掉并切 Headers 标签，不开历史浮层
  ignore(apply_action(Edit, state))
  assert_true(state.editor is Some(_))
  assert_eq(handle_text_mode(history_ev, state), Some(false))
  assert_eq(state.editor.unwrap().tab, Some(Headers))
  assert_true(state.history_view is None)
}

///|
/// `Ctrl+W` 收起 Workspace 并把焦点从 List 移到 Request；再次按下展开且焦点不变；
/// `Tab` 回到 List 时也会自动展开。
async test "ctrl+w toggles workspace collapse and tab re-expands" {
  let state = AppState::new(workspace_collection(), start=StartConfig::new())
  assert_eq(state.focus, List)
  assert_false(state.workspace_collapsed)
  let ev = key(Char('w'), ctrl=true)
  assert_eq(handle_text_mode(ev, state), None)
  assert_eq(action_of_key(ev), ToggleWorkspace)
  ignore(apply_action(action_of_key(ev), state))
  assert_true(state.workspace_collapsed)
  assert_eq(state.focus, Request)
  assert_eq(state.status, Some("workspace: collapsed"))
  ignore(apply_action(action_of_key(ev), state))
  assert_false(state.workspace_collapsed)
  assert_eq(state.focus, Request)
  ignore(apply_action(action_of_key(ev), state))
  assert_true(state.workspace_collapsed)
  ignore(apply_action(action_of_key(key(Tab)), state))
  assert_true(state.workspace_collapsed)
  assert_eq(state.focus, Response)
  ignore(apply_action(action_of_key(key(Tab)), state))
  assert_false(state.workspace_collapsed)
  assert_eq(state.focus, List)
}

///|
/// 标准终端下 Ctrl+H 会被解码为 Backspace；浏览态下 Backspace 也应触发 OpenHistory，
/// 而响应搜索输入态的 Ctrl+U 应清空搜索词。
async test "browse backspace opens history and response search ctrl+u clears" {
  let state = AppState::new(workspace_collection(), start=StartConfig::new())
  state.view.move_to(1)
  state.refresh_details_after_action()
  assert_eq(action_of_key(key(Backspace)), OpenHistory)
  ignore(apply_action(action_of_key(key(Backspace)), state))
  assert_true(state.history_view is Some(_))
  ignore(handle_text_mode(key(Escape), state))
  assert_true(state.history_view is None)

  state.focus = Response
  state.response_search_input = true
  ignore(handle_text_mode(key(Char('a')), state))
  assert_eq(state.response_search_query, "a")
  ignore(handle_text_mode(key(Char('u'), ctrl=true), state))
  assert_eq(state.response_search_query, "")
  ignore(handle_text_mode(key(Enter), state))
  assert_false(state.response_search_input)
}
