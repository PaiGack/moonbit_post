///|
/// 造一个画布 + 帧：80x24、选中第 `cursor` 行。
fn frame_fixture(
  response~ : ResponseState = ResponseState::Idle,
) -> (Screen, Frame) {
  let collection = test_collection()
  let state = AppState::new(collection, start=StartConfig::new())
  state.view.move_to(1)
  state.refresh_details_after_action()
  let layout = Layout::compute(80, 24)
  state.view.page_height = max(layout.body_height() - 1, 1)
  state.last_layout = Some(layout)
  let screen = Screen::new(layout.cols, layout.rows)
  (
    screen,
    {
      layout,
      view: state.view,
      title: state.title,
      workspace_paths: state.workspace_paths,
      details: state.details,
      response,
      focus: Focus::List,
      request_scroll: state.request_scroll,
      response_scroll: state.response_scroll,
      detail_scroll: state.detail_scroll,
      help_visible: false,
      response_view: Some(ResponseView::Body),
      request_tab: state.request_tab,
      show_builtin_headers: false,
      show_auth_secrets: false,
      folds: Map([]),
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
    },
  )
}

///|
/// 一整帧：命令带、左栏直角框、右侧请求与响应分节都在。
async test "draw paints header, list, request and response" {
  let (screen, frame) = frame_fixture()
  draw(screen, frame)
  let text = rows_text(screen)
  assert_true(screen.row_string(0).contains("mpost v0.1.0"))
  assert_false(screen.row_string(0).contains("[SEND]"))
  assert_true(screen.row_string(1).contains("── request · "))
  assert_true(screen.row_string(1).contains("/auth/login"))
  assert_false(screen.row_string(1).contains("[SEND]"))
  assert_true(screen.row_string(2).contains("[SEND]"))
  assert_true(text.contains("auth"))
  assert_true(text.contains("login"))
  assert_true(text.contains("users"))
  assert_true(text.contains("[POST]"))
  assert_true(text.contains("http://127.0.0.1:8080/auth/login"))
  // 标签行 5 个标签（带类型后缀 67 列）> 右栏 57 列：水平滚动，末尾 `›` 提示还有内容
  assert_true(
    text.contains("[+ params]  [- body (raw)]  [+ auth]  [+ headers (1+6)]"),
  )
  assert_true(screen.row_string(3).contains("›"))
  assert_false(text.contains("── response"))
  assert_eq(screen.get(frame.layout.left_end, 1), "┬")
  assert_eq(screen.get(frame.layout.left_end + 1, 1), "─")
  assert_eq(screen.get(frame.layout.left_end, frame.layout.body_bottom), "┴")
  assert_eq(
    screen.get(frame.layout.left_end + 1, frame.layout.body_bottom),
    "─",
  )
  assert_eq(screen.get(frame.layout.cols - 1, frame.layout.body_bottom), "─")
  assert_true(screen.row_string(23).contains("↵/space send"))
}

///|
/// 光标行用 `>` 标出，非焦点面板用 `:`。
async test "cursor row is marked by arrow or colon" {
  let (screen, frame) = frame_fixture()
  draw(screen, frame)
  assert_true(screen.row_string(3).contains(">"))
  let unfocused_frame = { ..frame, focus: Focus::Request, }
  let (screen2, _) = frame_fixture()
  draw(screen2, unfocused_frame)
  assert_true(screen2.row_string(3).contains(":"))
}

///|
/// 文件夹前有 `-`（展开）/ `+`（收起）。
async test "folders carry fold markers" {
  let (screen, frame) = frame_fixture()
  draw(screen, frame)
  assert_true(screen.row_string(2).contains("- auth"))
  frame.view.move_to(0)
  frame.view.toggle()
  let (screen2, frame2) = frame_fixture()
  frame2.view.collapsed.set("auth", ())
  frame2.view.refresh()
  draw(screen2, frame2)
  assert_true(screen2.row_string(2).contains("+ auth"))
}

///|
/// 响应区：状态码、耗时、body 都画出来；2xx 绿；命令带不再重复状态。
async test "received response is painted with status and body" {
  let (screen, frame) = frame_fixture(
    response=ResponseState::Received(test_outcome()),
  )
  draw(screen, frame)
  let text = rows_text(screen)
  assert_true(text.contains("200 OK"))
  assert_true(text.contains("12ms"))
  assert_true(text.contains("\"token\": \"abc\""))
  assert_false(screen.row_string(0).contains("200 OK"))
}

///|
/// 响应状态着色：2xx 绿、3xx 黄、4xx 红、失败红。
async test "response rows are colored by status class" {
  let cases : Array[(ResponseState, Style)] = [
    (ResponseState::Received({ ..test_outcome(), status: 200, }), style_added),
    (
      ResponseState::Received({ ..test_outcome(), status: 302, }),
      style_modified,
    ),
    (ResponseState::Received({ ..test_outcome(), status: 404, }), style_removed),
    (ResponseState::Failed("boom"), style_removed),
  ]
  for (response, expected) in cases {
    assert_eq(response_style(response), expected)
  }
  assert_eq(response_style(ResponseState::Idle), style_default)
}

///|
/// 空工作区：右栏 `request` 面板照样画出模板标题行 + 新建 / 导入提示，
/// 不是整块空白；`response` 仍在固定位置。
async test "empty workspace keeps the request pane template with new/import hints" {
  let collection = @collection.Collection::new(
    "empty ws",
    [],
    [],
    Json::object(Map([])),
  )
  let state = AppState::new(collection, start=StartConfig::new())
  let layout = Layout::compute(80, 24)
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
    request_cursor: state.request_cursor,
    response_cursor: state.response_cursor,
    detail_cursor: state.detail_cursor,
    response_hscroll: state.response_hscroll,
    request_tab_hscroll: 0,
    response_tab_hscroll: 0,
    response_lines: None,
    editor: state.editor,
    filter_input: state.filter_input,
    status: state.status,
    status_error: state.status_error,
    confirm_delete: state.confirm_delete,
    confirm_quit: false,
    confirm_quit_yes: false,
    importer: state.importer,
    file_picker: state.file_picker,
    env_editor: state.env_editor,
    env_manager: None,
    env_busy: false,
    settings_editor: None,
  })
  let text = rows_text(screen)
  assert_true(screen.row_string(1).contains("── request ──"))
  assert_true(text.contains("(no request yet)"))
  assert_true(text.contains("[a] new request"))
  assert_true(text.contains("[o] import file"))
  assert_false(text.contains("── response"))
  // 提示里的 `a` / `o` 用键位色
  let origin_col = layout.request_inner_origin().0
  let origin_row = layout.request_inner_origin().1
  assert_eq(screen.style_at(origin_col, origin_row + 2), style_key)
}

///|
/// 过滤没命中时请求区给「无匹配 + 清过滤」提示，不再说新建。
async test "filter with no match shows a clear-filter placeholder" {
  let (_, frame) = frame_fixture()
  frame.view.set_query("zzz")
  frame.view.refresh()
  let (screen, _) = frame_fixture()
  draw(screen, { ..frame, details: None, view: frame.view, })
  let text = rows_text(screen)
  assert_true(text.contains("(no match)"))
  assert_true(text.contains("esc clear filter"))
  assert_false(text.contains("a new request"))
}

///|
/// 窄窗口退化成单栏：右侧面板不画，树照常。
async test "narrow terminal drops the detail pane" {
  let layout = Layout::compute(30, 10)
  assert_true(layout.pane(PaneId::Detail) is None)
  let state = test_state()
  let screen = Screen::new(30, 10)
  draw(screen, {
    layout,
    view: state.view,
    title: state.title,
    workspace_paths: state.workspace_paths,
    details: state.details,
    response: state.response,
    focus: Focus::List,
    request_scroll: state.request_scroll,
    response_scroll: state.response_scroll,
    detail_scroll: state.detail_scroll,
    help_visible: false,
    response_view: Some(ResponseView::Body),
    request_tab: state.request_tab,
    show_builtin_headers: false,
    show_auth_secrets: false,
    folds: Map([]),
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
  })
  assert_true(rows_text(screen).contains("auth"))
}

///|
/// 帮助浮层：分组两列，顶部一行 `esc close (never quits)`。
async test "help overlay is drawn over the body" {
  let (screen, frame) = frame_fixture()
  let layout = Layout::compute(80, 24, help_visible=true, overlay_title="keys")
  draw(screen, { ..frame, layout, help_visible: true, })
  let text = rows_text(screen)
  assert_true(text.contains("keys"))
  assert_true(text.contains("esc close (never quits)"))
}

///|
/// 未定义变量标红：请求行用 `style_warn`。
async test "undefined variables are highlighted" {
  let collection = test_collection()
  let state = AppState::new(collection, start=StartConfig::new())
  state.view.move_to(3)
  state.refresh_details_after_action()
  assert_eq(state.details.unwrap().undefined_vars, ["missing"])
  let layout = Layout::compute(80, 24)
  let screen = Screen::new(layout.cols, layout.rows)
  draw(screen, {
    layout,
    view: state.view,
    title: state.title,
    workspace_paths: state.workspace_paths,
    details: state.details,
    response: ResponseState::Idle,
    focus: Focus::List,
    request_scroll: state.request_scroll,
    response_scroll: state.response_scroll,
    detail_scroll: state.detail_scroll,
    help_visible: false,
    response_view: Some(ResponseView::Body),
    request_tab: state.request_tab,
    show_builtin_headers: false,
    show_auth_secrets: false,
    folds: Map([]),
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
  })
  let text = rows_text(screen)
  assert_true(text.contains("undefined vars: missing"))
  let origin_col = layout.request_inner_origin().0
  let origin_row = layout.request_inner_origin().1
  assert_eq(screen.style_at(origin_col, origin_row), style_warn)
}

///|
/// 80 列状态行完整可读、无 `...` 截断；带 `Tip: ` 前缀且按键着色；消息出现时不抹掉键位提示。
async test "status bar fits 80 columns and keeps hints with a message" {
  let (screen, frame) = frame_fixture()
  draw(screen, frame)
  let row = screen.row_string(23)
  assert_false(row.contains("..."))
  assert_true(row.contains("Tip: ↵/space send"))
  assert_true(row.contains("/ find"))
  assert_true(row.contains("? keys"))
  assert_true(row.contains("[2/5]"))
  assert_eq(screen.style_at(0, 23), style_title)
  assert_eq(screen.style_at(5, 23), style_key)
  assert_eq(screen.style_at(13, 23), style_default)
  let (screen2, _) = frame_fixture()
  draw(screen2, { ..frame, status: Some("saved"), })
  let with_message = screen2.row_string(23)
  assert_true(with_message.contains("saved"))
  assert_true(with_message.contains("Tip: ↵/space send"))
  assert_true(with_message.contains("? keys"))
}

///|
/// 三焦点状态行提示与位置计数切换。
async test "status bar hints follow focus" {
  for
    (focus, expected) in [
      (Focus::List, "↵/space send  / find"),
      (Focus::Request, "click/i edit  ←→ tab"),
      (Focus::Response, "r view  ↵/space send"),
    ] {
    let (screen, frame) = frame_fixture()
    draw(screen, { ..frame, focus, })
    assert_true(screen.row_string(23).contains(expected))
  }
}

///|
/// 把画布逐行拼成一段文本（断言用）。
fn rows_text(screen : Screen) -> String {
  let buf = StringBuilder()
  for row = 0; row < screen.rows; row = row + 1 {
    buf.write_string(screen.row_string(row))
    buf.write_string("\n")
  }
  buf.to_string()
}

///|
/// 编辑态请求行同行画成 `[GET v] [https v]`，标签行同位置。
async test "editor paints request row and tabs in place" {
  let state = AppState::new(
    test_collection(),
    start=StartConfig::new(),
    backend=Some(noop_backend),
  )
  state.view.move_to(1)
  state.refresh_details_after_action()
  ignore(apply_action(Action::NewRequest, state))
  let layout = Layout::compute(80, 24)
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
    request_cursor: state.request_cursor,
    response_cursor: state.response_cursor,
    detail_cursor: state.detail_cursor,
    response_hscroll: state.response_hscroll,
    request_tab_hscroll: 0,
    response_tab_hscroll: 0,
    response_lines: None,
    editor: state.editor,
    filter_input: state.filter_input,
    status: state.status,
    status_error: state.status_error,
    confirm_delete: state.confirm_delete,
    confirm_quit: false,
    confirm_quit_yes: false,
    importer: state.importer,
    file_picker: state.file_picker,
    env_editor: state.env_editor,
    env_manager: None,
    env_busy: false,
    settings_editor: None,
  })
  let text = rows_text(screen)
  assert_true(screen.row_string(0).contains("[edit]"))
  assert_false(screen.row_string(0).contains("[SEND]"))
  assert_true(screen.row_string(1).contains("── request"))
  assert_false(screen.row_string(1).contains("[SEND]"))
  assert_true(screen.row_string(2).contains("[GET]"))
  assert_true(screen.row_string(2).contains("https://"))
  assert_true(screen.row_string(2).contains("[SEND]"))
  // 编辑态标签行同样带滚动：新建空请求 body 为 none
  assert_true(screen.row_string(3).contains("[+ params]"))
  assert_true(screen.row_string(3).contains("[- body (none)]"))
  assert_true(screen.row_string(3).contains("[+ auth]"))
  assert_true(screen.row_string(3).contains("[+ headers (0+4)]"))
  assert_false(text.contains("── response"))
  assert_true(text.contains("esc save"))
  assert_eq(screen.get(layout.cols - 1, 1), "─")
  assert_eq(screen.get(layout.cols - 1, 2), "]")
}

///|
/// 错误状态消息用 `✗ ` 前缀，不再出现 `✓ `。
async test "status bar uses cross prefix for errors" {
  let (screen, frame) = frame_fixture()
  draw(screen, { ..frame, status: Some("save failed"), status_error: true, })
  let row = screen.row_string(23)
  assert_true(row.contains("✗ save failed"))
  assert_false(row.contains("✓ save failed"))
}

///|
/// 请求区滚动：前 3 行（请求行/标签/横线）固定，内容按 `request_scroll.offset` 滚动。
async test "request pane scrolls content while keeping header and tabs pinned" {
  let body_lines : Array[String] = []
  for i = 0; i < 10; i = i + 1 {
    body_lines.push("line-\{i}")
  }
  let request = @collection.Request::new(
    "POST",
    @collection.Url::make("http://127.0.0.1:8080/long"),
  ).with_body(@collection.Body::make("raw", raw=body_lines.join("\n")))
  let collection = @collection.Collection::new(
    "demo",
    [@collection.Item::new("long-req", Some(request)).with_id("r1")],
    [],
    Json::object(Map([])),
  )
  let state = AppState::new(collection, start=StartConfig::new())
  state.view.move_to(0)
  state.refresh_details_after_action()
  let layout = Layout::compute(80, 24)
  state.request_scroll.set_content(10)
  state.request_scroll.window = 3
  state.request_scroll.scroll_by(2)
  let screen = Screen::new(layout.cols, layout.rows)
  draw(screen, {
    layout,
    view: state.view,
    title: state.title,
    workspace_paths: state.workspace_paths,
    details: state.details,
    response: ResponseState::Idle,
    focus: Focus::Request,
    request_scroll: state.request_scroll,
    response_scroll: state.response_scroll,
    detail_scroll: state.detail_scroll,
    help_visible: false,
    response_view: Some(ResponseView::Body),
    request_tab: state.request_tab,
    show_builtin_headers: false,
    show_auth_secrets: false,
    folds: Map([]),
    request_cursor: 5,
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
  })
  assert_true(screen.row_string(1).contains("── request"))
  assert_true(screen.row_string(2).contains("[POST]"))
  assert_true(screen.row_string(2).contains("http://127.0.0.1:8080/long"))
  assert_true(screen.row_string(3).contains("[- body (raw)]"))
  // 正文首行是 raw 语言的只读徽标，`line-0` 被它顶到下一行
  assert_true(screen.row_string(6).contains("line-2"))
  assert_false(screen.row_string(6).contains("line-0"))
}

///|
/// 响应区滚动：前 4 行固定，内容按 `response_scroll.offset` 滚动。
async test "response pane scrolls body while keeping divider and tabs pinned" {
  let body_lines : Array[String] = []
  for i = 0; i < 20; i = i + 1 {
    body_lines.push("resp-\{i}")
  }
  let (screen, frame) = frame_fixture(
    response=ResponseState::Received({
      ..test_outcome(),
      headers: [],
      body: @utf8.encode(body_lines.join("\n")),
    }),
  )
  frame.response_scroll.set_content(20)
  frame.response_scroll.window = 12
  frame.response_scroll.scroll_by(3)
  draw(screen, { ..frame, focus: Focus::Response, })
  assert_true(screen.row_string(8).contains("── response ──"))
  assert_true(screen.row_string(9).contains("200 OK"))
  assert_true(screen.row_string(10).contains("[- body]"))
  assert_true(screen.row_string(12).contains("resp-3"))
  assert_false(screen.row_string(12).contains("resp-0"))
}

///|
/// 窄屏单栏下按 `1`/`2`/`3` 切焦点，画面实际切换树 / 请求 / 响应。
async test "single column renders request and response views by focus" {
  let state = test_state()
  state.view.move_to(1)
  state.refresh_details_after_action()
  let layout = Layout::compute(40, 20)
  assert_true(layout.single_column)
  let base : Frame = {
    layout,
    view: state.view,
    title: state.title,
    workspace_paths: state.workspace_paths,
    details: state.details,
    response: ResponseState::Received(test_outcome()),
    focus: Focus::List,
    request_scroll: state.request_scroll,
    response_scroll: state.response_scroll,
    detail_scroll: state.detail_scroll,
    help_visible: false,
    response_view: Some(ResponseView::Body),
    request_tab: state.request_tab,
    show_builtin_headers: false,
    show_auth_secrets: false,
    folds: Map([]),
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
  }
  let screen_req = Screen::new(layout.cols, layout.rows)
  draw(screen_req, { ..base, focus: Focus::Request, })
  let req_text = rows_text(screen_req)
  assert_true(req_text.contains("[POST]"))
  assert_true(req_text.contains("auth/login"))
  assert_true(req_text.contains("[- body (raw)]"))
  let screen_resp = Screen::new(layout.cols, layout.rows)
  draw(screen_resp, { ..base, focus: Focus::Response, })
  let resp_text = rows_text(screen_resp)
  assert_true(resp_text.contains("── response ──"))
  assert_true(resp_text.contains("200 OK"))
}

///|
/// 双栏响应区内容超出可视高度时，最后一行与光标落在底边横线之上（不被 `└────┴` 盖住）。
async test "response cursor on last overflowing timeline line stays above bottom rule" {
  let timeline : Array[TimelineEntry] = []
  for i in 0..<25 {
    timeline.push({ kind: TimelineKind::Info, text: "step-\{i}", })
  }
  let state = test_state()
  let layout = Layout::compute(80, 24)
  let response = ResponseState::Received({ ..test_outcome(), timeline, })
  let screen = Screen::new(layout.cols, layout.rows)
  let pane = layout.pane(PaneId::Response).unwrap()
  let window = max(pane.inner_height() - 4 - 1, 1)
  let scroll = Viewport::new(25, window)
  scroll.to_bottom()
  draw(screen, {
    layout,
    view: state.view,
    title: state.title,
    workspace_paths: state.workspace_paths,
    details: state.details,
    response,
    focus: Focus::Response,
    request_scroll: state.request_scroll,
    response_scroll: scroll,
    detail_scroll: state.detail_scroll,
    help_visible: false,
    response_view: Some(ResponseView::Timeline),
    request_tab: state.request_tab,
    show_builtin_headers: false,
    show_auth_secrets: false,
    folds: Map([]),
    request_cursor: 0,
    response_cursor: 24,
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
  })
  assert_true(screen.row_string(pane.rect.bottom - 1).contains("> * step-24"))
  assert_true(screen.row_string(pane.rect.bottom).contains("└────"))
  assert_false(screen.row_string(pane.rect.bottom).contains("step-24"))
}

///|
/// 退出确认弹窗：仅保留标题与下方的 cancel/quit 选项，中间留 1 行空行，不展示冗余文案。
async test "quit confirm dialog omits redundant text and keeps top spacing" {
  let (screen, frame) = frame_fixture()
  draw(screen, { ..frame, confirm_quit: true, confirm_quit_yes: false, })
  let mut body = ""
  let mut cancel_row = -1
  for row = 1; row < 23; row = row + 1 {
    let line = screen.row_string(row)
    if line.contains("[cancel]") {
      cancel_row = row
    }
    body = body + line + "\n"
  }
  assert_false(body.contains("quit mpost?"))
  assert_false(body.contains("enter ok"))
  assert_true(cancel_row > 2)
  assert_true(screen.row_string(cancel_row - 2).contains("─> quit ─"))
  assert_false(screen.row_string(cancel_row - 1).contains("quit"))
  assert_true(screen.row_string(23).contains("Tip: ←→ select"))
  assert_true(screen.row_string(23).contains("y/q quit"))
  // 两个选项始终保留 `[]` 外框，选中态只改变高亮样式。
  let cancel_line = screen.row_string(cancel_row)
  assert_true(cancel_line.contains("[cancel]"))
  assert_true(cancel_line.contains("[quit]"))
  let cancel_col = cancel_line.find("[cancel]").unwrap()
  let quit_col = cancel_line.find("[quit]").unwrap()
  assert_true(cancel_line.contains("│  [cancel]"))
  assert_true(cancel_line.contains("[cancel]      [quit]"))
  let top_line = screen.row_string(cancel_row - 2)
  let right_col = top_line.find("┐").unwrap()
  assert_eq(screen.get(right_col, cancel_row), "│")
  assert_eq(screen.get(right_col, cancel_row + 1), "┘")
  assert_eq(screen.style_at(cancel_col, cancel_row), style_active)
  assert_eq(screen.style_at(quit_col, cancel_row), style_dim)
  draw(screen, { ..frame, confirm_quit: true, confirm_quit_yes: true, })
  let quit_line = screen.row_string(cancel_row)
  assert_true(quit_line.contains("[cancel]"))
  assert_true(quit_line.contains("[quit]"))
  let cancel_col2 = quit_line.find("[cancel]").unwrap()
  let quit_col2 = quit_line.find("[quit]").unwrap()
  assert_eq(screen.style_at(cancel_col2, cancel_row), style_dim)
  assert_eq(screen.style_at(quit_col2, cancel_row), style_active)
}

///|
/// 分组标签吸顶：headers 滚过长内容后，组名仍钉在内容区首行，用户能看出当前行的归属（issue #61）。
async test "headers group label sticks to the top while scrolling" {
  let headers : Array[@collection.Header] = []
  for i = 0; i < 12; i = i + 1 {
    headers.push(@collection.Header::make("X-H\{i}", "v\{i}"))
  }
  let request = @collection.Request::new(
    "POST",
    @collection.Url::make("http://127.0.0.1:8080/long"),
  ).with_headers(headers)
  let collection = @collection.Collection::new(
    "demo",
    [@collection.Item::new("long-headers", Some(request))],
    [],
    Json::object(Map([])),
  )
  let state = AppState::new(collection, start=StartConfig::new())
  state.view.move_to(0)
  state.refresh_details_after_action()
  let layout = Layout::compute(100, 24)
  state.request_scroll.window = 3
  state.request_scroll.set_content(13)
  let screen = Screen::new(layout.cols, layout.rows)
  draw(screen, {
    layout,
    view: state.view,
    title: state.title,
    workspace_paths: state.workspace_paths,
    details: state.details,
    response: ResponseState::Idle,
    focus: Focus::Request,
    request_scroll: state.request_scroll,
    response_scroll: state.response_scroll,
    detail_scroll: state.detail_scroll,
    help_visible: false,
    response_view: Some(ResponseView::Body),
    request_tab: Some(RequestTab::Headers),
    show_builtin_headers: false,
    show_auth_secrets: false,
    folds: Map([]),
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
  })
  let request_pane = layout.pane(PaneId::Request).unwrap()
  let origin = request_pane.inner_top()
  // 未滚动：`[+ builtin]` 在第 4 行（固定头部之后的第一行），`[custom]` 紧随其后
  assert_true(screen.row_string(origin + 4).contains("[+ builtin"))
  assert_true(screen.row_string(origin + 5).contains("[custom]"))
  // 滚动到底：组名 `[custom]` 仍吸在内容区首行，下面才是被滚到的正文行
  state.request_scroll.offset = 9
  state.request_cursor = 9
  let screen2 = Screen::new(layout.cols, layout.rows)
  draw(screen2, {
    layout,
    view: state.view,
    title: state.title,
    workspace_paths: state.workspace_paths,
    details: state.details,
    response: ResponseState::Idle,
    focus: Focus::Request,
    request_scroll: state.request_scroll,
    response_scroll: state.response_scroll,
    detail_scroll: state.detail_scroll,
    help_visible: false,
    response_view: Some(ResponseView::Body),
    request_tab: Some(RequestTab::Headers),
    show_builtin_headers: false,
    show_auth_secrets: false,
    folds: Map([]),
    request_cursor: 9,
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
  })
  assert_true(screen2.row_string(origin + 4).contains("[custom]"))
  assert_false(screen2.row_string(origin + 4).contains("X-H"))
  // 正文第一行仍然是最后几条自定义头（`[custom]` 占了一行窗口）
  assert_true(screen2.row_string(origin + 5).contains("X-H"))
  // 光标高亮标在正文首行，不标在吸顶的组名上
  assert_true(screen2.row_string(origin + 5).contains("> "))
  assert_false(screen2.row_string(origin + 4).contains("> "))
}

///|
/// 底部 `Tip:` 状态行（行 23）随编辑字段、body 模式与浏览焦点动态切换，不占额外行高。
async test "unified Tip bar switches by mode and field" {
  let request = @collection.Request::new(
    "POST",
    @collection.Url::make("https://example.com"),
  )
  let collection = @collection.Collection::new(
    "demo",
    [@collection.Item::new("Upload", Some(request))],
    [],
    Json::object(Map([])),
  )
  let state = AppState::new(collection, start=StartConfig::new())
  state.view.move_to(0)
  state.refresh_details_after_action()
  let editor = EditorState::blank()
  let layout = Layout::compute(80, 24)
  let make_frame = fn(
    ed : EditorState?,
    focus : Focus,
    tab : RequestTab?,
  ) -> Frame {
    {
      layout,
      view: state.view,
      title: state.title,
      workspace_paths: state.workspace_paths,
      details: state.details,
      response: ResponseState::Idle,
      focus,
      request_scroll: state.request_scroll,
      response_scroll: state.response_scroll,
      detail_scroll: state.detail_scroll,
      help_visible: false,
      response_view: Some(ResponseView::Body),
      request_tab: tab,
      show_builtin_headers: false,
      show_auth_secrets: false,
      folds: Map([]),
      request_cursor: 0,
      response_cursor: 0,
      detail_cursor: 0,
      response_hscroll: 0,
      request_tab_hscroll: 0,
      response_tab_hscroll: 0,
      response_lines: None,
      editor: ed,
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
    }
  }
  // 1. 编辑态 Body -> File：提示在底部 Tip 行，不再内联在 request 区里
  editor.tab = Some(RequestTab::Body)
  editor.body_mode = BodyMode::File
  editor.active = EditField::BodyFile
  let screen_file = Screen::new(80, 24)
  draw(screen_file, make_frame(Some(editor), Focus::Request, None))
  assert_true(
    screen_file.row_string(23).contains("Tip: enter pick file/{{var}}"),
  )
  for r = layout.request_pane.top; r <= layout.request_pane.bottom; r = r + 1 {
    assert_false(screen_file.row_string(r).contains("tip:"))
  }
  // 2. 编辑态 Body -> FormData [file]：value 格提示选文件，key 格提示 tab 到 value 选文件
  editor.body_mode = BodyMode::FormData
  editor.formdata.clear()
  editor.formdata.push(
    FormRow::from_pair("avatar", "/tmp/a.png", kind=FormFieldKind::File),
  )
  editor.form_index = 0
  editor.active = EditField::FormValue
  let screen_fd_val = Screen::new(80, 24)
  draw(screen_fd_val, make_frame(Some(editor), Focus::Request, None))
  assert_true(
    screen_fd_val.row_string(23).contains("Tip: enter pick file/{{var}}"),
  )
  editor.active = EditField::FormKey
  let screen_fd_key = Screen::new(80, 24)
  draw(screen_fd_key, make_frame(Some(editor), Focus::Request, None))
  assert_true(screen_fd_key.row_string(23).contains("tab→val pick file"))
  // 3. 编辑态 Headers：显示点击/tab 编辑与勾选提示
  editor.tab = Some(RequestTab::Headers)
  editor.active = EditField::HeaderKey
  let screen_hdr = Screen::new(80, 24)
  draw(screen_hdr, make_frame(Some(editor), Focus::Request, None))
  assert_true(screen_hdr.row_string(23).contains("Tip: click/tab edit"))
  // 4. 浏览态 Request Headers：提示点击或按 i 编辑
  let screen_browse = Screen::new(80, 24)
  draw(
    screen_browse,
    make_frame(None, Focus::Request, Some(RequestTab::Headers)),
  )
  assert_true(screen_browse.row_string(23).contains("Tip: click/i edit"))
}

///|
/// 空工作区的画布 + 帧（一条请求都没有）：默认 80x24。
fn empty_frame_fixture(
  cols~ : Int32 = 80,
  rows~ : Int32 = 24,
  focus~ : Focus = Focus::List,
) -> (Screen, Frame) {
  let items : Array[@collection.Item] = []
  let variables : Array[@collection.Variable] = []
  let collection = @collection.Collection::new(
    "empty ws",
    items,
    variables,
    Json::object(Map([])),
  )
  let state = AppState::new(collection, start=StartConfig::new())
  let layout = Layout::compute(cols, rows)
  state.view.page_height = max(layout.body_height() - 1, 1)
  state.last_layout = Some(layout)
  let screen = Screen::new(layout.cols, layout.rows)
  (
    screen,
    {
      layout,
      view: state.view,
      title: state.title,
      workspace_paths: state.workspace_paths,
      details: state.details,
      response: ResponseState::Idle,
      focus,
      request_scroll: state.request_scroll,
      response_scroll: state.response_scroll,
      detail_scroll: state.detail_scroll,
      help_visible: false,
      response_view: Some(ResponseView::Body),
      request_tab: state.request_tab,
      show_builtin_headers: false,
      show_auth_secrets: false,
      folds: Map([]),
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
    },
  )
}

///|
/// 光标停放格：空工作区停在占位提示 `[a] new request` 的 `a` 上，
/// 有请求时停在请求 URL 行末尾 `[SEND]` 的 `S` 上（编辑态同样）。
async test "resting cursor sits on new-request a or SEND" {
  // 有请求：URL 行末尾 `[SEND]` 的 `S`
  let (screen, frame) = frame_fixture()
  draw(screen, frame)
  let (row, col) = cursor_cell_for(frame.layout, frame)
  assert_eq(row, frame.layout.request_inner_origin().1 + 1)
  assert_eq(screen.get(col, row), "S")
  assert_true(screen.row_string(row).contains("[SEND]"))
  // 编辑态：命令带多一个 `[edit]`，光标仍对准 URL 行的 `[SEND]`
  let editing = { ..frame, editor: Some(EditorState::blank()), }
  let (edit_screen, _) = frame_fixture()
  draw(edit_screen, editing)
  let (erow, ecol) = cursor_cell_for(editing.layout, editing)
  assert_eq(erow, editing.layout.request_inner_origin().1 + 1)
  assert_eq(edit_screen.get(ecol, erow), "S")
  // 空工作区：占位提示 `[a] new request` 的 `a`
  let (empty_screen, empty_frame) = empty_frame_fixture()
  assert_true(empty_frame.details is None)
  draw(empty_screen, empty_frame)
  let (arow, acol) = cursor_cell_for(empty_frame.layout, empty_frame)
  assert_eq(empty_screen.get(acol, arow), "a")
  assert_true(empty_screen.row_string(arow).contains("[a] new request"))
  // 单栏且停在请求视图：占位提示只画在请求视图里，光标跟过去
  let (single_screen, single_frame) = empty_frame_fixture(
    cols=50,
    rows=24,
    focus=Focus::Request,
  )
  draw(single_screen, single_frame)
  let (srow, scol) = cursor_cell_for(single_frame.layout, single_frame)
  assert_eq(single_screen.get(scol, srow), "a")
  // 单栏且停在树视图：请求顶线没画，不会停在不可见的 `[SEND]` 上
  let (tree_screen, tree_frame) = empty_frame_fixture(cols=50, rows=24)
  draw(tree_screen, tree_frame)
  let (trow, tcol) = cursor_cell_for(tree_frame.layout, tree_frame)
  assert_eq(trow, 0)
  assert_true(tcol >= 0)
  assert_false(tree_screen.row_string(trow).contains("[SEND]"))
  // 浮层打开时不让光标停在被盖住的 `a` 上，也退回 `[SEND]`
  let (help_screen, _) = empty_frame_fixture()
  let help_frame = {
    ..empty_frame,
    layout: Layout::compute(80, 24, help_visible=true),
    help_visible: true,
  }
  draw(help_screen, help_frame)
  let (hrow, hcol) = cursor_cell_for(help_frame.layout, help_frame)
  assert_eq(help_screen.get(hcol, hrow), "S")
}

///|
/// Issue #92：列表方法徽标按最长方法放宽（`PROPFIND` 不再把整行挤错位）。
async test "list badge widens for custom methods and keeps alignment" {
  let json = @json.parse(
    (
      #|{
      #|  "info": { "name": "cm" },
      #|  "item": [
      #|    { "name": "prop", "request": { "method": "PROPFIND", "header": [], "url": { "raw": "https://a.example.com/x" } } },
      #|    { "name": "get", "request": { "method": "GET", "header": [], "url": { "raw": "https://a.example.com/y" } } }
      #|  ]
      #|}
    ),
  ) catch {
    _ => abort("bad fixture json")
  }
  let collection = @collection.parse_collection(json) catch {
    _ => abort("bad fixture collection")
  }
  let state = AppState::new(collection, start=StartConfig::new())
  state.view.move_to(0)
  state.refresh_details_after_action()
  let layout = Layout::compute(80, 24)
  state.view.page_height = max(layout.body_height() - 1, 1)
  state.last_layout = Some(layout)
  let screen = Screen::new(layout.cols, layout.rows)
  draw(screen, {
    layout,
    view: state.view,
    title: state.title,
    workspace_paths: state.workspace_paths,
    details: state.details,
    response: state.response,
    focus: Focus::List,
    request_scroll: state.request_scroll,
    response_scroll: state.response_scroll,
    detail_scroll: state.detail_scroll,
    help_visible: false,
    response_view: Some(ResponseView::Body),
    request_tab: state.request_tab,
    show_builtin_headers: false,
    show_auth_secrets: false,
    folds: Map([]),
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
  })
  let all = rows_text(screen)
  assert_true(all.contains("PROPFIND"))
  // 两条请求的方法徽标结束列相同（定宽对齐到最长方法 8 列）
  let prop_row = screen.row_string(2)
  let get_row = screen.row_string(3)
  assert_true(prop_row.contains("PROPFIND"))
  assert_true(get_row.contains("GET"))
  // 徽标左边界同列（`GET` 补空格到 8 列），两条行宽一致
  assert_eq(prop_row.find("PROPFIND").unwrap(), get_row.find("GET").unwrap())
  assert_eq(display_width(prop_row), display_width(get_row))
}

///|
/// 命令带显示当前 `.mpost` 目录与激活 env 名称（只显示激活名、不显示路径与后缀），
/// `[SEND]` 在请求顶线末尾；没有 active env 显示 `(none)`，一次性文件入口不显示路径。
async test "header shows workspace config and env file paths" {
  let (screen, frame) = frame_fixture()
  let paths = WorkspacePaths::new(
    config=Some("/work/demo/.mpost"),
    env=Some("/work/demo/.mpost/env/dev.json"),
  )
  draw(screen, { ..frame, workspace_paths: paths, })
  let row = screen.row_string(0)
  assert_true(row.contains("mpost v0.1.0"))
  assert_true(row.contains("  │  workspace: /work/demo/.mpost"))
  assert_true(row.contains("  │  env: dev"))
  assert_false(row.contains("/env/dev"))
  assert_false(row.contains("workspace.json"))
  assert_false(row.contains("dev.json"))
  assert_false(row.contains("[SEND]"))
  // 标签颜色可区分：`workspace:` 青、`env:` 蓝、路径默认色
  let ws_col = row.find("workspace:").unwrap()
  assert_eq(screen.style_at(ws_col, 0), style_key)
  assert_eq(screen.style_at(ws_col + 11, 0), style_default)
  let env_col = row.find("env:").unwrap()
  assert_eq(screen.style_at(env_col, 0), style_active)
  assert_eq(screen.style_at(env_col + 5, 0), style_default)
  assert_true(screen.row_string(2).contains("[SEND]"))
  // 没有 active env
  let (screen2, frame2) = frame_fixture()
  draw(screen2, {
    ..frame2,
    workspace_paths: WorkspacePaths::new(config=Some("/work/demo/.mpost")),
  })
  let row2 = screen2.row_string(0)
  assert_true(row2.contains("  │  workspace: /work/demo/.mpost"))
  assert_true(row2.contains("  │  env: (none)"))
  assert_eq(screen2.style_at(row2.find("env:").unwrap(), 0), style_dim)
  // 一次性文件入口（无 workspace 路径）
  let (screen3, frame3) = frame_fixture()
  draw(screen3, frame3)
  let row3 = screen3.row_string(0)
  assert_true(row3.contains("mpost v0.1.0"))
  assert_false(row3.contains("/.mpost"))
  assert_false(row3.contains("│"))
  assert_false(row3.contains("env:"))
  // 长路径：80 列下截断保留两个路径的尾部
  let (screen4, frame4) = frame_fixture()
  draw(screen4, {
    ..frame4,
    workspace_paths: WorkspacePaths::new(
      config=Some("/very/long/workspace/root/.mpost"),
      env=Some("/very/long/workspace/root/.mpost/env/production.json"),
    ),
  })
  let row4 = screen4.row_string(0)
  assert_true(row4.contains("mpost v0.1.0"))
  assert_true(row4.contains(".mpost"))
  assert_true(row4.contains("  │  env: production"))
  assert_false(row4.contains("production.json"))
  assert_false(row4.contains("/env/production"))
  assert_false(row4.contains("[SEND]"))
  assert_true(screen4.row_string(2).contains("[SEND]"))
}

///|
/// workspace 面板底部固定显示 workspace 设置入口 `[settings]`。
async test "workspace pane footer shows settings entry" {
  let (screen, frame) = frame_fixture()
  draw(screen, frame)
  let pane = frame.layout.pane(PaneId::List).unwrap()
  assert_true(screen.row_string(pane.inner_bottom()).contains("[settings]"))
  // `[settings]` 上方有一条横线把入口和请求树隔开
  assert_eq(screen.get(pane.inner_left(), pane.inner_bottom() - 1), "─")
}
