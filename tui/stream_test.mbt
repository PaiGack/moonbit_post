///|
/// 流式响应状态机 + 渲染：假发送器（不碰 IO）驱动 `on_stream_update`。
fn stream_open_update() -> StreamUpdate {
  Opened(200, "OK", [("Content-Type", "text/event-stream")], [
    { kind: Response, text: "HTTP/1.1 200 OK", },
  ])
}

///|
fn stream_event(name : String, data : String, at_ms : Int32) -> StreamEvent {
  { event: name, data, id: None, retry: None, at_ms, }
}

///|
fn stream_path(state : AppState) -> String {
  match state.view.cursor_path_from_visible() {
    Some(path) => path
    None => ""
  }
}

///|
/// 流建立 → 事件进来 → 状态是 Streaming 且事件逐条累积。
async test "stream: Opened + Event 累积成 Streaming 状态" {
  let state = test_state()
  state.view.move_to(1)
  state.refresh_details_after_action()
  let path = stream_path(state)
  state.response = Sending
  state.on_stream_update(path, stream_open_update())
  match state.response {
    Streaming(outcome) => {
      assert_eq(outcome.status, 200)
      assert_true(outcome.running)
      assert_eq(outcome.events.length(), 0)
    }
    _ => fail("expected Streaming")
  }
  state.on_stream_update(path, Event(stream_event("message", "hello", 12)))
  state.on_stream_update(path, Event(stream_event("delta", "{\"a\":1}", 40)))
  match state.response {
    Streaming(outcome) => {
      assert_eq(outcome.events.length(), 2)
      assert_eq(outcome.events[0].data, "hello")
      assert_eq(outcome.events[1].event, "delta")
      assert_eq(outcome.bytes, 5 + 7)
      assert_eq(outcome.elapsed_ms, 40)
    }
    _ => fail("expected Streaming")
  }
}

///|
/// 流结束：`running` 变 false，事件还在（不是清空）。
async test "stream: 结束后事件保留、running=false" {
  let state = test_state()
  state.view.move_to(1)
  state.refresh_details_after_action()
  let path = stream_path(state)
  state.on_stream_update(path, stream_open_update())
  state.on_stream_update(path, Event(stream_event("message", "one", 5)))
  state.on_stream_end(path, Closed)
  match state.response {
    Streaming(outcome) => {
      assert_false(outcome.running)
      assert_eq(outcome.ending, Some("closed"))
      assert_eq(outcome.events.length(), 1)
    }
    _ => fail("expected Streaming")
  }
}

///|
/// 非 SSE 响应走 `Completed`，就是普通的 `Received`。
async test "stream: Completed 走回 Received" {
  let state = test_state()
  state.view.move_to(1)
  state.refresh_details_after_action()
  let path = stream_path(state)
  state.response = Sending
  state.on_stream_update(path, Completed(test_outcome()))
  match state.response {
    Received(outcome) => assert_eq(outcome.status, 200)
    _ => fail("expected Received")
  }
}

///|
/// 连响应头都没等到就挂了：响应区直接进 Failed。
async test "stream: 未 Open 就 Failed 落到 Failed 状态" {
  let state = test_state()
  state.view.move_to(1)
  state.refresh_details_after_action()
  let path = stream_path(state)
  state.response = Sending
  state.on_stream_end(path, Failed("connect refused"))
  assert_eq(state.response, Failed("connect refused"))
  // 失败原因只出现在 Response 正文，不重复写进底部状态行
  assert_eq(state.status, None)
  assert_false(state.status_error)
}

///|
/// 流中途失败也不写底部状态行，ending 元数据仍保留。
async test "stream: 流中途 Failed 不重复写状态行" {
  let state = test_state()
  state.view.move_to(1)
  state.refresh_details_after_action()
  let path = stream_path(state)
  state.on_stream_update(path, stream_open_update())
  state.on_stream_end(path, Failed("connection reset"))
  match state.response {
    Streaming(outcome) => {
      assert_false(outcome.running)
      assert_eq(outcome.ending, Some("failed: connection reset"))
    }
    _ => fail("expected Streaming")
  }
  assert_eq(state.status, None)
  assert_false(state.status_error)
}

///|
/// 按 `x` 停流：状态标成 stopped，且再按 Enter 时不重复挂流。
async test "stream: x 停流后状态是 stopped 且可重新发送" {
  let state = test_state()
  state.view.move_to(1)
  state.refresh_details_after_action()
  let path = stream_path(state)
  state.on_stream_update(path, stream_open_update())
  state.stream_path = Some(path)
  assert_true(state.stream_is_running())
  ignore(apply_action(StopStream, state))
  match state.response {
    Streaming(outcome) => {
      assert_false(outcome.running)
      assert_eq(outcome.ending, Some("stopped by user"))
    }
    _ => fail("expected Streaming")
  }
  assert_false(state.stream_is_running())
  assert_true(state.stream_task is None)
}

///|
/// 流跑着的时候按 Enter：不新起一条，改成把当前流停掉。
async test "stream: 流在跑时 Enter 改成停流" {
  let state = test_state()
  state.view.move_to(1)
  state.refresh_details_after_action()
  let path = stream_path(state)
  state.on_stream_update(path, stream_open_update())
  state.stream_path = Some(path)
  ignore(apply_action(Send, state))
  assert_true(state.pending_request() is None)
  match state.response {
    Streaming(outcome) => assert_false(outcome.running)
    _ => fail("expected Streaming")
  }
}

///|
/// `x` 在没有流的时候只给一句提示，不动状态。
async test "stream: 没有流时按 x 只提示" {
  let state = test_state()
  ignore(apply_action(StopStream, state))
  assert_eq(state.status, Some("no running stream"))
  assert_eq(state.response, Idle)
}

///|
/// 事件超上限丢老的，`dropped` 计数；序号接着往下排。
async test "stream: 事件数超上限丢老事件并计数" {
  let state = test_state()
  state.view.move_to(1)
  state.refresh_details_after_action()
  let path = stream_path(state)
  state.on_stream_update(path, stream_open_update())
  for i = 0; i < max_stream_events + 2; i = i + 1 {
    state.on_stream_update(path, Event(stream_event("message", "\{i}", 1)))
  }
  match state.response {
    Streaming(outcome) => {
      assert_eq(outcome.events.length(), max_stream_events)
      assert_eq(outcome.dropped, 2)
      assert_eq(outcome.events[0].data, "2")
    }
    _ => fail("expected Streaming")
  }
}

///|
/// 渲染：事件列表每条有 `#序号 event: 名字 +时刻` 标题，带内容行。
async test "stream: 渲染出事件列表" {
  let state = test_state()
  state.view.move_to(1)
  state.refresh_details_after_action()
  let path = stream_path(state)
  state.on_stream_update(path, stream_open_update())
  state.on_stream_update(path, Event(stream_event("message", "hello", 12)))
  state.on_stream_update(path, Event(stream_event("delta", "{\"a\":1}", 1400)))
  let lines = state
    .cached_response_lines(wrap_width=0)
    .map(fn(l) { l.text() })
    .join("\n")
  assert_true(lines.contains("▸ Body"))
  assert_true(lines.contains("#1  event: message   +12ms"))
  assert_true(lines.contains("hello"))
  assert_true(lines.contains("#2  event: delta   +1.4s"))
  assert_true(lines.contains("\"a\": 1"))
}

///|
/// 渲染：流结束后渲染 ending（事件为空提示）。
async test "stream: 结束后渲染出 ending" {
  let state = test_state()
  state.view.move_to(1)
  state.refresh_details_after_action()
  let path = stream_path(state)
  state.on_stream_update(path, stream_open_update())
  state.on_stream_end(path, Closed)
  let lines = state
    .cached_response_lines(wrap_width=0)
    .map(fn(l) { l.text() })
    .join("\n")
  assert_true(lines.contains("(no events)"))
}

///|
/// `raw` 视图铺原始 SSE 行。
async test "stream: raw 视图铺 data: 行" {
  let state = test_state()
  state.view.move_to(1)
  state.refresh_details_after_action()
  let path = stream_path(state)
  state.on_stream_update(path, stream_open_update())
  state.on_stream_update(path, Event(stream_event("delta", "line1", 3)))
  state.response_view = Some(Raw)
  let lines = state
    .cached_response_lines(wrap_width=0)
    .map(fn(l) { l.text() })
    .join("\n")
  assert_true(lines.contains("event: delta"))
  assert_true(lines.contains("data: line1"))
}

///|
/// `headers` 视图照常铺响应头。
async test "stream: headers 视图出响应头" {
  let state = test_state()
  state.view.move_to(1)
  state.refresh_details_after_action()
  let path = stream_path(state)
  state.on_stream_update(path, stream_open_update())
  state.response_view = Some(Headers)
  let lines = state
    .cached_response_lines(wrap_width=0)
    .map(fn(l) { l.text() })
    .join("\n")
  assert_true(lines.contains("Content-Type: text/event-stream"))
}
