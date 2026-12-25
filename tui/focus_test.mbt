// Derived from PaiGack/moonbit_dive tui/focus_test.mbt
// https://github.com/PaiGack/dive/blob/main/tui/focus_test.mbt
// Apache-2.0 (见仓库根 LICENSE / NOTICE)

///|
/// 焦点在三格之间正向循环：List → Request → Response → List。
async test "focus cycles forward through the focusable panes" {
  assert_eq(Focus::List.next(), Focus::Request)
  assert_eq(Focus::Request.next(), Focus::Response)
  assert_eq(Focus::Response.next(), Focus::List)
  assert_eq(Focus::Detail.next(), Focus::Response)
}

///|
/// 反向循环。
async test "focus cycles backward" {
  assert_eq(Focus::List.prev(), Focus::Response)
  assert_eq(Focus::Request.prev(), Focus::List)
  assert_eq(Focus::Response.prev(), Focus::Request)
}

///|
/// 焦点顺序里只有会接交互的三格：状态行 / 帮助浮层不参与。
async test "focus order excludes read-only surfaces" {
  let order = focus_order()
  assert_eq(order.length(), 3)
  assert_true(order.contains(Focus::List))
  assert_true(order.contains(Focus::Request))
  assert_true(order.contains(Focus::Response))
}

///|
/// 窄屏下右栏没有位置，但焦点留在它身上不算错——
/// 拉到足够宽之后面板会回来，焦点不该被硬拽走。
async test "focus survives losing the detail pane on a narrow terminal" {
  let narrow = Layout::compute(30, 20)
  assert_false(focus_is_visible(Focus::Request, narrow))
  assert_true(focus_is_visible(Focus::List, narrow))
  let wide = Layout::compute(120, 40)
  assert_true(focus_is_visible(Focus::Request, wide))
  assert_true(focus_is_visible(Focus::Response, wide))
}

///|
/// 焦点映射到面板 id，`Detail` 归一到 `Request`。
async test "focus maps to a pane id" {
  assert_eq(Focus::List.canonical(), Focus::List)
  assert_eq(Focus::Detail.canonical(), Focus::Request)
  assert_eq(focus_pane_id(Focus::List), PaneId::List)
  assert_eq(focus_pane_id(Focus::Detail), PaneId::Request)
  assert_eq(focus_pane_id(Focus::Response), PaneId::Response)
}
