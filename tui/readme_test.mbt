///|
/// README 里的示例：建状态、走行、折叠、发请求的状态转移。
async test "readme example" {
  let state = AppState::new(test_collection(), start=StartConfig::new())
  // 走行：光标落到 login 那条请求
  state.view.move_down()
  state.refresh_details_after_action()
  assert_eq(state.view.cursor_path_from_visible(), Some("auth/login"))
  assert_eq(state.details.unwrap().name, "login")
  // 折叠：光标回到 auth 文件夹，折叠后 login 不可见
  state.view.move_to(0)
  state.view.toggle()
  assert_true(state.view.collapsed.contains("auth"))
  assert_true(state.view.index_of_path("auth/login") is None)
  // 按 Enter 发请求：状态转成 Sending、待发请求是插值后的那条
  state.view.toggle()
  state.view.move_to(1)
  state.refresh_details_after_action()
  ignore(apply_action(Action::Send, state))
  assert_eq(state.response, ResponseState::Sending)
  let request = state.pending_request().unwrap()
  assert_eq(request.url, "http://127.0.0.1:8080/auth/login")
  assert_eq(request.http_method, "POST")
}

///|
/// README 里的工作区键位：`a` 新建卡在 `SaveRequest` 上、`d` 要确认、`v` 铺出变量。
async test "readme workspace keys" {
  let state = workspace_state()
  // `a` 新建请求 → 编辑器 → 填 name / url → Ctrl+S 挂 SaveRequest
  ignore(apply_action(Action::NewRequest, state))
  let editor = state.editor.unwrap()
  name_into(editor, "smoke")
  editor.url.move_end()
  editor.url.insert_text("127.0.0.1:1/smoke")
  ignore(handle_text_mode(key(@input.KeyCode::Char('s'), ctrl=true), state))
  guard state.pending_effect is Some(Effect::SaveRequest(draft)) else {
    fail("expected SaveRequest effect")
  }
  assert_eq(draft.name, "smoke")
  // `v` 打开结构化 env 管理器
  ignore(apply_action(Action::ManageEnvs, state))
  assert_true(state.env_manager is Some(_))
  ignore(handle_text_mode(key(@input.KeyCode::Escape), state))
  state.open_env_editor()
  let env = state.env_editor.unwrap()
  assert_true(env.buf.text().contains("baseUrl=http://127.0.0.1:8080"))
  ignore(handle_text_mode(key(@input.KeyCode::Escape), state))
  // `d` 要二次确认
  state.view.move_to(0)
  state.refresh_details_after_action()
  ignore(apply_action(Action::DeleteRequest, state))
  assert_eq(state.confirm_delete, Some("req-1"))
}
