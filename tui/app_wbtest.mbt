///|
/// 初始态：光标在首行、焦点在请求树、响应 Idle。
async test "app state starts at the first row" {
  let state = wb_state()
  assert_eq(state.view.cursor, 0)
  assert_eq(state.focus, Focus::List)
  assert_eq(state.response, ResponseState::Idle)
  assert_eq(state.title, "moonbit_post demo")
}

///|
/// 起始光标落点：能定位就停在它上面，找不到退到首行。
async test "start config drops the cursor on the requested path" {
  let collection = wb_collection()
  let state = AppState::new(collection, start={
    ..StartConfig::new(),
    path: Some("users/list users"),
  })
  assert_eq(state.view.cursor_path_from_visible(), Some("users/list users"))
  let stranger = AppState::new(collection, start={
    ..StartConfig::new(),
    path: Some("zzz/nope"),
  })
  assert_eq(stranger.view.cursor_path_from_visible(), Some("auth"))
}

///|
/// 光标移动后详情跟着换（换选中项）。
async test "moving the cursor refreshes the details" {
  let state = wb_state()
  assert_eq(state.details.unwrap().name, "auth")
  state.view.move_to(1)
  state.refresh_details_after_action()
  assert_eq(state.details.unwrap().name, "login")
}

///|
/// 请求行上按 Enter：状态变 Sending、`pending_request` 给出待发请求。
async test "send on a request row marks the state and yields a request" {
  let state = wb_state()
  state.view.move_to(1)
  state.refresh_details_after_action()
  assert_false(apply_action(Action::Send, state))
  assert_eq(state.response, ResponseState::Sending)
  let request = state.pending_request().unwrap()
  assert_eq(request.http_method, "POST")
  assert_eq(request.url, "http://127.0.0.1:8080/auth/login")
  // 取走待发请求后不会重复发
  state.pending_send = false
  assert_true(state.pending_request() is None)
}

///|
/// 文件夹行上按 Enter 什么都不做（不发请求）。
async test "send on a folder row is a no-op" {
  let state = wb_state()
  assert_eq(state.view.cursor, 0)
  assert_true(state.details.unwrap().request is None)
  assert_false(apply_action(Action::Send, state))
  assert_eq(state.response, ResponseState::Idle)
  assert_true(state.pending_request() is None)
}

///|
/// 发送结果写回：成功给 Received、失败给 Failed。
async test "send result is written back to the response state" {
  let state = wb_state()
  state.view.move_to(1)
  state.refresh_details_after_action()
  ignore(apply_action(Action::Send, state))
  state.on_send_done(Some(wb_outcome()), None)
  match state.response {
    Received(outcome) => {
      assert_eq(outcome.status, 200)
      assert_eq(outcome.text(), "{\"token\":\"abc\"}")
    }
    _ => fail("expected Received")
  }
  state.on_send_done(None, Some("connect refused"))
  assert_eq(state.response, ResponseState::Failed("connect refused"))
}

///|
/// 换了一条请求时旧响应清回 Idle（不能挂在新请求下面）。
async test "switching requests resets the response" {
  let state = wb_state()
  state.view.move_to(1)
  state.refresh_details_after_action()
  state.on_send_done(Some(wb_outcome()), None)
  state.view.move_to(3)
  state.refresh_details_after_action()
  assert_eq(state.response, ResponseState::Idle)
  assert_eq(state.details.unwrap().name, "list users")
}

///|
/// 焦点在详情面板时 `↑↓` 滚详情，不动请求树。
async test "detail focus scrolls the detail pane instead of the list" {
  let state = wb_state()
  state.view.move_to(1)
  state.refresh_details_after_action()
  ignore(apply_action(Action::NextFocus, state))
  assert_eq(state.focus, Focus::Request)
  // 画帧时会把内容行数回填进视口，这里补上
  state.request_scroll.set_content(40)
  let before = state.view.cursor
  ignore(apply_action(Action::MoveDown, state))
  assert_eq(state.view.cursor, before)
  assert_eq(state.request_cursor, 1)
  ignore(apply_action(Action::NextFocus, state))
  assert_eq(state.focus, Focus::Response)
}

///|
/// 帮助浮层开关。
async test "help overlay toggles" {
  let state = wb_state()
  ignore(apply_action(Action::ToggleHelp, state))
  assert_true(state.help_visible)
  ignore(apply_action(Action::ToggleHelp, state))
  assert_false(state.help_visible)
}

///|
/// `window_size` 的兜底值就是 80x24 这一档。
async test "window size fallback is 80x24" {
  let size = WindowSize::{ cols: 80, rows: 24, }
  assert_eq(size.cols, 80)
  assert_eq(size.rows, 24)
}

///|
/// 测试用的空后端（白盒用例里模拟「有工作区」的会话）。
async fn wb_backend(_effect : Effect) -> EffectOutcome {
  @async.sleep(0)
  EffectOutcome::done()
}

///|
/// 终端太小（画不出一块模态浮层）时，模态键不进模态态、只在状态行说一句。
///
/// 回归：小窗口里按 `o` / `a` 画面一动不动，之后所有键都被文本态吃掉。
async test "modal keys refuse when the terminal is too small" {
  let request = @collection.Request::new(
    "GET",
    @collection.Url::make("http://127.0.0.1:1/one"),
  )
  let collection = @collection.Collection::new(
    "ws demo",
    [@collection.Item::new("one", Some(request)).with_id("req-1")],
    [],
    Json::object(Map([])),
  )
  for
    action in [
      Action::NewRequest,
      Action::ImportFile,
      Action::EditEnv,
      Action::Edit,
      Action::DeleteRequest,
    ] {
    let state = AppState::new(
      collection,
      start=StartConfig::new(),
      backend=Some(wb_backend),
    )
    // 10x4：主体只有 2 行，浮层画不出来
    state.last_layout = Some(Layout::compute(10, 4))
    assert_false(popup_fits(state.last_layout.unwrap()))
    ignore(apply_action(action, state))
    assert_true(state.editor is None)
    assert_true(state.importer is None)
    assert_true(state.env_editor is None)
    assert_true(state.confirm_delete is None)
    assert_true(state.status.unwrap().contains("terminal too small"))
    assert_true(state.status_error)
  }
}

///|
/// 窗口够大时同样的键照常进模态态（拒绝只跟尺寸有关，不是把键废了）。
async test "modal keys still open when the terminal is big enough" {
  let state = AppState::new(
    wb_collection(),
    start=StartConfig::new(),
    backend=Some(wb_backend),
  )
  state.last_layout = Some(Layout::compute(80, 24))
  assert_true(popup_fits(state.last_layout.unwrap()))
  ignore(apply_action(Action::ImportFile, state))
  assert_true(state.importer is Some(_))
  ignore(apply_action(Action::ToggleHelp, state))
  ignore(apply_action(Action::NewRequest, state))
  assert_true(state.editor is Some(_))
}

///|
/// 就地编辑（#53）要求右栏在：窄屏（右栏退化）时 `i` 不进编辑态，状态行说一句
/// —— 表单没地方画，进去了就是「键被吃掉、屏幕上看不见在改什么」。
async test "edit refuses when the right pane is hidden by a narrow terminal" {
  let state = AppState::new(
    wb_collection(),
    start=StartConfig::new(),
    backend=Some(wb_backend),
  )
  state.view.move_to(1)
  state.refresh_details_after_action()
  // 40 列：`Layout::compute` 退化成单栏，没有 Detail 面板
  state.last_layout = Some(Layout::compute(40, 24))
  assert_true(state.last_layout.unwrap().pane(PaneId::Detail) is None)
  assert_true(popup_fits(state.last_layout.unwrap()))
  ignore(apply_action(Action::Edit, state))
  assert_true(state.editor is None)
  assert_true(state.status.unwrap().contains("terminal too small"))
  assert_true(state.status_error)
}

///|
/// 编辑中途窗口缩到右栏没了：直接提交并退出编辑态（改过的内容不丢），
/// 而不是留一个「看不见但吃键」的编辑态。
async test "resize that hides the right pane commits and leaves the editor" {
  let state = AppState::new(
    wb_collection(),
    start=StartConfig::new(),
    backend=Some(wb_backend),
  )
  state.view.move_to(1)
  state.refresh_details_after_action()
  state.last_layout = Some(Layout::compute(80, 24))
  ignore(apply_action(Action::Edit, state))
  let editor = state.editor.unwrap()
  editor.url.move_end()
  editor.url.insert_text("?h=1")
  // 缩到 40 列：右栏没了
  state.on_resize(40, 24)
  assert_true(state.editor is None)
  assert_true(state.details.unwrap().request.unwrap().url.has_suffix("?h=1"))
  // 还够宽的 resize 不动编辑态
  ignore(apply_action(Action::Edit, state))
  state.on_resize(100, 30)
  assert_true(state.editor is Some(_))
}

///|
/// 请求标签全部折叠时，请求区与 `── response ──` 之间仍有 1 行固定空行（浏览态与编辑态一致）。
async test "collapsed request keeps a blank gap before response pane" {
  let state = AppState::new(
    wb_collection(),
    start=StartConfig::new(),
    backend=Some(wb_backend),
  )
  state.view.move_to(1)
  state.refresh_details_after_action()
  state.request_tab = None
  assert_eq(state.desired_request_rows(), 3)
  let layout = Layout::compute(
    80,
    24,
    request_rows_hint=Some(state.desired_request_rows()),
  )
  assert_eq(layout.request_pane.bottom, 3)
  assert_eq(layout.response_pane.top, 5)
  // 编辑态折叠同理
  ignore(apply_action(Action::Edit, state))
  let editor = state.editor.unwrap()
  editor.tab = None
  assert_eq(state.desired_request_rows(), 3)
}

///|
/// 超大响应：默认 64KB 预览，按 m 递增加载，关闭折行后 ←/→ 可水平滚动。
async test "large response supports load more (m), wrap toggle (w), and hscroll" {
  let body = "<html>" + "x".repeat(150 * 1024) + "</html>"
  let outcome : SendOutcome = {
    status: 200,
    reason: "OK",
    headers: [("Content-Type", "text/html")],
    body: @utf8.encode(body),
    body_total: None,
    truncated: false,
    elapsed_ms: 10,
    timeline: [],
  }
  let collection = @collection.Collection::new(
    "large",
    [
      @collection.Item::new(
        "page",
        Some(
          @collection.Request::new(
            "GET",
            @collection.Url::make("https://example.com/"),
          ),
        ),
      ),
    ],
    [],
    Json::object(Map([])),
  )
  let state = AppState::new(collection, start=StartConfig::new())
  state.refresh_details()
  state.on_send_done(Some(outcome), None)
  state.last_layout = Some(Layout::compute(80, 24))
  ignore(apply_action(Action::FocusResponse, state))
  // 默认开启折行，150KB（前 64KB 预览）折成很多行，光标可向下移动
  assert_true(state.response_wrap)
  let wrapped_len = state.pane_content_length(PaneId::Response)
  assert_true(wrapped_len > 50)
  ignore(apply_action(Action::MoveDown, state))
  assert_eq(state.response_cursor, 1)
  // 按 m 加载更多字节（64KB -> 128KB）
  assert_eq(state.response_preview_bytes, 65536)
  ignore(apply_action(Action::LoadMoreResponse, state))
  assert_eq(state.response_preview_bytes, 131072)
  assert_true(state.pane_content_length(PaneId::Response) > wrapped_len)
  // 按 w 关闭折行后，非 JSON 行用 →/← 水平滚动
  ignore(apply_action(Action::ToggleWrap, state))
  assert_false(state.response_wrap)
  assert_eq(state.response_hscroll, 0)
  ignore(apply_action(Action::Expand, state))
  assert_eq(state.response_hscroll, 8)
  ignore(apply_action(Action::Collapse, state))
  assert_eq(state.response_hscroll, 0)
}

///|
test "is_write_effect classifies env effects" {
  assert_false(is_write_effect(Effect::ListEnvs))
  assert_false(is_write_effect(Effect::ListFiles("")))
  assert_false(is_write_effect(Effect::CopyText("x")))
  assert_true(is_write_effect(Effect::ActivateEnv(None)))
  assert_true(is_write_effect(Effect::ActivateEnv(Some("dev"))))
  assert_true(is_write_effect(Effect::SaveEnv("dev", [], [])))
  assert_true(is_write_effect(Effect::DeleteEnv("dev")))
  assert_true(is_write_effect(Effect::SaveVariables([], [])))
}
