// Derived from PaiGack/moonbit_dive tui/layout_test.mbt
// https://github.com/PaiGack/dive/blob/main/tui/layout_test.mbt
// Apache-2.0 (见仓库根 LICENSE / NOTICE)

///|
/// 标准 80x24：行 0 命令带、行 23 状态行；左栏 22 列直角框，右侧 57 列横线分节。
async test "layout splits a standard terminal into header body footer" {
  let layout = Layout::compute(80, 24)
  assert_eq(layout.header_row, 0)
  assert_eq(layout.status_row, 23)
  assert_eq(layout.body_top, 1)
  assert_eq(layout.body_bottom, 22)
  assert_eq(layout.single_column, false)
  // 左栏外层 22 列（内容 20 列），右侧 57 列（占 71%）
  assert_eq(layout.left_start, 0)
  assert_eq(layout.left_end, 21)
  assert_eq(layout.right_start, 23)
  assert_eq(layout.right_end, 79)
  assert_eq(layout.left_width(), 20)
  assert_eq(layout.right_width(), 57)
  assert_eq(layout.list_inner_origin(), (1, 2))
  assert_eq(layout.request_inner_origin(), (23, 1))
  assert_eq(layout.response_inner_origin(), (23, 8))
  // 80×24 主体 22 行：请求区固定 6 行，中间留 1 行空行，响应区 15 行
  assert_eq(layout.request_rows, 6)
  assert_eq(layout.request_pane, { left: 23, top: 1, right: 79, bottom: 6, })
  assert_eq(layout.response_pane, { left: 23, top: 8, right: 79, bottom: 22, })
}

///|
/// 窄终端退化单栏：右栏不给，左栏吃满，状态行提示三视图。
async test "layout degrades to a single pane on narrow terminals" {
  let layout = Layout::compute(30, 20)
  assert_eq(layout.right_start, -1)
  assert_eq(layout.right_width(), 0)
  assert_eq(layout.single_column, true)
  assert_eq(layout.left_width(), 28)
  assert_true(layout.pane(PaneId::Detail) is None)
  assert_true(layout.pane(PaneId::Request) is None)
  assert_true(layout.pane(PaneId::Response) is None)
}

///|
/// 57~79 列：双栏仍可用，左栏同样 22 列，右栏保底 26 列。
async test "layout keeps two columns at 57 columns" {
  let layout = Layout::compute(57, 24)
  assert_eq(layout.single_column, false)
  assert_eq(layout.left_end, 21)
  assert_eq(layout.right_start, 23)
  assert_eq(layout.right_width(), 34)
}

///|
/// 极端小窗不崩：行数压到极限也要有可用布局。
async test "layout survives tiny terminals" {
  let layout = Layout::compute(1, 1)
  assert_true(layout.cols >= 1)
  assert_true(layout.rows >= 1)
  assert_true(layout.body_height() >= 1)
  assert_true(layout.left_width() >= 1)
  assert_eq(layout.single_column, true)
}

///|
/// 非正尺寸兜底成 1。
async test "layout clamps non-positive sizes" {
  let layout = Layout::compute(0, 0)
  assert_eq(layout.cols, 1)
  assert_eq(layout.rows, 1)
}

///|
/// 面板矩形：左栏带直角框，右栏不带框（用横线分节），焦点标记正确。
async test "panes carry rects, borders and focus flags" {
  let layout = Layout::compute(80, 24)
  let tree = layout.pane(PaneId::List).unwrap()
  assert_eq(tree.rect, { left: 0, top: 1, right: 21, bottom: 22, })
  assert_true(tree.bordered)
  assert_true(tree.focusable)
  assert_eq(tree.inner_width(), 20)
  assert_eq(tree.inner_height(), 20)
  assert_eq(tree.title, "")
  let request = layout.pane(PaneId::Request).unwrap()
  assert_false(request.bordered)
  assert_true(request.focusable)
  let response = layout.pane(PaneId::Response).unwrap()
  assert_false(response.bordered)
  assert_true(response.focusable)
  let status = layout.pane(PaneId::Status).unwrap()
  assert_false(status.bordered)
  assert_false(status.focusable)
  assert_eq(status.rect.height(), 1)
}

///|
/// 请求区折叠后 `request_rows_hint` 缩小，`response` 上移但仍与请求区保持 1 行空行。
async test "collapsed request moves response pane up" {
  let layout = Layout::compute(80, 24, request_rows_hint=Some(3))
  assert_eq(layout.request_rows, 3)
  assert_eq(layout.request_pane.bottom, 3)
  assert_eq(layout.response_pane.top, 5)
}

///|
/// 帮助浮层：占了主体下半部分，同时把主体收窄，两者不重叠。
async test "help overlay takes the lower half of the body" {
  let plain = Layout::compute(80, 24)
  let with_help = Layout::compute(80, 24, help_visible=true)
  assert_true(with_help.help_visible)
  let help = with_help.pane(PaneId::Help).unwrap()
  assert_true(help.bordered)
  assert_true(help.rect.height() >= 3)
  assert_true(with_help.body_bottom < help.rect.top)
  assert_eq(with_help.body_bottom, help.rect.top - 1)
  assert_true(plain.pane(PaneId::Help) is None)
  assert_false(plain.help_visible)
  assert_eq(with_help.help_inner_origin(), Some((1, help.rect.top + 1)))
  assert_eq(plain.help_inner_origin(), None)
}

///|
/// 小窗下帮助浮层放不下就不放：留出「只剩主体」比挤成一条线有用。
async test "help overlay is dropped when the body is too short" {
  let layout = Layout::compute(80, 4, help_visible=true)
  assert_false(layout.help_visible)
  assert_true(layout.pane(PaneId::Help) is None)
}

///|
/// 关边框时内容区吃满整块矩形。
async test "borderless layout gives the whole rect to the content" {
  let layout = Layout::compute(80, 24, with_border=false)
  assert_eq(layout.left_width(), 22)
  assert_eq(layout.right_width(), 57)
  assert_eq(layout.body_height(), 22)
  let tree = layout.pane(PaneId::List).unwrap()
  assert_false(tree.bordered)
  assert_eq(tree.inner_left(), tree.rect.left)
}

///|
/// 矩形退化时不出现负宽高。
async test "degenerate rects report zero size" {
  let empty : Rect = { left: 0, top: 1, right: -1, bottom: 1, }
  assert_eq(empty.width(), 0)
  assert_eq(empty.height(), 1)
  let layout = Layout::compute(20, 10)
  assert_eq(layout.detail_pane.width(), 0)
}

///|
/// 单栏三视图映射：`1` 树、`2` 请求、`3` 全屏响应。
async test "single column view maps to pane and focus" {
  assert_eq(single_view_pane_id(Tree), PaneId::List)
  assert_eq(single_view_pane_id(Request), PaneId::Request)
  assert_eq(single_view_pane_id(Response), PaneId::Response)
  assert_eq(single_view_focus(Response), Focus::Response)
  assert_eq(single_view_of_focus(Focus::Detail), Request)
}

///|
/// 左栏框标题传当前工作区名：单一工作区由面板本身承担根节点，树里不画根行。
async test "left pane title carries the workspace name" {
  let layout = Layout::compute(80, 24, list_title="demo ws")
  let tree = layout.pane(PaneId::List).unwrap()
  assert_eq(tree.title, "demo ws")
  let plain = Layout::compute(80, 24)
  assert_eq(plain.pane(PaneId::List).unwrap().title, "")
}
