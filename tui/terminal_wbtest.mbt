///|
/// 上一帧有内容、本帧未再写入（退回空白）的格子必须判为脏，否则面板收起或内容变短会残留。
test "is_dirty detects cells that became blank in the new frame" {
  let previous = Screen::new(10, 4)
  previous.write_text(2, 1, "hello")
  let current = Screen::new(10, 4)
  assert_true(is_dirty(current, previous, 2, 1))
  assert_true(is_dirty(current, previous, 6, 1))
  assert_false(is_dirty(current, previous, 0, 0))
}
