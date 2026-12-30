///|
/// WebSocket 响应的状态机 + 渲染 + 发送输入行：假发送器驱动 `on_stream_update`，
/// 不碰 IO。

///|
fn ws_state() -> AppState {
  let items : Array[@collection.Item] = []
  let request = @collection.Request::new(
      "GET",
      @collection.Url::make("ws://127.0.0.1:8080/socket"),
    )
    .with_ws_message("{\"hello\":1}")
    .with_ws_presets(["ping", "{\"hello\":1}"])
  items.push(@collection.Item::new("socket", Some(request)).with_id("req-1"))
  let state = AppState::new(
    @collection.Collection::new("ws demo", items, [], Json::object(Map([]))),
    start=StartConfig::new(),
  )
  state.refresh_details()
  state
}

///|
fn ws_open_update() -> StreamUpdate {
  StreamUpdate::WsOpened(101, "Switching Protocols", [], [
    { kind: TimelineKind::Response, text: "HTTP/1.1 101 Switching Protocols", },
  ])
}

///|
fn ws_frame(kind : WsFrameKind, data : String, at_ms : Int32) -> WsFrame {
  { kind, data, size: @utf8.encode(data).length(), at_ms, }
}

///|
fn ws_path(state : AppState) -> String {
  match state.view.cursor_path_from_visible() {
    Some(path) => path
    None => ""
  }
}

///|
async test "ws: WsOpened + WsFrame 累积成 Ws 状态" {
  let state = ws_state()
  let path = ws_path(state)
  state.response = ResponseState::Sending
  state.on_stream_update(path, ws_open_update())
  match state.response {
    Ws(outcome) => {
      assert_eq(outcome.status, 101)
      assert_true(outcome.running)
      assert_eq(outcome.frames.length(), 0)
    }
    _ => fail("expected Ws")
  }
  state.on_stream_update(
    path,
    StreamUpdate::WsFrame(ws_frame(WsFrameKind::InText, "hello", 12)),
  )
  state.on_stream_update(
    path,
    StreamUpdate::WsFrame(ws_frame(WsFrameKind::OutText, "ping", 40)),
  )
  match state.response {
    Ws(outcome) => {
      assert_eq(outcome.frames.length(), 2)
      assert_eq(outcome.frames[0].kind, WsFrameKind::InText)
      assert_eq(outcome.frames[1].kind, WsFrameKind::OutText)
      assert_eq(outcome.bytes, 5 + 4)
      assert_eq(outcome.elapsed_ms, 40)
    }
    _ => fail("expected Ws")
  }
}

///|
async test "ws: 结束后日志保留、running=false、ending 有说明" {
  let state = ws_state()
  let path = ws_path(state)
  state.on_stream_update(path, ws_open_update())
  state.on_stream_update(
    path,
    StreamUpdate::WsFrame(ws_frame(WsFrameKind::InText, "one", 5)),
  )
  state.on_stream_end(path, StreamEnd::Closed)
  match state.response {
    Ws(outcome) => {
      assert_false(outcome.running)
      assert_eq(outcome.ending, Some("closed"))
      assert_eq(outcome.frames.length(), 1)
    }
    _ => fail("expected Ws")
  }
}

///|
async test "ws: x 停连后标 stopped，且可以重新发送" {
  let state = ws_state()
  let path = ws_path(state)
  state.on_stream_update(path, ws_open_update())
  state.stream_path = Some(path)
  assert_true(state.ws_is_connected())
  ignore(apply_action(Action::StopStream, state))
  match state.response {
    Ws(outcome) => {
      assert_false(outcome.running)
      assert_eq(outcome.ending, Some("stopped by user"))
    }
    _ => fail("expected Ws")
  }
  assert_false(state.ws_is_connected())
  assert_true(state.stream_task is None)
}

///|
async test "ws: 连接还在时 Enter 发一帧而不是停连" {
  let state = ws_state()
  let path = ws_path(state)
  state.on_stream_update(path, ws_open_update())
  state.stream_path = Some(path)
  ignore(apply_action(Action::Send, state))
  match state.response {
    Ws(outcome) => assert_true(outcome.running)
    _ => fail("expected Ws")
  }
  assert_eq(state.status, Some("sent 11 B"))
  // 消息进了 outbox
  assert_eq(state.ws_outbox.take_ready(), Some("{\"hello\":1}"))
}

///|
async test "ws: 渲染出消息日志（收发两个方向 + 序号 + 时刻）" {
  let state = ws_state()
  let path = ws_path(state)
  state.on_stream_update(path, ws_open_update())
  state.on_stream_update(
    path,
    StreamUpdate::WsFrame(ws_frame(WsFrameKind::InText, "hello", 12)),
  )
  state.on_stream_update(
    path,
    StreamUpdate::WsFrame(ws_frame(WsFrameKind::OutText, "ping", 1400)),
  )
  let lines = state
    .cached_response_lines(wrap_width=0)
    .map(fn(l) { l.text() })
    .join("\n")
  assert_true(lines.contains("▸ Body"))
  assert_true(lines.contains("↓ #1  text"))
  assert_true(lines.contains("↑ #2  text"))
  assert_true(lines.contains("hello"))
  assert_true(lines.contains("+1.4s"))
  let screen = Screen::new(80, 24)
  let layout = Layout::compute(80, 24)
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
    settings_editor: None,
    confirm_unsaved: None,
    import_summary: None,
    command_palette: None,
    curl_preview: None,
    response_stale: false,
    active_env: None,
    active_streams: [],
    response_wrap: true,
    response_search_input: false,
    response_search_query: "",
    show_welcome: false,
    read_only: false,
    accessible: false,
    theme: ThemeMode::Dark,
    spinner_tick: 0,
  })
  let screen_text = rows_text(screen)
  assert_true(screen_text.contains("◍ WS · 2 msg"))
  assert_true(screen_text.contains("(connected)"))
}

///|
async test "ws: 二进制帧渲染出字节数" {
  let state = ws_state()
  let path = ws_path(state)
  state.on_stream_update(path, ws_open_update())
  state.on_stream_update(
    path,
    StreamUpdate::WsFrame({
      kind: WsFrameKind::InBinary,
      data: "0000  6162",
      size: 1024,
      at_ms: 30,
    }),
  )
  let lines = state
    .cached_response_lines(wrap_width=0)
    .map(fn(l) { l.text() })
    .join("\n")
  assert_true(lines.contains("↓ #1  binary"))
  assert_true(lines.contains("1 KB"))
}

///|
async test "ws: raw 视图铺收发报文" {
  let state = ws_state()
  let path = ws_path(state)
  state.on_stream_update(path, ws_open_update())
  state.on_stream_update(
    path,
    StreamUpdate::WsFrame(ws_frame(WsFrameKind::InText, "hi", 3)),
  )
  state.on_stream_update(
    path,
    StreamUpdate::WsFrame(ws_frame(WsFrameKind::OutText, "yo", 6)),
  )
  state.response_view = Some(ResponseView::Raw)
  let lines = state
    .cached_response_lines(wrap_width=0)
    .map(fn(l) { l.text() })
    .join("\n")
  assert_true(lines.contains("<< text"))
  assert_true(lines.contains(">> text"))
  assert_true(lines.contains("hi"))
  assert_true(lines.contains("yo"))
}

///|
async test "ws: 日志条数超上限丢老的并计数" {
  let state = ws_state()
  let path = ws_path(state)
  state.on_stream_update(path, ws_open_update())
  for i = 0; i < max_stream_events + 2; i = i + 1 {
    state.on_stream_update(
      path,
      StreamUpdate::WsFrame(ws_frame(WsFrameKind::InText, "\{i}", 1)),
    )
  }
  match state.response {
    Ws(outcome) => {
      assert_eq(outcome.frames.length(), max_stream_events)
      assert_eq(outcome.dropped, 2)
      assert_eq(outcome.frames[0].data, "2")
    }
    _ => fail("expected Ws")
  }
}

///|
/// ws 请求的浏览态请求标签里有 `[+ ws (n)]`，非 ws 请求没有。
async test "ws: ws 请求多一个 ws 标签并带发送内容字节数" {
  let state = ws_state()
  let request = match state.details {
    Some(details) => details.request.unwrap()
    None => fail("expected details")
  }
  let labels = request_tab_labels(request, state.request_tab).map(fn(t) { t.1 })
  assert_true(labels.contains("WS (11)"))
  // 非 ws 请求没有这个标签
  let plain = test_state()
  plain.view.move_to(1)
  plain.refresh_details_after_action()
  let plain_request = match plain.details {
    Some(details) =>
      match details.request {
        Some(request) => request
        None => fail("expected request")
      }
    None => fail("expected details")
  }
  let plain_labels = request_tab_labels(plain_request, None).map(fn(t) { t.1 })
  assert_false(plain_labels.any(fn(l) { l.contains("ws") }))
}

///|
/// 浏览态 `]` 可切到 `WS` 标签，显示发送消息与预设消息。
async test "ws: 浏览态切到 ws 标签看到消息与预设" {
  let state = ws_state()
  state.request_tab = Some(RequestTab::Ws)
  let text = state.request_view_lines().map(fn(l) { l.text() }).join("\n")
  assert_true(text.contains("send message"))
  assert_true(text.contains("{\"hello\":1}"))
  assert_true(text.contains("presets (2)"))
  assert_true(text.contains("ping"))
}

///|
/// 编辑态 ws 标签：发送输入行 + 预设在，`[+ save as preset]` 末行在；
/// 编辑发送内容后按 `Enter` 到预设行能把它存成预设。
async test "ws: 编辑态改发送内容并存成预设" {
  let state = ws_state()
  state.open_editor()
  let editor = state.editor.unwrap()
  editor.tab = Some(RequestTab::Ws)
  editor.active = EditField::WsMessage
  editor.ws_message.set_text("{\"new\":1}")
  // 存成预设（光标先到预设行再按 Enter 走末行 `[+ save as preset]`）
  editor.ws_preset_index = editor.ws_presets.length()
  editor.active = EditField::WsPreset
  ignore(handle_text_mode(key(@input.KeyCode::Enter), state))
  assert_true(editor.ws_presets.contains("{\"new\":1}"))
  assert_eq(editor.ws_presets.length(), 3)
  // 渲染里能看到输入行与预设
  let lines = editor_lines(editor).map(fn(l) { l.text() }).join("\n")
  assert_true(lines.contains("send message"))
  assert_true(lines.contains("{\"new\":1}"))
  assert_true(lines.contains("[+ save as preset]"))
}

///|
/// 编辑态选中一条预设按 `Enter` 会把内容载入发送输入行。
async test "ws: 编辑态选中预设回车载入发送输入行" {
  let state = ws_state()
  state.open_editor()
  let editor = state.editor.unwrap()
  editor.tab = Some(RequestTab::Ws)
  editor.ws_message.set_text("")
  editor.ws_preset_index = 0
  editor.active = EditField::WsPreset
  ignore(handle_text_mode(key(@input.KeyCode::Enter), state))
  assert_eq(editor.ws_message.text(), "ping")
}

///|
/// 编辑态 `Ctrl+D` 删掉当前选中的预设。
async test "ws: 编辑态 Ctrl+D 删预设" {
  let state = ws_state()
  state.open_editor()
  let editor = state.editor.unwrap()
  editor.tab = Some(RequestTab::Ws)
  editor.ws_preset_index = 0
  editor.active = EditField::WsPreset
  ignore(handle_text_mode(key(@input.KeyCode::Char('d'), ctrl=true), state))
  assert_eq(editor.ws_presets, ["{\"hello\":1}"])
}

///|
/// 编辑态保存（Esc）后草稿里带上了发送消息与预设；重开编辑态能套回来。
async test "ws: 编辑态改动走草稿并套回" {
  let state = ws_state()
  state.open_editor()
  let editor = state.editor.unwrap()
  editor.tab = Some(RequestTab::Ws)
  editor.ws_message.set_text("changed")
  ignore(handle_text_mode(key(@input.KeyCode::Escape), state))
  assert_true(state.confirm_unsaved is Some(_))
  ignore(handle_text_mode(key(@input.KeyCode::Char('s')), state))
  match state.draft {
    Some(draft) => {
      assert_eq(draft.ws_message, "changed")
      assert_eq(draft.ws_presets.length(), 2)
    }
    None => fail("expected draft")
  }
  // 详情跟着草稿更新
  match state.details {
    Some(details) =>
      match details.request {
        Some(request) => assert_eq(request.ws_message, "changed")
        None => fail("expected request")
      }
    None => fail("expected details")
  }
}

///|
/// 非 ws 请求没有 ws 标签，`step_active_panel_tab` 不会切到 Ws。
async test "ws: 非 ws 请求无 ws 标签" {
  let state = test_state()
  state.view.move_to(1)
  state.refresh_details()
  let req = state.details.unwrap().request.unwrap()
  let labels = request_tab_labels(req, None).map(fn(t) { t.1 })
  assert_false(labels.any(fn(l) { l.contains("WS") }))
  assert_false(state.request_tab == Some(RequestTab::Ws))
}

///|
/// ws 请求的请求标签条里有 `WS` 这一格（编辑态也是）。
async test "ws: 请求标签条里有 ws 标签" {
  let state = ws_state()
  let request = match state.details {
    Some(details) => details.request.unwrap()
    None => fail("expected details")
  }
  let labels = request_tab_labels(request, None).map(fn(t) { t.1 }).join(" ")
  assert_true(labels.contains("WS"))
  state.open_editor()
  let editor = state.editor.unwrap()
  let editor_labels = editor_lines(editor, max_width=120)
    .map(fn(l) { l.text() })
    .join("\n")
  assert_true(editor_labels.contains("WS (11)"))
}

///|
/// 浏览态双击 ws 标签内容进编辑态并聚焦发送输入行。
async test "ws: 浏览态点 ws 内容直接进编辑态" {
  let state = ws_state()
  state.request_tab = Some(RequestTab::Ws)
  state.open_editor_on_ws()
  let editor = state.editor.unwrap()
  assert_eq(editor.tab, Some(RequestTab::Ws))
  assert_eq(editor.active, EditField::WsMessage)
}

///|
/// 空发送内容按 `Enter` 只提示不发空帧（WS 连接还在时不塞 outbox）。
async test "ws: 空消息按 Enter 只提示" {
  let state = ws_state()
  let path = ws_path(state)
  state.on_stream_update(path, ws_open_update())
  state.stream_path = Some(path)
  state.ws_send_message("")
  assert_eq(state.status, Some("ws message is empty (edit it in the editor)"))
  assert_eq(state.ws_outbox.take_ready(), None)
}

///|
/// 连接不在时按 Enter 进 Sending（重新建连），并把 outbox 换成新的。
async test "ws: 连接不在时 Enter 重新建连" {
  let state = ws_state()
  ignore(apply_action(Action::Send, state))
  assert_eq(state.response, ResponseState::Sending)
  let request = state.pending_request().unwrap()
  assert_eq(request.url, "ws://127.0.0.1:8080/socket")
}
