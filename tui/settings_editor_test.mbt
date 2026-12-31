///|
/// 设置：`s`（或 req 页 settings 标签下按 `i`）在请求编辑态里**就地**编辑当前请求设置；
/// `S` 打开 workspace 默认设置浮层；换字段 / 数字输入 / 布尔切换 / 非法值不关表单 / 保存。

///|
async test "s maps to EditWorkspaceSettings" {
  assert_eq(action_of_key(key(Char('s'))), EditWorkspaceSettings)
}

///|
async test "open_request_settings_editor enters inline request settings editor prefilled with workspace limits" {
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
  state.open_request_settings_editor()
  assert_true(state.settings_editor is None)
  let editor = state.editor.unwrap()
  assert_eq(editor.tab, Some(Settings))
  assert_eq(editor.active, SettingTimeout)
  assert_eq(editor.settings_timeout.text(), "1234")
  assert_eq(editor.settings_connect_timeout.text(), "567")
  assert_eq(editor.settings_max_body.text(), "4321")
  assert_false(editor.settings_verify_tls)
  assert_false(editor.settings_follow_redirects)
  assert_false(state.limits.verify_tls)
}

///|
async test "inline settings stays closed when no request is selected" {
  let state = AppState::new(test_collection(), start=StartConfig::new())
  state.view.move_to(0)
  state.refresh_details()
  state.open_request_settings_editor()
  assert_true(state.editor is None)
  assert_true(state.status.unwrap().contains("select a request"))
  assert_true(state.status_error)
}

///|
async test "s without a workspace only reports a message" {
  let state = AppState::new(test_collection(), start=StartConfig::new())
  ignore(apply_action(EditWorkspaceSettings, state))
  assert_true(state.settings_editor is None)
  assert_true(state.status.unwrap().contains("no workspace"))
  assert_true(state.status_error)
}

///|
async test "s opens workspace settings and saving updates workspace limits" {
  let state = workspace_state()
  ignore(apply_action(EditWorkspaceSettings, state))
  let editor = state.settings_editor.unwrap()
  assert_eq(editor.title(), "Workspace Settings")
  editor.fields[0].set_text("2500")
  ignore(handle_text_mode(key(Char('s'), ctrl=true), state))
  assert_true(state.settings_editor is None)
  guard state.pending_effect is Some(SaveSettings(draft)) else {
    fail("expected SaveSettings effect")
  }
  assert_eq(draft.timeout_ms, 2500)
  assert_eq(state.limits.timeout_ms, 2500)
}

///|
async test "inline settings: arrows pick a field, digits only, Ctrl+s saves and stays in editor" {
  let state = workspace_state()
  state.open_request_settings_editor()
  let editor = state.editor.unwrap()
  assert_eq(editor.settings_timeout.text(), "30000")
  ignore(handle_text_mode(key(Down), state))
  assert_eq(editor.active, SettingConnectTimeout)
  editor.settings_connect_timeout.set_text("")
  for ch in "2500" {
    ignore(handle_text_mode(key(Char(ch)), state))
  }
  assert_eq(editor.settings_connect_timeout.text(), "2500")
  for ch in "abc" {
    ignore(handle_text_mode(key(Char(ch)), state))
  }
  assert_eq(editor.settings_connect_timeout.text(), "2500")
  ignore(handle_text_mode(key(Up), state))
  assert_eq(editor.active, SettingTimeout)
  editor.settings_timeout.move_end()
  ignore(handle_text_mode(key(Backspace), state))
  ignore(handle_text_mode(key(Char('5')), state))
  assert_eq(editor.settings_timeout.text(), "30005")
  ignore(handle_text_mode(key(Char('s'), ctrl=true), state))
  assert_true(state.editor is Some(_))
  assert_false(editor.is_dirty())
  guard state.pending_effect is Some(SaveRequest(draft)) else {
    fail("expected SaveRequest effect")
  }
  assert_eq(draft.id, Some("req-1"))
  assert_eq(draft.request_settings.timeout_ms, Some(30005))
  assert_eq(draft.request_settings.connect_timeout_ms, Some(2500))
  assert_eq(draft.request_settings.max_body_bytes, None)
  assert_eq(draft.request_settings.verify_tls, None)
  assert_eq(draft.request_settings.follow_redirects, None)
  assert_eq(state.limits.timeout_ms, 30_000)
  let req = state.details.unwrap().request.unwrap()
  assert_eq(req.request_settings.timeout_ms, Some(30005))
  assert_eq(req.request_settings.connect_timeout_ms, Some(2500))
  assert_eq(req.request_settings.max_body_bytes, None)
}

///|
async test "inline settings: an invalid value keeps the editor open" {
  let state = workspace_state()
  state.open_request_settings_editor()
  let editor = state.editor.unwrap()
  editor.settings_timeout.set_text("0")
  ignore(handle_text_mode(key(Char('s'), ctrl=true), state))
  assert_true(state.editor is Some(_))
  assert_true(state.pending_effect is None)
  assert_eq(editor.tab, Some(Settings))
  assert_eq(editor.active, SettingTimeout)
  assert_true(state.status.unwrap().contains("timeout_ms"))
  assert_true(state.status_error)
  assert_eq(state.limits.timeout_ms, 30_000)
  editor.settings_timeout.set_text("")
  ignore(handle_text_mode(key(Char('s'), ctrl=true), state))
  assert_true(state.editor is Some(_))
  assert_true(state.status.unwrap().contains("timeout_ms"))
  editor.settings_timeout.set_text("15")
  ignore(handle_text_mode(key(Char('s'), ctrl=true), state))
  assert_true(state.editor is Some(_))
  guard state.pending_effect is Some(SaveRequest(draft)) else {
    fail("expected SaveRequest effect")
  }
  assert_eq(draft.request_settings.timeout_ms, Some(15))
  assert_eq(state.limits.timeout_ms, 30_000)
  assert_eq(
    state.details.unwrap().request.unwrap().request_settings.timeout_ms,
    Some(15),
  )
}

///|
async test "inline settings: esc clean exits, dirty esc prompts Unsaved Changes" {
  let state = workspace_state()
  state.open_request_settings_editor()
  ignore(handle_text_mode(key(Escape), state))
  assert_true(state.editor is None)
  assert_true(state.pending_effect is None)
  assert_eq(state.limits.max_body_bytes, 4 * 1024 * 1024)
  state.open_request_settings_editor()
  let editor = state.editor.unwrap()
  editor.settings_max_body.set_text("8")
  ignore(handle_text_mode(key(Escape), state))
  assert_true(state.confirm_unsaved is Some(_))
  ignore(handle_text_mode(key(Char('s')), state))
  assert_true(state.editor is None)
  guard state.pending_effect is Some(SaveRequest(draft)) else {
    fail("expected SaveRequest effect")
  }
  assert_eq(draft.request_settings.max_body_bytes, Some(8))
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
async test "paste into inline settings keeps digits only and ignores bool fields" {
  let state = workspace_state()
  state.open_request_settings_editor()
  let editor = state.editor.unwrap()
  editor.settings_timeout.set_text("")
  state.handle_paste("12a3\n4")
  assert_eq(editor.settings_timeout.text(), "1234")
  for _ in 0..<3 {
    ignore(handle_text_mode(key(Down), state))
  }
  assert_eq(editor.active, SettingVerifyTls)
  assert_true(editor.settings_verify_tls)
  state.handle_paste("false")
  assert_true(editor.settings_verify_tls)
}

///|
async test "workspace settings overlay draws five labelled rows and the hint line" {
  let state = workspace_state()
  ignore(apply_action(EditWorkspaceSettings, state))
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
    cookie_manager: state.cookie_manager,
    confirm_unsaved: None,
    import_summary: None,
    command_palette: None,
    curl_preview: None,
    history_view: None,
    history_entries: [],
    response_history: None,
    response_stale: false,
    active_env: None,
    active_streams: [],
    response_wrap: true,
    request_wrap: false,
    response_search_input: false,
    response_search_query: "",
    show_welcome: false,
    read_only: false,
    accessible: false,
    theme: Dark,
    spinner_tick: 0,
  })
  let text = rows_text(screen)
  assert_true(text.contains("Workspace Settings"))
  assert_true(text.contains("timeout_ms"))
  assert_true(text.contains("30000"))
  assert_true(text.contains("connect_timeout_ms"))
  assert_true(text.contains("10000"))
  assert_true(text.contains("max_body_bytes"))
  assert_true(text.contains("4194304"))
  assert_true(text.contains("verify_tls"))
  assert_true(text.contains("follow_redirects"))
  assert_true(text.contains("Ctrl+s save"))
}

///|
async test "inline settings tab renders editable rows and the settings tab label" {
  let state = workspace_state()
  state.request_tab = Some(Settings)
  ignore(apply_action(Edit, state))
  let editor = state.editor.unwrap()
  assert_eq(editor.tab, Some(Settings))
  assert_eq(editor.active, SettingTimeout)
  let text = editor_lines(editor, max_width=100)
    .map(fn(line) { line.text() })
    .join("\n")
  assert_true(text.contains("▸ Settings"))
  assert_true(text.contains("timeout_ms: 30000"))
  assert_true(text.contains("connect_timeout_ms: 10000"))
  assert_true(text.contains("max_body_bytes: 4194304"))
  assert_true(text.contains("verify_tls: [true]"))
  assert_true(text.contains("follow_redirects: [true]"))
}

///|
async test "inline settings: bool fields toggle with space/enter/arrows and save" {
  let state = workspace_state()
  state.open_request_settings_editor()
  let editor = state.editor.unwrap()
  for _ in 0..<3 {
    ignore(handle_text_mode(key(Down), state))
  }
  assert_eq(editor.active, SettingVerifyTls)
  assert_true(editor.active.is_bool_setting())
  assert_true(editor.settings_verify_tls)
  // Space 切换 verify_tls true -> false
  ignore(handle_text_mode(key(Char(' ')), state))
  assert_false(editor.settings_verify_tls)
  // 数字键在布尔字段上被忽略
  ignore(handle_text_mode(key(Char('9')), state))
  assert_false(editor.settings_verify_tls)
  // ↓ 到 follow_redirects，Enter 切换
  ignore(handle_text_mode(key(Down), state))
  assert_eq(editor.active, SettingFollowRedirects)
  ignore(handle_text_mode(key(Enter), state))
  assert_false(editor.settings_follow_redirects)
  // Left/Right 也能切换
  ignore(handle_text_mode(key(Left), state))
  assert_true(editor.settings_follow_redirects)
  ignore(handle_text_mode(key(Right), state))
  assert_false(editor.settings_follow_redirects)
  ignore(handle_text_mode(key(Char('s'), ctrl=true), state))
  assert_true(state.editor is Some(_))
  guard state.pending_effect is Some(SaveRequest(draft)) else {
    fail("expected SaveRequest effect")
  }
  assert_eq(draft.request_settings.verify_tls, Some(false))
  assert_eq(draft.request_settings.follow_redirects, Some(false))
  assert_eq(draft.request_settings.timeout_ms, None)
  // workspace 默认限制不变，请求自己的覆盖生效
  assert_true(state.limits.verify_tls)
  assert_true(state.limits.follow_redirects)
  let settings = state.details.unwrap().request.unwrap().request_settings
  assert_eq(settings.verify_tls, Some(false))
  assert_eq(settings.follow_redirects, Some(false))
}

///|
async test "workspace settings overlay: invalid bool keeps overlay open and reports field" {
  let state = workspace_state()
  ignore(apply_action(EditWorkspaceSettings, state))
  let editor = state.settings_editor.unwrap()
  editor.fields[3].set_text("maybe")
  ignore(handle_text_mode(key(Char('s'), ctrl=true), state))
  assert_true(state.settings_editor is Some(_))
  assert_true(state.pending_effect is None)
  assert_true(editor.error.unwrap().contains("verify_tls"))
  assert_true(state.limits.verify_tls)
  editor.fields[3].set_text("false")
  ignore(handle_text_mode(key(Char('s'), ctrl=true), state))
  assert_true(state.settings_editor is None)
  guard state.pending_effect is Some(SaveSettings(draft)) else {
    fail("expected SaveSettings effect")
  }
  assert_false(draft.verify_tls)
  assert_false(state.limits.verify_tls)
}

///|
async test "workspace settings overlay: paste into bool field accepts true/false spellings" {
  let state = workspace_state()
  ignore(apply_action(EditWorkspaceSettings, state))
  let editor = state.settings_editor.unwrap()
  for _ in 0..<3 {
    ignore(handle_text_mode(key(Down), state))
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
  state.open_request_settings_editor()
  let editor = state.editor.unwrap()
  editor.settings_timeout.set_text("1500")
  for _ in 0..<3 {
    ignore(handle_text_mode(key(Down), state))
  }
  ignore(handle_text_mode(key(Char(' ')), state))
  ignore(handle_text_mode(key(Down), state))
  ignore(handle_text_mode(key(Char(' ')), state))
  ignore(handle_text_mode(key(Char('s'), ctrl=true), state))
  assert_true(state.editor is Some(_))
  let text = request_lines_for(
      state.details.unwrap(),
      tab=Some(Settings),
      max_width=80,
    )
    .map(fn(line) { line.text() })
    .join("\n")
  assert_true(text.contains("▸ Settings"))
  assert_true(text.contains("timeout_ms: 1500"))
  assert_true(text.contains("[custom]"))
  assert_true(text.contains("verify_tls: false"))
  assert_true(text.contains("follow_redirects: false"))
  assert_true(text.contains("connect_timeout_ms: 10000"))
  assert_true(text.contains("(inherited)"))
  assert_false(text.contains("edit request settings"))
}

///|
async test "req settings tab inherited fields show effective (env/workspace) limits" {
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
  state.refresh_details()
  let text = request_lines_for(
      state.details.unwrap(),
      tab=Some(Settings),
      max_width=80,
    )
    .map(fn(line) { line.text() })
    .join("\n")
  assert_true(text.contains("timeout_ms: 1234"))
  assert_true(text.contains("connect_timeout_ms: 567"))
  assert_true(text.contains("max_body_bytes: 4321"))
  assert_true(text.contains("verify_tls: false"))
  assert_true(text.contains("follow_redirects: false"))
  assert_true(text.contains("(inherited)"))
}

///|
async test "workspace settings overlay prefills stored defaults, not env overrides" {
  let state = AppState::new(
    workspace_collection(),
    start=StartConfig::new(),
    backend=Some(noop_backend),
    limits={
      timeout_ms: 1234,
      connect_timeout_ms: 567,
      max_body_bytes: 4321,
      verify_tls: false,
      follow_redirects: true,
    },
    workspace_limits=RequestLimits::default(),
    env_settings=@collection.RequestSettings::empty()
      .with_timeout(1234)
      .with_connect_timeout(567)
      .with_max_body_bytes(4321)
      .with_verify_tls(false),
  )
  ignore(apply_action(EditWorkspaceSettings, state))
  let editor = state.settings_editor.unwrap()
  assert_eq(editor.fields[0].text(), "30000")
  assert_eq(editor.fields[3].text(), "true")
  // 保存不改字段不会把环境变量的值写进 workspace；生效限制仍保留环境变量覆盖
  ignore(handle_text_mode(key(Char('s'), ctrl=true), state))
  guard state.pending_effect is Some(SaveSettings(draft)) else {
    fail("expected SaveSettings effect")
  }
  assert_eq(draft.timeout_ms, 30_000)
  assert_true(draft.verify_tls)
  assert_eq(state.limits.timeout_ms, 1234)
  assert_false(state.limits.verify_tls)
}

///|
async test "req settings tab i enters inline settings editor" {
  let state = workspace_state()
  state.request_tab = Some(Settings)
  ignore(apply_action(Edit, state))
  assert_true(state.settings_editor is None)
  let editor = state.editor.unwrap()
  assert_eq(editor.tab, Some(Settings))
  assert_eq(editor.active, SettingTimeout)
  assert_eq(editor.settings_timeout.text(), "30000")
}

///|
async test "request settings stay per request and do not leak to others" {
  let state = workspace_state()
  state.open_request_settings_editor()
  let editor = state.editor.unwrap()
  editor.settings_timeout.set_text("1111")
  for _ in 0..<3 {
    ignore(handle_text_mode(key(Down), state))
  }
  ignore(handle_text_mode(key(Char(' ')), state))
  ignore(handle_text_mode(key(Char('s'), ctrl=true), state))
  assert_true(state.editor is Some(_))
  guard state.pending_effect is Some(SaveRequest(draft)) else {
    fail("expected SaveRequest effect")
  }
  assert_eq(draft.id, Some("req-1"))
  assert_eq(draft.request_settings.timeout_ms, Some(1111))
  assert_eq(draft.request_settings.verify_tls, Some(false))
  state.pending_effect = None
  ignore(handle_text_mode(key(Escape), state))
  // 切到另一条请求：没有覆盖，回落到 workspace 默认
  state.view.move_to(1)
  state.refresh_details()
  let other = state.details.unwrap()
  assert_eq(other.path, "two")
  assert_true(other.request.unwrap().request_settings.is_empty())
  state.open_request_settings_editor()
  let other_editor = state.editor.unwrap()
  assert_eq(other_editor.path, "req-2")
  assert_eq(other_editor.tab, Some(Settings))
  assert_eq(other_editor.settings_timeout.text(), "30000")
  assert_true(other_editor.settings_verify_tls)
  ignore(handle_text_mode(key(Escape), state))
  assert_true(state.editor is None)
  assert_true(state.pending_effect is None)
  // 切回第一条：之前的单请求设置还在
  state.view.move_to(0)
  state.refresh_details()
  let first = state.details.unwrap()
  let settings = first.request.unwrap().request_settings
  assert_eq(settings.timeout_ms, Some(1111))
  assert_eq(settings.verify_tls, Some(false))
  // 重新打开编辑态，settings 标签预填的是该请求的覆盖值
  state.open_request_settings_editor()
  let reopened = state.editor.unwrap()
  assert_eq(reopened.settings_timeout.text(), "1111")
  assert_false(reopened.settings_verify_tls)
  assert_eq(reopened.settings_connect_timeout.text(), "10000")
}

///|
async test "open_editor_on_setting focuses the clicked settings row" {
  let state = workspace_state()
  state.open_editor_on_setting(3)
  let editor = state.editor.unwrap()
  assert_eq(editor.tab, Some(Settings))
  assert_eq(editor.active, SettingVerifyTls)
  state.open_editor_on_setting(4)
  assert_eq(state.editor.unwrap().active, SettingFollowRedirects)
}

///|
async test "confirm_settings rolls back local state when SaveSettings fails" {
  let state = workspace_state()
  state.view.move_to(0)
  state.refresh_details()
  let old_timeout = state.limits.timeout_ms
  let old_ws_timeout = state.workspace_limits.timeout_ms
  let old_mode = state.workspace_paths.mode
  state.open_settings_editor()
  let editor = state.settings_editor.unwrap()
  editor.fields[0].set_text("1234")
  editor.path_mode = Absolute
  state.confirm_settings()
  // 乐观生效
  assert_eq(state.limits.timeout_ms, 1234)
  assert_eq(state.workspace_limits.timeout_ms, 1234)
  assert_eq(state.workspace_paths.mode, Absolute)
  // 后端返回失败 → 全部回滚
  state.apply_effect_outcome(EffectOutcome::failed("conflict"))
  assert_eq(state.limits.timeout_ms, old_timeout)
  assert_eq(state.workspace_limits.timeout_ms, old_ws_timeout)
  assert_eq(state.workspace_paths.mode, old_mode)
  assert_eq(state.details.unwrap().effective_limits.timeout_ms, old_timeout)
  assert_true(state.status_error)
}
