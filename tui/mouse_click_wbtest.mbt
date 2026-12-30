///|
/// P3 鼠标点击：点请求/响应面板第 N 行 → 落对应光标 + 切焦点；
/// 点两组标签 → 组内单选展开；滚轮只滚不抢焦点；右键折 JSON 节点。

///|
fn mouse_event(
  kind : @input.MouseEventKind,
  row : Int32,
  col : Int32,
) -> @input.MouseEvent {
  @input.MouseEvent::MouseEvent(kind, row, col)
}

///|
/// 造一个带「画面上那一版布局」的状态：80x24，选中 login 并缓存响应。
fn click_state() -> AppState {
  let state = wb_state()
  state.view.move_to(1)
  state.refresh_details_after_action()
  let layout = Layout::compute(80, 24)
  state.view.page_height = max(layout.body_height() - 1, 1)
  state.last_layout = Some(layout)
  state.on_send_done(Some(wb_outcome()), None)
  state
}

///|
/// 左键点请求内容标签 `Headers (7)` → 单选展开 headers，不动树光标；
/// 点击右对齐的 `Settings` / `cURL` 及中间空白区也准确对应。
async test "click request content tab switches single-select" {
  let state = click_state()
  assert_eq(state.request_tab, Some(RequestTab::Body))
  let layout = state.last_layout.unwrap()
  let pane = layout.pane(PaneId::Request).unwrap()
  let strip = state.request_tab_strip(pane.inner_width())
  let row = layout.request_inner_origin().1 + 1 + 1
  // Headers
  let hdr_col = layout.request_inner_origin().0 + strip.items[3].0 + 2
  ignore(
    handle_mouse(
      mouse_event(
        @input.MouseEventKind::Press(@input.MouseButton::Left),
        row,
        hdr_col,
      ),
      state,
    ),
  )
  assert_eq(state.request_tab, Some(RequestTab::Headers))
  assert_eq(state.focus, Focus::List)
  // 点击 Headers 与 Settings 之间的空白不切换标签
  let gap_strip = state.request_tab_strip(pane.inner_width())
  let gap_col = layout.request_inner_origin().0 + gap_strip.items[3].1 + 2
  ignore(
    handle_mouse(
      mouse_event(
        @input.MouseEventKind::Press(@input.MouseButton::Left),
        row,
        gap_col,
      ),
      state,
    ),
  )
  assert_eq(state.request_tab, Some(RequestTab::Headers))
  // 点击右对齐的 Settings
  let set_col = layout.request_inner_origin().0 + gap_strip.items[4].0 + 2
  ignore(
    handle_mouse(
      mouse_event(
        @input.MouseEventKind::Press(@input.MouseButton::Left),
        row,
        set_col,
      ),
      state,
    ),
  )
  assert_eq(state.request_tab, Some(RequestTab::Settings))
  // 点击紧跟 Settings 后面的 cURL
  let curl_strip = state.request_tab_strip(pane.inner_width())
  let curl_col = layout.request_inner_origin().0 + curl_strip.items[5].0 + 2
  ignore(
    handle_mouse(
      mouse_event(
        @input.MouseEventKind::Press(@input.MouseButton::Left),
        row,
        curl_col,
      ),
      state,
    ),
  )
  assert_eq(state.request_tab, Some(RequestTab::Curl))
  assert_eq(state.focus, Focus::List)
}

///|
/// 左键点响应标签行 `[- body]  [+ headers (1)]  [+ raw]` → 单选展开 headers。
async test "click response content tab switches single-select" {
  let state = click_state()
  let layout = state.last_layout.unwrap()
  let row = layout.response_inner_origin().1 + 0 + 1
  let col = layout.response_inner_origin().0 + 9 + 2
  ignore(
    handle_mouse(
      mouse_event(
        @input.MouseEventKind::Press(@input.MouseButton::Left),
        row,
        col,
      ),
      state,
    ),
  )
  assert_eq(state.response_view, Some(ResponseView::Headers))
  assert_eq(state.focus, Focus::List)
  // 再次点击当前展开的 Headers 标签 → 折叠为 None，再点 Raw 重新展开
  ignore(
    handle_mouse(
      mouse_event(
        @input.MouseEventKind::Press(@input.MouseButton::Left),
        row,
        col,
      ),
      state,
    ),
  )
  assert_eq(state.response_view, None)
  let raw_col = layout.response_inner_origin().0 + 21 + 2
  ignore(
    handle_mouse(
      mouse_event(
        @input.MouseEventKind::Press(@input.MouseButton::Left),
        row,
        raw_col,
      ),
      state,
    ),
  )
  assert_eq(state.response_view, Some(ResponseView::Raw))
}

///|
/// 响应体为空时 `▸ Body (empty)` 更宽，左键点 `Raw` 仍能准确命中。
async test "click response raw tab works when response body is empty" {
  let state = click_state()
  state.on_send_done(
    Some({ ..wb_outcome(), status: 204, reason: "No Content", body: b"", }),
    None,
  )
  let layout = state.last_layout.unwrap()
  let row = layout.response_inner_origin().1 + 0 + 1
  let col = layout.response_inner_origin().0 + 31 + 2
  ignore(
    handle_mouse(
      mouse_event(
        @input.MouseEventKind::Press(@input.MouseButton::Left),
        row,
        col,
      ),
      state,
    ),
  )
  assert_eq(state.response_view, Some(ResponseView::Raw))
}

///|
/// 单栏模式下左键点 `Raw` 也能切到 Raw 视图。
async test "click response raw tab works in single column layout" {
  let state = click_state()
  let layout = Layout::compute(45, 24)
  assert_true(layout.single_column)
  state.last_layout = Some(layout)
  state.focus = Focus::Response
  state.single_view = Response
  let pane = layout.pane(PaneId::List).unwrap()
  let row = pane.inner_top() + 0 + 1
  let col = pane.inner_left() + 23 + 2
  ignore(
    handle_mouse(
      mouse_event(
        @input.MouseEventKind::Press(@input.MouseButton::Left),
        row,
        col,
      ),
      state,
    ),
  )
  assert_eq(state.response_view, Some(ResponseView::Raw))
}

///|
/// 左键点 `[+ timeline]` 标签切到 timeline 视图。
async test "click response timeline tab switches to Timeline" {
  let state = click_state()
  let layout = state.last_layout.unwrap()
  let row = layout.response_inner_origin().1 + 0 + 1
  // `▸ Body` (6) + 3 + `Headers (1)` (11) + 3 + `Raw` (3) + 3 = 29 -> Timeline
  let col = layout.response_inner_origin().0 + 29 + 2
  ignore(
    handle_mouse(
      mouse_event(
        @input.MouseEventKind::Press(@input.MouseButton::Left),
        row,
        col,
      ),
      state,
    ),
  )
  assert_eq(state.response_view, Some(ResponseView::Timeline))
}

///|
/// 左键点响应内容区：落响应光标 + 切焦点到响应区（点可折叠节点同时切换折叠态）。
async test "left click on the response pane moves the response cursor" {
  let state = click_state()
  assert_eq(state.focus, Focus::List)
  assert_eq(state.response_cursor, 0)
  let layout = state.last_layout.unwrap()
  let row_second = layout.response_inner_origin().1 + 1 + 1 + 1
  let col = layout.response_inner_origin().0 + 2
  ignore(
    handle_mouse(
      mouse_event(
        @input.MouseEventKind::Press(@input.MouseButton::Left),
        row_second,
        col,
      ),
      state,
    ),
  )
  assert_eq(state.focus, Focus::Response)
  assert_eq(state.response_cursor, 1)
  assert_true(state.folds.is_empty())
  let row_first = layout.response_inner_origin().1 + 1 + 1
  ignore(
    handle_mouse(
      mouse_event(
        @input.MouseEventKind::Press(@input.MouseButton::Left),
        row_first,
        col,
      ),
      state,
    ),
  )
  assert_eq(state.response_cursor, 0)
  assert_false(state.folds.is_empty())
  // 再点一次展开回来
  ignore(
    handle_mouse(
      mouse_event(
        @input.MouseEventKind::Press(@input.MouseButton::Left),
        row_first,
        col,
      ),
      state,
    ),
  )
  assert_true(state.folds.is_empty())
  let body_len = state.pane_content_length(PaneId::Response)
  let row_past_end = layout.response_inner_origin().1 + 4 + body_len + 2 + 1
  ignore(
    handle_mouse(
      mouse_event(
        @input.MouseEventKind::Press(@input.MouseButton::Left),
        row_past_end,
        col,
      ),
      state,
    ),
  )
  assert_eq(state.response_cursor, 0)
}

///|
/// 点边框 / 标题行不落光标：`hit_test` 只认内容区。
async test "clicks on the panel border hit nothing" {
  let layout = Layout::compute(80, 24)
  assert_true(hit_test(layout, 2, 23) is None)
  assert_true(hit_test(layout, 4, 1) is None)
  assert_true(hit_test(layout, 24, 43) is None)
}

///|
/// 滚轮滚响应只滚视口、**不抢焦点**（滚轮后 Enter 仍发送当前选中请求）。
async test "wheel in the response pane scrolls without stealing focus" {
  let state = click_state()
  state.response_scroll.set_content(40)
  let layout = state.last_layout.unwrap()
  let col = layout.response_inner_origin().0 + 2
  let row = layout.response_inner_origin().1 + 4 + 1
  ignore(
    handle_mouse(
      mouse_event(
        @input.MouseEventKind::Scroll(@input.MouseScroll::Down),
        row,
        col,
      ),
      state,
    ),
  )
  assert_eq(state.focus, Focus::List)
  assert_eq(state.response_scroll.offset, scroll_step())
  ignore(apply_action(Action::Send, state))
  assert_eq(state.response, ResponseState::Sending)
}

///|
/// 右键点响应 JSON 根节点 → 折起来；再点一次展开。
async test "right click on a response JSON node folds and unfolds it" {
  let state = click_state()
  let layout = state.last_layout.unwrap()
  let lines = response_lines_for(state.details, state.response, {
    view: state.response_view,
    folds: state.folds,
  })
  let fold_row = foldable_screen_row(lines)
  guard fold_row is Some(fold_row) else {
    fail("fixture response has no foldable JSON node")
  }
  let before = lines.length()
  let origin_col = layout.response_inner_origin().0
  let origin_top = layout.response_inner_origin().1
  let row = origin_top + fold_row + 1
  let col = origin_col + 2
  ignore(
    handle_mouse(
      mouse_event(
        @input.MouseEventKind::Press(@input.MouseButton::Right),
        row,
        col,
      ),
      state,
    ),
  )
  assert_eq(state.focus, Focus::Response)
  assert_false(state.folds.is_empty())
  let after = response_lines_for(state.details, state.response, {
    view: state.response_view,
    folds: state.folds,
  })
  assert_true(after.length() < before)
  ignore(
    handle_mouse(
      mouse_event(
        @input.MouseEventKind::Press(@input.MouseButton::Right),
        row,
        col,
      ),
      state,
    ),
  )
  assert_true(state.folds.is_empty())
}

///|
/// 编辑器 / 过滤输入态下鼠标不穿透：不切焦点、不动光标。
async test "modal states swallow mouse clicks" {
  let state = click_state()
  state.open_editor()
  assert_true(state.editor is Some(_))
  let layout = state.last_layout.unwrap()
  let col = layout.list_inner_origin().0 + 1
  let row = layout.list_inner_origin().1 + 2
  ignore(
    handle_mouse(
      mouse_event(
        @input.MouseEventKind::Press(@input.MouseButton::Left),
        row,
        col,
      ),
      state,
    ),
  )
  assert_eq(state.focus, Focus::List)
  assert_eq(state.view.cursor, 1)
  state.editor = None
  state.filter_input = true
  ignore(
    handle_mouse(
      mouse_event(
        @input.MouseEventKind::Press(@input.MouseButton::Left),
        row,
        col,
      ),
      state,
    ),
  )
  assert_eq(state.view.cursor, 1)
}

///|
/// 编辑器里点击 `[METHOD v]` 展开下拉框，再点击选项直接选中对应方法。
async test "click method pill opens dropdown and click item selects method" {
  let state = click_state()
  state.open_editor()
  let editor = state.editor.unwrap()
  let layout = state.last_layout.unwrap()
  let req_pane = layout.pane(PaneId::Request).unwrap()
  // 点击第 0 行 `[POST v]`（1-based 坐标）
  ignore(
    handle_mouse(
      mouse_event(
        @input.MouseEventKind::Press(@input.MouseButton::Left),
        req_pane.inner_top() + 0 + 1,
        req_pane.inner_left() + 2,
      ),
      state,
    ),
  )
  assert_true(editor.method_menu_open)
  let rect = method_dropdown_rect(layout).unwrap()
  // 点击第 5 项 DELETE（下标 4，转为 1-based 坐标）
  ignore(
    handle_mouse(
      mouse_event(
        @input.MouseEventKind::Press(@input.MouseButton::Left),
        rect.top + 1 + 4 + 1,
        rect.left + 3,
      ),
      state,
    ),
  )
  assert_false(editor.method_menu_open)
  assert_eq(editor.verb(), "DELETE")
  assert_eq(editor.active, EditField::Url)
}

///|
/// 浏览态 auth 标签下点击类型行进入编辑态，再点击展开 auth 下拉框并选中选项（与请求方法一致）。
async test "click auth type enters edit mode and second click opens dropdown" {
  let state = click_state()
  state.request_tab = Some(RequestTab::Auth)
  let layout = state.last_layout.unwrap()
  let req_pane = layout.pane(PaneId::Request).unwrap()
  // 1st click on content row 0 (`[none]`, 1-based row = inner_top + 2 + 1)
  let row = req_pane.inner_top() + 2 + 1
  let col = req_pane.inner_left() + 2
  ignore(
    handle_mouse(
      mouse_event(
        @input.MouseEventKind::Press(@input.MouseButton::Left),
        row,
        col,
      ),
      state,
    ),
  )
  let editor = state.editor.unwrap()
  assert_eq(editor.tab, Some(RequestTab::Auth))
  assert_eq(editor.active, EditField::AuthType)
  assert_false(editor.auth_menu_open)
  // 2nd click on `[none v]` opens dropdown
  ignore(
    handle_mouse(
      mouse_event(
        @input.MouseEventKind::Press(@input.MouseButton::Left),
        row,
        col,
      ),
      state,
    ),
  )
  assert_true(editor.auth_menu_open)
  let rect = auth_dropdown_rect(layout).unwrap()
  // Click 2nd item (`bearer`, index 1)
  ignore(
    handle_mouse(
      mouse_event(
        @input.MouseEventKind::Press(@input.MouseButton::Left),
        rect.top + 1 + 1 + 1,
        rect.left + 3,
      ),
      state,
    ),
  )
  assert_false(editor.auth_menu_open)
  assert_eq(editor.auth_type, AuthType::Bearer)
  assert_eq(editor.active, EditField::AuthField1)
}

///|
/// 帮助浮层开着时单击只关浮层，不穿透到下面的列表。
async test "click closes the help overlay instead of selecting a row" {
  let state = click_state()
  state.help_visible = true
  let layout = state.last_layout.unwrap()
  let col = layout.list_inner_origin().0 + 1
  let row = layout.list_inner_origin().1 + 2
  ignore(
    handle_mouse(
      mouse_event(
        @input.MouseEventKind::Press(@input.MouseButton::Left),
        row,
        col,
      ),
      state,
    ),
  )
  assert_false(state.help_visible)
  assert_eq(state.view.cursor, 1)
  assert_eq(state.focus, Focus::List)
}

///|
/// 左键点请求区 JSON 根节点 → 折起来；再点一次展开。
async test "left click on a request JSON node folds and unfolds it" {
  let state = click_state()
  let layout = state.last_layout.unwrap()
  let origin_col = layout.request_inner_origin().0
  let origin_top = layout.request_inner_origin().1
  // request_header_rows(Some(Body)) == 2，raw body 首行是 `[json]` 徽标、
  // 第 0 行内容 `- {` 在它下一行
  let row = origin_top + 2 + 2
  let col = origin_col + 2
  ignore(
    handle_mouse(
      mouse_event(
        @input.MouseEventKind::Press(@input.MouseButton::Left),
        row,
        col,
      ),
      state,
    ),
  )
  assert_eq(state.focus, Focus::Request)
  assert_true(state.folds.contains("req:$"))
  ignore(
    handle_mouse(
      mouse_event(
        @input.MouseEventKind::Press(@input.MouseButton::Left),
        row,
        col,
      ),
      state,
    ),
  )
  assert_false(state.folds.contains("req:$"))
}

///|
/// 找第一条可折叠（`fold_path` 非空）的行在响应区内的相对行。
fn foldable_screen_row(lines : Array[DetailLine]) -> Int32? {
  for index, line in lines {
    if line.fold_path is Some(_) {
      return Some(index)
    }
  }
  None
}

///|
/// 鼠标点击 `[+ params]` 切换参数标签，编辑态点击 body 模式下拉框并选择 `file`。
async test "click params tab and body mode dropdown" {
  let state = click_state()
  let layout = state.last_layout.unwrap()
  let req_pane = layout.pane(PaneId::Request).unwrap()
  // 标签行：`Params   ▸ Body   Auth   Headers (7)`，点击第 1 个标签 `Params`
  let tab_row = req_pane.inner_top() + 1 + 1
  let params_col = req_pane.inner_left() + 1 + 2
  ignore(
    handle_mouse(
      mouse_event(
        @input.MouseEventKind::Press(@input.MouseButton::Left),
        tab_row,
        params_col,
      ),
      state,
    ),
  )
  assert_eq(state.request_tab, Some(RequestTab::Params))
  // 切回 Body 并进入编辑态
  state.request_tab = Some(RequestTab::Body)
  ignore(apply_action(Action::Edit, state))
  let editor = state.editor.unwrap()
  let mode_row = req_pane.inner_top() + 2 + 1
  let mode_col = req_pane.inner_left() + 3
  ignore(
    handle_mouse(
      mouse_event(
        @input.MouseEventKind::Press(@input.MouseButton::Left),
        mode_row,
        mode_col,
      ),
      state,
    ),
  )
  assert_true(editor.body_menu_open)
  let rect = body_dropdown_rect(layout).unwrap()
  let mut file_index = 0
  for i, label in body_mode_options() {
    if label == BodyMode::File.label() {
      file_index = i
    }
  }
  ignore(
    handle_mouse(
      mouse_event(
        @input.MouseEventKind::Press(@input.MouseButton::Left),
        rect.top + 1 + file_index + 1,
        rect.left + 3,
      ),
      state,
    ),
  )
  assert_false(editor.body_menu_open)
  assert_eq(editor.body_mode, BodyMode::File)
  assert_eq(editor.active, EditField::BodyFile)
}

///|
/// 浏览态与编辑态下左键点击 `▸ Builtin (n)` / `▾ Builtin (n)` 可展开/隐藏内置请求头；
/// 点击内置/自定义勾选框可切换启用状态；双击自定义请求头可直接进入编辑模式。
async test "click builtin headers toggle in browse and edit modes" {
  let state = click_state()
  state.request_tab = Some(RequestTab::Headers)
  assert_false(state.show_builtin_headers)
  let layout = state.last_layout.unwrap()
  let req_pane = layout.pane(PaneId::Request).unwrap()
  // 浏览态：内置切换行在最前面（第 2 行），
  // 其下是 `  Custom (n)` 分组标签（第 3 行），自定义头在下方第 4 行起
  let toggle_row = req_pane.inner_top() + 2 + 1
  let toggle_col = req_pane.inner_left() + 3
  ignore(
    handle_mouse(
      mouse_event(
        @input.MouseEventKind::Press(@input.MouseButton::Left),
        toggle_row,
        toggle_col,
      ),
      state,
    ),
  )
  assert_true(state.show_builtin_headers)
  assert_eq(state.focus, Focus::List)
  // 模拟重绘后布局按请求内容扩高，然后点击第 5 行 `[*] Content-Type (overridden)` 取消勾选
  state.last_layout = Some(
    Layout::compute(
      80,
      24,
      show_response=state.response != ResponseState::Idle,
      editing=state.editor is Some(_),
    ),
  )
  ignore(
    handle_mouse(
      mouse_event(
        @input.MouseEventKind::Press(@input.MouseButton::Left),
        toggle_row + 2,
        toggle_col,
      ),
      state,
    ),
  )
  assert_false(
    state.details.unwrap().request.unwrap().disabled_builtins.is_empty(),
  )
  // 再点一次恢复勾选，然后收起内置头
  ignore(
    handle_mouse(
      mouse_event(
        @input.MouseEventKind::Press(@input.MouseButton::Left),
        toggle_row + 2,
        toggle_col,
      ),
      state,
    ),
  )
  assert_true(
    state.details.unwrap().request.unwrap().disabled_builtins.is_empty(),
  )
  ignore(
    handle_mouse(
      mouse_event(
        @input.MouseEventKind::Press(@input.MouseButton::Left),
        toggle_row,
        toggle_col,
      ),
      state,
    ),
  )
  assert_false(state.show_builtin_headers)
  // 浏览态点击自定义头 `[*]` 勾选框（第 6 行，第 1 列）可禁用自定义头，再点恢复启用
  let custom_row = req_pane.inner_top() + 4 + 1
  ignore(
    handle_mouse(
      mouse_event(
        @input.MouseEventKind::Press(@input.MouseButton::Left),
        custom_row,
        req_pane.inner_left() + 2,
      ),
      state,
    ),
  )
  assert_false(
    state.details.unwrap().request.unwrap().custom_header_items()[0].enabled,
  )
  ignore(
    handle_mouse(
      mouse_event(
        @input.MouseEventKind::Press(@input.MouseButton::Left),
        custom_row,
        req_pane.inner_left() + 2,
      ),
      state,
    ),
  )
  assert_true(
    state.details.unwrap().request.unwrap().custom_header_items()[0].enabled,
  )
  // 浏览态双击自定义请求头的 key/value 区域（col_in_pane >= 4）直接进入编辑态对应字段
  let key_col = req_pane.inner_left() + 8
  ignore(
    handle_mouse(
      mouse_event(
        @input.MouseEventKind::Press(@input.MouseButton::Left),
        custom_row,
        key_col,
      ),
      state,
    ),
  )
  assert_true(state.editor is None)
  ignore(
    handle_mouse(
      mouse_event(
        @input.MouseEventKind::Press(@input.MouseButton::Left),
        custom_row,
        key_col,
      ),
      state,
    ),
  )
  let editor = state.editor.unwrap()
  assert_eq(editor.tab, Some(RequestTab::Headers))
  assert_eq(editor.header_index, 0)
  assert_eq(editor.active, EditField::HeaderKey)
  // 编辑态点击 `[+ builtin]` 展开，再点击只读内置行只切换其勾选框，不改 editor.headers
  let hdr_count_before = editor.headers.length()
  ignore(
    handle_mouse(
      mouse_event(
        @input.MouseEventKind::Press(@input.MouseButton::Left),
        toggle_row,
        toggle_col,
      ),
      state,
    ),
  )
  assert_true(editor.show_builtin_headers)
  assert_eq(editor.active, EditField::BuiltinHeaders)
  ignore(
    handle_mouse(
      mouse_event(
        @input.MouseEventKind::Press(@input.MouseButton::Left),
        toggle_row + 2,
        toggle_col,
      ),
      state,
    ),
  )
  assert_eq(editor.headers.length(), hdr_count_before)
  assert_eq(editor.active, EditField::BuiltinItem)
  assert_false(editor.disabled_builtins.is_empty())
}

///|
/// 标签行溢出时：点右箭头 `›` 滚一档（不抢焦点），滚开后左箭头 `‹` 出现，
/// 横向滚轮也能滚回开头；标签文字全程不降级。
async test "tab row arrows and horizontal wheel scroll the tab strip" {
  let state = click_state()
  // 用 64 列窄窗让请求标签行溢出（右栏 41 列）
  let layout = Layout::compute(64, 24)
  state.last_layout = Some(layout)
  let req_pane = layout.pane(PaneId::Request).unwrap()
  let tab_row = req_pane.inner_top() + 1 + 1
  let right_arrow_col = req_pane.inner_left() + req_pane.inner_width()
  assert_eq(state.request_tab_hscroll, 0)
  ignore(
    handle_mouse(
      mouse_event(
        @input.MouseEventKind::Press(@input.MouseButton::Left),
        tab_row,
        right_arrow_col,
      ),
      state,
    ),
  )
  assert_true(state.request_tab_hscroll > 0)
  // 点箭头不抢焦点、不改展开的标签
  assert_eq(state.focus, Focus::List)
  assert_eq(state.request_tab, Some(RequestTab::Body))
  // 横向滚轮一档一格（吸附到标签边界）：连按几次能滚回开头
  for _ in 0..<4 {
    ignore(
      handle_mouse(
        mouse_event(
          @input.MouseEventKind::Scroll(@input.MouseScroll::Left),
          tab_row,
          req_pane.inner_left() + 2,
        ),
        state,
      ),
    )
  }
  assert_eq(state.request_tab_hscroll, 0)
  // 横向滚轮向右再滚一档
  ignore(
    handle_mouse(
      mouse_event(
        @input.MouseEventKind::Scroll(@input.MouseScroll::Right),
        tab_row,
        req_pane.inner_left() + 2,
      ),
      state,
    ),
  )
  assert_true(state.request_tab_hscroll > 0)
}

///|
/// 空工作区时，点击右栏占位提示里的 `[a]` / `[o]` 可直接进入新建编辑态或导入浮层；
/// 且空工作区或未发送请求时不显示 `resp` 面板。
async test "click placeholder o/a enters importer or new editor and shows compact idle response" {
  let empty = @collection.Collection::new("empty", [], [], Json::object({}))
  let state = AppState::new(
    empty,
    start=StartConfig::new(),
    backend=Some(fn(_) { EffectOutcome::done() }),
  )
  assert_false(state.should_show_response())
  state.last_layout = Some(
    Layout::compute(80, 24, show_response=state.should_show_response()),
  )
  let layout = state.last_layout.unwrap()
  let resp_pane = layout.pane(PaneId::Response).unwrap()
  assert_eq(resp_pane.rect.height(), 3)
  let req_pane = layout.pane(PaneId::Request).unwrap()
  let hint_row = req_pane.inner_top() + 0 + 1
  // 单击 `o import` 进入导入选择器
  let o_col = req_pane.inner_left() + 1 + 1
  ignore(
    handle_mouse(
      mouse_event(
        @input.MouseEventKind::Press(@input.MouseButton::Left),
        hint_row,
        o_col,
      ),
      state,
    ),
  )
  assert_true(state.importer is Some(_))
  // 关掉导入后，单击 `a new`（偏移 13 列起）直接进入新建编辑态
  state.importer = None
  let a_col = req_pane.inner_left() + 13 + 1
  ignore(
    handle_mouse(
      mouse_event(
        @input.MouseEventKind::Press(@input.MouseButton::Left),
        hint_row,
        a_col,
      ),
      state,
    ),
  )
  assert_true(state.editor is Some(_))
  // 有选中请求但未发送（Idle）时显示 3 行紧凑 Idle 锚点；发完收到响应后展开
  let req_state = wb_state()
  req_state.view.move_to(1)
  req_state.refresh_details_after_action()
  assert_false(req_state.should_show_response())
  let req_layout = Layout::compute(
    80,
    24,
    show_response=req_state.should_show_response(),
  )
  assert_eq(req_layout.pane(PaneId::Response).unwrap().rect.height(), 3)
  let sent_state = click_state()
  assert_true(sent_state.should_show_response())
  let sent_layout = Layout::compute(
    80,
    24,
    show_response=sent_state.should_show_response(),
  )
  assert_true(sent_layout.pane(PaneId::Response) is Some(_))
}

///|
/// 浏览态 `params` 标签下双击 `(none)` 或已有参数行可直接进入编辑态并聚焦对应字段。
async test "double click params row enters edit mode on ParamKey or ParamValue" {
  // 1. 空态 `(none)` 双击进入编辑态并新增一条参数
  let empty_state = click_state()
  empty_state.request_tab = Some(RequestTab::Params)
  let layout = empty_state.last_layout.unwrap()
  let req_pane = layout.pane(PaneId::Request).unwrap()
  let row0 = req_pane.inner_top() + 2 + 1
  let col_key = req_pane.inner_left() + 2
  ignore(
    handle_mouse(
      mouse_event(
        @input.MouseEventKind::Press(@input.MouseButton::Left),
        row0,
        col_key,
      ),
      empty_state,
    ),
  )
  assert_true(empty_state.editor is None)
  ignore(
    handle_mouse(
      mouse_event(
        @input.MouseEventKind::Press(@input.MouseButton::Left),
        row0,
        col_key,
      ),
      empty_state,
    ),
  )
  let empty_editor = empty_state.editor.unwrap()
  assert_eq(empty_editor.tab, Some(RequestTab::Params))
  assert_eq(empty_editor.params.length(), 1)
  assert_eq(empty_editor.active, EditField::ParamKey)

  // 2. 已有参数时：双击 value 列聚焦 ParamValue，双击 key 列聚焦 ParamKey
  let param_json =
    #|{
    #|  "info": { "name": "test" },
    #|  "item": [
    #|    {
    #|      "name": "list",
    #|      "request": {
    #|        "method": "GET",
    #|        "header": [],
    #|        "url": {
    #|          "raw": "http://127.0.0.1:8080/users?page=1&limit=20",
    #|          "query": [
    #|            { "key": "page", "value": "1" },
    #|            { "key": "limit", "value": "20" }
    #|          ]
    #|        }
    #|      }
    #|    }
    #|  ]
    #|}
  let state = AppState::new(
    @collection.parse_collection_json(param_json),
    start=StartConfig::new(),
  )
  state.view.move_to(0)
  state.refresh_details_after_action()
  state.last_layout = Some(Layout::compute(80, 24))
  state.request_tab = Some(RequestTab::Params)
  // 第 2 条参数行（index 1）的 value 列（pad_w = max(5, 0) + 2 = 7）
  let row1 = req_pane.inner_top() + 3 + 1
  let col_val = req_pane.inner_left() + 1 + 10
  ignore(
    handle_mouse(
      mouse_event(
        @input.MouseEventKind::Press(@input.MouseButton::Left),
        row1,
        col_val,
      ),
      state,
    ),
  )
  assert_true(state.editor is None)
  ignore(
    handle_mouse(
      mouse_event(
        @input.MouseEventKind::Press(@input.MouseButton::Left),
        row1,
        col_val,
      ),
      state,
    ),
  )
  let editor = state.editor.unwrap()
  assert_eq(editor.tab, Some(RequestTab::Params))
  assert_eq(editor.active, EditField::ParamValue)

  // 切回浏览态再双击第 1 行 key 列
  state.editor = None
  ignore(
    handle_mouse(
      mouse_event(
        @input.MouseEventKind::Press(@input.MouseButton::Left),
        row0,
        col_key,
      ),
      state,
    ),
  )
  assert_true(state.editor is None)
  ignore(
    handle_mouse(
      mouse_event(
        @input.MouseEventKind::Press(@input.MouseButton::Left),
        row0,
        col_key,
      ),
      state,
    ),
  )
  let editor2 = state.editor.unwrap()
  assert_eq(editor2.tab, Some(RequestTab::Params))
  assert_eq(editor2.active, EditField::ParamKey)
}

///|
/// 浏览态 `body` 标签下：
/// - 点击第 0 行（模式徽标）进入编辑态并聚焦 `BodyMode`，再点展开下拉框（与 `auth` 一致）
/// - 双击非折叠 raw body 行直接进入编辑态并聚焦 `Body`
/// - 双击 `urlencoded` 表单行直接进入编辑态并聚焦对应 `FormKey` / `FormValue`
async test "click body mode and double click body content enters edit mode" {
  // 1. 点击 `[json]` 徽标行进入编辑态 BodyMode，再点展开下拉框
  let state = click_state()
  state.request_tab = Some(RequestTab::Body)
  let layout = state.last_layout.unwrap()
  let req_pane = layout.pane(PaneId::Request).unwrap()
  let mode_row = req_pane.inner_top() + 2 + 1
  let col = req_pane.inner_left() + 3
  ignore(
    handle_mouse(
      mouse_event(
        @input.MouseEventKind::Press(@input.MouseButton::Left),
        mode_row,
        col,
      ),
      state,
    ),
  )
  let editor = state.editor.unwrap()
  assert_eq(editor.tab, Some(RequestTab::Body))
  assert_eq(editor.active, EditField::BodyMode)
  assert_false(editor.body_menu_open)
  ignore(
    handle_mouse(
      mouse_event(
        @input.MouseEventKind::Press(@input.MouseButton::Left),
        mode_row,
        col,
      ),
      state,
    ),
  )
  assert_true(editor.body_menu_open)

  // 2. 双击 raw JSON 的非折叠叶子行（第 2 行 `"username": ...`，content_row = 2）直接进入 Body 编辑
  let raw_state = click_state()
  raw_state.request_tab = Some(RequestTab::Body)
  raw_state.last_layout = Some(
    Layout::compute(
      80,
      24,
      show_response=raw_state.response != ResponseState::Idle,
      editing=raw_state.editor is Some(_),
    ),
  )
  let raw_req_pane = raw_state.last_layout
    .unwrap()
    .pane(PaneId::Request)
    .unwrap()
  let leaf_row = raw_req_pane.inner_top() + 4 + 1
  ignore(
    handle_mouse(
      mouse_event(
        @input.MouseEventKind::Press(@input.MouseButton::Left),
        leaf_row,
        col,
      ),
      raw_state,
    ),
  )
  assert_true(raw_state.editor is None)
  ignore(
    handle_mouse(
      mouse_event(
        @input.MouseEventKind::Press(@input.MouseButton::Left),
        leaf_row,
        col,
      ),
      raw_state,
    ),
  )
  let raw_editor = raw_state.editor.unwrap()
  assert_eq(raw_editor.tab, Some(RequestTab::Body))
  assert_eq(raw_editor.active, EditField::Body)

  // 3. urlencoded 表单：双击第 1 条的 value 列直接进入编辑态 FormValue
  let form_json =
    #|{
    #|  "info": { "name": "test" },
    #|  "item": [
    #|    {
    #|      "name": "token",
    #|      "request": {
    #|        "method": "POST",
    #|        "header": [],
    #|        "body": {
    #|          "mode": "urlencoded",
    #|          "urlencoded": [
    #|            { "key": "grant_type", "value": "password" },
    #|            { "key": "scope", "value": "read" }
    #|          ]
    #|        },
    #|        "url": { "raw": "http://127.0.0.1:8080/oauth/token" }
    #|      }
    #|    }
    #|  ]
    #|}
  let form_state = AppState::new(
    @collection.parse_collection_json(form_json),
    start=StartConfig::new(),
  )
  form_state.view.move_to(0)
  form_state.refresh_details_after_action()
  form_state.last_layout = Some(Layout::compute(80, 24))
  form_state.request_tab = Some(RequestTab::Body)
  let form_req_pane = form_state.last_layout
    .unwrap()
    .pane(PaneId::Request)
    .unwrap()
  let form_row0 = form_req_pane.inner_top() + 3 + 1
  let form_val_col = form_req_pane.inner_left() + 1 + 15
  ignore(
    handle_mouse(
      mouse_event(
        @input.MouseEventKind::Press(@input.MouseButton::Left),
        form_row0,
        form_val_col,
      ),
      form_state,
    ),
  )
  assert_true(form_state.editor is None)
  ignore(
    handle_mouse(
      mouse_event(
        @input.MouseEventKind::Press(@input.MouseButton::Left),
        form_row0,
        form_val_col,
      ),
      form_state,
    ),
  )
  let form_editor = form_state.editor.unwrap()
  assert_eq(form_editor.tab, Some(RequestTab::Body))
  assert_eq(form_editor.active, EditField::FormValue)
}

///|
/// 请求顶线末尾 `[SEND]` 可点击发送（不再在命令带右上角）。
async test "click request title end SEND sends the selected request" {
  let state = click_state()
  state.response = ResponseState::Idle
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
  assert_eq(state.response, ResponseState::Sending)
}

///|
/// 点 auth 标签类型行末尾的 `[show secrets]` / `[hide secrets]` 只切换遮蔽，
/// 不进编辑态；编辑态里点同一个按钮也不展开 auth 下拉菜单。
async test "click auth secrets toggle in browse and edit modes" {
  let req = @collection.Request::new(
    "GET",
    @collection.Url::make("https://api.example.com/me"),
  ).with_auth(@collection.Auth::make("bearer", Map([("token", "sec-123")])))
  let collection = @collection.Collection::new(
    "auth-click",
    [@collection.Item::new("me", Some(req))],
    [],
    Json::object(Map([])),
  )
  let state = AppState::new(collection, start=StartConfig::new())
  state.view.move_to(0)
  state.refresh_details_after_action()
  state.request_tab = Some(RequestTab::Auth)
  let layout = Layout::compute(
    80,
    24,
    show_response=state.response != ResponseState::Idle,
    editing=state.editor is Some(_),
  )
  state.last_layout = Some(layout)
  let req_pane = layout.pane(PaneId::Request).unwrap()
  let row = req_pane.inner_top() + 2 + 1
  // `[bearer]  [show secrets]`：按钮从内容列 10 开始
  let col = req_pane.inner_left() + 10 + 4 + 1
  assert_false(state.show_auth_secrets)
  ignore(
    handle_mouse(
      mouse_event(
        @input.MouseEventKind::Press(@input.MouseButton::Left),
        row,
        col,
      ),
      state,
    ),
  )
  assert_true(state.show_auth_secrets)
  assert_true(state.editor is None)
  let shown_text = state.request_view_lines().map(fn(l) { l.text() }).join("\n")
  assert_true(shown_text.contains("[hide secrets]"))
  assert_true(shown_text.contains("sec-123"))
  ignore(
    handle_mouse(
      mouse_event(
        @input.MouseEventKind::Press(@input.MouseButton::Left),
        row,
        col,
      ),
      state,
    ),
  )
  assert_false(state.show_auth_secrets)
  let hidden_text = state
    .request_view_lines()
    .map(fn(l) { l.text() })
    .join("\n")
  assert_true(hidden_text.contains("[show secrets]"))
  assert_false(hidden_text.contains("sec-123"))
  // 进编辑态后默认重新隐藏，点按钮切换且不打开 auth 类型下拉框
  ignore(apply_action(Action::Edit, state))
  let editor = state.editor.unwrap()
  assert_eq(editor.tab, Some(RequestTab::Auth))
  assert_false(editor.show_auth_secrets)
  ignore(
    handle_mouse(
      mouse_event(
        @input.MouseEventKind::Press(@input.MouseButton::Left),
        row,
        col,
      ),
      state,
    ),
  )
  assert_true(editor.show_auth_secrets)
  assert_false(editor.auth_menu_open)
  let edit_shown = editor_lines(editor).map(fn(l) { l.text() }).join("\n")
  assert_true(edit_shown.contains("[hide secrets]"))
  assert_true(edit_shown.contains("sec-123"))
}

///|
/// 点顶栏 `[Settings]` 入口 → 打开 workspace 设置浮层。
async test "click top bar [Settings] opens workspace settings" {
  let state = AppState::new(
    wb_collection(),
    start=StartConfig::new(),
    backend=Some(fn(_) { EffectOutcome::done() }),
  )
  let layout = Layout::compute(80, 24)
  state.last_layout = Some(layout)
  ignore(
    handle_mouse(
      mouse_event(
        @input.MouseEventKind::Press(@input.MouseButton::Left),
        layout.header_row + 1,
        layout.cols - 3,
      ),
      state,
    ),
  )
  let editor = state.settings_editor.unwrap()
  assert_eq(editor.title(), "Workspace Settings")
}

///|
/// 浏览态 `settings` 标签内容行点击直接进入就地编辑态并聚焦对应字段（不弹浮层）。
async test "click settings tab content row enters inline settings editor" {
  let state = click_state()
  state.request_tab = Some(RequestTab::Settings)
  let layout = Layout::compute(80, 24)
  state.last_layout = Some(layout)
  let pane = layout.pane(PaneId::Request).unwrap()
  // 固定头部 2 行（请求行 / 标签行），内容行 3 是 verify_tls
  let row = pane.inner_top() + 2 + 3 + 1
  let col = pane.inner_left() + 3
  ignore(
    handle_mouse(
      mouse_event(
        @input.MouseEventKind::Press(@input.MouseButton::Left),
        row,
        col,
      ),
      state,
    ),
  )
  assert_true(state.settings_editor is None)
  let editor = state.editor.unwrap()
  assert_eq(editor.tab, Some(RequestTab::Settings))
  assert_eq(editor.active, EditField::SettingVerifyTls)
}

///|
/// 顶栏点击 `env: dev` 打开 Environments 管理器（而不是误开 Workspace Settings）。
async test "click top bar env label opens env manager" {
  let state = AppState::new(
    wb_collection(),
    start=StartConfig::new(),
    backend=Some(fn(_) { EffectOutcome::done() }),
    workspace_paths=WorkspacePaths::new(
      config=Some("/work/demo/.mpost"),
      env=Some("/work/demo/.mpost/env/dev.json"),
    ),
  )
  let layout = Layout::compute(80, 24)
  state.last_layout = Some(layout)
  let screen = Screen::new(80, 24)
  let frame = Frame::{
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
    command_palette: None,
    curl_preview: None,
    import_summary: None,
    confirm_unsaved: None,
    response_stale: false,
    active_env: state.active_env,
    active_streams: [],
    response_wrap: true,
    response_search_input: false,
    response_search_query: "",
    show_welcome: false,
    read_only: false,
    accessible: false,
    theme: ThemeMode::Dark,
    spinner_tick: 0,
  }
  draw(screen, frame)
  let env_col0 = screen.row_string(0).find("env: dev").unwrap()
  ignore(
    handle_mouse(
      mouse_event(
        @input.MouseEventKind::Press(@input.MouseButton::Left),
        layout.header_row + 1,
        env_col0 + 2,
      ),
      state,
    ),
  )
  assert_true(state.env_manager is Some(_))
  assert_true(state.settings_editor is None)
}

///|
/// Workspace Settings 弹窗支持鼠标点击切换字段、翻转布尔开关、直接选中 Path Display 选项。
async test "click inside settings editor switches fields, bools, and path mode" {
  let state = AppState::new(
    wb_collection(),
    start=StartConfig::new(),
    backend=Some(fn(_) { EffectOutcome::done() }),
  )
  let layout = Layout::compute(80, 24)
  state.last_layout = Some(layout)
  state.open_settings_editor()
  let pane = centered_popup_pane(layout, "Workspace Settings", 60, 13).unwrap()
  let editor = state.settings_editor.unwrap()
  assert_eq(editor.active, 0)
  // 点击 connect_timeout_ms（内行 1）
  ignore(
    handle_mouse(
      mouse_event(
        @input.MouseEventKind::Press(@input.MouseButton::Left),
        pane.inner_top() + 1 + 1,
        pane.inner_left() + 5 + 1,
      ),
      state,
    ),
  )
  assert_eq(editor.active, 1)
  // 点击 verify_tls（内行 3）：选中并翻转 true -> false
  ignore(
    handle_mouse(
      mouse_event(
        @input.MouseEventKind::Press(@input.MouseButton::Left),
        pane.inner_top() + 3 + 1,
        pane.inner_left() + 5 + 1,
      ),
      state,
    ),
  )
  assert_eq(editor.active, 3)
  assert_eq(editor.fields[3].text(), "false")
  // 点击 Path Display 的 `home` 选项（内行 6）
  ignore(
    handle_mouse(
      mouse_event(
        @input.MouseEventKind::Press(@input.MouseButton::Left),
        pane.inner_top() + 6 + 1,
        pane.inner_left() + 30 + 1,
      ),
      state,
    ),
  )
  assert_eq(editor.active, 5)
  assert_eq(editor.path_mode, PathDisplayMode::Home)
}

///|
/// Environments 管理器弹窗支持鼠标点击选择/二次点击激活以及切换 secrets 显隐。
async test "click inside env manager selects, activates, and toggles secrets" {
  let state = AppState::new(
    wb_collection(),
    start=StartConfig::new(),
    backend=Some(fn(_) { EffectOutcome::done() }),
  )
  let layout = Layout::compute(80, 24)
  state.last_layout = Some(layout)
  state.env_info = EnvInfo::new(Some("dev"), [
    EnvEntry::new("dev", [("token", "secret-1")], secrets=["token"]),
    EnvEntry::new("prod", [("token", "secret-2")], secrets=["token"]),
  ])
  state.env_manager = Some(EnvManagerState::from_info(state.env_info))
  let manager = state.env_manager.unwrap()
  let pane = centered_popup_pane(layout, "Environments", 70, 14).unwrap()
  let (left, top, _, _, _, _, right_left, right_w) = env_manager_inner_layout(
    pane, false,
  )
  // 点击右上角 [show secrets]
  ignore(
    handle_mouse(
      mouse_event(
        @input.MouseEventKind::Press(@input.MouseButton::Left),
        top + 1,
        right_left + right_w - 2 + 1,
      ),
      state,
    ),
  )
  assert_true(manager.show_secrets)
  // 点击左侧第 2 行（prod）：第一次选中预览，第二次激活
  assert_eq(manager.cursor, 1)
  ignore(
    handle_mouse(
      mouse_event(
        @input.MouseEventKind::Press(@input.MouseButton::Left),
        top + 3 + 1,
        left + 3 + 1,
      ),
      state,
    ),
  )
  assert_eq(manager.cursor, 2)
  assert_true(state.env_manager is Some(_))
  ignore(
    handle_mouse(
      mouse_event(
        @input.MouseEventKind::Press(@input.MouseButton::Left),
        top + 3 + 1,
        left + 3 + 1,
      ),
      state,
    ),
  )
  assert_true(state.env_manager is None)
  assert_true(state.pending_effect is Some(Effect::ActivateEnv(Some("prod"))))
}

///|
/// 编辑态 request_tab_strip 包含 Settings 且点击标签后 editor.active 同步落到对应标签，
/// 并且光标进出 Tab 行时标签位置不再横跳 2 列。
async test "edit mode tab click updates active field and keeps strip positions stable" {
  let state = click_state()
  state.open_editor()
  let editor = state.editor.unwrap()
  let layout = state.last_layout.unwrap()
  let pane = layout.pane(PaneId::Request).unwrap()
  // request_tab_strip 在编辑态必须包含 Settings（共 5 项）
  let strip = state.request_tab_strip(pane.inner_width())
  assert_eq(strip.items.length(), 5)
  // 切换 active = Tab / Url 时，标签起始列位置完全一致
  editor.active = EditField::Tab
  let tab_line_focused = editor_lines(editor, max_width=pane.inner_width())[1].text()
  editor.active = EditField::Url
  let tab_line_unfocused = editor_lines(editor, max_width=pane.inner_width())[1].text()
  assert_eq(
    tab_line_focused.find("Params").unwrap(),
    tab_line_unfocused.find("Params").unwrap(),
  )
  // 点击 Auth 标签后，editor.tab 与 editor.active 同步切换
  let auth_col_in_pane = 2 + strip.items[2].0 + 1
  ignore(
    handle_mouse(
      mouse_event(
        @input.MouseEventKind::Press(@input.MouseButton::Left),
        pane.inner_top() + 1 + 1,
        pane.inner_left() + auth_col_in_pane + 1,
      ),
      state,
    ),
  )
  assert_eq(editor.tab, Some(RequestTab::Auth))
  assert_eq(editor.active, EditField::AuthType)
  // 点击 Headers 标签后，editor.tab 与 editor.active 同步切换
  let hdr_strip = state.request_tab_strip(pane.inner_width())
  let hdr_col_in_pane = 2 + hdr_strip.items[3].0 + 1
  ignore(
    handle_mouse(
      mouse_event(
        @input.MouseEventKind::Press(@input.MouseButton::Left),
        pane.inner_top() + 1 + 1,
        pane.inner_left() + hdr_col_in_pane + 1,
      ),
      state,
    ),
  )
  assert_eq(editor.tab, Some(RequestTab::Headers))
  assert_eq(editor.active, EditField::BuiltinHeaders)
}

///|
/// 编辑态 Headers 已有 1 条 header 时，点击 `+ add header` 可继续增加第 2、第 3 条。
async test "click + add header adds second and third header rows" {
  let state = click_state()
  state.open_editor_on_header(0, EditField::HeaderKey)
  let editor = state.editor.unwrap()
  let layout = calculate_layout(
    80,
    24,
    state.focus,
    true,
    state.response == ResponseState::Idle,
  )
  state.last_layout = Some(layout)
  let pane = layout.pane(PaneId::Request).unwrap()
  let before = editor.headers.length()
  assert_true(before >= 1)
  let (_, targets1, _) = build_editor_header_rows(editor)
  let add_line1 = find_editor_header_line(
    targets1,
    EditorHeaderRowTarget::AddHeader,
  ).unwrap()
  ignore(
    handle_mouse(
      mouse_event(
        @input.MouseEventKind::Press(@input.MouseButton::Left),
        pane.inner_top() + add_line1 + 1,
        pane.inner_left() + 4 + 1,
      ),
      state,
    ),
  )
  assert_eq(editor.headers.length(), before + 1)
  assert_eq(editor.header_index, before)
  assert_eq(editor.active, EditField::HeaderKey)
  assert_true(editor.cell_editing)
  // 新增一行后 `+ add header` 下移 1 行，再次点击可继续增加第 3 条
  let (_, targets2, _) = build_editor_header_rows(editor)
  let add_line2 = find_editor_header_line(
    targets2,
    EditorHeaderRowTarget::AddHeader,
  ).unwrap()
  assert_eq(add_line2, add_line1 + 1)
  ignore(
    handle_mouse(
      mouse_event(
        @input.MouseEventKind::Press(@input.MouseButton::Left),
        pane.inner_top() + add_line2 + 1,
        pane.inner_left() + 4 + 1,
      ),
      state,
    ),
  )
  assert_eq(editor.headers.length(), before + 2)
  assert_eq(editor.header_index, before + 1)
  assert_eq(editor.active, EditField::HeaderKey)
}

///|
/// Environments 弹窗支持点击 `[+ new]` 新建环境、点击 `[edit]` 打开环境变量或 Globals；
/// 变量编辑器弹窗支持点击 `+ add variable`、单元格、secret 开关与 `[show secrets]`，并渲染空单元格光标。
async test "click new/edit in env manager and interact with env editor by mouse" {
  let state = AppState::new(
    wb_collection(),
    start=StartConfig::new(),
    backend=Some(fn(_) { EffectOutcome::done() }),
  )
  let layout = Layout::compute(80, 24)
  state.last_layout = Some(layout)
  state.env_info = EnvInfo::new(Some("dev"), [
    EnvEntry::new("dev", [("baseUrl", "http://dev")]),
  ])
  let manager = EnvManagerState::from_info(state.env_info)
  manager.globals = [("g1", "v1")]
  state.env_manager = Some(manager)
  let pane = centered_popup_pane(layout, "Environments", 70, 14).unwrap()
  let (left, top, _, _, _, left_w, right_left, right_w) = env_manager_inner_layout(
    pane, false,
  )
  let screen = Screen::new(80, 24)
  let make_frame = fn() -> Frame {
    {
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
      show_builtin_headers: state.show_builtin_headers,
      show_auth_secrets: state.show_auth_secrets,
      folds: state.folds,
      request_cursor: state.request_cursor,
      response_cursor: state.response_cursor,
      detail_cursor: state.detail_cursor,
      response_hscroll: state.response_hscroll,
      request_tab_hscroll: state.request_tab_hscroll,
      response_tab_hscroll: state.response_tab_hscroll,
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
      env_editor: state.env_editor,
      env_manager: state.env_manager,
      env_busy: false,
      settings_editor: None,
      command_palette: None,
      curl_preview: None,
      import_summary: None,
      confirm_unsaved: None,
      response_stale: false,
      active_env: state.active_env,
      active_streams: [],
      response_wrap: true,
      response_search_input: false,
      response_search_query: "",
      show_welcome: false,
      read_only: false,
      accessible: false,
      theme: ThemeMode::Dark,
      spinner_tick: 0,
    }
  }
  draw(screen, make_frame())
  let top_row = screen.row_string(top)
  assert_true(top_row.contains("[+ new]"))
  assert_true(top_row.contains("[edit]"))
  // 1. 点击 `[+ new]` 进入 NewName 模式
  let (new_start, _) = env_manager_new_btn_bounds(left, left_w).unwrap()
  ignore(
    handle_mouse(
      mouse_event(
        @input.MouseEventKind::Press(@input.MouseButton::Left),
        top + 1,
        new_start + 1 + 1,
      ),
      state,
    ),
  )
  assert_true(state.env_manager.unwrap().mode is EnvManagerMode::NewName(_))
  state.env_manager.unwrap().cancel_mode()
  // 2. 点击 dev 的 `[edit]` 打开 env_editor
  let mask_w = display_width("[show secrets]")
  let (env_edit_start, _) = env_manager_env_edit_bounds(
    right_left, right_w, mask_w,
  ).unwrap()
  ignore(
    handle_mouse(
      mouse_event(
        @input.MouseEventKind::Press(@input.MouseButton::Left),
        top + 1,
        env_edit_start + 1 + 1,
      ),
      state,
    ),
  )
  assert_true(state.env_manager is None)
  let editor = state.env_editor.unwrap()
  assert_eq(editor.target, EnvTarget::EnvFile("dev"))
  assert_eq(editor.rows.length(), 1)
  // 状态栏包含 `a add`
  let ed_screen = Screen::new(80, 24)
  draw(ed_screen, make_frame())
  assert_true(ed_screen.row_string(23).contains("a add"))
  // 3. 点击 `+ Add` 行（rows.length() == 1 -> list_top + 1）
  let ed_pane = centered_popup_pane(layout, "Variables · dev", 70, 14).unwrap()
  let (ed_left, ed_top, _, ed_width, val_col, sec_col, del_col, list_top, _, _) = env_editor_inner_layout(
    ed_pane,
  )
  ignore(
    handle_mouse(
      mouse_event(
        @input.MouseEventKind::Press(@input.MouseButton::Left),
        list_top + 1 + 1,
        ed_left + 3 + 1,
      ),
      state,
    ),
  )
  assert_eq(editor.rows.length(), 2)
  assert_eq(editor.cursor, 1)
  assert_eq(editor.col, 0)
  assert_true(editor.editing_cell)
  // 空 Key 单元格应渲染反白光标
  let key_screen = Screen::new(80, 24)
  draw(key_screen, make_frame())
  assert_eq(key_screen.style_at(ed_left + 2, list_top + 1), style_cursor)
  // 4. 点击新增行的 Value 单元格并确认空 Value 光标可见
  ignore(
    handle_mouse(
      mouse_event(
        @input.MouseEventKind::Press(@input.MouseButton::Left),
        list_top + 1 + 1,
        val_col + 1,
      ),
      state,
    ),
  )
  assert_eq(editor.col, 1)
  assert_true(editor.editing_cell)
  let val_screen = Screen::new(80, 24)
  draw(val_screen, make_frame())
  assert_eq(val_screen.style_at(val_col, list_top + 1), style_cursor)
  // 5. 点击 `[plain]` 切换为 secret；点击 `[show secrets]`
  ignore(
    handle_mouse(
      mouse_event(
        @input.MouseEventKind::Press(@input.MouseButton::Left),
        list_top + 1 + 1,
        sec_col + 1 + 1,
      ),
      state,
    ),
  )
  assert_eq(editor.col, 2)
  assert_false(editor.editing_cell)
  assert_true(editor.rows[1].secret)
  ignore(
    handle_mouse(
      mouse_event(
        @input.MouseEventKind::Press(@input.MouseButton::Left),
        ed_top + 1,
        ed_left + ed_width - 2 + 1,
      ),
      state,
    ),
  )
  assert_true(editor.show_secrets)
  // 5b. 点击 `[-]` 删除新增行
  ignore(
    handle_mouse(
      mouse_event(
        @input.MouseEventKind::Press(@input.MouseButton::Left),
        list_top + 1 + 1,
        del_col + 1 + 1,
      ),
      state,
    ),
  )
  assert_eq(editor.rows.length(), 1)
  // 6. 回到 Environments，点击 Workspace Globals 右侧 `[edit]` 打开 Globals 编辑器
  state.env_editor = None
  let mgr2 = EnvManagerState::from_info(state.env_info)
  mgr2.globals = [("g1", "v1")]
  state.env_manager = Some(mgr2)
  let (g_edit_start, _) = env_manager_globals_edit_bounds(right_left, right_w).unwrap()
  let globals_header_row = top + 1 + 1 + 1
  ignore(
    handle_mouse(
      mouse_event(
        @input.MouseEventKind::Press(@input.MouseButton::Left),
        globals_header_row + 1,
        g_edit_start + 1 + 1,
      ),
      state,
    ),
  )
  assert_true(state.env_manager is None)
  assert_eq(state.env_editor.unwrap().target, EnvTarget::Workspace)
}

///|
/// 浏览态无自定义 header 时显示 `+ Add` 且点击直接进入编辑并新增一行；
/// 编辑态点击 header 行末 `[-]` 直接删除该行；底栏提示包含 `ctrl+d del`。
async test "browse + Add header, edit [-] delete, and ctrl+d hint" {
  let empty_req = @collection.Request::new(
    "GET",
    @collection.Url::make("http://127.0.0.1:8080/empty"),
  )
  let col = @collection.Collection::new(
    "demo",
    [@collection.Item::new("empty", Some(empty_req))],
    [],
    Json::object(Map([])),
  )
  let state = AppState::new(
    col,
    start=StartConfig::new(),
    backend=Some(fn(_) { EffectOutcome::done() }),
  )
  state.refresh_details_after_action()
  state.request_tab = Some(RequestTab::Headers)
  let layout = Layout::compute(80, 24)
  state.last_layout = Some(layout)
  let details = state.details.unwrap()
  let (rows, targets, _) = build_request_header_rows(
    details.request.unwrap(),
    state.show_builtin_headers,
  )
  let mut add_idx : Int32 = -1
  for i, t in targets {
    if t == Some(RequestHeaderRowTarget::AddHeader) {
      add_idx = i
    }
  }
  assert_true(add_idx >= 0)
  assert_true(rows[add_idx].text().contains("+ Add"))
  // 单击浏览态 `+ Add` 直接进入编辑态并新增第 1 条 header
  let req_pane = layout.pane(PaneId::Request).unwrap()
  let req_hdr = request_header_rows(state.request_tab)
  ignore(
    handle_mouse(
      mouse_event(
        @input.MouseEventKind::Press(@input.MouseButton::Left),
        req_pane.inner_top() + req_hdr + add_idx + 1,
        req_pane.inner_left() + 3 + 1,
      ),
      state,
    ),
  )
  let editor = state.editor.unwrap()
  assert_eq(editor.tab, Some(RequestTab::Headers))
  assert_eq(editor.headers.length(), 1)
  assert_eq(editor.active, EditField::HeaderKey)
  assert_true(editor.cell_editing)
  // 底栏提示包含 `ctrl+d del`
  let edit_layout = calculate_layout(80, 24, state.focus, true, true)
  state.last_layout = Some(edit_layout)
  let edit_pane = edit_layout.pane(PaneId::Request).unwrap()
  let screen = Screen::new(80, 24)
  draw(screen, {
    layout: edit_layout,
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
    show_builtin_headers: state.show_builtin_headers,
    show_auth_secrets: state.show_auth_secrets,
    folds: state.folds,
    request_cursor: state.request_cursor,
    response_cursor: state.response_cursor,
    detail_cursor: state.detail_cursor,
    response_hscroll: state.response_hscroll,
    request_tab_hscroll: state.request_tab_hscroll,
    response_tab_hscroll: state.response_tab_hscroll,
    response_lines: None,
    editor: Some(editor),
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
    command_palette: None,
    curl_preview: None,
    import_summary: None,
    confirm_unsaved: None,
    response_stale: false,
    active_env: state.active_env,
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
  assert_true(screen.row_string(23).contains("ctrl+d del"))
  // 点击行末 `[-]` 直接删除该条 header
  let pane_w = edit_pane.inner_width()
  let (_, targets_ed, _) = build_editor_header_rows(editor, max_width=pane_w)
  let row_line = find_editor_header_line(
    targets_ed,
    EditorHeaderRowTarget::CustomRow(0),
  ).unwrap()
  let (del_start, _) = editor_header_delete_bounds(pane_w).unwrap()
  ignore(
    handle_mouse(
      mouse_event(
        @input.MouseEventKind::Press(@input.MouseButton::Left),
        edit_pane.inner_top() + row_line + 1,
        edit_pane.inner_left() + del_start + 1 + 1,
      ),
      state,
    ),
  )
  assert_eq(editor.headers.length(), 0)
}

///|
/// 所有弹窗按钮（退出/删除/未保存确认、cURL 预览、导入摘要、Welcome、命令面板、env 确认框）支持点击；
/// 编辑态点击顶栏 `[Settings]` 和 `env: <name>` 会响应打开对应弹窗且保留编辑器草稿。
async test "popup buttons and edit-mode top bar clicks respond properly" {
  let state = AppState::new(
    wb_collection(),
    start=StartConfig::new(),
    backend=Some(fn(_) { EffectOutcome::done() }),
    workspace_paths=WorkspacePaths::new(
      config=Some("/ws/.mpost/workspace.json"),
    ),
  )
  state.active_env = Some("dev")
  let layout = Layout::compute(80, 24)
  state.last_layout = Some(layout)
  state.view.move_to(1)
  state.refresh_details_after_action()
  // 1. 退出确认：[ Cancel ] 与 [ Quit ]
  state.confirm_quit = true
  let qpane = centered_popup_pane(layout, "Quit mpost", 44, 6).unwrap()
  assert_false(
    handle_mouse(
      mouse_event(
        @input.MouseEventKind::Press(@input.MouseButton::Left),
        qpane.inner_top() + 2 + 1,
        qpane.inner_left() + 4 + 1,
      ),
      state,
    ),
  )
  assert_false(state.confirm_quit)
  state.confirm_quit = true
  assert_true(
    handle_mouse(
      mouse_event(
        @input.MouseEventKind::Press(@input.MouseButton::Left),
        qpane.inner_top() + 2 + 1,
        qpane.inner_left() + 20 + 1,
      ),
      state,
    ),
  )
  // 2. 删除确认：[ Cancel ] 与 [y] Delete
  state.confirm_delete = Some("req-1")
  let dpane = centered_popup_pane(layout, "Delete Request", 44, 6).unwrap()
  ignore(
    handle_mouse(
      mouse_event(
        @input.MouseEventKind::Press(@input.MouseButton::Left),
        dpane.inner_top() + 2 + 1,
        dpane.inner_left() + 20 + 1,
      ),
      state,
    ),
  )
  assert_true(state.confirm_delete is None)
  state.confirm_delete = Some("req-1")
  ignore(
    handle_mouse(
      mouse_event(
        @input.MouseEventKind::Press(@input.MouseButton::Left),
        dpane.inner_top() + 2 + 1,
        dpane.inner_left() + 4 + 1,
      ),
      state,
    ),
  )
  assert_true(state.pending_effect is Some(Effect::DeleteRequest("req-1")))
  // 3. 未保存确认：[ Cancel ] / [Discard]
  state.open_editor()
  state.confirm_unsaved = Some(UnsavedPrompt::new(UnsavedTarget::ExitEditor))
  let upane = centered_popup_pane(layout, "Unsaved Changes", 44, 6).unwrap()
  ignore(
    handle_mouse(
      mouse_event(
        @input.MouseEventKind::Press(@input.MouseButton::Left),
        upane.inner_top() + 2 + 1,
        upane.inner_left() + 28 + 1,
      ),
      state,
    ),
  )
  assert_true(state.confirm_unsaved is None)
  assert_true(state.editor is Some(_))
  state.confirm_unsaved = Some(UnsavedPrompt::new(UnsavedTarget::ExitEditor))
  ignore(
    handle_mouse(
      mouse_event(
        @input.MouseEventKind::Press(@input.MouseButton::Left),
        upane.inner_top() + 2 + 1,
        upane.inner_left() + 14 + 1,
      ),
      state,
    ),
  )
  assert_true(state.editor is None)
  // 4. cURL 预览 `[show secrets]`（右对齐单个按钮，无 `(m)` 提示）
  state.curl_preview = Some(CurlPreviewState::new())
  let cpane = centered_popup_pane(layout, "cURL Preview", 70, 15).unwrap()
  let (btn_start, _) = curl_preview_toggle_bounds(cpane, false)
  // 点击左侧空白区域不触发切换
  ignore(
    handle_mouse(
      mouse_event(
        @input.MouseEventKind::Press(@input.MouseButton::Left),
        cpane.inner_top() + 1,
        cpane.inner_left() + 1,
      ),
      state,
    ),
  )
  assert_false(state.curl_preview.unwrap().show_secrets)
  // 点击右侧 `[show secrets]` 切换为明文
  ignore(
    handle_mouse(
      mouse_event(
        @input.MouseEventKind::Press(@input.MouseButton::Left),
        cpane.inner_top() + 1,
        btn_start + 1,
      ),
      state,
    ),
  )
  assert_true(state.curl_preview.unwrap().show_secrets)
  // 再次点击右侧 `[hide secrets]` 切换回脱敏
  let (hide_start, _) = curl_preview_toggle_bounds(cpane, true)
  ignore(
    handle_mouse(
      mouse_event(
        @input.MouseEventKind::Press(@input.MouseButton::Left),
        cpane.inner_top() + 1,
        hide_start + 1,
      ),
      state,
    ),
  )
  assert_false(state.curl_preview.unwrap().show_secrets)
  state.curl_preview = None
  // 5. 导入摘要 `[View Details]` / `[Close]`
  state.import_summary = Some(
    ImportSummaryState::new({
      requests: 1,
      folders: 0,
      environments: 0,
      assertions: 0,
      warnings: ["w1"],
    }),
  )
  let ipane = centered_popup_pane(layout, "Import Completed", 46, 9).unwrap()
  ignore(
    handle_mouse(
      mouse_event(
        @input.MouseEventKind::Press(@input.MouseButton::Left),
        ipane.inner_bottom() + 1,
        ipane.inner_left() + 1 + 8 + 1,
      ),
      state,
    ),
  )
  assert_true(state.import_summary.unwrap().show_details)
  ignore(
    handle_mouse(
      mouse_event(
        @input.MouseEventKind::Press(@input.MouseButton::Left),
        ipane.inner_bottom() + 1,
        ipane.inner_left() + 1 + 26 + 1,
      ),
      state,
    ),
  )
  assert_true(state.import_summary is None)
  // 6. Welcome 引导卡点击 `s` 行打开设置
  state.show_welcome = true
  let wpane = centered_popup_pane(
    layout,
    "Welcome to mpost v" + app_version,
    56,
    13,
  ).unwrap()
  ignore(
    handle_mouse(
      mouse_event(
        @input.MouseEventKind::Press(@input.MouseButton::Left),
        wpane.inner_top() + 3 + 3 + 1,
        wpane.inner_left() + 6 + 1,
      ),
      state,
    ),
  )
  assert_false(state.show_welcome)
  assert_true(state.settings_editor is Some(_))
  state.settings_editor = None
  // 7. 编辑态点击顶栏 `[Settings]` 与 `env: dev` 都会响应且保留编辑态
  state.open_editor()
  let ed = state.editor.unwrap()
  ed.url.insert_text("/changed")
  ignore(
    handle_mouse(
      mouse_event(
        @input.MouseEventKind::Press(@input.MouseButton::Left),
        layout.header_row + 1,
        layout.cols - 3,
      ),
      state,
    ),
  )
  assert_true(state.settings_editor is Some(_))
  assert_true(state.editor is Some(_))
  assert_true(state.editor.unwrap().url.text().contains("/changed"))
  state.settings_editor = None
  let screen = Screen::new(80, 24)
  draw_header(screen, layout, {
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
    show_builtin_headers: state.show_builtin_headers,
    show_auth_secrets: state.show_auth_secrets,
    folds: state.folds,
    request_cursor: state.request_cursor,
    response_cursor: state.response_cursor,
    detail_cursor: state.detail_cursor,
    response_hscroll: state.response_hscroll,
    request_tab_hscroll: state.request_tab_hscroll,
    response_tab_hscroll: state.response_tab_hscroll,
    response_lines: None,
    editor: state.editor,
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
    command_palette: None,
    curl_preview: None,
    import_summary: None,
    confirm_unsaved: None,
    response_stale: false,
    active_env: state.active_env,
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
  let env_col0 = screen.row_string(0).find("env: dev").unwrap()
  ignore(
    handle_mouse(
      mouse_event(
        @input.MouseEventKind::Press(@input.MouseButton::Left),
        layout.header_row + 1,
        env_col0 + 2,
      ),
      state,
    ),
  )
  assert_true(state.env_manager is Some(_))
  assert_true(state.editor is Some(_))
  // 8. Environments NewName `[Cancel]` / `[Create]` 与 ConfirmDelete `[ Cancel ]` / `[y] Delete`
  state.env_busy = false
  let mgr = state.env_manager.unwrap()
  mgr.envs = EnvInfo::new(Some("dev"), [EnvEntry::new("dev", [])])
  mgr.begin_new()
  let epane = centered_popup_pane(layout, "Environments", 70, 14).unwrap()
  ignore(
    handle_mouse(
      mouse_event(
        @input.MouseEventKind::Press(@input.MouseButton::Left),
        epane.inner_top() + 2 + 1,
        epane.inner_left() + 16 + 1,
      ),
      state,
    ),
  )
  assert_true(mgr.mode is EnvManagerMode::Browse)
  mgr.begin_new()
  match mgr.mode {
    EnvManagerMode::NewName(buf) => buf.insert_text("qa")
    _ => fail("expected NewName")
  }
  ignore(
    handle_mouse(
      mouse_event(
        @input.MouseEventKind::Press(@input.MouseButton::Left),
        epane.inner_top() + 2 + 1,
        epane.inner_left() + 4 + 1,
      ),
      state,
    ),
  )
  assert_true(state.env_manager is None)
  assert_eq(state.env_editor.unwrap().target, EnvTarget::EnvFile("qa"))
  state.env_editor = None
  let mgr3 = EnvManagerState::from_info(
    EnvInfo::new(Some("dev"), [EnvEntry::new("dev", [])]),
  )
  mgr3.begin_delete("dev")
  state.env_manager = Some(mgr3)
  ignore(
    handle_mouse(
      mouse_event(
        @input.MouseEventKind::Press(@input.MouseButton::Left),
        epane.inner_top() + 2 + 1,
        epane.inner_left() + 20 + 1,
      ),
      state,
    ),
  )
  assert_true(mgr3.mode is EnvManagerMode::Browse)
  mgr3.begin_delete("dev")
  ignore(
    handle_mouse(
      mouse_event(
        @input.MouseEventKind::Press(@input.MouseButton::Left),
        epane.inner_top() + 2 + 1,
        epane.inner_left() + 4 + 1,
      ),
      state,
    ),
  )
  assert_eq(state.pending_effect, Some(Effect::DeleteEnv("dev")))
}

///|
/// 浏览态 Request 面板聚焦且光标落在某行时，`draw_request_section` 会加 2 列 `"> "` 前缀；
/// 点击 Auth `[show secrets]`、Headers 勾选框/键值列、Params 键值列均须对齐该 2 列偏移。
async test "focused browse request rows account for 2-col cursor prefix on click" {
  // 1. Auth `[show secrets]` 在 Request 聚焦且 cursor == 0 时右移了 2 列
  let auth_req = @collection.Request::new(
    "GET",
    @collection.Url::make("https://api.example.com/me"),
  ).with_auth(@collection.Auth::make("bearer", Map([("token", "sec-123")])))
  let auth_state = AppState::new(
    @collection.Collection::new(
      "auth-focus",
      [@collection.Item::new("me", Some(auth_req))],
      [],
      Json::object(Map([])),
    ),
    start=StartConfig::new(),
  )
  auth_state.view.move_to(0)
  auth_state.refresh_details_after_action()
  auth_state.focus = Focus::Request
  auth_state.request_tab = Some(RequestTab::Auth)
  auth_state.request_cursor = 0
  let layout = Layout::compute(80, 24, show_response=false)
  auth_state.last_layout = Some(layout)
  let pane = layout.pane(PaneId::Request).unwrap()
  let auth_row = pane.inner_top() + 2 + 1
  // `"> [bearer]  [show secrets]"`：`[show secrets]` 起始列为 12（未聚焦时为 10）
  ignore(
    handle_mouse(
      mouse_event(
        @input.MouseEventKind::Press(@input.MouseButton::Left),
        auth_row,
        pane.inner_left() + 12 + 1,
      ),
      auth_state,
    ),
  )
  assert_true(auth_state.show_auth_secrets)
  assert_true(auth_state.editor is None)
  // 2. Headers 聚焦在自定义行上（`content_row = 2`）时，`[*] ` 在列 2..6
  let hdr_state = click_state()
  hdr_state.focus = Focus::Request
  hdr_state.request_tab = Some(RequestTab::Headers)
  hdr_state.request_cursor = 2
  let hdr_layout = hdr_state.last_layout.unwrap()
  let hdr_pane = hdr_layout.pane(PaneId::Request).unwrap()
  let hdr_row = hdr_pane.inner_top() + 2 + 2 + 1
  // 点击列 4（`] ` 的位置，属于 `[*] ` 勾选框内）应切换启用状态
  ignore(
    handle_mouse(
      mouse_event(
        @input.MouseEventKind::Press(@input.MouseButton::Left),
        hdr_row,
        hdr_pane.inner_left() + 4 + 1,
      ),
      hdr_state,
    ),
  )
  assert_false(
    hdr_state.details.unwrap().request.unwrap().custom_header_items()[0].enabled,
  )
  // 3. Params 聚焦在行 0 上（`"> "` 前缀）：双击 `prefix + pad_w - 1` 仍在 key 列，
  //    双击 `prefix + pad_w` 才进 value 列
  let param_json =
    #|{
    #|  "info": { "name": "test" },
    #|  "item": [
    #|    {
    #|      "name": "list",
    #|      "request": {
    #|        "method": "GET",
    #|        "header": [],
    #|        "url": {
    #|          "raw": "http://127.0.0.1:8080/users?page=1",
    #|          "query": [{ "key": "page", "value": "1" }]
    #|        }
    #|      }
    #|    }
    #|  ]
    #|}
  let pstate = AppState::new(
    @collection.parse_collection_json(param_json),
    start=StartConfig::new(),
  )
  pstate.view.move_to(0)
  pstate.refresh_details_after_action()
  pstate.focus = Focus::Request
  pstate.request_tab = Some(RequestTab::Params)
  pstate.request_cursor = 0
  pstate.last_layout = Some(layout)
  let p_row = pane.inner_top() + 2 + 1
  // pad_w = 4 + 2 = 6，prefix = 2 -> value 起始列为 8；点列 7 应落在 ParamKey
  let p_col_key_end = pane.inner_left() + 7 + 1
  ignore(
    handle_mouse(
      mouse_event(
        @input.MouseEventKind::Press(@input.MouseButton::Left),
        p_row,
        p_col_key_end,
      ),
      pstate,
    ),
  )
  ignore(
    handle_mouse(
      mouse_event(
        @input.MouseEventKind::Press(@input.MouseButton::Left),
        p_row,
        p_col_key_end,
      ),
      pstate,
    ),
  )
  assert_eq(pstate.editor.unwrap().active, EditField::ParamKey)
  // 编辑态点击 Params 的 value 列（`2 + pad_w + 2 = 18`）应聚焦 ParamValue
  let ped = pstate.editor.unwrap()
  let edit_layout = calculate_layout(80, 24, pstate.focus, true, true)
  pstate.last_layout = Some(edit_layout)
  let epane = edit_layout.pane(PaneId::Request).unwrap()
  ignore(
    handle_mouse(
      mouse_event(
        @input.MouseEventKind::Press(@input.MouseButton::Left),
        epane.inner_top() + 2 + 1,
        epane.inner_left() + 2 + kv_table_pad_width(ped.params) + 2 + 1,
      ),
      pstate,
    ),
  )
  assert_eq(ped.active, EditField::ParamValue)
}

///|
/// 编辑态 WS 标签下点击消息文本行不会误触发 preset 载入覆盖当前消息；
/// 点击 preset 行才载入对应预设。
async test "edit mode ws click targets message vs preset row accurately" {
  let req = @collection.Request::new(
      "GET",
      @collection.Url::make("ws://127.0.0.1:8080/ws"),
    )
    .with_ws_message("line1\nline2")
    .with_ws_presets(["p0", "p1"])
  let state = AppState::new(
    @collection.Collection::new(
      "ws",
      [@collection.Item::new("sock", Some(req))],
      [],
      Json::object(Map([])),
    ),
    start=StartConfig::new(),
  )
  state.view.move_to(0)
  state.refresh_details_after_action()
  state.open_editor_on_ws()
  let editor = state.editor.unwrap()
  let layout = calculate_layout(80, 24, state.focus, true, true)
  state.last_layout = Some(layout)
  let pane = layout.pane(PaneId::Request).unwrap()
  // idx = 0: send message, idx = 1: line1, idx = 2: line2, idx = 3: presets (2), idx = 4: p0, idx = 5: p1
  ignore(
    handle_mouse(
      mouse_event(
        @input.MouseEventKind::Press(@input.MouseButton::Left),
        pane.inner_top() + 2 + 2 + 1,
        pane.inner_left() + 3 + 1,
      ),
      state,
    ),
  )
  assert_eq(editor.active, EditField::WsMessage)
  assert_eq(editor.ws_message.text(), "line1\nline2")
  ignore(
    handle_mouse(
      mouse_event(
        @input.MouseEventKind::Press(@input.MouseButton::Left),
        pane.inner_top() + 2 + 5 + 1,
        pane.inner_left() + 3 + 1,
      ),
      state,
    ),
  )
  assert_eq(editor.active, EditField::WsPreset)
  assert_eq(editor.ws_preset_index, 1)
  assert_eq(editor.ws_message.text(), "p1")
}

///|
/// XML 属性行与文本行点击列计算与 `render_xml_tree_row` 缩进对齐，不再偏左/偏右 2 列；
/// `cursor_cell_for` 在 `importer` 与 `env_editor`（含 Value 列与滚动）下位置准确。
async test "xml tree cell hit and overlay cursor alignment" {
  let xml_req = @collection.Request::new(
    "POST",
    @collection.Url::make("http://127.0.0.1:8080/xml"),
  ).with_body(
    @collection.Body::make(
      "raw",
      raw="<root id=\"1\">hello</root>",
      raw_language="xml",
    ),
  )
  let state = AppState::new(
    @collection.Collection::new(
      "xml",
      [@collection.Item::new("x", Some(xml_req))],
      [],
      Json::object(Map([])),
    ),
    start=StartConfig::new(),
  )
  state.view.move_to(0)
  state.refresh_details_after_action()
  state.open_editor()
  let editor = state.editor.unwrap()
  // `<root>` depth=0, `@id = "1"` depth=1 -> x = 2 + 2 + 0 = 4, name at 5..7, value at 11..12
  let attr_target = XmlAttrRow("$", 0)
  assert_eq(editor_tree_cell_at_col(editor, attr_target, 5), Some(AttrNameCell))
  assert_eq(
    editor_tree_cell_at_col(editor, attr_target, 11),
    Some(AttrValueCell),
  )
  // `#text: hello` depth=1 -> x = 4, text starts at 11
  let text_target = XmlTextRow("$/0")
  assert_eq(editor_tree_cell_at_col(editor, text_target, 10), None)
  assert_eq(editor_tree_cell_at_col(editor, text_target, 11), Some(TextCell))
  // importer 光标：`"path: "` 占 6 列，从 `rect.left + 7` 起
  let layout = Layout::compute(80, 24)
  let imp = ImportState::new()
  imp.query.insert_text("ab")
  let imp_rect = clamp_overlay_rect(80, 24, 70, 16)
  let base_frame : Frame = {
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
    importer: Some(imp),
    file_picker: None,
    env_editor: None,
    env_manager: None,
    env_busy: false,
    settings_editor: None,
    command_palette: None,
    curl_preview: None,
    import_summary: None,
    confirm_unsaved: None,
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
  }
  assert_eq(
    cursor_cell_for(layout, base_frame),
    (imp_rect.top + 1, imp_rect.left + 9),
  )
  // env_editor 光标：Value 列对齐 `val_col`，行号对齐 `list_top + cursor`
  let env_ed = EnvEditorState::from_env_pairs("dev", [("k", "val")])
  env_ed.cursor = 0
  env_ed.col = 1
  env_ed.editing_cell = true
  let epane = centered_popup_pane(layout, "Variables · dev", 70, 14).unwrap()
  let (_, _, _, _, val_col, _, _, list_top, _, _) = env_editor_inner_layout(
    epane,
  )
  assert_eq(
    cursor_cell_for(layout, {
      ..base_frame,
      importer: None,
      env_editor: Some(env_ed),
    }),
    (list_top, val_col + 3),
  )
}
