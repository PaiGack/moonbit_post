///|
/// Response 标签行右上角的 `wrap:on` / `wrap:off` 徽标可点击切换。
async test "response wrap badge is clickable" {
  let state = wrap_state()
  let layout = state.last_layout.unwrap()
  let resp = layout.pane(Response).unwrap()
  let resp_row = layout.response_inner_origin().1 + 1
  let resp_col = resp.inner_left() + resp.inner_width() - 1
  assert_true(state.response_wrap)
  ignore(handle_mouse(mouse_event(Press(Left), resp_row, resp_col), state))
  assert_false(state.response_wrap)
  ignore(handle_mouse(mouse_event(Press(Left), resp_row, resp_col), state))
  assert_true(state.response_wrap)
}

///|
/// 按 `w` 按焦点走：Response 焦点折响应区，Request 焦点折请求区。
async test "w toggles wrap for the focused pane" {
  let state = wrap_state()
  state.focus_response_pane()
  ignore(apply_action(ToggleWrap, state))
  assert_false(state.response_wrap)
  assert_false(state.request_wrap)
  state.focus_detail_pane()
  ignore(apply_action(ToggleWrap, state))
  assert_true(state.request_wrap)
  assert_false(state.response_wrap)
  assert_true(state.status.unwrap().contains("request wrap: on"))
}

///|
/// 请求区开启折行后：内容行按宽度折行，固定头部（请求行 + 标签行）不折。
async test "request wrap folds long request content lines only" {
  let details = wrap_details()
  let plain = request_lines_for(
    details,
    tab=Some(Headers),
    max_width=40,
    show_builtin=true,
  )
  let wrapped = request_lines_for(
    details,
    tab=Some(Headers),
    max_width=40,
    show_builtin=true,
    wrap_width=38,
  )
  assert_true(wrapped.length() > plain.length())
  assert_eq(wrapped[0].text(), plain[0].text())
  assert_eq(wrapped[1].text(), plain[1].text())
}

///|
/// 折行徽标列宽与文本：宽面板 `wrap:on` / `wrap:off`，窄面板简写 `w:on` / `w:off`。
async test "wrap badge reserve and label adapt to pane width" {
  assert_eq(wrap_badge_reserve(60), 9)
  assert_eq(wrap_badge_reserve(40), 6)
  assert_eq(wrap_badge_reserve(30), 0)
  assert_eq(wrap_badge_label(true, 60), "wrap:on")
  assert_eq(wrap_badge_label(false, 60), "wrap:off")
  assert_eq(wrap_badge_label(true, 40), "w:on")
  assert_eq(wrap_badge_label(false, 40), "w:off")
}

///|
fn wrap_details() -> DetailSource {
  let raw = @collection.Request::new(
    "POST",
    @collection.Url::make("https://example.com/api/v1/very/long/path/here"),
  ).with_headers([
    @collection.Header::make(
      "X-Very-Long-Header-Name", "aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa",
    ),
  ])
  let scope = @collection.VarScope::from_collection(
    @collection.Collection::new("demo", [], [], Json::object(Map([]))),
  )
  let (request, _) = prepare_request(raw, scope, [])
  {
    name: "long",
    path: "long",
    id: None,
    request: Some(request),
    undefined_vars: [],
    message: None,
    curl_text: None,
    masked_curl_text: None,
    revealed_curl_text: None,
    effective_limits: RequestLimits::default(),
  }
}

///|
fn wrap_state() -> AppState {
  let state = wb_state()
  state.view.move_to(1)
  state.refresh_details_after_action()
  state.last_layout = Some(Layout::compute(80, 24))
  state.on_send_done(Some(wb_outcome()), None)
  state
}

///|
/// 折行徽标：Response / Request 顶边右侧摘要里的 `wrap:on` / `wrap:off` 都能点击切换。
async test "request wrap badge sits on the pane top border" {
  let state = wrap_state()
  let layout = state.last_layout.unwrap()
  let req = layout.pane(Request).unwrap()
  let summary = state.request_summary_text(req.inner_width())
  assert_eq(summary, "wrap:off")
  // 徽标文本从顶边右侧 ` ` + summary + ` ` 里的第 2 列开始
  let badge_col = req.rect.right -
    1 -
    display_width(" " + summary + " ") +
    1 +
    1
  ignore(
    handle_mouse(mouse_event(Press(Left), req.rect.top + 1, badge_col), state),
  )
  assert_true(state.request_wrap)
  assert_true(state.status.unwrap().contains("request wrap: on"))
  // 徽标文本变短（`wrap:on`），按新摘要重新定位再点一次
  let summary2 = state.request_summary_text(req.inner_width())
  let badge_col2 = req.rect.right - 1 - display_width(" " + summary2 + " ") + 2
  ignore(
    handle_mouse(mouse_event(Press(Left), req.rect.top + 1, badge_col2), state),
  )
  assert_false(state.request_wrap)
}

///|
/// 顶边右侧摘要：没有未定义变量时只有徽标；有告警时徽标偏移紧跟 `! N undef · ` 之后。
async test "request pane summary prefixes undefined-variable warning" {
  assert_eq(request_pane_summary(0, true, 60), "wrap:on")
  assert_eq(request_pane_summary(0, false, 60), "wrap:off")
  let with_warn = request_pane_summary(2, true, 60)
  assert_eq(with_warn, "! 2 undef · wrap:on")
  let offset = request_summary_wrap_offset(2)
  assert_eq(
    with_warn[offset:offset + display_width(wrap_badge_label(true, 60))].to_owned(),
    "wrap:on",
  )
}
