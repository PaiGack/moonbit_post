// Derived from PaiGack/moonbit_dive tui/components_test.mbt
// https://github.com/PaiGack/dive/blob/main/tui/components_test.mbt
// Apache-2.0 (见仓库根 LICENSE / NOTICE)

///|
fn pane_fixture() -> Pane {
  {
    id: PaneId::List,
    rect: { left: 0, top: 1, right: 21, bottom: 10, },
    bordered: true,
    title: "workspace",
    focusable: true,
  }
}

///|
/// 左栏用制表符直角框 `┌ ┬ │ └ ┴ ─` 画边框 + 左上角标题。
async test "paint_pane draws a box around the pane" {
  let screen = Screen::new(80, 24)
  let pane = pane_fixture()
  paint_pane(screen, pane, false)
  assert_eq(screen.get(0, 1), "┌")
  assert_eq(screen.get(21, 1), "┬")
  assert_eq(screen.get(0, 10), "└")
  assert_eq(screen.get(21, 10), "┴")
  assert_eq(screen.get(0, 5), "│")
  assert_eq(screen.get(21, 5), "│")
  assert_eq(screen.get(18, 1), "─")
  assert_eq(screen.get(10, 10), "─")
  assert_true(screen.row_string(1).contains("workspace"))
}

///|
/// 弹出浮层的右边框闭合为 `┐` / `┘`，不向右延伸出横线。
async test "paint_pane closes popup right border corners" {
  let screen = Screen::new(40, 10)
  let pane : Pane = {
    ..pane_fixture(),
    id: PaneId::Popup,
    rect: { left: 5, top: 1, right: 24, bottom: 6, },
  }
  paint_pane(screen, pane, true)
  assert_eq(screen.get(5, 1), "┌")
  assert_eq(screen.get(24, 1), "┐")
  assert_eq(screen.get(5, 6), "└")
  assert_eq(screen.get(24, 6), "┘")
  assert_eq(screen.get(24, 3), "│")
}

///|
/// 聚焦面板的标题前加 `>` 标记。
async test "paint_pane marks the focused pane in its title" {
  let screen = Screen::new(80, 24)
  paint_pane(screen, pane_fixture(), true)
  assert_true(screen.row_string(1).contains("─> workspace ─"))
}

///|
/// 面板内容区逐行清空，边框不动。
async test "clear_pane keeps the border intact" {
  let screen = Screen::new(80, 24)
  let pane = pane_fixture()
  paint_pane(screen, pane, false)
  screen.write_text(1, 2, "hello")
  clear_pane(screen, pane)
  assert_eq(screen.get(0, 1), "┌")
  assert_eq(screen.get(1, 2), " ")
  assert_eq(screen.row_string(2).trim(), "│" + spaces(20) + "│")
}

///|
/// 1 列 × 1 行的退化框直接跳过。
async test "paint_pane skips boxes that cannot hold a border" {
  let screen = Screen::new(80, 24)
  let pane : Pane = {
    ..pane_fixture(),
    rect: { left: 0, top: 0, right: 0, bottom: 0, },
  }
  paint_pane(screen, pane, false)
  assert_eq(screen.get(0, 0), " ")
}

///|
/// 面板内容区放不下的行数提示（`3/120`），画在右下角。
async test "paint_overflow_hint shows how much was cut" {
  let screen = Screen::new(80, 24)
  let pane = pane_fixture()
  paint_overflow_hint(screen, pane, 10, 120)
  assert_true(screen.row_string(9).contains("10/120"))
  let screen2 = Screen::new(80, 24)
  paint_overflow_hint(screen2, pane, 120, 120)
  assert_eq(screen2.row_string(9).trim(), "")
}
