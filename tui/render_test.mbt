///|
/// 造一个画布 + 帧：80x24、选中第 `cursor` 行。
fn frame_fixture(response~ : ResponseState = Idle) -> (Screen, Frame) {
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
      focus: List,
      request_scroll: state.request_scroll,
      response_scroll: state.response_scroll,
      detail_scroll: state.detail_scroll,
      help_visible: false,
      response_view: Some(Body),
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
      cookie_manager: None,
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
    },
  )
}

///|
/// 一整帧：命令带、左栏直角框、右侧请求与响应分节都在。
async test "draw paints header, list, request and response" {
  let (screen, frame) = frame_fixture()
  draw(screen, frame)
  let text = rows_text(screen)
  assert_true(screen.row_string(0).contains("mpost v0.4.0"))
  assert_true(screen.row_string(0).contains("[Settings]"))
  assert_false(screen.row_string(0).contains("[Send]"))
  assert_true(screen.row_string(1).contains("Request · "))
  assert_true(screen.row_string(1).contains("/auth/login"))
  assert_false(screen.row_string(1).contains("[Send]"))
  assert_true(screen.row_string(2).contains("[Send]"))
  assert_true(text.contains("auth"))
  assert_true(text.contains("login"))
  assert_true(text.contains("users"))
  assert_true(text.contains("[POST]"))
  assert_true(text.contains("http://127.0.0.1:8080/auth/login"))
  // 无括号当前页签 `▸ Body (raw)`，`Settings cURL` 居右对齐，两栏/三卡片圆角独立边框
  assert_true(text.contains("Params ▸ Body (raw) Auth Headers (7)"))
  assert_true(text.contains("Settings cURL"))
  assert_true(text.contains("Response"))
  let list_pane = frame.layout.pane(List).unwrap()
  let req_pane = frame.layout.pane(Request).unwrap()
  assert_eq(screen.get(list_pane.rect.left, 1), "╭")
  assert_eq(screen.get(list_pane.rect.right, 1), "╮")
  assert_eq(screen.get(req_pane.rect.left, 1), "╭")
  assert_eq(screen.get(req_pane.rect.right, 1), "╮")
  assert_eq(screen.get(list_pane.rect.left, list_pane.rect.bottom), "╰")
  assert_eq(screen.get(req_pane.rect.right, req_pane.rect.bottom), "╯")
  assert_true(screen.row_string(23).contains("Enter/Space send/fold"))
  assert_true(screen.row_string(23).contains("2/5"))
}

///|
/// 光标行在焦点列表用 `>` 与反色，非焦点列表保留激活态高亮、去掉 `>`。
async test "cursor row is marked by arrow or active style" {
  let (screen, frame) = frame_fixture()
  draw(screen, frame)
  assert_true(screen.row_string(3).contains(">"))
  let unfocused_frame = { ..frame, focus: Request, }
  let (screen2, _) = frame_fixture()
  draw(screen2, unfocused_frame)
  assert_false(screen2.row_string(3).contains(">"))
  let name_col = screen2.row_string(3).find("login").unwrap()
  assert_eq(screen2.style_at(name_col, 3), style_active)
}

///|
/// 文件夹前有 `▾`（展开）/ `▸`（收起）。
async test "folders carry fold markers" {
  let (screen, frame) = frame_fixture()
  draw(screen, frame)
  assert_true(screen.row_string(2).contains("▾ auth"))
  frame.view.move_to(0)
  frame.view.toggle()
  let (screen2, frame2) = frame_fixture()
  frame2.view.collapsed.set("auth", ())
  frame2.view.refresh()
  draw(screen2, frame2)
  assert_true(screen2.row_string(2).contains("▸ auth"))
}

///|
/// 响应区：状态码、耗时、body 都画出来；2xx 绿；命令带不再重复状态。
async test "received response is painted with status and body" {
  let (screen, frame) = frame_fixture(response=Received(test_outcome()))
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
    (Received({ ..test_outcome(), status: 200, }), style_added),
    (Received({ ..test_outcome(), status: 302, }), style_modified),
    (Received({ ..test_outcome(), status: 404, }), style_removed),
    (Failed("boom"), style_removed),
  ]
  for (response, expected) in cases {
    assert_eq(response_style(response), expected)
  }
  assert_eq(response_style(Idle), style_default)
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
    cookie_manager: None,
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
  assert_true(screen.row_string(1).contains("Request"))
  assert_true(text.contains("o import"))
  assert_true(text.contains("a new"))
  assert_true(text.contains("Response"))
  assert_false(text.contains("200 OK"))
  // 提示里的 `o` / `a` 用键位色
  let origin_col = layout.request_inner_origin().0
  let origin_row = layout.request_inner_origin().1
  assert_eq(screen.style_at(origin_col, origin_row), style_key)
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
  assert_true(text.contains("Esc clear filter"))
  assert_false(text.contains("a new request"))
}

///|
/// 窄窗口退化成单栏：右侧面板不画，树照常。
async test "narrow terminal drops the detail pane" {
  let layout = Layout::compute(30, 10)
  assert_true(layout.pane(Detail) is None)
  let state = test_state()
  let screen = Screen::new(30, 10)
  draw(screen, {
    layout,
    view: state.view,
    title: state.title,
    workspace_paths: state.workspace_paths,
    details: state.details,
    response: state.response,
    focus: List,
    request_scroll: state.request_scroll,
    response_scroll: state.response_scroll,
    detail_scroll: state.detail_scroll,
    help_visible: false,
    response_view: Some(Body),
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
    cookie_manager: None,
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
  assert_true(rows_text(screen).contains("auth"))
}

///|
/// 帮助浮层：快捷键分组对照，关闭提示统一放在底部状态行。
async test "help overlay is drawn over the body" {
  let (screen, frame) = frame_fixture()
  let layout = Layout::compute(80, 24, help_visible=true, overlay_title="Help")
  draw(screen, { ..frame, layout, help_visible: true, })
  let text = rows_text(screen)
  assert_true(text.contains("Help"))
  assert_true(screen.row_string(23).contains("Esc/q/? close help"))
  // 浮层内部不重复绘制关闭提示
  let pane = layout.pane(Help).unwrap()
  let mut inner_text = ""
  for r = pane.inner_top(); r <= pane.inner_bottom(); r = r + 1 {
    inner_text = inner_text + screen.row_string(r) + "\n"
  }
  assert_false(inner_text.contains("close help"))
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
    response: Idle,
    focus: List,
    request_scroll: state.request_scroll,
    response_scroll: state.response_scroll,
    detail_scroll: state.detail_scroll,
    help_visible: false,
    response_view: Some(Body),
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
    cookie_manager: None,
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
  assert_true(text.contains("undefined vars: missing"))
  let origin_col = layout.request_inner_origin().0
  let origin_row = layout.request_inner_origin().1
  assert_eq(screen.style_at(origin_col, origin_row), style_warn)
}

///|
/// 80 列状态行完整可读、无截断；全小写提示按键着色、消息出现时不抹掉键位提示。
async test "status bar fits 80 columns and keeps hints with a message" {
  let (screen, frame) = frame_fixture()
  draw(screen, frame)
  let row = screen.row_string(23)
  assert_false(row.contains("..."))
  assert_false(row.contains("…"))
  assert_true(row.has_prefix("Tip: "))
  assert_true(row.contains("Enter/Space send/fold"))
  assert_true(row.contains("/ search"))
  assert_true(row.contains("? help"))
  assert_true(row.contains("2/5"))
  assert_eq(screen.style_at(0, 23), style_title)
  assert_eq(screen.style_at(5, 23), style_key)
  let (screen2, _) = frame_fixture()
  draw(screen2, { ..frame, status: Some("saved"), })
  let with_message = screen2.row_string(23)
  assert_true(with_message.contains("✓ saved"))
  assert_true(with_message.contains("Enter/Space send/fold"))
}

///|
/// 三焦点状态行提示与位置计数切换。
async test "status bar hints follow focus" {
  for
    (focus, expected) in [
      (Focus::List, "Enter/Space send/fold  / search"),
      (Request, "[ ] tab  i edit  c curl"),
      (Response, "[ ] tab  r view  w wrap"),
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
  ignore(apply_action(NewRequest, state))
  let layout = Layout::compute(80, 24, editing=true)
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
    cookie_manager: None,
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
  assert_false(screen.row_string(0).contains("[edit]"))
  assert_true(screen.row_string(0).contains("[Settings]"))
  assert_false(screen.row_string(0).contains("[Send]"))
  assert_true(screen.row_string(1).contains("Request · "))
  assert_true(screen.row_string(1).contains("(editing)"))
  assert_false(screen.row_string(1).contains("[Send]"))
  assert_true(screen.row_string(2).contains("[GET]"))
  assert_true(screen.row_string(2).contains("https://"))
  assert_true(screen.row_string(2).contains("[Send]"))
  assert_true(screen.row_string(3).contains("Params"))
  assert_true(screen.row_string(3).contains("▸ Body"))
  assert_true(screen.row_string(3).contains("Auth"))
  assert_true(screen.row_string(3).contains("Headers (4)"))
  assert_true(screen.row_string(16).contains("Response"))
  assert_true(text.contains("Ctrl+s save"))
  assert_eq(screen.get(layout.cols - 1, 1), "╮")
  assert_eq(screen.get(layout.cols - 1, 2), "│")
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
/// 请求失败原因只在 Response 正文显示：顶边框摘要与底部状态行都不重复。
async test "failed error appears only in response body" {
  let (screen, frame) = frame_fixture(response=Failed("connect refused"))
  draw(screen, frame)
  let text = rows_text(screen)
  assert_true(text.contains("✗ Failed: connect refused"))
  assert_false(
    screen.row_string(frame.layout.status_row).contains("connect refused"),
  )
  assert_false(
    screen.row_string(frame.layout.status_row).contains("✗ Failed"),
  )
  match frame.layout.pane(Response) {
    Some(pane) =>
      assert_false(screen.row_string(pane.rect.top).contains("✗ Failed"))
    None => fail("expected Response pane")
  }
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
    response: Idle,
    focus: Request,
    request_scroll: state.request_scroll,
    response_scroll: state.response_scroll,
    detail_scroll: state.detail_scroll,
    help_visible: false,
    response_view: Some(Body),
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
    cookie_manager: None,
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
  assert_true(screen.row_string(1).contains("Request"))
  assert_true(screen.row_string(2).contains("[POST]"))
  assert_true(screen.row_string(2).contains("http://127.0.0.1:8080/long"))
  assert_true(screen.row_string(3).contains("▸ Body (raw)"))
  // 请求头部固定 2 行（Method/URL + Tabs），正文首行是 `[text]`，`line-2` 在 row 5
  assert_true(screen.row_string(5).contains("line-2"))
  assert_false(screen.row_string(5).contains("line-0"))
}

///|
/// 响应区滚动：头部 1 行（Tab 行）固定，内容按 `response_scroll.offset` 滚动。
async test "response pane scrolls body while keeping divider and tabs pinned" {
  let body_lines : Array[String] = []
  for i = 0; i < 20; i = i + 1 {
    body_lines.push("resp-\{i}")
  }
  let (screen, frame) = frame_fixture(
    response=Received({
      ..test_outcome(),
      headers: [],
      body: @utf8.encode(body_lines.join("\n")),
    }),
  )
  frame.response_scroll.set_content(20)
  frame.response_scroll.window = 10
  frame.response_scroll.scroll_by(3)
  draw(screen, { ..frame, focus: Response, })
  assert_true(screen.row_string(10).contains("Response"))
  assert_true(screen.row_string(10).contains("200 OK"))
  assert_true(screen.row_string(11).contains("▸ Body"))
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
    response: Received(test_outcome()),
    focus: List,
    request_scroll: state.request_scroll,
    response_scroll: state.response_scroll,
    detail_scroll: state.detail_scroll,
    help_visible: false,
    response_view: Some(Body),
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
    cookie_manager: None,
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
  }
  let screen_req = Screen::new(layout.cols, layout.rows)
  draw(screen_req, { ..base, focus: Request, })
  let req_text = rows_text(screen_req)
  assert_true(req_text.contains("[POST]"))
  assert_true(req_text.contains("auth/login"))
  assert_true(req_text.contains("▸ Body (raw)"))
  let screen_resp = Screen::new(layout.cols, layout.rows)
  draw(screen_resp, { ..base, focus: Response, })
  let resp_text = rows_text(screen_resp)
  assert_true(resp_text.contains("Response"))
  assert_true(resp_text.contains("200 OK"))
}

///|
/// 双栏响应区内容超出可视高度时，最后一行与光标落在底边横线之上（不被 `╰────╯` 盖住）。
async test "response cursor on last overflowing timeline line stays above bottom rule" {
  let timeline : Array[TimelineEntry] = []
  for i in 0..<25 {
    timeline.push({ kind: Info, text: "step-\{i}", })
  }
  let state = test_state()
  let layout = Layout::compute(80, 24)
  let response = ResponseState::Received({ ..test_outcome(), timeline, })
  let screen = Screen::new(layout.cols, layout.rows)
  let pane = layout.pane(Response).unwrap()
  let window = max(pane.inner_height() - 1, 1)
  let scroll = Viewport::new(25, window)
  scroll.to_bottom()
  draw(screen, {
    layout,
    view: state.view,
    title: state.title,
    workspace_paths: state.workspace_paths,
    details: state.details,
    response,
    focus: Response,
    request_scroll: state.request_scroll,
    response_scroll: scroll,
    detail_scroll: state.detail_scroll,
    help_visible: false,
    response_view: Some(Timeline),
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
    cookie_manager: None,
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
  assert_true(screen.row_string(pane.rect.bottom - 1).contains("> * step-24"))
  assert_true(screen.row_string(pane.rect.bottom).contains("╰────"))
  assert_false(screen.row_string(pane.rect.bottom).contains("step-24"))
}

///|
/// 退出确认弹窗：居中 `44×6` 圆角卡片，默认高亮 `[ Cancel ]`。
async test "quit confirm dialog omits redundant text and keeps top spacing" {
  let (screen, frame) = frame_fixture()
  draw(screen, { ..frame, confirm_quit: true, confirm_quit_yes: false, })
  let mut cancel_row = -1
  for row = 1; row < 23; row = row + 1 {
    let line = screen.row_string(row)
    if line.contains("[ Cancel ]") {
      cancel_row = row
    }
  }
  assert_true(cancel_row > 2)
  assert_true(screen.row_string(cancel_row - 3).contains("Quit mpost"))
  assert_true(screen.row_string(cancel_row - 2).contains("Exit mpost?"))
  assert_true(screen.row_string(23).contains("←→"))
  assert_true(screen.row_string(23).contains("y/q quit"))
  let cancel_line = screen.row_string(cancel_row)
  assert_true(cancel_line.contains("[ Cancel ]"))
  assert_true(cancel_line.contains("[ Quit ]"))
  let cancel_col = cancel_line.find("[ Cancel ]").unwrap()
  let quit_col = cancel_line.find("[ Quit ]").unwrap()
  let top_line = screen.row_string(cancel_row - 3)
  let right_col = top_line.find("╮").unwrap()
  assert_eq(screen.get(right_col, cancel_row), "│")
  assert_eq(screen.get(right_col, cancel_row + 2), "╯")
  assert_eq(screen.style_at(cancel_col, cancel_row), style_selected)
  assert_eq(screen.style_at(quit_col, cancel_row), style_dim)
  draw(screen, { ..frame, confirm_quit: true, confirm_quit_yes: true, })
  let quit_line = screen.row_string(cancel_row)
  let cancel_col2 = quit_line.find("[ Cancel ]").unwrap()
  let quit_col2 = quit_line.find("[ Quit ]").unwrap()
  assert_eq(screen.style_at(cancel_col2, cancel_row), style_dim)
  assert_eq(screen.style_at(quit_col2, cancel_row), style_selected)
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
    response: Idle,
    focus: Request,
    request_scroll: state.request_scroll,
    response_scroll: state.response_scroll,
    detail_scroll: state.detail_scroll,
    help_visible: false,
    response_view: Some(Body),
    request_tab: Some(Headers),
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
    cookie_manager: None,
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
  let request_pane = layout.pane(Request).unwrap()
  let origin = request_pane.inner_top()
  // 未滚动：`▸ Builtin` 在第 2 行（固定 2 行头部之后的第一行），`  Custom` 紧随其后；
  // 光标停在 Builtin 折叠行时不再叠加 `> ` 双箭头
  assert_true(screen.row_string(origin + 2).contains("▸ Builtin"))
  assert_false(screen.row_string(origin + 2).contains("> ▸"))
  assert_true(screen.row_string(origin + 3).contains("  Custom (12)"))
  // 滚动到底：组名 `  Custom (12)` 仍吸在内容区首行，下面才是被滚到的正文行
  state.request_scroll.offset = 9
  state.request_cursor = 9
  let screen2 = Screen::new(layout.cols, layout.rows)
  draw(screen2, {
    layout,
    view: state.view,
    title: state.title,
    workspace_paths: state.workspace_paths,
    details: state.details,
    response: Idle,
    focus: Request,
    request_scroll: state.request_scroll,
    response_scroll: state.response_scroll,
    detail_scroll: state.detail_scroll,
    help_visible: false,
    response_view: Some(Body),
    request_tab: Some(Headers),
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
    cookie_manager: None,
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
  assert_true(screen2.row_string(origin + 2).contains("  Custom (12)"))
  assert_false(screen2.row_string(origin + 2).contains("X-H"))
  // 正文第一行仍然是最后几条自定义头（`  Custom (12)` 占了一行窗口）
  assert_true(screen2.row_string(origin + 3).contains("X-H"))
  // 光标高亮标在正文首行，不标在吸顶的组名上
  assert_true(screen2.row_string(origin + 3).contains("> "))
  assert_false(screen2.row_string(origin + 2).contains("> "))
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
      response: Idle,
      focus,
      request_scroll: state.request_scroll,
      response_scroll: state.response_scroll,
      detail_scroll: state.detail_scroll,
      help_visible: false,
      response_view: Some(Body),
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
      cookie_manager: None,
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
    }
  }
  // 1. 编辑态 Body -> File：提示在底部 Tip 行，不再内联在 request 区里
  editor.tab = Some(Body)
  editor.body_mode = File
  editor.active = BodyFile
  let screen_file = Screen::new(80, 24)
  draw(screen_file, make_frame(Some(editor), Request, None))
  assert_true(screen_file.row_string(23).contains("Enter pick file"))
  for r = layout.request_pane.top; r <= layout.request_pane.bottom; r = r + 1 {
    assert_false(screen_file.row_string(r).contains("tip:"))
  }
  // 2. 编辑态 Body -> FormData [file]：value 格提示选文件，key 格提示结构化编辑操作
  editor.body_mode = FormData
  editor.formdata.clear()
  editor.formdata.push(FormRow::from_pair("avatar", "/tmp/a.png", kind=File))
  editor.form_index = 0
  editor.active = FormValue
  let screen_fd_val = Screen::new(80, 24)
  draw(screen_fd_val, make_frame(Some(editor), Request, None))
  assert_true(screen_fd_val.row_string(23).contains("Enter pick file"))
  editor.active = FormKey
  let screen_fd_key = Screen::new(80, 24)
  draw(screen_fd_key, make_frame(Some(editor), Request, None))
  assert_true(screen_fd_key.row_string(23).contains("Tab move"))
  // 3. 编辑态 Headers：显示结构化编辑提示
  editor.tab = Some(Headers)
  editor.active = HeaderKey
  let screen_hdr = Screen::new(80, 24)
  draw(screen_hdr, make_frame(Some(editor), Request, None))
  assert_true(screen_hdr.row_string(23).contains("Enter edit"))
  // 4. 浏览态 Request Headers：提示按 i 编辑
  let screen_browse = Screen::new(80, 24)
  draw(screen_browse, make_frame(None, Request, Some(Headers)))
  assert_true(screen_browse.row_string(23).contains("i edit"))
}

///|
/// 空工作区的画布 + 帧（一条请求都没有）：默认 80x24。
fn empty_frame_fixture(
  cols~ : Int32 = 80,
  rows~ : Int32 = 24,
  focus~ : Focus = List,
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
      response: Idle,
      focus,
      request_scroll: state.request_scroll,
      response_scroll: state.response_scroll,
      detail_scroll: state.detail_scroll,
      help_visible: false,
      response_view: Some(Body),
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
      cookie_manager: None,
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
    },
  )
}

///|
/// 光标停放格：有请求时停在 URL 行末尾 `[Send]` 的 `S`（Name 编辑时跟在边框标题后）；
/// 无障碍模式停在当前焦点行，单栏树视图退回 Top Bar 右端。
async test "resting cursor sits on SEND or name edit caret" {
  // 有请求：URL 行末尾 `[Send]` 的 `S`
  let (screen, frame) = frame_fixture()
  draw(screen, frame)
  let (row, col) = cursor_cell_for(frame.layout, frame)
  assert_eq(row, frame.layout.request_inner_origin().1)
  assert_eq(screen.get(col, row), "S")
  assert_true(screen.row_string(row).contains("[Send]"))
  // 编辑态默认激活 Request Name：光标停在 Request 顶边框标题的 Name 槽
  let editing = { ..frame, editor: Some(EditorState::blank()), }
  let (edit_screen, _) = frame_fixture()
  draw(edit_screen, editing)
  let (erow, ecol) = cursor_cell_for(editing.layout, editing)
  assert_eq(erow, editing.layout.request_pane.top)
  assert_true(edit_screen.row_string(erow).contains("Request · "))
  assert_true(ecol > editing.layout.request_pane.left)
  // 无障碍模式（List 焦点）：硬件光标落在当前选中列表行
  let acc_frame = { ..frame, accessible: true, }
  let (acc_screen, _) = frame_fixture()
  draw(acc_screen, acc_frame)
  let (arow, _) = cursor_cell_for(acc_frame.layout, acc_frame)
  assert_true(acc_screen.row_string(arow).contains(">"))
  // 单栏且停在树视图：请求区未画，不会停在不可见的 `[Send]` 上
  let (tree_screen, tree_frame) = empty_frame_fixture(cols=50, rows=24)
  draw(tree_screen, tree_frame)
  let (trow, tcol) = cursor_cell_for(tree_frame.layout, tree_frame)
  assert_eq(trow, 0)
  assert_true(tcol >= 0)
  assert_false(tree_screen.row_string(trow).contains("[Send]"))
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
    focus: List,
    request_scroll: state.request_scroll,
    response_scroll: state.response_scroll,
    detail_scroll: state.detail_scroll,
    help_visible: false,
    response_view: Some(Body),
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
    cookie_manager: None,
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
  let all = rows_text(screen)
  assert_true(all.contains("PROPFIND"))
  // 两条请求的方法徽标结束列相同（定宽对齐到最长方法 8 列）
  let prop_row = screen.row_string(2)
  let get_row = screen.row_string(3)
  assert_true(prop_row.contains("PROPFIND"))
  assert_true(get_row.contains("GET"))
  // 徽标紧贴左侧光标列（内列 1，不随目录缩进右移）且位于请求名称左侧，`GET` 补空格到 8 列，两条行宽一致
  assert_eq(prop_row.find("PROPFIND").unwrap(), 2)
  assert_eq(prop_row.find("PROPFIND").unwrap(), get_row.find("GET").unwrap())
  assert_true(get_row.find("GET").unwrap() < get_row.find("get").unwrap())
  assert_eq(display_width(prop_row), display_width(get_row))
}

///|
/// 不同目录深度的请求方法徽标均紧贴左侧光标列对齐，层级缩进体现在名称前。
async test "workspace method badges stay flush left across folder depths" {
  let (screen, frame) = frame_fixture()
  draw(screen, frame)
  let list_pane = frame.layout.pane(List).unwrap()
  let inner_left = list_pane.inner_left()
  let badge_cols : Array[Int32] = []
  for r = list_pane.inner_top(); r <= list_pane.inner_bottom(); r = r + 1 {
    let sb = StringBuilder()
    for c = inner_left; c <= list_pane.inner_right(); c = c + 1 {
      sb.write_string(screen.get(c, r))
    }
    let s = sb.to_string()
    match s.find("POST") {
      Some(c) => badge_cols.push(c)
      None =>
        match s.find("GET") {
          Some(c) => badge_cols.push(c)
          None => ()
        }
    }
  }
  assert_true(badge_cols.length() >= 2)
  for col in badge_cols {
    assert_eq(col, 1)
  }
}

///|
/// 编辑态由 `editor_lines` 自己画活动字段光标，`draw_request_section` 不得再叠画浏览态 `> `。
async test "edit mode does not draw double > cursor on auth/body/settings rows" {
  let (screen, base_frame) = frame_fixture()
  let editor = EditorState::blank()
  editor.tab = Some(Auth)
  editor.active = AuthType
  let layout = Layout::compute(80, 24, editing=true, show_response=false)
  draw(screen, {
    ..base_frame,
    layout,
    editor: Some(editor),
    request_cursor: 0,
  })
  let req_pane = layout.pane(Request).unwrap()
  let auth_row = screen.row_string(req_pane.inner_top() + 2)
  assert_true(auth_row.contains("> [none]"))
  assert_false(auth_row.contains("> >"))
  // Body 模式行在编辑态同样只画一个 `> `
  let body_editor = EditorState::blank()
  body_editor.tab = Some(Body)
  body_editor.active = BodyMode
  let body_screen = Screen::new(80, 24)
  draw(body_screen, {
    ..base_frame,
    layout,
    editor: Some(body_editor),
    request_cursor: 0,
  })
  let body_row = body_screen.row_string(req_pane.inner_top() + 2)
  assert_true(body_row.contains("> ["))
  assert_false(body_row.contains("> >"))
  // 焦点不在 Builtin 折叠行时，编辑态也不应把浏览态光标高亮叠加到 Builtin 上
  let hdr_editor = EditorState::blank()
  hdr_editor.tab = Some(Headers)
  hdr_editor.add_header()
  hdr_editor.active = HeaderKey
  let hdr_screen = Screen::new(80, 24)
  draw(hdr_screen, {
    ..base_frame,
    layout,
    editor: Some(hdr_editor),
    request_cursor: 0,
  })
  let hdr_row = req_pane.inner_top() + 2
  assert_eq(hdr_screen.get(req_pane.inner_left(), hdr_row), "▸")
  assert_true(
    hdr_screen.style_at(req_pane.inner_left(), hdr_row) != style_cursor,
  )
}

///|
/// 编辑请求名称时边框标题不重复拼接路径，名称为空或缩短时也不留 `(unnamed)`/`(editing)` 残影。
async test "editing request name renders cleanly without ghost text" {
  let (screen, base_frame) = frame_fixture()
  let editor = EditorState::blank(name_prefix="")
  editor.active = Name
  draw(screen, { ..base_frame, editor: Some(editor), })
  let title_row = screen.row_string(1)
  assert_true(title_row.contains("Request · "))
  assert_true(title_row.contains("(editing)"))
  assert_false(title_row.contains("/auth/login"))
  assert_false(title_row.contains("unnamed"))
  assert_false(title_row.contains("nnamed"))
  assert_eq(title_row.split("(editing)").count(), 2)
  // 输入名称后再清空，仍无残影
  editor.name.insert_text("my-api-endpoint")
  let screen2 = Screen::new(80, 24)
  draw(screen2, { ..base_frame, editor: Some(editor), })
  assert_true(screen2.row_string(1).contains("my-api-endpoint"))
  assert_eq(screen2.row_string(1).split("(editing)").count(), 2)
  editor.name.set_text("a")
  let screen3 = Screen::new(80, 24)
  draw(screen3, { ..base_frame, editor: Some(editor), })
  let row3 = screen3.row_string(1)
  assert_true(row3.contains("Request · a"))
  assert_true(row3.contains("(editing)"))
  assert_false(row3.contains("endpoint"))
  assert_eq(row3.split("(editing)").count(), 2)
}

///|
/// Top Bar 显示当前 `.mpost` 路径与激活 env 名称（右侧固定 `[Settings]`），
/// `[Send]` 在请求内行 0 末尾；没有 active env 显示 `(none)`，一次性文件入口不显示路径。
async test "header shows workspace config and env file paths" {
  let (screen, frame) = frame_fixture()
  let paths = WorkspacePaths::new(
    config=Some("/work/demo/.mpost"),
    env=Some("/work/demo/.mpost/env/dev.json"),
  )
  draw(screen, { ..frame, workspace_paths: paths, })
  let row = screen.row_string(0)
  assert_true(row.contains("mpost v0.4.0"))
  assert_true(row.contains("/work/demo/.mpost"))
  assert_true(row.contains("env: dev"))
  assert_true(row.contains("[Settings]"))
  assert_false(row.contains("/env/dev"))
  assert_false(row.contains("workspace.json"))
  assert_false(row.contains("dev.json"))
  assert_false(row.contains("[Send]"))
  let cfg_col = row.find("/work/demo/.mpost").unwrap()
  assert_eq(screen.style_at(cfg_col, 0), style_default)
  let env_col = row.find("env:").unwrap()
  assert_eq(screen.style_at(env_col, 0), style_dim)
  assert_eq(screen.style_at(env_col + 5, 0), style_title)
  assert_true(screen.row_string(2).contains("[Send]"))
  // 没有 active env
  let (screen2, frame2) = frame_fixture()
  draw(screen2, {
    ..frame2,
    workspace_paths: WorkspacePaths::new(config=Some("/work/demo/.mpost")),
  })
  let row2 = screen2.row_string(0)
  assert_true(row2.contains("/work/demo/.mpost"))
  assert_true(row2.contains("env: (none)"))
  assert_eq(screen2.style_at(row2.find("env:").unwrap() + 5, 0), style_dim)
  // 一次性文件入口（无 workspace 路径）
  let (screen3, frame3) = frame_fixture()
  draw(screen3, frame3)
  let row3 = screen3.row_string(0)
  assert_true(row3.contains("mpost v0.4.0"))
  assert_true(row3.contains("[Settings]"))
  assert_false(row3.contains("/.mpost"))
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
  assert_true(row4.contains("mpost v0.4.0"))
  assert_true(row4.contains(".mpost"))
  assert_true(row4.contains("env: production"))
  assert_false(row4.contains("production.json"))
  assert_false(row4.contains("/env/production"))
  assert_false(row4.contains("[Send]"))
  assert_true(screen4.row_string(2).contains("[Send]"))
}

///|
/// `[Send]` 就绪时亮绿加粗、发送中置暗；常态浏览隐藏硬件光标，仅在 IME 输入或无障碍模式显示。
async test "send button style and hardware cursor visibility" {
  let (screen, frame) = frame_fixture()
  draw(screen, frame)
  let rect = send_button_rect(frame.layout, frame.focus.canonical()).unwrap()
  assert_eq(screen.style_at(rect.left, rect.top), style_send)
  assert_false(should_show_cursor(frame))
  let (sending_screen, _) = frame_fixture()
  draw(sending_screen, { ..frame, response: Sending, })
  assert_eq(sending_screen.style_at(rect.left, rect.top), style_dim)
  assert_false(should_show_cursor({ ..frame, response: Sending, }))
  // 真实文本输入 / 无障碍模式显示硬件光标
  assert_true(should_show_cursor({ ..frame, filter_input: true, }))
  assert_true(should_show_cursor({ ..frame, response_search_input: true, }))
  assert_true(
    should_show_cursor({
      ..frame,
      command_palette: Some(CommandPaletteState::new()),
    }),
  )
  assert_true(should_show_cursor({ ..frame, accessible: true, }))
  let name_ed = EditorState::blank()
  assert_eq(name_ed.active, Name)
  assert_true(should_show_cursor({ ..frame, editor: Some(name_ed), }))
  let url_ed = EditorState::blank()
  url_ed.active = Url
  assert_false(should_show_cursor({ ..frame, editor: Some(url_ed), }))
}

///|
/// cURL 预览顶部右侧并排 `[Copy]` 与 `[Show secrets]` / `[Hide secrets]` 按钮
/// （不重复状态文案、不带快捷键 `(m)`），快捷键提示统一放在底部 `Tip:` 状态行。
async test "curl preview renders right-aligned copy and toggle buttons without duplicate badge" {
  let (screen, frame) = frame_fixture()
  let preview = CurlPreviewState::new()
  draw(screen, { ..frame, curl_preview: Some(preview), })
  let mut top_row_idx = -1
  for r = 0; r < screen.rows; r = r + 1 {
    if screen.row_string(r).contains("[Show secrets]") {
      top_row_idx = r
      break
    }
  }
  assert_true(top_row_idx >= 0)
  let top_row = screen.row_string(top_row_idx)
  assert_true(top_row.contains("[Copy] [Show secrets]"))
  assert_false(top_row.contains("secrets redacted"))
  assert_false(top_row.contains("(m)"))
  let copy_col = top_row.find("[Copy]").unwrap()
  let show_col = top_row.find("[Show secrets]").unwrap()
  assert_eq(show_col - copy_col, 7)
  assert_eq(screen.style_at(show_col, top_row_idx), style_title)
  assert_true(screen.row_string(23).contains("Tip: y copy  m secrets"))
  // 切换到明文态
  preview.show_secrets = true
  let (shown_screen, _) = frame_fixture()
  draw(shown_screen, { ..frame, curl_preview: Some(preview), })
  let shown_row = shown_screen.row_string(top_row_idx)
  assert_true(shown_row.contains("[Copy] [Hide secrets]"))
  assert_false(shown_row.contains("secrets visible"))
  assert_false(shown_row.contains("(m)"))
  let hide_col = shown_row.find("[Hide secrets]").unwrap()
  assert_eq(shown_screen.style_at(hide_col, top_row_idx), style_removed)
}

///|
/// 响应区选中行只在固定 2 列光标槽里画 `> `，正文列位置不随选中状态变化，
/// 保证 JSON 层级缩进在移动光标/切换焦点时保持对齐。
async test "response selection keeps json indentation aligned" {
  let response : ResponseState = Received({
    ..test_outcome(),
    body: @utf8.encode("{\"data\":{\"count\":89,\"label\":\"x\"}}"),
  })
  let (screen_selected, frame) = frame_fixture(response~)
  let pane = frame.layout.pane(Response).unwrap()
  let origin_col = pane.inner_left()
  let selected_frame = { ..frame, focus: Response, response_cursor: 2, }
  draw(screen_selected, selected_frame)
  let (screen_unselected, _) = frame_fixture(response~)
  draw(screen_unselected, frame)
  let mut count_row = -1
  let mut label_row = -1
  for row = pane.inner_top(); row <= pane.inner_bottom(); row = row + 1 {
    let text = screen_selected.row_string(row)
    if text.contains("\"count\"") {
      count_row = row
    } else if text.contains("\"label\"") {
      label_row = row
    }
  }
  assert_true(count_row >= 0 && label_row >= 0)
  let selected_count_col = screen_selected
    .row_string(count_row)
    .find("\"count\"")
    .unwrap()
  let label_col = screen_selected
    .row_string(label_row)
    .find("\"label\"")
    .unwrap()
  // 同层兄弟键列对齐；选中行只多左侧槽里的 `> `，正文不从原位置右移。
  assert_eq(selected_count_col, label_col)
  let unselected_count_col = screen_unselected
    .row_string(count_row)
    .find("\"count\"")
    .unwrap()
  assert_eq(selected_count_col, unselected_count_col)
  assert_eq(screen_selected.get(origin_col, count_row), ">")
  assert_eq(screen_selected.get(origin_col + 1, count_row), " ")
  assert_eq(screen_unselected.get(origin_col, count_row), " ")
  assert_eq(screen_selected.get(origin_col + 2, label_row), " ")
  assert_true(selected_count_col > origin_col + 2)
}

///|
/// 请求区浏览态选中行同样使用固定 2 列光标槽，内容列不因选中而右移。
async test "request browse selection keeps content column fixed" {
  let (screen, frame) = frame_fixture()
  let pane = frame.layout.pane(Request).unwrap()
  let origin_col = pane.inner_left()
  let selected_frame = {
    ..frame,
    focus: Request,
    request_tab: Some(Headers),
    request_cursor: 2,
  }
  draw(screen, selected_frame)
  let mut content_row = -1
  let mut legacy_row = -1
  for row = pane.inner_top(); row <= pane.inner_bottom(); row = row + 1 {
    let text = screen.row_string(row)
    if text.contains("Content-Type") {
      content_row = row
    } else if text.contains("X-Legacy") {
      legacy_row = row
    }
  }
  assert_true(content_row >= 0 && legacy_row >= 0)
  let content_col = screen.row_string(content_row).find("Content-Type").unwrap()
  let legacy_col = screen.row_string(legacy_row).find("X-Legacy").unwrap()
  assert_eq(content_col, legacy_col)
  assert_eq(screen.get(origin_col, content_row), ">")
  assert_eq(screen.get(origin_col + 1, content_row), " ")
  assert_eq(screen.get(origin_col, legacy_row), " ")
  assert_eq(screen.get(origin_col + 2, legacy_row), "[")
}

///|
/// 过滤行显示的匹配数只统计请求，不统计祖先文件夹。
async test "filter line counts requests rather than ancestor folders" {
  let (screen, frame) = frame_fixture()
  frame.view.set_query("login")
  draw(screen, frame)
  let text = rows_text(screen)
  assert_true(text.contains("/ login   1 matches"))
  assert_false(text.contains("2 matches"))
}

///|
/// cURL 预览浮层切到明文态时显示 Secret 变量的实际值，脱敏态仍显示 `${VAR}`。
async test "curl preview overlay displays revealed secret values" {
  let req = @collection.Request::new(
    "POST",
    @collection.Url::make("{{baseUrl}}/auth/login"),
  ).with_body(
    @collection.Body::make(
      "raw",
      raw="{\"password\":\"{{password}}\"}",
      raw_language="json",
    ),
  )
  let collection = @collection.Collection::new(
    "curl-secret-preview",
    [@collection.Item::new("login", Some(req))],
    [
      @collection.Variable::new("baseUrl", "http://127.0.0.1:8080"),
      @collection.Variable::new("password", "12345678").with_type(
        Some("secret"),
      ),
    ],
    Json::object(Map([])),
  )
  let state = AppState::new(collection, start=StartConfig::new())
  state.view.move_to(0)
  state.refresh_details_after_action()
  let preview = CurlPreviewState::new()
  let (screen, frame) = frame_fixture()
  draw(screen, { ..frame, details: state.details, curl_preview: Some(preview), })
  let hidden = StringBuilder()
  for r = 0; r < screen.rows; r = r + 1 {
    hidden.write_string(screen.row_string(r))
  }
  let hidden_text = hidden.to_string()
  assert_true(hidden_text.contains("${password}"))
  assert_false(hidden_text.contains("12345678"))
  preview.show_secrets = true
  let (shown_screen, _) = frame_fixture()
  draw(shown_screen, {
    ..frame,
    details: state.details,
    curl_preview: Some(preview),
  })
  let shown = StringBuilder()
  for r = 0; r < shown_screen.rows; r = r + 1 {
    shown.write_string(shown_screen.row_string(r))
  }
  let shown_text = shown.to_string()
  assert_true(shown_text.contains("12345678"))
  assert_false(shown_text.contains("{{password}}"))
  assert_false(shown_text.contains("${password}"))
  assert_true(shown_text.contains("{{baseUrl}}/auth/login"))
}

///|
/// 选中的是文件夹或没有任何请求时，Request 面板不显示 `[Send]`。
async test "request pane hides send button when no request is loaded" {
  let state = test_state()
  state.view.move_to(0)
  state.refresh_details_after_action()
  assert_true(state.details.unwrap().request is None)
  let (screen, frame) = frame_fixture()
  draw(screen, { ..frame, details: state.details, view: state.view, })
  let text = rows_text(screen)
  assert_true(text.contains("auth"))
  assert_false(text.contains("[Send]"))
  // 空工作区占位同样不显示
  let (empty_screen, empty_frame) = empty_frame_fixture()
  draw(empty_screen, empty_frame)
  assert_false(rows_text(empty_screen).contains("[Send]"))
  // 选中真正的请求时恢复显示
  let loaded = test_state()
  loaded.view.move_to(1)
  loaded.refresh_details_after_action()
  let (loaded_screen, _) = frame_fixture()
  draw(loaded_screen, { ..frame, details: loaded.details, view: loaded.view, })
  assert_true(rows_text(loaded_screen).contains("[Send]"))
}

///|
/// Workspace 展开态顶边框显示 `[-]` 折叠按钮；收起态仅画竖直 `workspace` 条带，
/// 不画 Workspace 树内容，右栏从列 1 开始。
async test "workspace collapse button and collapsed vertical rail render" {
  let (screen, frame) = frame_fixture()
  draw(screen, frame)
  let list = frame.layout.pane(List).unwrap()
  assert_true(screen.row_string(list.rect.top).contains("[-]"))
  assert_false(frame.layout.workspace_collapsed)
  let collapsed = Layout::compute(80, 24, workspace_collapsed=true)
  let rail_screen = Screen::new(collapsed.cols, collapsed.rows)
  draw(rail_screen, { ..frame, layout: collapsed, })
  assert_true(collapsed.workspace_collapsed)
  assert_true(collapsed.pane(List) is None)
  assert_eq(collapsed.workspace_rail.left, 0)
  assert_eq(collapsed.workspace_rail.right, 4)
  assert_true(
    rail_screen
    .row_string(collapsed.workspace_rail.top)
    .has_prefix("╭───╮"),
  )
  assert_true(
    rail_screen
    .row_string(collapsed.workspace_rail.bottom)
    .has_prefix("╰───╯"),
  )
  let letters = ["w", "o", "r", "k", "s", "p", "a", "c", "e"]
  let mut idx = 0
  for row = collapsed.workspace_rail.top + 1
      row <= collapsed.workspace_rail.top + 9
      row = row + 1 {
    assert_true(
      rail_screen.row_string(row).has_prefix("│ " + letters[idx] + " │"),
    )
    idx = idx + 1
  }
  assert_true(
    rail_screen
    .row_string(collapsed.workspace_rail.top + 10)
    .has_prefix("│   │"),
  )
  assert_true(rail_screen.row_string(1).contains("Request"))
}
