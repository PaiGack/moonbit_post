///|
/// P3 鼠标点击：点详情面板的第 N 行 → 落详情光标 + 切焦点；
/// 右键点详情行 → 折该行 JSON 节点；点边框 / 空白不落光标。
///
/// 这些用例走 `handle_mouse`（白盒，能直接改 `AppState` 的 mut 字段），
/// 与 `mouse_test.mbt` 的纯查表单测互补：那边只测「哪次点击 → 哪个意图」，
/// 这边测「意图落到哪个面板、哪一行」。

///|
fn mouse_event(
  kind : @input.MouseEventKind,
  row : Int32,
  col : Int32,
) -> @input.MouseEvent {
  @input.MouseEvent::MouseEvent(kind, row, col)
}

///|
/// 造一个带「画面上那一版布局」的状态：80x24，视图让出 20 行，
/// 并让详情内容有 40 行（能滚）。
fn click_state() -> AppState {
  let state = wb_state()
  state.view.move_to(1)
  state.refresh_details_after_action()
  let layout = Layout::compute(80, 24)
  state.view.page_height = max(layout.body_height() - 1, 1)
  state.last_layout = Some(layout)
  state.detail_scroll.window = layout.body_height()
  state.on_send_done(Some(wb_outcome()), None)
  state
}

///|
/// 左键点详情面板内容区的第 2 行：焦点切到详情、光标落到对应内容下标。
///
/// 详情内容区起点：80x24 下 `detail_inner_origin() == (42, 2)`（0 起），
/// 终端坐标是 1 起：col 43、row 3 是内容第 0 行。
async test "left click on the detail pane moves the detail cursor" {
  let state = click_state()
  assert_eq(state.focus, Focus::List)
  assert_eq(state.detail_cursor, 0)
  let hit = hit_test(state.last_layout.unwrap(), 4, 43)
  assert_true(hit is Some((PaneId::Detail, 1)))
  ignore(
    handle_mouse(
      mouse_event(@input.MouseEventKind::Press(@input.MouseButton::Left), 4, 43),
      state,
    ),
  )
  assert_eq(state.focus, Focus::Detail)
  assert_eq(state.detail_cursor, 1)
}

///|
/// 点边框 / 标题行不落光标：`hit_test` 只认内容区。
async test "clicks on the panel border hit nothing" {
  let layout = Layout::compute(80, 24)
  // 顶边（row 2 1 起）与左边框（col 1）
  assert_true(hit_test(layout, 2, 43) is None)
  assert_true(hit_test(layout, 4, 1) is None)
  // 状态行也不接
  assert_true(hit_test(layout, 24, 43) is None)
}

///|
/// 点详情内容区空白（越过最后一行）只切焦点、不动光标。
async test "click past the last detail line only takes focus" {
  let state = click_state()
  let layout = state.last_layout.unwrap()
  assert_false(state.select_detail_at_screen_row(999))
  ignore(
    handle_mouse(
      mouse_event(@input.MouseEventKind::Press(@input.MouseButton::Left), 4, 43),
      state,
    ),
  )
  assert_eq(state.focus, Focus::Detail)
  // 内容下标被夹在合法范围里
  assert_true(state.detail_cursor >= 0)
  assert_true(state.detail_cursor < state.detail_content_length())
  let _ = layout
}

///|
/// 右键点详情行的 JSON 节点 → 该节点折起来（行数变少）；再点一次展开。
async test "right click on a detail JSON node folds and unfolds it" {
  let state = click_state()
  let layout = Layout::compute(80, 24)
  state.last_layout = Some(layout)
  let lines = detail_lines_for(state.details.unwrap(), state.response, {
    view: state.response_view,
    folds: state.folds,
  })
  let fold_row = foldable_screen_row(lines)
  guard fold_row is Some(fold_row) else {
    fail("fixture response has no foldable JSON node")
  }
  let before = lines.length()
  let origin_col = layout.detail_inner_origin().0
  let origin_top = layout.detail_inner_origin().1
  let row = origin_top + fold_row + 1
  let col = origin_col + 1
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
  assert_eq(state.focus, Focus::Detail)
  assert_false(state.folds.is_empty())
  let after = detail_lines_for(state.details.unwrap(), state.response, {
    view: state.response_view,
    folds: state.folds,
  })
  assert_true(after.length() < before)
  // 再点一次展开（光标已在该行，折叠后仍在同一行）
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
/// 详情面板里滚轮上下：`detail_cursor` 跟着移（P3 详情有光标了，滚轮不再只滚视口）。
async test "wheel in the detail pane moves the detail cursor" {
  let state = click_state()
  let layout = state.last_layout.unwrap()
  let col = layout.detail_inner_origin().0 + 1
  let row = layout.detail_inner_origin().1 + 1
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
  assert_eq(state.detail_cursor, scroll_step())
  ignore(
    handle_mouse(
      mouse_event(
        @input.MouseEventKind::Scroll(@input.MouseScroll::Up),
        row,
        col,
      ),
      state,
    ),
  )
  assert_eq(state.detail_cursor, 0)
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
/// 找第一条可折叠（`fold_path` 非空）的行在视口内的相对行。
fn foldable_screen_row(lines : Array[DetailLine]) -> Int32? {
  for index, line in lines {
    if line.fold_path is Some(_) {
      return Some(index)
    }
  }
  None
}
