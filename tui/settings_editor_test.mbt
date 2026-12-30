///|
/// 设置浮层：`s` 打开单请求设置（req 页），`S` 打开 workspace 设置；
/// 换字段 / 数字输入 / 布尔切换 / 非法值不关浮层 / 保存 / 取消。

///|
async test "s maps to EditSettings and S maps to EditWorkspaceSettings" {
  assert_eq(action_of_key(key(@input.KeyCode::Char('s'))), Action::EditSettings)
  assert_eq(
    action_of_key(key(@input.KeyCode::Char('S'))),
    Action::EditWorkspaceSettings,
  )
}

///|
async test "s opens request settings prefilled with request override or workspace limits" {
  let state = AppState::new(
    workspace_collection(),
    start=StartConfig::new(),
    backend=Some(noop_backend),
    limits={
      timeout_ms: 1234,
      connect_timeout_ms: 567,
      max_body_bytes: 4321,
      verify_tls: false,
      follow_redirects: false,
    },
  )
  ignore(apply_action(Action::EditSettings, state))
  let editor = state.settings_editor.unwrap()
  assert_eq(editor.title(), "request settings · /one")
  assert_eq(editor.fields.map(fn(b) { b.text() }), [
    "1234", "567", "4321", "false", "false",
  ])
  assert_eq(editor.active, 0)
  assert_true(state.limits.verify_tls == false)
}

///|
async test "S without a workspace only reports a message" {
  let state = AppState::new(test_collection(), start=StartConfig::new())
  ignore(apply_action(Action::EditWorkspaceSettings, state))
  assert_true(state.settings_editor is None)
  assert_true(state.status.unwrap().contains("no workspace"))
  assert_true(state.status_error)
}

///|
async test "S opens workspace settings and saving updates workspace limits" {
  let state = workspace_state()
  ignore(apply_action(Action::EditWorkspaceSettings, state))
  let editor = state.settings_editor.unwrap()
  assert_eq(editor.title(), "workspace settings")
  editor.fields[0].set_text("2500")
  ignore(handle_text_mode(key(@input.KeyCode::Char('s'), ctrl=true), state))
  assert_true(state.settings_editor is None)
  guard state.pending_effect is Some(Effect::SaveSettings(draft)) else {
    fail("expected SaveSettings effect")
  }
  assert_eq(draft.timeout_ms, 2500)
  assert_eq(state.limits.timeout_ms, 2500)
}

///|
async test "settings overlay: arrows pick a field, digits only, ctrl+s saves" {
  let state = workspace_state()
  ignore(apply_action(Action::EditSettings, state))
  // 默认 30000 / 10000 / 4194304
  let editor = state.settings_editor.unwrap()
  assert_eq(editor.fields[0].text(), "30000")
  // ↓ 到第二行，清空重填连接超时
  ignore(handle_text_mode(key(@input.KeyCode::Down), state))
  assert_eq(editor.active, 1)
  editor.fields[1].set_text("")
  for ch in "2500" {
    ignore(handle_text_mode(key(@input.KeyCode::Char(ch)), state))
  }
  assert_eq(editor.fields[1].text(), "2500")
  // 非数字键（字母）不吃
  for ch in "abc" {
    ignore(handle_text_mode(key(@input.KeyCode::Char(ch)), state))
  }
  assert_eq(editor.fields[1].text(), "2500")
  // ↑ 回第一行，只改末尾一位
  ignore(handle_text_mode(key(@input.KeyCode::Up), state))
  assert_eq(editor.active, 0)
  editor.fields[0].move_end()
  ignore(handle_text_mode(key(@input.KeyCode::Backspace), state))
  ignore(handle_text_mode(key(@input.KeyCode::Char('5')), state))
  assert_eq(editor.fields[0].text(), "30005")
  ignore(handle_text_mode(key(@input.KeyCode::Char('s'), ctrl=true), state))
  assert_true(state.settings_editor is None)
  guard state.pending_effect
    is Some(Effect::SaveRequestSettings(path, id, draft)) else {
    fail("expected SaveRequestSettings effect")
  }
  assert_eq(path, "one")
  assert_eq(id, Some("req-1"))
  assert_eq(draft.timeout_ms, 30005)
  assert_eq(draft.connect_timeout_ms, 2500)
  assert_eq(draft.max_body_bytes, 4194304)
  // 单请求覆盖当次会话内立刻生效，workspace 默认限制不变
  assert_eq(state.limits.timeout_ms, 30_000)
  let req = state.details.unwrap().request.unwrap()
  assert_eq(req.request_settings.timeout_ms, Some(30005))
  assert_eq(req.request_settings.connect_timeout_ms, Some(2500))
}

///|
async test "settings overlay: an invalid value keeps the overlay open" {
  let state = workspace_state()
  ignore(apply_action(Action::EditSettings, state))
  let editor = state.settings_editor.unwrap()
  editor.fields[0].set_text("0")
  ignore(handle_text_mode(key(@input.KeyCode::Char('s'), ctrl=true), state))
  assert_true(state.settings_editor is Some(_))
  assert_true(state.pending_effect is None)
  assert_true(editor.error.unwrap().contains("timeout_ms"))
  assert_eq(state.limits.timeout_ms, 30_000)
  // 空串也不算合法
  editor.fields[0].set_text("")
  ignore(handle_text_mode(key(@input.KeyCode::Char('s'), ctrl=true), state))
  assert_true(state.settings_editor is Some(_))
  // 改对之后错误清掉、能保存
  editor.fields[0].set_text("15")
  ignore(handle_text_mode(key(@input.KeyCode::Char('s'), ctrl=true), state))
  assert_true(state.settings_editor is None)
  guard state.pending_effect is Some(Effect::SaveRequestSettings(_, _, draft)) else {
    fail("expected SaveRequestSettings effect")
  }
  assert_eq(draft.timeout_ms, 15)
  assert_eq(state.limits.timeout_ms, 30_000)
  assert_eq(
    state.details.unwrap().request.unwrap().request_settings.timeout_ms,
    Some(15),
  )
}

///|
async test "settings overlay: esc cancels without touching limits" {
  let state = workspace_state()
  ignore(apply_action(Action::EditSettings, state))
  let editor = state.settings_editor.unwrap()
  editor.fields[2].set_text("8")
  ignore(handle_text_mode(key(@input.KeyCode::Escape), state))
  assert_true(state.settings_editor is None)
  assert_true(state.pending_effect is None)
  assert_eq(state.limits.max_body_bytes, 4 * 1024 * 1024)
}

///|
async test "settings values must be positive Int32" {
  assert_eq(parse_setting_value("30000"), Some(30000))
  assert_eq(parse_setting_value("0"), None)
  assert_eq(parse_setting_value("-5"), None)
  assert_eq(parse_setting_value(""), None)
  assert_eq(parse_setting_value("2147483648"), None)
  assert_eq(parse_setting_value("abc"), None)
}

///|
async test "paste into the settings overlay keeps digits only" {
  let state = workspace_state()
  ignore(apply_action(Action::EditSettings, state))
  let editor = state.settings_editor.unwrap()
  editor.fields[0].set_text("")
  state.handle_paste("12a3\n4")
  assert_eq(editor.fields[0].text(), "1234")
}

///|
async test "settings overlay draws three labelled rows and the hint line" {
  let state = workspace_state()
  ignore(apply_action(Action::EditSettings, state))
  let layout = Layout::compute(80, 24)
  state.last_layout = Some(layout)
  let screen = Screen::new(layout.cols, layout.rows)
  draw(screen, {
    layout,
    view: state.view,
    title: state.title,
    workspace_paths: state.workspace_paths,
    details: state.details,
    response: state.response,
    focus: state.focus,
    request_scroll: state.request_scroll,
    response_scroll: state.response_scroll,
    detail_scroll: state.detail_scroll,
    help_visible: false,
    response_view: state.response_view,
    request_tab: state.request_tab,
    show_builtin_headers: false,
    show_auth_secrets: false,
    folds: state.folds,
    request_cursor: 0,
    response_cursor: 0,
    detail_cursor: 0,
    response_hscroll: 0,
    request_tab_hscroll: 0,
    response_tab_hscroll: 0,
    response_lines: None,
    editor: None,
    filter_input: false,
    status: None,
    status_error: false,
    confirm_delete: None,
    confirm_quit: false,
    confirm_quit_yes: false,
    importer: None,
    file_picker: None,
    env_editor: None,
    env_manager: None,
    env_busy: false,
    settings_editor: state.settings_editor,
  })
  let text = rows_text(screen)
  assert_true(text.contains("request settings · /one"))
  assert_true(text.contains("timeout_ms: 30000"))
  assert_true(text.contains("connect_timeout_ms: 10000"))
  assert_true(text.contains("max_body_bytes: 4194304"))
  assert_true(text.contains("verify_tls: true"))
  assert_true(text.contains("follow_redirects: true"))
  assert_true(text.contains("ctrl+s save"))
}

///|
async test "settings overlay: bool fields toggle with space/enter/arrows and save" {
  let state = workspace_state()
  ignore(apply_action(Action::EditSettings, state))
  let editor = state.settings_editor.unwrap()
  for _ in 0..<3 {
    ignore(handle_text_mode(key(@input.KeyCode::Down), state))
  }
  assert_eq(editor.active, 3)
  assert_true(editor.active_is_bool())
  // Space 切换 verify_tls true -> false
  ignore(handle_text_mode(key(@input.KeyCode::Char(' ')), state))
  assert_eq(editor.fields[3].text(), "false")
  // 数字键在布尔字段上被忽略
  ignore(handle_text_mode(key(@input.KeyCode::Char('9')), state))
  assert_eq(editor.fields[3].text(), "false")
  // ↓ 到 follow_redirects，Enter 切换
  ignore(handle_text_mode(key(@input.KeyCode::Down), state))
  assert_eq(editor.active, 4)
  ignore(handle_text_mode(key(@input.KeyCode::Enter), state))
  assert_eq(editor.fields[4].text(), "false")
  // Left/Right 也能切换，字母 t/f 可直接设值
  ignore(handle_text_mode(key(@input.KeyCode::Left), state))
  assert_eq(editor.fields[4].text(), "true")
  ignore(handle_text_mode(key(@input.KeyCode::Char('f')), state))
  assert_eq(editor.fields[4].text(), "false")
  ignore(handle_text_mode(key(@input.KeyCode::Char('s'), ctrl=true), state))
  assert_true(state.settings_editor is None)
  guard state.pending_effect is Some(Effect::SaveRequestSettings(_, _, draft)) else {
    fail("expected SaveRequestSettings effect")
  }
  assert_true(draft.verify_tls == false)
  assert_true(draft.follow_redirects == false)
  // workspace 默认限制不变，请求自己的覆盖生效
  assert_true(state.limits.verify_tls)
  assert_true(state.limits.follow_redirects)
  let settings = state.details.unwrap().request.unwrap().request_settings
  assert_true(settings.verify_tls == Some(false))
  assert_true(settings.follow_redirects == Some(false))
}

///|
async test "settings overlay: invalid bool keeps overlay open and reports field" {
  let state = workspace_state()
  ignore(apply_action(Action::EditSettings, state))
  let editor = state.settings_editor.unwrap()
  editor.fields[3].set_text("maybe")
  ignore(handle_text_mode(key(@input.KeyCode::Char('s'), ctrl=true), state))
  assert_true(state.settings_editor is Some(_))
  assert_true(state.pending_effect is None)
  assert_true(editor.error.unwrap().contains("verify_tls"))
  assert_true(state.limits.verify_tls)
  editor.fields[3].set_text("false")
  ignore(handle_text_mode(key(@input.KeyCode::Char('s'), ctrl=true), state))
  assert_true(state.settings_editor is None)
  assert_true(
    state.pending_effect is Some(Effect::SaveRequestSettings(_, _, _)),
  )
  assert_true(state.limits.verify_tls)
  assert_true(
    state.details.unwrap().request.unwrap().request_settings.verify_tls
    is Some(false),
  )
}

///|
async test "settings overlay: paste into bool field accepts true/false spellings" {
  let state = workspace_state()
  ignore(apply_action(Action::EditSettings, state))
  let editor = state.settings_editor.unwrap()
  for _ in 0..<3 {
    ignore(handle_text_mode(key(@input.KeyCode::Down), state))
  }
  state.handle_paste("FALSE")
  assert_eq(editor.fields[3].text(), "false")
  state.handle_paste("bogus")
  assert_eq(editor.fields[3].text(), "false")
  state.handle_paste("yes")
  assert_eq(editor.fields[3].text(), "true")
}

///|
async test "req settings tab renders per-request overrides and defaults" {
  let state = workspace_state()
  state.request_settings_by_path.set(
    "one",
    @collection.RequestSettings::empty()
    .with_timeout(1500)
    .with_verify_tls(false)
    .with_follow_redirects(false),
  )
  state.refresh_details()
  let text = request_lines_for(
      state.details.unwrap(),
      tab=Some(RequestTab::Settings),
      max_width=80,
    )
    .map(fn(line) { line.text() })
    .join("\n")
  assert_true(text.contains("timeout_ms: 1500"))
  assert_true(text.contains("verify_tls: false"))
  assert_true(text.contains("follow_redirects: false"))
  assert_true(text.contains("connect_timeout_ms: 10000"))
  assert_true(text.contains("(default)"))
  assert_true(text.contains("edit request settings"))
}

///|
async test "req settings tab i opens request settings overlay" {
  let state = workspace_state()
  state.request_tab = Some(RequestTab::Settings)
  ignore(apply_action(Action::Edit, state))
  assert_true(state.editor is None)
  let editor = state.settings_editor.unwrap()
  assert_eq(editor.title(), "request settings · /one")
  assert_eq(editor.fields[0].text(), "30000")
}

///|
async test "request settings stay per request and do not leak to others" {
  let state = workspace_state()
  ignore(apply_action(Action::EditSettings, state))
  let editor = state.settings_editor.unwrap()
  editor.fields[0].set_text("1111")
  editor.fields[3].set_text("false")
  ignore(handle_text_mode(key(@input.KeyCode::Char('s'), ctrl=true), state))
  guard state.pending_effect
    is Some(Effect::SaveRequestSettings("one", Some("req-1"), _)) else {
    fail("expected SaveRequestSettings for req-1")
  }
  // 切到另一条请求：没有覆盖，回落到 workspace 默认
  state.view.move_to(1)
  state.refresh_details()
  let other = state.details.unwrap()
  assert_eq(other.path, "two")
  assert_true(other.request.unwrap().request_settings.is_empty())
  ignore(apply_action(Action::EditSettings, state))
  let other_editor = state.settings_editor.unwrap()
  assert_eq(other_editor.title(), "request settings · /two")
  assert_eq(other_editor.fields[0].text(), "30000")
  assert_eq(other_editor.fields[3].text(), "true")
  ignore(handle_text_mode(key(@input.KeyCode::Escape), state))
  // 切回第一条：之前的单请求设置还在
  state.view.move_to(0)
  state.refresh_details()
  let first = state.details.unwrap()
  let settings = first.request.unwrap().request_settings
  assert_eq(settings.timeout_ms, Some(1111))
  assert_eq(settings.verify_tls, Some(false))
}
