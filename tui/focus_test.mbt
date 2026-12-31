// Derived from PaiGack/moonbit_dive tui/focus_test.mbt
// https://github.com/PaiGack/moonbit_dive/blob/main/tui/focus_test.mbt
// Apache-2.0 (见仓库根 LICENSE / NOTICE)

///|
/// 焦点在三格之间正向循环：List → Request → Response → List。
async test "focus cycles forward through the focusable panes" {
  assert_eq(Focus::List.next(), Request)
  assert_eq(Focus::Request.next(), Response)
  assert_eq(Focus::Response.next(), List)
  assert_eq(Focus::Detail.next(), Response)
}

///|
/// 反向循环。
async test "focus cycles backward" {
  assert_eq(Focus::List.prev(), Response)
  assert_eq(Focus::Request.prev(), List)
  assert_eq(Focus::Response.prev(), Request)
}

///|
/// 焦点顺序里只有会接交互的三格：状态行 / 帮助浮层不参与。
async test "focus order excludes read-only surfaces" {
  let order = focus_order()
  assert_eq(order.length(), 3)
  assert_true(order.contains(List))
  assert_true(order.contains(Request))
  assert_true(order.contains(Response))
}

///|
/// 窄屏下右栏没有位置，但焦点留在它身上不算错——
/// 拉到足够宽之后面板会回来，焦点不该被硬拽走。
async test "focus survives losing the detail pane on a narrow terminal" {
  let narrow = Layout::compute(30, 20)
  assert_false(focus_is_visible(Request, narrow))
  assert_true(focus_is_visible(List, narrow))
  let wide = Layout::compute(120, 40)
  assert_true(focus_is_visible(Request, wide))
  assert_true(focus_is_visible(Response, wide))
}

///|
/// 焦点映射到面板 id，`Detail` 归一到 `Request`。
async test "focus maps to a pane id" {
  assert_eq(Focus::List.canonical(), List)
  assert_eq(Focus::Detail.canonical(), Request)
  assert_eq(focus_pane_id(List), List)
  assert_eq(focus_pane_id(Detail), Request)
  assert_eq(focus_pane_id(Response), Response)
}
