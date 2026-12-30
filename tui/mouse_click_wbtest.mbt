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
/// 左键点请求内容标签 `[+ headers (7)]` → 单选展开 headers，不动树光标。
async test "click request content tab switches single-select" {
  let state = click_state()
  assert_eq(state.request_tab, Some(RequestTab::Body))
  let layout = state.last_layout.unwrap()
  // 标签行：`[+ params]` (10) + 2 + `[- body (raw)]` (14) + 2 + `[+ auth]` (8) + 2 = 38
  let col = layout.request_inner_origin().0 + 1 + 40
  let row = layout.request_inner_origin().1 + 2 + 1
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
  assert_eq(state.request_tab, Some(RequestTab::Headers))
  assert_eq(state.focus, Focus::List)
}

///|
/// 左键点响应标签行 `[- body]  [+ headers (1)]  [+ raw]` → 单选展开 headers。
async test "click response content tab switches single-select" {
  let state = click_state()
  let layout = state.last_layout.unwrap()
  let row = layout.response_inner_origin().1 + 2 + 1
  let col = layout.response_inner_origin().0 + 2 + 1 + 12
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
  // 再次点击当前展开的 headers 标签 → 三个响应标签全部折叠为 None，再点 raw 重新展开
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
  let raw_col = layout.response_inner_origin().0 + 27 + 1 + 2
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
/// 响应体为空时 `[- body (empty)]` 更宽，左键点 `[+ raw]` 仍能准确命中。
async test "click response raw tab works when response body is empty" {
  let state = click_state()
  state.on_send_done(
    Some({ ..wb_outcome(), status: 204, reason: "No Content", body: b"", }),
    None,
  )
  let layout = state.last_layout.unwrap()
  let row = layout.response_inner_origin().1 + 2 + 1
  // `[- body (empty)]` (16) + `  ` (2) + `[+ headers (1)]` (15) + `  ` (2) = 35
  let col = layout.response_inner_origin().0 + 35 + 1 + 2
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
/// 单栏模式下左键点 `[+ raw]` 也能切到 raw 视图。
async test "click response raw tab works in single column layout" {
  let state = click_state()
  let layout = Layout::compute(45, 24)
  assert_true(layout.single_column)
  state.last_layout = Some(layout)
  state.focus = Focus::Response
  state.single_view = Response
  let pane = layout.pane(PaneId::List).unwrap()
  let row = pane.inner_top() + 2 + 1
  // `[- body]` (8) + `  ` (2) + `[+ headers (1)]` (15) + `  ` (2) = 27
  let col = pane.inner_left() + 27 + 1 + 2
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
  let row = layout.response_inner_origin().1 + 2 + 1
  // `[- body]` (8) + `  ` (2) + `[+ headers (1)]` (15) + `  ` (2) + `[+ raw]` (7) + `  ` (2) = 36
  let col = layout.response_inner_origin().0 + 36 + 1 + 2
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
  let row_second = layout.response_inner_origin().1 + 4 + 1 + 1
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
  let row_first = layout.response_inner_origin().1 + 4 + 1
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
  // 点击第 1 行 `[POST v]`（1-based 坐标）
  ignore(
    handle_mouse(
      mouse_event(
        @input.MouseEventKind::Press(@input.MouseButton::Left),
        req_pane.inner_top() + 1 + 1,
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
  // 1st click on row 4 (`[none]`, 1-based row = inner_top + 4 + 1)
  let row = req_pane.inner_top() + 4 + 1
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
  // request_header_rows(Some(Body)) == 4，raw body 首行是 `[json]` 徽标、
  // 第 0 行内容 `- {` 在它下一行
  let row = origin_top + 4 + 2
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
  // 标签行：`[+ params]  [- body]  [+ auth]  [+ headers (7)]`，点击第 1 个标签 `[+ params]`
  let tab_row = req_pane.inner_top() + 2 + 1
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
  let mode_row = req_pane.inner_top() + 4 + 1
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
/// 浏览态与编辑态下左键点击 `[+ builtin (n)]` / `[- builtin (n)]` 可展开/隐藏内置请求头；
/// 点击内置/自定义勾选框可切换启用状态；双击自定义请求头可直接进入编辑模式。
async test "click builtin headers toggle in browse and edit modes" {
  let state = click_state()
  state.request_tab = Some(RequestTab::Headers)
  assert_false(state.show_builtin_headers)
  let layout = state.last_layout.unwrap()
  let req_pane = layout.pane(PaneId::Request).unwrap()
  // 浏览态：内置切换行在最前面（第 4 行，1-based = inner_top + 4 + 1），
  // 其下是 `[custom]` 分组标签（第 5 行），自定义头在下方第 6 行起
  let toggle_row = req_pane.inner_top() + 4 + 1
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
      request_rows_hint=Some(state.desired_request_rows()),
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
  let custom_row = req_pane.inner_top() + 6 + 1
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
  let tab_row = req_pane.inner_top() + 2 + 1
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
async test "click placeholder [a]/[o] enters new request or importer and hides idle resp" {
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
  assert_true(layout.pane(PaneId::Response) is None)
  let req_pane = layout.pane(PaneId::Request).unwrap()
  let hint_row = req_pane.inner_top() + 2 + 1
  // 单击 `[a]`（1-based）直接进入新建编辑态
  let a_col = req_pane.inner_left() + 1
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
  // 关掉编辑态后，单击 `[o]`（偏移 20 列起）直接进入导入选择器
  state.editor = None
  let o_col = req_pane.inner_left() + 20 + 1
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
  // 有选中请求但未发送（Idle）时同样不显示 resp；发完收到响应后显示 resp
  let req_state = wb_state()
  req_state.view.move_to(1)
  req_state.refresh_details_after_action()
  assert_false(req_state.should_show_response())
  let req_layout = Layout::compute(
    80,
    24,
    show_response=req_state.should_show_response(),
  )
  assert_true(req_layout.pane(PaneId::Response) is None)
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
  let row0 = req_pane.inner_top() + 4 + 1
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
  let row1 = req_pane.inner_top() + 5 + 1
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
  let mode_row = req_pane.inner_top() + 4 + 1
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
      request_rows_hint=Some(raw_state.desired_request_rows()),
    ),
  )
  let raw_req_pane = raw_state.last_layout
    .unwrap()
    .pane(PaneId::Request)
    .unwrap()
  let leaf_row = raw_req_pane.inner_top() + 6 + 1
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
  let form_row0 = form_req_pane.inner_top() + 5 + 1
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
    request_rows_hint=Some(state.desired_request_rows()),
  )
  state.last_layout = Some(layout)
  let req_pane = layout.pane(PaneId::Request).unwrap()
  let row = req_pane.inner_top() + 4 + 1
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
/// 点左侧 workspace 面板底部 `[settings]` 入口 → 打开 workspace 设置浮层。
async test "click workspace footer settings opens workspace settings" {
  let state = AppState::new(
    wb_collection(),
    start=StartConfig::new(),
    backend=Some(fn(_) { EffectOutcome::done() }),
  )
  let layout = Layout::compute(80, 24)
  state.last_layout = Some(layout)
  let pane = layout.pane(PaneId::List).unwrap()
  ignore(
    handle_mouse(
      mouse_event(
        @input.MouseEventKind::Press(@input.MouseButton::Left),
        pane.inner_bottom() + 1,
        pane.inner_left() + 1,
      ),
      state,
    ),
  )
  let editor = state.settings_editor.unwrap()
  assert_eq(editor.title(), "workspace settings")
}

///|
/// 浏览态 `settings` 标签内容行点击直接进入就地编辑态并聚焦对应字段（不弹浮层）。
async test "click settings tab content row enters inline settings editor" {
  let state = click_state()
  state.request_tab = Some(RequestTab::Settings)
  let layout = Layout::compute(80, 24, request_rows_hint=Some(10))
  state.last_layout = Some(layout)
  let pane = layout.pane(PaneId::Request).unwrap()
  // 固定头部 4 行（标题 / 请求行 / 标签行 / 分隔线），内容行 3 是 verify_tls
  let row = pane.inner_top() + 4 + 3 + 1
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
