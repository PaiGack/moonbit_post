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
