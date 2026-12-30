///|
/// 4 个标签在 80×24 右栏 57 列里放得下：无箭头、零偏移、文字逐字符不变。
async test "tab strip does not scroll when all tabs fit" {
  let labels = ["Params (12)", "▸ Body", "Auth", "Headers (10)"]
  let strip = tab_strip(labels, 57, 0)
  assert_eq(strip.total, 42)
  assert_eq(strip.max_hscroll, 0)
  assert_eq(strip.hscroll, 0)
  assert_false(strip.left_arrow)
  assert_false(strip.right_arrow)
  assert_eq(strip.visible_width, 57)
  let line = tab_row_line(labels.map(fn(l) { (l, false) }), 57, 0)
  assert_eq(line.text(), labels.join("   "))
}

///|
/// 溢出时右侧有 `›`，标签文字一个字符都不砍；右滚一档后左侧出 `‹` 且末标签完整可见。
async test "tab strip scrolls with arrows instead of degrading labels" {
  let labels = [
    "Params (12)", "▸ Body (graphql)", "Auth (bearer)", "Headers (18)", "Settings",
  ]
  let strip = tab_strip(labels, 57, 0)
  assert_true(strip.total > 57)
  assert_false(strip.left_arrow)
  assert_true(strip.right_arrow)
  assert_true(strip.max_hscroll > 0)
  let line = tab_row_line(labels.map(fn(l) { (l, true) }), 57, 0)
  let text = line.text()
  assert_true(text.has_suffix("›"))
  assert_eq(display_width(text), 57)
  let next = strip.step(1)
  assert_eq(next, strip.max_hscroll)
  let scrolled = tab_strip(labels, 57, next)
  assert_true(scrolled.left_arrow)
  assert_false(scrolled.right_arrow)
  let scrolled_text = tab_row_line(labels.map(fn(l) { (l, true) }), 57, next).text()
  assert_true(scrolled_text.contains("Settings"))
  assert_true(scrolled_text.has_prefix("‹"))
  assert_eq(display_width(scrolled_text), 57)
}

///|
/// 窄窗 41 列：标签按列裁切，箭头占列后自身不再溢出。
async test "tab strip clips mid-tab when narrow" {
  let labels = ["Params (12)", "Body", "Auth (bearer)", "Headers (10)"]
  let strip = tab_strip(labels, 41, 0)
  assert_true(strip.right_arrow)
  let text = tab_row_line(labels.map(fn(l) { (l, false) }), 41, 0).text()
  assert_eq(display_width(text), 41)
  assert_true(text.has_suffix("›"))
  assert_true(text.has_prefix("Params (12)   Body   Auth (bearer)"))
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
  // gap（15、16、17 三列）不算命中
  assert_eq(strip.hit_at(15), TabStripHit::None)
  assert_eq(strip.hit_at(16), TabStripHit::None)
  assert_eq(strip.hit_at(17), TabStripHit::None)
  assert_eq(strip.hit_at(18), TabStripHit::Tab(1))
  // 滚到末尾后第 0 列是 `‹`
  let end_strip = tab_strip(labels, 20, strip.step(1))
  assert_eq(end_strip.hit_at(0), TabStripHit::LeftArrow)
  assert_eq(end_strip.step(-1), 0)
}

///|
/// 右对齐分组：宽窗保持 3 格间距并贴右，80 列（54 内宽）收窄间距保证 `Settings cURL` 完整可见，
/// 过窄则退回水平滚动箭头；中间空白区命中为 `None`。
async test "tab strip split right-aligns Settings and cURL with adaptive gap" {
  let labels = [
    "Params", "▸ Body (raw)", "Auth", "Headers (7)", "Settings", "cURL",
  ]
  // 宽窗 80 列：gap = 3，右侧 `Settings   cURL` 贴齐第 80 列
  let wide_strip = tab_strip_split(labels, 80, 0, right_count=2, gap_width=3)
  assert_false(wide_strip.left_arrow)
  assert_false(wide_strip.right_arrow)
  assert_eq(wide_strip.items[4], (65, 73))
  assert_eq(wide_strip.items[5], (76, 80))
  assert_eq(wide_strip.hit_at(50), TabStripHit::None)
  assert_eq(wide_strip.hit_at(65), TabStripHit::Tab(4))
  assert_eq(wide_strip.hit_at(76), TabStripHit::Tab(5))
  let wide_line = tab_row_line_split(
    labels.map(fn(l) { (l, false) }),
    80,
    0,
    right_count=2,
  )
  assert_eq(display_width(wide_line.text()), 80)
  assert_true(wide_line.text().has_suffix("Settings   cURL"))
  // 80×24 右栏内宽 54：自动收窄间距到 1，所有 6 个标签可见且 `Settings cURL` 贴右
  let std_strip = tab_strip_split(labels, 54, 0, right_count=2, gap_width=3)
  assert_false(std_strip.right_arrow)
  assert_eq(std_strip.items[5].1, 54)
  assert_eq(std_strip.items[4].1 + 1, std_strip.items[5].0)
  let std_line = tab_row_line_split(
    labels.map(fn(l) { (l, false) }),
    54,
    0,
    right_count=2,
  )
  assert_eq(
    std_line.text(),
    "Params ▸ Body (raw) Auth Headers (7)     Settings cURL",
  )
  assert_eq(std_strip.hit_at(38), TabStripHit::None)
  assert_eq(std_strip.hit_at(std_strip.items[4].0), TabStripHit::Tab(4))
  assert_eq(std_strip.hit_at(std_strip.items[5].0), TabStripHit::Tab(5))
  // 极窄 38 列：退回水平滚动
  let narrow = tab_strip_split(labels, 38, 0, right_count=2, gap_width=3)
  assert_true(narrow.right_arrow)
}
