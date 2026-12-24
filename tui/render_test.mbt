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
      details: state.details,
      response,
      focus: Focus::List,
      detail_scroll: state.detail_scroll,
      help_visible: false,
      response_view: ResponseView::Body,
      folds: Map([]),
      detail_cursor: 0,
      editor: None,
      filter_input: false,
      status: None,
      status_error: false,
      confirm_delete: None,
      importer: None,
      env_editor: None,
    },
  )
}

///|
/// 一整帧：标题行、左栏请求树、右栏请求详情都在。
async test "draw paints header, list and detail" {
  let (screen, frame) = frame_fixture()
  draw(screen, frame)
  let text = rows_text(screen)
  assert_true(text.contains("mpost  moonbit_post demo"))
  assert_true(text.contains("collection"))
  assert_true(text.contains("request"))
  // 请求树的文件夹与请求名
  assert_true(text.contains("auth"))
  assert_true(text.contains("login"))
  assert_true(text.contains("users"))
  // 详情面板：插值后的请求
  assert_true(text.contains("[POST]"))
  assert_true(text.contains("http://127.0.0.1:8080"))
}

///|
/// 光标行用 `>` 标出，非焦点面板用 `:`。
async test "cursor row is marked by arrow or colon" {
  let (screen, frame) = frame_fixture()
  draw(screen, frame)
  let focused = screen.row_string(3)
  assert_true(focused.contains(">"))
  let unfocused_frame = { ..frame, focus: Focus::Detail, }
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
  // 重新用折叠后的 view 画
  frame2.view.collapsed.set("auth", ())
  frame2.view.refresh()
  draw(screen2, frame2)
  assert_true(screen2.row_string(2).contains("+ auth"))
}

///|
/// 响应区：状态码、耗时、body 都画出来；2xx 绿。
async test "received response is painted with status and body" {
  let (screen, frame) = frame_fixture(
    response=ResponseState::Received(test_outcome()),
  )
  draw(screen, frame)
  let text = rows_text(screen)
  assert_true(text.contains("200 OK"))
  assert_true(text.contains("12ms"))
  // P3：JSON 响应格式化后带缩进与空格
  assert_true(text.contains("\"token\": \"abc\""))
  // 标题行右侧的状态标记
  assert_true(screen.row_string(0).contains("200"))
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
/// 窗口太小退化成单栏：详情面板不画，树照常。
async test "narrow terminal drops the detail pane" {
  let layout = Layout::compute(30, 10)
  assert_true(layout.pane(PaneId::Detail) is None)
  let state = test_state()
  let screen = Screen::new(30, 10)
  draw(screen, {
    layout,
    view: state.view,
    title: state.title,
    details: state.details,
    response: state.response,
    focus: Focus::List,
    detail_scroll: state.detail_scroll,
    help_visible: false,
    response_view: ResponseView::Body,
    folds: Map([]),
    detail_cursor: 0,
    editor: None,
    filter_input: false,
    status: None,
    status_error: false,
    confirm_delete: None,
    importer: None,
    env_editor: None,
  })
  assert_true(rows_text(screen).contains("auth"))
}

///|
/// 帮助浮层：`?` 打开时画在主体之上。
async test "help overlay is drawn over the body" {
  let (screen, frame) = frame_fixture()
  let layout = Layout::compute(80, 24, help_visible=true, overlay_title="keys")
  draw(screen, { ..frame, layout, help_visible: true, })
  let text = rows_text(screen)
  assert_true(text.contains("keys"))
  assert_true(text.contains("enter send"))
}

///|
/// 未定义变量标红：请求行前四行用 `style_warn`。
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
    details: state.details,
    response: ResponseState::Idle,
    focus: Focus::List,
    detail_scroll: state.detail_scroll,
    help_visible: false,
    response_view: ResponseView::Body,
    folds: Map([]),
    detail_cursor: 0,
    editor: None,
    filter_input: false,
    status: None,
    status_error: false,
    confirm_delete: None,
    importer: None,
    env_editor: None,
  })
  let text = rows_text(screen)
  assert_true(text.contains("undefined vars: missing"))
  // 详情面板第一行（请求行）带 warn 样式
  let origin_col = layout.detail_inner_origin().0
  let origin_row = layout.detail_inner_origin().1
  assert_eq(screen.style_at(origin_col, origin_row), style_warn)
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
/// 编辑器浮层里的下拉字段画成 `[ GET v ]` / `[ https v ]`（不是文本输入框）。
async test "editor overlay paints dropdown widgets" {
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
    details: state.details,
    response: state.response,
    focus: state.focus,
    detail_scroll: state.detail_scroll,
    help_visible: false,
    response_view: state.response_view,
    folds: state.folds,
    detail_cursor: state.detail_cursor,
    editor: state.editor,
    filter_input: state.filter_input,
    status: state.status,
    status_error: state.status_error,
    confirm_delete: state.confirm_delete,
    importer: state.importer,
    env_editor: state.env_editor,
  })
  let text = rows_text(screen)
  assert_true(text.contains("[ GET v ]"))
  assert_true(text.contains("[ https v ]"))
  assert_true(text.contains("protocol"))
  assert_true(text.contains("uri"))
}
