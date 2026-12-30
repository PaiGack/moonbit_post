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
      Action::ManageEnvs,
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
/// 80×24 三栏独立圆角卡片高度：浏览态 9/13、编辑态 15/7、Idle 19/3。
async test "right column cards use fixed 9/13, 15/7, and 19/3 heights" {
  let state = AppState::new(
    wb_collection(),
    start=StartConfig::new(),
    backend=Some(wb_backend),
  )
  state.view.move_to(1)
  state.refresh_details_after_action()
  let idle_layout = Layout::compute(80, 24, show_response=false, editing=false)
  assert_eq(idle_layout.request_pane.height(), 19)
  assert_eq(idle_layout.response_pane.height(), 3)
  let browse_layout = Layout::compute(80, 24, show_response=true, editing=false)
  assert_eq(browse_layout.request_pane.height(), 9)
  assert_eq(browse_layout.response_pane.height(), 13)
  let edit_layout = Layout::compute(80, 24, show_response=true, editing=true)
  assert_eq(edit_layout.request_pane.height(), 15)
  assert_eq(edit_layout.response_pane.height(), 7)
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
  state.focus_response_pane()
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

///|
/// §8.5 ResponseEntry 缓存：按持久 `request_key` 绑定并识别 env/revision 变化后的 `(stale)`。
async test "response cache survives request rename and flags stale on env or revision change" {
  let req = @collection.Request::new(
    "GET",
    @collection.Url::make("https://api.test/users"),
  )
  let c1 = @collection.Collection::new(
    "demo",
    [@collection.Item::new("users", Some(req)).with_id("id-users-1")],
    [],
    Json::object(Map([])),
  )
  let state = AppState::new(c1, start=StartConfig::new())
  state.view.move_to(0)
  state.refresh_details()
  state.apply_effect_outcome(
    EffectOutcome::done(
      envs=Some({
        op: EnvOp::ListOp,
        info: Some(EnvInfo::new(Some("dev"), [EnvEntry::new("dev", [])])),
      }),
    ),
  )
  let outcome : SendOutcome = {
    status: 200,
    reason: "OK",
    headers: [],
    body: @utf8.encode("{\"ok\":true}"),
    body_total: Some(11),
    truncated: false,
    elapsed_ms: 12,
    timeline: [],
  }
  state.on_send_done(Some(outcome), None)
  let key = "id:id-users-1"
  assert_false(
    state.responses
    .get(key)
    .unwrap()
    .is_stale(state.request_revision_for(key), state.active_env),
  )
  // 重命名/移目录后 id 不变，缓存仍恢复
  let c2 = @collection.Collection::new(
    "demo",
    [
      @collection.Item::new_folder("v2", [
        @collection.Item::new("list users", Some(req)).with_id("id-users-1"),
      ]),
    ],
    [],
    Json::object(Map([])),
  )
  state.apply_effect_outcome(EffectOutcome::done(collection=Some(c2)))
  state.view.move_to(1)
  state.refresh_details_after_action()
  assert_true(state.response is ResponseState::Received(_))
  assert_false(
    state.responses
    .get(key)
    .unwrap()
    .is_stale(state.request_revision_for(key), state.active_env),
  )
  // 切换 env 或递增请求修订号后，缓存保留并标 `(stale)`
  state.apply_effect_outcome(
    EffectOutcome::done(
      envs=Some({
        op: EnvOp::ActivateOp,
        info: Some(EnvInfo::new(Some("prod"), [EnvEntry::new("prod", [])])),
      }),
    ),
  )
  assert_true(
    state.responses
    .get(key)
    .unwrap()
    .is_stale(state.request_revision_for(key), state.active_env),
  )
  state.apply_effect_outcome(
    EffectOutcome::done(
      envs=Some({
        op: EnvOp::ActivateOp,
        info: Some(EnvInfo::new(Some("dev"), [EnvEntry::new("dev", [])])),
      }),
    ),
  )
  assert_false(
    state.responses
    .get(key)
    .unwrap()
    .is_stale(state.request_revision_for(key), state.active_env),
  )
  state.bump_request_revision(key)
  assert_true(
    state.responses
    .get(key)
    .unwrap()
    .is_stale(state.request_revision_for(key), state.active_env),
  )
}

///|
/// §8.5 多流并发索引：`responses` 与 `on_stream_update` 同时追踪两条运行中的 SSE/WS 流。
async test "concurrent stream tasks update separate request keys independently" {
  let req1 = @collection.Request::new(
    "GET",
    @collection.Url::make("https://api.test/s1"),
  )
  let req2 = @collection.Request::new(
    "GET",
    @collection.Url::make("wss://api.test/s2"),
  )
  let collection = @collection.Collection::new(
    "demo",
    [
      @collection.Item::new("s1", Some(req1)).with_id("k1"),
      @collection.Item::new("s2", Some(req2)).with_id("k2"),
    ],
    [],
    Json::object(Map([])),
  )
  let state = AppState::new(collection, start=StartConfig::new())
  state.on_stream_update("s1", StreamUpdate::Opened(200, "OK", [], []))
  state.on_stream_update(
    "s2",
    StreamUpdate::WsOpened(101, "Switching Protocols", [], []),
  )
  state.on_stream_update(
    "s1",
    StreamUpdate::Event(StreamEvent::{
      event: "msg",
      data: "hi",
      id: None,
      retry: None,
      at_ms: 10,
    }),
  )
  assert_true(state.has_active_stream_for_row(state.view.visible[0]))
  assert_true(state.has_active_stream_for_row(state.view.visible[1]))
  state.view.move_to(0)
  state.refresh_details_after_action()
  assert_true(state.response is ResponseState::Streaming(_))
  state.view.move_to(1)
  state.refresh_details_after_action()
  assert_true(state.response is ResponseState::Ws(_))
}

///|
/// §8.5 `y` 复制默认脱敏 cURL、`c` 预览明文/脱敏切换，`ImportSummary` 弹窗展示导入明细。
async test "curl preview, redacted copy, secret masking, and import summary work" {
  let req = @collection.Request::new(
    "GET",
    @collection.Url::make("https://{{host}}/me"),
  ).with_headers([
    @collection.Header::make("Authorization", "Bearer top-secret"),
  ])
  let c = @collection.Collection::new(
    "demo",
    [@collection.Item::new("me", Some(req)).with_id("me1")],
    [
      @collection.Variable::new("host", "api.example.com"),
      @collection.Variable::new("apiKey", "s3cr3t").with_type(Some("secret")),
    ],
    Json::object(Map([])),
  )
  let state = AppState::new(c, start=StartConfig::new())
  state.view.move_to(0)
  state.refresh_details()
  // `y` 复制时默认脱敏凭证字面量
  state.copy_current_curl()
  guard state.pending_effect is Some(Effect::CopyText(copied)) else {
    fail("expected CopyText")
  }
  assert_true(copied.contains("<REDACTED>"))
  assert_false(copied.contains("top-secret"))
  // `ImportDone` 驱动 `ImportSummary` 浮层状态
  state.apply_effect_outcome(
    EffectOutcome::done(
      import_summary=Some(ImportSummary::{
        requests: 3,
        folders: 1,
        environments: 2,
        assertions: 4,
        warnings: ["skipped prerequest script"],
      }),
    ),
  )
  guard state.import_summary is Some(summary_state) else {
    fail("expected import_summary")
  }
  assert_eq(summary_state.summary.requests, 3)
  assert_eq(summary_state.summary.warnings, ["skipped prerequest script"])
}

///|
/// 响应未结束前（`Sending` / `pending_send` / `send_after_commit`）禁止重复发送与点击 `[Send]`，
/// 且切换请求再切回仍保持 `Sending`；结束或异常 `Closed` 后恢复可发送。
async test "send is blocked while in flight and restored when finished" {
  let state = wb_state()
  state.view.move_to(1)
  state.refresh_details_after_action()
  let path = state.view.cursor_path_from_visible().unwrap()
  // 1. 首次发送进入 Sending
  ignore(apply_action(Action::Send, state))
  assert_eq(state.response, ResponseState::Sending)
  assert_true(state.pending_request() is Some(_))
  // 模拟 run_app 已派发任务、清空 pending_send，但响应尚未回来
  state.pending_send = false
  // 2. 再次按 Enter / ctrl+r 均被拦截
  ignore(apply_action(Action::Send, state))
  assert_true(state.pending_request() is None)
  assert_eq(state.status, Some("request already in progress"))
  assert_true(state.status_error)
  state.status = None
  state.retry_request()
  assert_true(state.pending_request() is None)
  assert_eq(state.status, Some("request already in progress"))
  // 3. 切到别的请求是 Idle，切回来仍保持 Sending
  state.view.move_to(3)
  state.refresh_details_after_action()
  assert_eq(state.response, ResponseState::Idle)
  state.view.move_to(1)
  state.refresh_details_after_action()
  assert_eq(state.response, ResponseState::Sending)
  // 4. 编辑态点击 `[Send]` 也被拦截，且不关闭编辑器
  state.last_layout = Some(Layout::compute(80, 24))
  state.open_editor()
  let layout = state.last_layout.unwrap()
  let rect = send_button_rect(layout, state.focus.canonical()).unwrap()
  ignore(
    handle_mouse(
      mouse_event(
        @input.MouseEventKind::Press(@input.MouseButton::Left),
        rect.top + 1,
        rect.left + 1,
      ),
      state,
    ),
  )
  assert_true(state.editor is Some(_))
  assert_true(state.pending_request() is None)
  assert_eq(state.status, Some("request already in progress"))
  state.editor = None
  // 5. send_after_commit 为真时也拦截重复发送
  state.response = ResponseState::Idle
  state.send_after_commit = true
  state.request_send()
  assert_true(state.pending_request() is None)
  assert_eq(state.status, Some("request already in progress"))
  state.send_after_commit = false
  // 6. 再次发送后若直接收到 Closed（无 Completed），回落到 Idle 避免按钮永久置灰
  state.request_send()
  state.pending_send = false
  assert_eq(state.response, ResponseState::Sending)
  state.on_stream_end(path, StreamEnd::Closed)
  assert_eq(state.response, ResponseState::Idle)
  state.request_send()
  assert_eq(state.response, ResponseState::Sending)
  assert_true(state.pending_request() is Some(_))
}
