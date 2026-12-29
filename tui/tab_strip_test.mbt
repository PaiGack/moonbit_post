///|
/// 4 个标签在 80×24 右栏 57 列里放得下：无箭头、零偏移、文字逐字符不变。
async test "tab strip does not scroll when all tabs fit" {
  let labels = ["[- params (12)]", "[- body]", "[- auth]", "[- headers (10+7)]"]
  let strip = tab_strip(labels, 57, 0)
  assert_eq(strip.total, 55)
  assert_eq(strip.max_hscroll, 0)
  assert_eq(strip.hscroll, 0)
  assert_false(strip.left_arrow)
  assert_false(strip.right_arrow)
  assert_eq(strip.visible_width, 57)
  let line = tab_row_line(labels.map(fn(l) { (l, false) }), 57, 0)
  assert_eq(line.text(), labels.join("  "))
}

///|
/// 溢出时右侧有 `›`，标签文字一个字符都不砍；右滚一档后左侧出 `‹` 且末标签完整可见。
async test "tab strip scrolls with arrows instead of degrading labels" {
  let labels = [
    "[- params (12)]", "[- body]", "[- auth]", "[- headers (10+7)]", "[- curl]",
  ]
  let strip = tab_strip(labels, 57, 0)
  assert_eq(strip.total, 65)
  assert_false(strip.left_arrow)
  assert_true(strip.right_arrow)
  assert_true(strip.max_hscroll > 0)
  let line = tab_row_line(labels.map(fn(l) { (l, true) }), 57, 0)
  let text = line.text()
  assert_true(text.has_suffix("›"))
  assert_eq(display_width(text), 57)
  // 一档步进后末标签 `[- curl]` 整条可见，左侧出现 `‹`
  let next = strip.step(1)
  assert_eq(next, strip.max_hscroll)
  let scrolled = tab_strip(labels, 57, next)
  assert_true(scrolled.left_arrow)
  assert_false(scrolled.right_arrow)
  let scrolled_text = tab_row_line(labels.map(fn(l) { (l, true) }), 57, next).text()
  assert_true(scrolled_text.contains("[- curl]"))
  assert_true(scrolled_text.has_prefix("‹"))
  assert_eq(display_width(scrolled_text), 57)
}

///|
/// 窄窗 41 列：标签按列裁切，箭头占列后自身不再溢出。
async test "tab strip clips mid-tab when narrow" {
  let labels = ["[- params (12)]", "[- body]", "[- auth]", "[- headers (10+7)]"]
  let strip = tab_strip(labels, 41, 0)
  assert_true(strip.right_arrow)
  let text = tab_row_line(labels.map(fn(l) { (l, false) }), 41, 0).text()
  assert_eq(display_width(text), 41)
  assert_true(text.has_suffix("›"))
  // 前三个标签完整，第四个标签被列裁掉一半（不降级、不换行）
  assert_true(text.has_prefix("[- params (12)]  [- body]  [- auth]  [- "))
}

///|
/// 展开的标签永远整条可见：`reveal_index` 幂等，来回调用不抖动。
async test "tab strip reveal keeps the open tab fully visible" {
  let labels = ["[- params (12)]", "[- body]", "[- auth]", "[- headers (10+7)]"]
  let strip = tab_strip(labels, 38, 0)
  let hs = strip.reveal_index(3)
  let revealed = tab_strip(labels, 38, hs)
  let (start, end) = revealed.items[3]
  assert_true(start >= revealed.hscroll)
  assert_true(end <= revealed.hscroll + revealed.visible_width)
  assert_eq(revealed.reveal_index(3), revealed.hscroll)
  // 回到第一个标签同样能整条揭示
  let back = revealed.reveal_index(0)
  let strip_back = tab_strip(labels, 38, back)
  assert_eq(strip_back.hscroll, 0)
}

///|
/// 命中：箭头优先、半截标签照样能点中、空白列给 `None`；坐标与渲染同源。
async test "tab strip hit maps columns to tabs and arrows" {
  let labels = ["[- params (12)]", "[- body]", "[- auth]"]
  let strip = tab_strip(labels, 20, 0)
  assert_true(strip.right_arrow)
  // 末列是 `›`
  assert_eq(strip.hit_at(19), TabStripHit::RightArrow)
  // 第 0 列是第一个标签的第一个字符
  assert_eq(strip.hit_at(0), TabStripHit::Tab(0))
  assert_eq(strip.hit_at(14), TabStripHit::Tab(0))
  // gap（15、16 两列）不算命中
  assert_eq(strip.hit_at(15), TabStripHit::None)
  assert_eq(strip.hit_at(16), TabStripHit::None)
  assert_eq(strip.hit_at(17), TabStripHit::Tab(1))
  // 滚到末尾后第 0 列是 `‹`
  let end_strip = tab_strip(labels, 20, strip.step(1))
  assert_eq(end_strip.hit_at(0), TabStripHit::LeftArrow)
  assert_eq(end_strip.step(-1), 0)
}
