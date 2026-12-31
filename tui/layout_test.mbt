// Derived from PaiGack/moonbit_dive tui/layout_test.mbt
// https://github.com/PaiGack/moonbit_dive/blob/main/tui/layout_test.mbt
// Apache-2.0 (见仓库根 LICENSE / NOTICE)

///|
/// 标准 80x24：行 0 顶栏、行 23 状态行；左栏 24 列，右栏 56 列（9/13 卡片）。
async test "layout splits a standard terminal into header body footer" {
  let layout = Layout::compute(80, 24)
  assert_eq(layout.header_row, 0)
  assert_eq(layout.status_row, 23)
  assert_eq(layout.body_top, 1)
  assert_eq(layout.body_bottom, 22)
  assert_eq(layout.single_column, false)
  assert_eq(layout.left_start, 0)
  assert_eq(layout.left_end, 23)
  assert_eq(layout.right_start, 24)
  assert_eq(layout.right_end, 79)
  assert_eq(layout.left_width(), 22)
  assert_eq(layout.right_width(), 54)
  assert_eq(layout.list_inner_origin(), (1, 2))
  assert_eq(layout.request_inner_origin(), (25, 2))
  assert_eq(layout.response_inner_origin(), (25, 11))
  assert_eq(layout.request_pane, { left: 24, top: 1, right: 79, bottom: 9, })
  assert_eq(layout.response_pane, { left: 24, top: 10, right: 79, bottom: 22, })
}

///|
/// 窄终端退化单栏：右栏不给，左栏吃满。
async test "layout degrades to a single pane on narrow terminals" {
  let layout = Layout::compute(30, 20)
  assert_eq(layout.right_start, -1)
  assert_eq(layout.right_width(), 0)
  assert_eq(layout.single_column, true)
  assert_eq(layout.left_width(), 28)
  assert_true(layout.pane(Detail) is None)
  assert_true(layout.pane(Request) is None)
  assert_true(layout.pane(Response) is None)
}

///|
/// 57 列：左栏 18 列，右栏 39 列，无缝邻接。
async test "layout keeps two columns at 57 columns" {
  let layout = Layout::compute(57, 24)
  assert_eq(layout.single_column, false)
  assert_eq(layout.left_end, 17)
  assert_eq(layout.right_start, 18)
  assert_eq(layout.right_end, 56)
}

///|
/// 极端小窗不崩：行数压到极限进入 tiny_mode，不崩且保持正坐标。
async test "layout survives tiny terminals" {
  let layout = Layout::compute(1, 1)
  assert_true(layout.cols >= 1)
  assert_true(layout.rows >= 1)
  assert_true(layout.body_height() >= 1)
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
/// 面板矩形：左栏、请求与响应均为独立圆角带框卡片（`bordered = true`）。
async test "panes carry rects, borders and focus flags" {
  let layout = Layout::compute(80, 24)
  let tree = layout.pane(List).unwrap()
  assert_eq(tree.rect, { left: 0, top: 1, right: 23, bottom: 22, })
  assert_true(tree.bordered)
  assert_true(tree.focusable)
  assert_eq(tree.inner_width(), 22)
  assert_eq(tree.inner_height(), 20)
  assert_eq(tree.title, "Workspace")
  let request = layout.pane(Request).unwrap()
  assert_true(request.bordered)
  assert_true(request.focusable)
  let response = layout.pane(Response).unwrap()
  assert_true(response.bordered)
  assert_true(response.focusable)
  let status = layout.pane(Status).unwrap()
  assert_false(status.bordered)
  assert_false(status.focusable)
  assert_eq(status.rect.height(), 1)
}

///|
/// Idle 时 Request 扩展至 19 行、Response 保留 3 行紧凑锚点。
async test "idle request expands and response stays 3 rows tall" {
  let layout = Layout::compute(80, 24, show_response=false)
  assert_eq(layout.request_pane.height(), 19)
  assert_eq(layout.response_pane.height(), 3)
  assert_eq(layout.response_pane.top, 20)
}

///|
/// 帮助浮层：居中 70×15 自适应钳位矩形（不裁减主体区域）。
async test "help overlay uses centered clamped rect" {
  let plain = Layout::compute(80, 24)
  let with_help = Layout::compute(80, 24, help_visible=true)
  assert_true(with_help.help_visible)
  let help = with_help.pane(Help).unwrap()
  assert_true(help.bordered)
  assert_eq(help.rect.width(), 70)
  assert_eq(help.rect.height(), 15)
  assert_true(plain.pane(Help) is None)
  assert_false(plain.help_visible)
  assert_eq(
    with_help.help_inner_origin(),
    Some((help.inner_left(), help.inner_top())),
  )
  assert_eq(plain.help_inner_origin(), None)
}

///|
/// 小窗下帮助浮层放不下就不放。
async test "help overlay is dropped when the body is too short" {
  let layout = Layout::compute(80, 4, help_visible=true)
  assert_false(layout.help_visible)
  assert_true(layout.pane(Help) is None)
}

///|
/// 关边框时内容区吃满整块矩形。
async test "borderless layout gives the whole rect to the content" {
  let layout = Layout::compute(80, 24, with_border=false)
  assert_eq(layout.left_width(), 24)
  assert_eq(layout.right_width(), 56)
  assert_eq(layout.body_height(), 22)
  let tree = layout.pane(List).unwrap()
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
/// 单栏三视图映射：树 / 请求 / 全屏响应。
async test "single column view maps to pane and focus" {
  assert_eq(single_view_pane_id(Tree), List)
  assert_eq(single_view_pane_id(Request), Request)
  assert_eq(single_view_pane_id(Response), Response)
  assert_eq(single_view_focus(Response), Response)
  assert_eq(single_view_of_focus(Detail), Request)
}

///|
/// 左栏框标题可自定义工作区名；默认标题为 `Workspace`。
async test "left pane title carries the workspace name" {
  let layout = Layout::compute(80, 24, list_title="demo ws")
  let tree = layout.pane(List).unwrap()
  assert_eq(tree.title, "demo ws")
  let plain = Layout::compute(80, 24)
  assert_eq(plain.pane(List).unwrap().title, "Workspace")
}

///|
/// §8.5 连续单调宽度断点：`19` 极限、`56 -> 57` 单/双栏、`79 -> 80`、`109 -> 110`。
async test "width breakpoints and monotonic right width across 19 to 110" {
  let tiny = Layout::compute(19, 24)
  assert_true(tiny.tiny_mode)
  assert_true(tiny.single_column)
  assert_false(tiny.pane(List).unwrap().bordered)
  let s56 = Layout::compute(56, 24)
  assert_true(s56.single_column)
  let d57 = Layout::compute(57, 24)
  assert_false(d57.single_column)
  assert_eq(d57.left_end, 17)
  assert_eq(d57.pane(Request).unwrap().rect.width(), 39)
  let d79 = Layout::compute(79, 24)
  assert_eq(d79.left_end, 23)
  assert_eq(d79.pane(Request).unwrap().rect.width(), 55)
  let d80 = Layout::compute(80, 24)
  assert_eq(d80.left_end, 23)
  assert_eq(d80.pane(Request).unwrap().rect.width(), 56)
  let d109 = Layout::compute(109, 24)
  let d110 = Layout::compute(110, 24)
  assert_true(
    d110.pane(Request).unwrap().rect.width() >=
    d109.pane(Request).unwrap().rect.width(),
  )
  assert_eq(d110.left_end, 27)
  assert_eq(d110.pane(Request).unwrap().rect.width(), 81)
}

///|
/// §8.5 5 档高度降级与弹窗钳位：3 / 7 / 8 / 13 / 14 / 23 / 24 / 26。
async test "height breakpoints across 3 to 26 and overlay clamping" {
  assert_true(Layout::compute(80, 3).tiny_mode)
  let h7 = Layout::compute(80, 7)
  assert_true(h7.hide_header)
  assert_true(h7.single_column)
  let h8 = Layout::compute(80, 8)
  assert_false(h8.hide_header)
  assert_true(h8.single_column)
  let h13 = Layout::compute(80, 13)
  assert_true(h13.single_column)
  let h14 = Layout::compute(80, 14, focus=Response)
  assert_false(h14.single_column)
  assert_eq(h14.pane(Request).unwrap().rect.height(), 5)
  assert_eq(h14.pane(Response).unwrap().rect.height(), 7)
  let h14_edit = Layout::compute(80, 14, editing=true)
  assert_eq(h14_edit.pane(Request).unwrap().rect.height(), 9)
  assert_eq(h14_edit.pane(Response).unwrap().rect.height(), 3)
  let h23 = Layout::compute(80, 23)
  assert_false(h23.single_column)
  assert_true(h23.pane(Response).unwrap().rect.height() >= 7)
  let h26 = Layout::compute(80, 26)
  assert_eq(h26.pane(Request).unwrap().rect.height(), 9)
  assert_eq(h26.pane(Response).unwrap().rect.height(), 15)
  let clamped = clamp_overlay_rect(40, 12, 70, 15)
  assert_true(clamped.width() <= 38)
  assert_true(clamped.height() <= 10)
}

///|
/// Workspace 收起态：左侧留 5 列带边框的竖直 rail（`│ w │`），右栏吃满余宽，List 面板不参与命中。
async test "workspace collapsed layout keeps bordered rail" {
  let collapsed = Layout::compute(80, 24, workspace_collapsed=true)
  assert_true(collapsed.workspace_collapsed)
  assert_eq(collapsed.left_end, 4)
  assert_eq(collapsed.right_start, 5)
  assert_eq(collapsed.right_end, 79)
  assert_eq(collapsed.left_width(), 0)
  assert_false(collapsed.single_column)
  assert_true(collapsed.pane(List) is None)
  assert_eq(collapsed.workspace_rail.left, 0)
  assert_eq(collapsed.workspace_rail.right, 4)
  assert_eq(collapsed.workspace_rail.top, collapsed.body_top)
  assert_eq(collapsed.workspace_rail.bottom, collapsed.body_bottom)
  // 极限保护模式不折叠
  let tiny = Layout::compute(12, 24, workspace_collapsed=true)
  assert_false(tiny.workspace_collapsed)
  assert_true(tiny.single_column)
}
