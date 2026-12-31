///|
fn history_begin_send(state : AppState) -> String {
  state.request_send()
  state.pending_send = false
  match state.view.cursor_path_from_visible() {
    Some(path) => path
    None => ""
  }
}

///|
fn history_stream_event(data : String, at_ms : Int32) -> StreamEvent {
  { event: "message", data, id: None, retry: None, at_ms, }
}

///|
fn history_ws_frame(
  kind : WsFrameKind,
  data : String,
  at_ms : Int32,
) -> WsFrame {
  { kind, data, size: data.length(), at_ms, }
}

///|
async test "history: normal Completed records response metadata in memory" {
  let state = AppState::new(workspace_collection(), start=StartConfig::new())
  let path = history_begin_send(state)
  state.on_stream_update(path, Completed(test_outcome()))
  state.open_history()
  let entries = state.history_entries_for_view()
  assert_eq(entries.length(), 1)
  let entry = entries[0]
  assert_eq(entry.request_name, "one")
  assert_eq(entry.http_method, "GET")
  assert_eq(entry.url, "http://127.0.0.1:1/one")
  assert_eq(entry.status, Some(200))
  assert_eq(entry.reason, Some("OK"))
  assert_eq(entry.elapsed_ms, 12)
  assert_true(entry.body_preview.unwrap().contains("token"))
  assert_eq(entry.outcome(), @history.HistoryResult::Ok)
  // 无后端的一次性/内存会话不产生写盘 effect
  assert_true(state.pending_effect is None)
}

///|
async test "history: binary response uses placeholder summary" {
  let state = AppState::new(workspace_collection(), start=StartConfig::new())
  let path = history_begin_send(state)
  let binary : SendOutcome = {
    status: 200,
    reason: "OK",
    headers: [("Content-Type", "application/octet-stream")],
    body: @utf8.encode("\u{0}\u{1}"),
    body_total: Some(1234),
    truncated: false,
    elapsed_ms: 5,
    timeline: [],
  }
  state.on_stream_update(path, Completed(binary))
  state.open_history()
  let entry = state.history_entries_for_view()[0]
  assert_eq(entry.body_preview, Some("(binary response, 1234 bytes)"))
  assert_true(entry.body_truncated)
}

///|
async test "history: Failed records error with redaction and no response status" {
  let state = AppState::new(workspace_collection(), start=StartConfig::new())
  let path = history_begin_send(state)
  state.on_stream_end(
    path,
    Failed("connect failed at https://u:p@example.com/x?token=abc"),
  )
  state.open_history()
  let entries = state.history_entries_for_view()
  assert_eq(entries.length(), 1)
  let entry = entries[0]
  assert_eq(entry.status, None)
  assert_eq(entry.reason, None)
  assert_true(entry.error.unwrap().contains("connect failed"))
  assert_false(entry.error.unwrap().contains("token=abc"))
  assert_true(entry.error.unwrap().contains("token=<REDACTED>"))
  assert_eq(entry.outcome(), @history.HistoryResult::Err)
  assert_eq(entry.stream, None)
  assert_eq(entry.ending, None)
}

///|
async test "history: SSE stream records header/event count/preview and ending closed" {
  let state = AppState::new(workspace_collection(), start=StartConfig::new())
  let path = history_begin_send(state)
  state.on_stream_update(
    path,
    Opened(200, "OK", [("Content-Type", "text/event-stream")], []),
  )
  for i = 0; i < 100; i = i + 1 {
    state.on_stream_update(
      path,
      Event(history_stream_event("event-\{i}-payload-data", i)),
    )
  }
  state.on_stream_end(path, Closed)
  state.open_history()
  let entries = state.history_entries_for_view()
  assert_eq(entries.length(), 1)
  let entry = entries[0]
  assert_eq(entry.stream, Some("sse"))
  assert_eq(entry.status, Some(200))
  assert_eq(entry.event_count, Some(100))
  assert_eq(entry.ending, Some("closed"))
  assert_eq(entry.error, None)
  assert_eq(entry.outcome(), @history.HistoryResult::Ok)
  let preview = entry.body_preview.unwrap()
  assert_true(preview.contains("event-0-payload-data"))
  assert_true(preview.contains("event-99-payload-data"))
  assert_true(entry.body_truncated)
}

///|
async test "history: stream mid-failure keeps handshake status and failed ending" {
  let state = AppState::new(workspace_collection(), start=StartConfig::new())
  let path = history_begin_send(state)
  state.on_stream_update(
    path,
    Opened(200, "OK", [("Content-Type", "text/event-stream")], []),
  )
  state.on_stream_update(path, Event(history_stream_event("one", 1)))
  state.on_stream_end(path, Failed("connection reset"))
  state.open_history()
  let entry = state.history_entries_for_view()[0]
  assert_eq(entry.status, Some(200))
  assert_eq(entry.error, Some("connection reset"))
  assert_eq(entry.ending, Some("failed: connection reset"))
  assert_eq(entry.event_count, Some(1))
  assert_eq(entry.outcome(), @history.HistoryResult::Err)
}

///|
async test "history: stop_stream records stopped entry once; late end ignored" {
  let state = AppState::new(workspace_collection(), start=StartConfig::new())
  let path = history_begin_send(state)
  state.on_stream_update(path, Opened(200, "OK", [], []))
  state.on_stream_update(path, Event(history_stream_event("hello", 2)))
  state.stream_path = Some(path)
  ignore(apply_action(StopStream, state))
  // 迟到的 StreamFinished 不应重复写历史
  state.on_stream_end(path, Failed("late failure"))
  state.open_history()
  let entries = state.history_entries_for_view()
  assert_eq(entries.length(), 1)
  let entry = entries[0]
  assert_eq(entry.stream, Some("sse"))
  assert_eq(entry.ending, Some("stopped by user"))
  assert_eq(entry.error, None)
  assert_eq(entry.outcome(), @history.HistoryResult::Ok)
  assert_eq(entry.event_count, Some(1))
}

///|
async test "history: WebSocket summary counts inbound frames only and excludes outbound/info" {
  let state = AppState::new(workspace_collection(), start=StartConfig::new())
  let path = history_begin_send(state)
  state.on_stream_update(path, WsOpened(101, "Switching Protocols", [], []))
  state.on_stream_update(path, WsFrame(history_ws_frame(InText, "hello", 1)))
  state.on_stream_update(
    path,
    WsFrame({ kind: InBinary, data: "aabbcc", size: 3, at_ms: 2, }),
  )
  state.on_stream_update(
    path,
    WsFrame(history_ws_frame(OutText, "secret-out", 3)),
  )
  state.on_stream_update(
    path,
    WsFrame(history_ws_frame(Info, "system line", 4)),
  )
  state.on_stream_update(path, WsFrame(history_ws_frame(InText, "bye", 5)))
  state.on_stream_end(path, Closed)
  state.open_history()
  let entry = state.history_entries_for_view()[0]
  assert_eq(entry.stream, Some("ws"))
  assert_eq(entry.status, Some(101))
  assert_eq(entry.event_count, Some(3))
  assert_eq(entry.ending, Some("closed"))
  assert_eq(entry.outcome(), @history.HistoryResult::Ok)
  let preview = entry.body_preview.unwrap()
  assert_true(preview.contains("hello"))
  assert_true(preview.contains("bye"))
  assert_true(preview.contains("(binary frame, 3 bytes)"))
  assert_false(preview.contains("secret-out"))
  assert_false(preview.contains("system line"))
}

///|
async test "history: workspace session queues one RecordHistory per request and drains sequentially" {
  let state = workspace_state()
  let path = history_begin_send(state)
  state.on_stream_update(path, Completed(test_outcome()))
  guard state.pending_effect is Some(RecordHistory("req-1", first_entry)) else {
    fail("expected first RecordHistory effect")
  }
  assert_eq(first_entry.status, Some(200))
  // 第一条在途时第二次发送：进入队列但不并发发第二个 effect
  let path2 = history_begin_send(state)
  let outcome2 = { ..test_outcome(), status: 201, reason: "Created", }
  state.on_stream_update(path2, Completed(outcome2))
  guard state.pending_effect is Some(RecordHistory("req-1", _)) else {
    fail("first effect should remain pending")
  }
  state.apply_effect_outcome(
    EffectOutcome::done(
      history=Some({
        op: RecordOp,
        request_id: "req-1",
        ok: true,
        entries: [],
        warning: None,
      }),
    ),
  )
  guard state.pending_effect is Some(RecordHistory("req-1", second_entry)) else {
    fail("expected queued second RecordHistory effect")
  }
  assert_eq(second_entry.status, Some(201))
  state.apply_effect_outcome(
    EffectOutcome::done(
      history=Some({
        op: RecordOp,
        request_id: "req-1",
        ok: true,
        entries: [],
        warning: None,
      }),
    ),
  )
  assert_true(state.pending_effect is None)
  state.open_history()
  assert_eq(state.history_entries_for_view().length(), 2)
}

///|
async test "history: workspace open loads once and merges entries with warning" {
  let state = workspace_state()
  state.open_history()
  assert_true(state.history_view.unwrap().loading)
  guard state.pending_effect is Some(LoadHistory("req-1")) else {
    fail("expected LoadHistory effect on first open")
  }
  let loaded = {
    ..@history.HistoryEntry::new(50L, "one", "GET", "http://127.0.0.1:1/one", 9),
    status: Some(500),
    reason: Some("Internal Server Error"),
  }
  state.apply_effect_outcome(
    EffectOutcome::done(
      history=Some({
        op: LoadOp,
        request_id: "req-1",
        ok: true,
        entries: [loaded],
        warning: Some("stale file warning"),
      }),
    ),
  )
  let view = state.history_view.unwrap()
  assert_false(view.loading)
  assert_eq(view.warning, Some("stale file warning"))
  assert_eq(state.history_entries_for_view().length(), 1)
  assert_eq(
    state.history_entries_for_view()[0].outcome(),
    @history.HistoryResult::Fail,
  )
  // 第二次打开不再发 LoadHistory
  state.close_history()
  state.pending_effect = None
  state.open_history()
  assert_true(state.pending_effect is None)
}

///|
async test "history: overlay renders, navigates, copies and closes" {
  let state = AppState::new(workspace_collection(), start=StartConfig::new())
  // 先制造两条历史
  let path = history_begin_send(state)
  state.on_stream_update(path, Completed(test_outcome()))
  let path2 = history_begin_send(state)
  state.on_stream_end(path2, Failed("second failed"))
  state.pending_effect = None
  assert_eq(action_of_key(key(Char('e'))), OpenHistory)
  ignore(apply_action(OpenHistory, state))
  assert_true(state.history_view is Some(_))
  assert_eq(state.history_entries_for_view().length(), 2)
  let text = draw_text_of(state)
  assert_true(text.contains("Request History"))
  assert_true(text.contains("ERR"))
  assert_true(text.contains("●"))
  // 选中第二条（更早的成功记录）再移回最新的失败记录
  ignore(handle_text_mode(key(Down), state))
  assert_eq(state.history_view.unwrap().cursor, 1)
  assert_true(draw_text_of(state).contains("200 OK"))
  ignore(handle_text_mode(key(Up), state))
  assert_eq(state.history_view.unwrap().cursor, 0)
  ignore(handle_text_mode(key(Tab), state))
  assert_true(state.history_view.unwrap().detail_focus)
  ignore(handle_text_mode(key(PageDown), state))
  assert_true(state.history_view.unwrap().detail_scroll >= 0)
  ignore(handle_text_mode(key(Char('y')), state))
  guard state.pending_effect is Some(CopyText(copied)) else {
    fail("expected CopyText effect from history overlay")
  }
  assert_true(copied.contains("second failed"))
  state.pending_effect = None
  ignore(handle_text_mode(key(Escape), state))
  assert_true(state.history_view is None)
}

///|
async test "history: redacted URL replaces secret values and auth query values" {
  let secret_var = @collection.Variable::new("secretPath", "s3cr3t-value").with_type(
    Some("secret"),
  )
  let req = @collection.Request::new(
    "GET",
    @collection.Url::make(
      "http://example.com/api/{{secretPath}}?token=tok&page=1",
    ),
  ).with_auth(
    @collection.Auth::make(
      "apikey",
      Map([("key", "api_sig"), ("value", "sig-value"), ("in", "query")]),
    ),
  )
  let collection = @collection.Collection::new(
    "secret demo",
    [@collection.Item::new("secret req", Some(req))],
    [secret_var],
    Json::object(Map([])),
  )
  let state = AppState::new(collection, start=StartConfig::new())
  state.refresh_details()
  let details = state.details.unwrap()
  let prepared = details.request.unwrap()
  assert_false(prepared.url.contains("<REDACTED>"))
  assert_false(prepared.redacted_url.contains("s3cr3t-value"))
  assert_false(prepared.redacted_url.contains("token=tok"))
  assert_false(prepared.redacted_url.contains("sig-value"))
  assert_true(prepared.redacted_url.contains("/api/<REDACTED>"))
  assert_true(prepared.redacted_url.contains("token=<REDACTED>"))
  assert_true(prepared.redacted_url.contains("api_sig=<REDACTED>"))
}

///|
fn history_mouse(row : Int32, col : Int32) -> @input.MouseEvent {
  MouseEvent(Press(Left), row, col)
}

///|
async test "history: Response pane History button opens the shared history overlay" {
  let state = AppState::new(workspace_collection(), start=StartConfig::new())
  let path = history_begin_send(state)
  state.on_stream_update(path, Completed(test_outcome()))
  let path2 = history_begin_send(state)
  state.on_stream_end(path2, Failed("second failed"))
  state.pending_effect = None
  let layout = Layout::compute(80, 24)
  state.last_layout = Some(layout)
  // 标签行上的 History 按钮完整显示（不截断省略号），点击直接打开历史浮层
  let text = draw_text_of(state)
  assert_true(text.contains("History ▾"))
  assert_false(text.contains("History…"))
  let button = response_history_button_rect(layout, true).unwrap()
  assert_eq(button.width(), display_width("History ▾"))
  ignore(handle_mouse(history_mouse(button.top + 1, button.left + 1), state))
  let view = state.history_view.unwrap()
  assert_eq(view.cursor, 0)
  assert_eq(state.history_entries_for_view().length(), 2)
  assert_eq(state.history_entries_for_view()[0].error, Some("second failed"))
  let detail_text = draw_text_of(state)
  assert_true(detail_text.contains("Request History"))
  assert_true(detail_text.contains("second failed"))
  // Esc 关闭浮层；命令面板入口打开同一个浮层
  ignore(handle_text_mode(key(Escape), state))
  assert_true(state.history_view is None)
  ignore(apply_action(OpenResponseHistory, state))
  assert_true(state.history_view is Some(_))
}

///|
/// 历史浮层覆盖主体区域（四周仍能看到底层界面），并支持 PgUp/PgDn 与
/// Home/End 滚动列表/详情、Tab 切换焦点、`y` 复制完整条目文本。
async test "history: overlay covers body and scrolls list and detail" {
  let state = AppState::new(workspace_collection(), start=StartConfig::new())
  let entries : Array[@history.HistoryEntry] = []
  for i = 0; i < 40; i = i + 1 {
    let body = "line-\{i}: " + "x".repeat(120)
    entries.push({
      ..@history.HistoryEntry::new(
        1000L + i.to_int64() * 1000L,
        "req-\{i}",
        "GET",
        "http://127.0.0.1:1/item-\{i}",
        10 + i,
      ),
      status: Some(200),
      reason: Some("OK"),
      body_preview: Some(body),
    })
  }
  state.history_cache.set("*", entries)
  state.open_all_history()
  let layout = Layout::compute(80, 24)
  state.last_layout = Some(layout)
  let pane = history_popup_pane(layout).unwrap()
  assert_eq(pane.rect.left, 2)
  assert_eq(pane.rect.right, 77)
  assert_eq(pane.rect.top, 2)
  assert_eq(pane.rect.bottom, 21)
  let text = draw_text_of(state)
  assert_true(text.contains("Request History"))
  assert_eq(state.history_entries_for_view().length(), 40)
  // PgDn 在列表焦点下翻页；End 跳到末条；Home 回到首条
  ignore(handle_text_mode(key(PageDown), state))
  assert_eq(state.history_view.unwrap().cursor, 8)
  ignore(handle_text_mode(key(End), state))
  assert_eq(state.history_view.unwrap().cursor, 39)
  assert_true(draw_text_of(state).contains("Request History"))
  ignore(handle_text_mode(key(Home), state))
  assert_eq(state.history_view.unwrap().cursor, 0)
  // Tab 切到详情，PgDn 滚动详情并显示后面的正文行，←→ 水平滚动长行
  ignore(handle_text_mode(key(Tab), state))
  assert_true(state.history_view.unwrap().detail_focus)
  ignore(handle_text_mode(key(PageDown), state))
  assert_true(state.history_view.unwrap().detail_scroll > 0)
  ignore(handle_text_mode(key(Right), state))
  assert_true(state.history_view.unwrap().detail_hscroll > 0)
  // y 复制始终返回完整条目文本，不受可见滚动窗口影响
  ignore(handle_text_mode(key(Char('y')), state))
  guard state.pending_effect is Some(CopyText(copied)) else {
    fail("expected CopyText effect from history overlay")
  }
  assert_true(copied.contains("status: 200"))
}

///|

///|
async test "history: top bar History opens all-request overlay without request selection" {
  let state = test_state()
  let layout = Layout::compute(80, 24)
  state.last_layout = Some(layout)
  assert_true(state.current_request_key() is None)
  let settings_w = display_width("[Settings]")
  let history_w = display_width("[History]")
  let history_start = layout.cols - (history_w + 1 + settings_w)
  ignore(
    handle_mouse(history_mouse(layout.header_row + 1, history_start + 1), state),
  )
  assert_true(state.history_view is Some(_))
  assert_false(state.status_error)
  let text = draw_text_of(state)
  assert_true(text.contains("Request History"))
  assert_true(text.contains("(no history yet)"))
}

///|
async test "history: top bar History shows entries from all requests" {
  let state = AppState::new(workspace_collection(), start=StartConfig::new())
  let path1 = history_begin_send(state)
  state.on_stream_update(path1, Completed(test_outcome()))
  state.view.move_to(1)
  state.refresh_details_after_action()
  let path2 = history_begin_send(state)
  state.on_stream_end(path2, Failed("second failed"))
  state.pending_effect = None
  let layout = Layout::compute(80, 24)
  state.last_layout = Some(layout)
  let settings_w = display_width("[Settings]")
  let history_w = display_width("[History]")
  let history_start = layout.cols - (history_w + 1 + settings_w)
  ignore(
    handle_mouse(history_mouse(layout.header_row + 1, history_start + 1), state),
  )
  assert_true(state.history_view is Some(_))
  assert_eq(state.history_entries_for_view().length(), 2)
  let text = draw_text_of(state)
  assert_true(text.contains("second failed"))
  // 选中下一条（第一次请求）再断言其响应正文
  ignore(handle_text_mode(key(Down), state))
  assert_true(draw_text_of(state).contains("token"))
}

///|
async test "history: top bar History loads all workspace history" {
  let state = workspace_state()
  let layout = Layout::compute(80, 24)
  state.last_layout = Some(layout)
  let settings_w = display_width("[Settings]")
  let history_w = display_width("[History]")
  let history_start = layout.cols - (history_w + 1 + settings_w)
  ignore(
    handle_mouse(history_mouse(layout.header_row + 1, history_start + 1), state),
  )
  guard state.pending_effect is Some(LoadAllHistory) else {
    fail("expected LoadAllHistory effect from top bar History")
  }
  state.pending_effect = None
  let first = {
    ..@history.HistoryEntry::new(10L, "one", "GET", "http://127.0.0.1:1/one", 5),
    status: Some(200),
    reason: Some("OK"),
  }
  let second = {
    ..@history.HistoryEntry::new(20L, "two", "GET", "http://127.0.0.1:1/two", 9),
    status: Some(500),
    reason: Some("Internal Server Error"),
  }
  state.apply_effect_outcome(
    EffectOutcome::done(
      history=Some({
        op: LoadAllOp,
        request_id: "",
        ok: true,
        entries: [first, second],
        warning: None,
      }),
    ),
  )
  assert_eq(state.history_entries_for_view().length(), 2)
  let text = draw_text_of(state)
  assert_true(text.contains("Request History"))
  assert_true(text.contains("Internal Server Error"))
}

///|
async test "history: overlay shows request time instead of relative age" {
  let state = AppState::new(workspace_collection(), start=StartConfig::new())
  let path = history_begin_send(state)
  state.on_stream_update(path, Completed(test_outcome()))
  state.pending_effect = None
  state.open_history()
  let text = draw_text_of(state)
  assert_true(text =~ re"[0-9][0-9]:[0-9][0-9]:[0-9][0-9]")
  assert_false(text.contains("just now"))
  assert_false(text.contains(" ago"))
  ignore(handle_text_mode(key(Char('y')), state))
  guard state.pending_effect is Some(CopyText(copied)) else {
    fail("expected CopyText effect from history overlay")
  }
  assert_true(
    copied =~ re"time: [0-9][0-9][0-9][0-9]-[0-9][0-9]-[0-9][0-9] [0-9][0-9]:[0-9][0-9]:[0-9][0-9]",
  )
  assert_false(copied.contains(" ago"))
}

///|
async test "history: Response pane history while idle opens the floating overlay" {
  let state = workspace_state()
  let layout = Layout::compute(80, 24)
  state.last_layout = Some(layout)
  assert_true(state.response is Idle)
  assert_true(state.response_history_button_visible())
  let idle_text = draw_text_of(state)
  assert_true(idle_text.contains("Idle"))
  assert_true(idle_text.contains("History ▾"))
  assert_false(idle_text.contains("History…"))
  let button = response_history_button_rect(layout, true, reserve_wrap=false).unwrap()
  ignore(handle_mouse(history_mouse(button.top + 1, button.left + 1), state))
  // 点击后立即弹出与 `e` 相同的历史浮层，而不是贴在底部的 3 行 Response 面板
  let view = state.history_view.unwrap()
  assert_eq(view.cursor, 0)
  guard state.pending_effect is Some(LoadHistory("req-1")) else {
    fail("expected LoadHistory effect when opening idle response history")
  }
  let loading_text = draw_text_of(state)
  assert_true(loading_text.contains("Request History"))
  assert_true(loading_text.contains("loading history"))
  let loaded = {
    ..@history.HistoryEntry::new(50L, "one", "GET", "http://127.0.0.1:1/one", 9),
    status: Some(500),
    reason: Some("Internal Server Error"),
  }
  state.apply_effect_outcome(
    EffectOutcome::done(
      history=Some({
        op: LoadOp,
        request_id: "req-1",
        ok: true,
        entries: [loaded],
        warning: None,
      }),
    ),
  )
  assert_true(state.response is Idle)
  assert_eq(state.history_entries_for_view()[0].status, Some(500))
  let detail_text = draw_text_of(state)
  assert_true(detail_text.contains("Request History"))
  assert_true(detail_text.contains("Internal Server Error"))
  // 关闭浮层后 Response 面板仍是 Idle 视图；顶栏 `[History]` 同入口可用
  ignore(handle_text_mode(key(Escape), state))
  assert_true(state.history_view is None)
  assert_true(draw_text_of(state).contains("Idle"))
  let settings_w = display_width("[Settings]")
  let history_w = display_width("[History]")
  let history_start = layout.cols - (history_w + 1 + settings_w)
  ignore(
    handle_mouse(history_mouse(layout.header_row + 1, history_start + 1), state),
  )
  assert_true(state.history_view is Some(_))
  assert_true(draw_text_of(state).contains("Internal Server Error"))
}

///|
async test "history: detail wraps long JSON without spurious ellipsis and toggles wrap" {
  let state = AppState::new(workspace_collection(), start=StartConfig::new())
  let long_value = "alpha-beta-gamma-delta-epsilon-zeta-eta-theta-iota-kappa"
  let entry = {
    ..@history.HistoryEntry::new(
      1000L, "User Profile", "POST", "http://127.0.0.1:8080/api/v1/users/profile?include=roles&expand=permissions",
      42,
    ),
    status: Some(200),
    reason: Some("OK"),
    environment: Some("prod"),
    headers: [@history.HistoryHeader::new("content-type", "application/json")],
    body_preview: Some("{\"message\":\"\{long_value}\",\"ok\":true}"),
  }
  state.history_cache.set("*", [entry])
  state.open_all_history()
  let layout = Layout::compute(120, 28)
  state.last_layout = Some(layout)
  let text = draw_text_of(state)
  // 短行不再错误附加省略号 `…`
  assert_false(text.contains("200 OK…"))
  assert_false(text.contains("Body…"))
  assert_false(text.contains("Headers (1)…"))
  // 全部请求列表显示请求方法与名称
  assert_true(text.contains("All Requests (1)"))
  assert_true(text.contains("POST"))
  // URL 与 JSON 正文自动折行/美化展示，完整内容可见
  assert_true(text.contains("expand=permissions"))
  assert_true(text.contains("\"message\":"))
  assert_true(text.contains("iota-kappa"))
  assert_true(text.contains("[wrap]"))
  // `w` 切换自动折行；`Tab` 后 `Down`/`Up` 滚动详情
  ignore(handle_text_mode(key(Char('w')), state))
  assert_false(state.history_view.unwrap().detail_wrap)
  assert_true(draw_text_of(state).contains("[nowrap]"))
  ignore(handle_text_mode(key(Char('w')), state))
  assert_true(state.history_view.unwrap().detail_wrap)
  ignore(handle_text_mode(key(Tab), state))
  assert_true(state.history_view.unwrap().detail_focus)
  ignore(handle_text_mode(key(Down), state))
  assert_eq(state.history_view.unwrap().detail_scroll, 1)
  ignore(handle_text_mode(key(Up), state))
  assert_eq(state.history_view.unwrap().detail_scroll, 0)
}

///|
async test "history: list groups entries by local date across days" {
  let state = AppState::new(workspace_collection(), start=StartConfig::new())
  let day2 = {
    ..@history.HistoryEntry::new(
      1735689600000L, "latest", "GET", "http://127.0.0.1:1/latest", 10,
    ),
    status: Some(200),
    reason: Some("OK"),
  }
  let day1 = {
    ..@history.HistoryEntry::new(
      1735516800000L, "earlier", "GET", "http://127.0.0.1:1/earlier", 15,
    ),
    status: Some(500),
    reason: Some("Internal Server Error"),
  }
  state.history_cache.set("*", [day2, day1])
  state.open_all_history()
  let text = draw_text_of(state)
  // 跨天记录在左栏展示两个不同的 YYYY-MM-DD 日期分组头
  assert_true(text.contains("2025-01-"))
  assert_true(text.contains("2024-12-"))
  // 鼠标点击详情标题行的 `[wrap]` 徽标可切换自动折行
  let layout = Layout::compute(80, 24)
  state.last_layout = Some(layout)
  let pane = history_popup_pane(layout).unwrap()
  let list_w = min(max(pane.inner_width() * 34 / 100, 24), 44)
  let detail_x = pane.inner_left() + list_w + 2
  let wrap_col0 = detail_x + 11
  let wrap_row0 = pane.inner_top()
  assert_true(state.history_view.unwrap().detail_wrap)
  ignore(handle_mouse(history_mouse(wrap_row0 + 1, wrap_col0 + 1), state))
  assert_false(state.history_view.unwrap().detail_wrap)
  assert_true(state.history_view.unwrap().detail_focus)
}
