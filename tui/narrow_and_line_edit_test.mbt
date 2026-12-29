///|
/// Batch 3: 窄屏单栏焦点流转、全折/全展、行编辑快捷键与 Env 解析边界测试。

///|
async test "single column focus switching with 1/2/3 and esc back to list" {
  let state = test_state()
  state.view.move_to(1)
  state.refresh_details_after_action()
  let layout = Layout::compute(40, 20)
  assert_true(layout.single_column)
  state.view.page_height = max(layout.body_height() - 1, 1)
  state.last_layout = Some(layout)
  state.on_send_done(Some(test_outcome()), None)

  assert_eq(state.focus, Focus::List)
  ignore(apply_action(Action::FocusDetail, state))
  assert_eq(state.focus, Focus::Request)
  ignore(apply_action(Action::FocusResponse, state))
  assert_eq(state.focus, Focus::Response)
  ignore(apply_action(Action::FocusList, state))
  assert_eq(state.focus, Focus::List)

  // 单栏下非树视图按 Esc 先回到树视图，树视图再按 Esc 弹退出确认框，再按 Esc 取消确认
  ignore(apply_action(Action::FocusResponse, state))
  assert_eq(state.focus, Focus::Response)
  assert_false(apply_action(Action::ConfirmQuit, state))
  assert_eq(state.focus, Focus::List)
  assert_false(state.confirm_quit)
  assert_false(apply_action(Action::ConfirmQuit, state))
  assert_true(state.confirm_quit)
  ignore(handle_text_mode(key(@input.KeyCode::Escape), state))
  assert_false(state.confirm_quit)
}

///|
async test "fold_request_all and fold_json_all collapse and unfold JSON bodies" {
  let req = test_state()
  req.view.move_to(1)
  req.refresh_details_after_action()
  let json_body = @utf8.encode(
    "{\"user\":{\"name\":\"alice\",\"roles\":[\"admin\"]}}",
  )
  req.on_send_done(
    Some({
      status: 200,
      reason: "OK",
      headers: [("Content-Type", "application/json")],
      body: json_body,
      body_total: None,
      truncated: false,
      elapsed_ms: 5,
      timeline: [],
    }),
    None,
  )

  let initial_len = req.cached_response_lines().length()
  req.fold_json_all()
  assert_true(req.cached_response_lines().length() < initial_len)
  req.unfold_json_all()
  assert_eq(req.cached_response_lines().length(), initial_len)

  // 请求体 JSON 折叠/展开
  req.fold_request_all()
  let folded_req = req.request_view_lines().length()
  req.unfold_request_all()
  assert_true(req.request_view_lines().length() >= folded_req)
}

///|
async test "editor url line shortcuts Ctrl+P, Ctrl+A, Ctrl+E, Ctrl+W, Ctrl+U, Ctrl+K" {
  let state = test_state()
  state.view.move_to(1)
  state.refresh_details_after_action()
  ignore(apply_action(Action::Edit, state))
  let editor = state.editor.unwrap()
  editor.active = EditField::Url

  // 无协议前缀 → Ctrl+P 补 https://；再按切 http://；再按切回 https://
  editor.url.set_text("example.com/api/v1/users")
  ignore(handle_text_mode(key(@input.KeyCode::Char('p'), ctrl=true), state))
  assert_eq(editor.url.text(), "https://example.com/api/v1/users")
  ignore(handle_text_mode(key(@input.KeyCode::Char('p'), ctrl=true), state))
  assert_eq(editor.url.text(), "http://example.com/api/v1/users")
  ignore(handle_text_mode(key(@input.KeyCode::Char('p'), ctrl=true), state))
  assert_eq(editor.url.text(), "https://example.com/api/v1/users")

  // Ctrl+E 到行尾，Ctrl+W 删掉末尾段 users
  ignore(handle_text_mode(key(@input.KeyCode::Char('e'), ctrl=true), state))
  ignore(handle_text_mode(key(@input.KeyCode::Char('w'), ctrl=true), state))
  assert_eq(editor.url.text(), "https://example.com/api/v1/")

  // Ctrl+A 到行首，右移 8 位后 Ctrl+U 删前段，Ctrl+K 删后段
  ignore(handle_text_mode(key(@input.KeyCode::Char('a'), ctrl=true), state))
  for _i = 0; _i < 8; _i = _i + 1 {
    editor.url.move_right()
  }
  ignore(handle_text_mode(key(@input.KeyCode::Char('u'), ctrl=true), state))
  assert_eq(editor.url.text(), "example.com/api/v1/")
  ignore(handle_text_mode(key(@input.KeyCode::Char('k'), ctrl=true), state))
  assert_eq(editor.url.text(), "")
}

///|
async test "env editor parses quotes, comments, blank lines and formats cleanly" {
  let pairs = parse_env_lines(
    "# comment\n\nAPI_KEY=\"secret=1\"\nEMPTY=\nPLAIN='hello'\n",
  )
  assert_eq(pairs, [("API_KEY", "secret=1"), ("EMPTY", ""), ("PLAIN", "hello")])
  let formatted = format_env_lines(pairs)
  assert_eq(formatted, "API_KEY=secret=1\nEMPTY=\nPLAIN=hello")
  let editor = EnvEditorState::from_variables(test_collection().variables)
  assert_true(editor.buf.text().contains("baseUrl=http://127.0.0.1:8080"))
}
