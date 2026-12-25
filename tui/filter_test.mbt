///|
/// P3 过滤请求（`/`）与键位补全单测。

///|
/// `/` 进入过滤输入态；输入串只留下命中的行（连带祖先文件夹）。
async test "slash filters the request tree" {
  let state = test_state()
  assert_eq(state.view.visible.length(), 5)
  ignore(apply_action(Action::StartFilter, state))
  assert_true(state.filter_input)
  ignore(handle_text_mode(key(@input.KeyCode::Char('u')), state))
  ignore(handle_text_mode(key(@input.KeyCode::Char('s')), state))
  ignore(handle_text_mode(key(@input.KeyCode::Char('e')), state))
  assert_eq(state.view.query, "use")
  // users 文件夹 + list users
  let names = state.view.visible.map(fn(row) { row.name })
  assert_eq(names, ["users", "list users"])
  // 光标落在首行（users 文件夹）
  assert_eq(state.view.cursor, 0)
}

///|
/// `Enter` 收起输入框但保留过滤；`Esc` 退出并清空。
async test "enter keeps the filter and esc clears it" {
  let state = test_state()
  ignore(apply_action(Action::StartFilter, state))
  ignore(handle_text_mode(key(@input.KeyCode::Char('l')), state))
  ignore(handle_text_mode(key(@input.KeyCode::Char('o')), state))
  ignore(handle_text_mode(key(@input.KeyCode::Char('g')), state))
  ignore(handle_text_mode(key(@input.KeyCode::Enter), state))
  assert_false(state.filter_input)
  assert_eq(state.view.query, "log")
  let names = state.view.visible.map(fn(row) { row.name })
  assert_eq(names, ["auth", "login"])
  // 再按 `/` 继续改，`Esc` 清空
  ignore(apply_action(Action::StartFilter, state))
  ignore(handle_text_mode(key(@input.KeyCode::Escape), state))
  assert_false(state.filter_input)
  assert_eq(state.view.query, "")
  assert_eq(state.view.visible.length(), 5)
}

///|
/// 过滤串能退格；大小写不敏感；方法名 / 路径也能命中。
async test "filter matches method, path and is case-insensitive" {
  let state = test_state()
  state.view.set_query("POST")
  assert_eq(state.view.visible.map(fn(row) { row.name }), ["auth", "login"])
  state.view.set_query("USERS/LIST")
  assert_eq(state.view.visible.map(fn(row) { row.name }), [
    "users", "list users",
  ])
  state.view.append_query("x")
  assert_eq(state.view.query, "USERS/LISTx")
  state.view.backspace_query()
  assert_eq(state.view.query, "USERS/LIST")
  state.view.set_query("")
  assert_eq(state.view.visible.length(), 5)
}

///|
/// 过滤没有命中时列表为空、光标留在 0（不越界）。
async test "filter with no match leaves an empty list" {
  let state = test_state()
  state.view.set_query("zzz-nothing")
  assert_eq(state.view.visible.length(), 0)
  assert_true(state.view.cursor_row() is None)
  state.refresh_details_after_action()
  assert_true(state.details is None)
}

///|
/// `j / k / h / l / i / o / r / a / /` 这些键都进动作表。
async test "key table covers p3 keys" {
  // `i` 进编辑模式（#53），导入挪到 `o`
  assert_eq(action_of_key(key(@input.KeyCode::Char('i'))), Action::Edit)
  assert_eq(action_of_key(key(@input.KeyCode::Char('o'))), Action::ImportFile)
  assert_eq(action_of_key(key(@input.KeyCode::Char('e'))), Action::None)
  assert_eq(action_of_key(key(@input.KeyCode::Char('a'))), Action::NewRequest)
  assert_eq(action_of_key(key(@input.KeyCode::Char('r'))), Action::SwitchView)
  assert_eq(action_of_key(key(@input.KeyCode::Char('/'))), Action::StartFilter)
  assert_eq(action_of_key(key(@input.KeyCode::Char('j'))), Action::MoveDown)
  assert_eq(action_of_key(key(@input.KeyCode::Char('k'))), Action::MoveUp)
  assert_eq(action_of_key(key(@input.KeyCode::Char('h'))), Action::Collapse)
  assert_eq(action_of_key(key(@input.KeyCode::Char('l'))), Action::Expand)
}

///|
/// 过滤后 `Enter` 发的是当前光标那条（过滤改变的是可见集，不改变语义）。
async test "send after filtering uses the selected row" {
  let state = test_state()
  state.view.set_query("health")
  state.refresh_details_after_action()
  assert_eq(state.view.visible.map(fn(row) { row.name }), ["health"])
  ignore(apply_action(Action::Send, state))
  let request = state.pending_request().unwrap()
  assert_eq(request.url, "http://127.0.0.1:8080/health")
  assert_eq(request.http_method, "GET")
}

///|
/// 过滤态下 `q` 是过滤串里的字符，不是退出。
async test "q in filter mode edits the query instead of quitting" {
  let state = test_state()
  ignore(apply_action(Action::StartFilter, state))
  let quit = handle_text_mode(key(@input.KeyCode::Char('q')), state)
  assert_eq(quit, Some(false))
  assert_eq(state.view.query, "q")
  // 过滤输入态下 Ctrl+C 仍退出
  assert_eq(
    handle_text_mode(key(@input.KeyCode::Char('c'), ctrl=true), state),
    Some(true),
  )
}
