///|
/// 构造一行分组标签 / 普通行的最小 fixture：`label` 为真时带 `group_label` 标记。
fn sticky_line(text : String, label : Bool) -> DetailLine {
  if label {
    DetailLine::group_label_line([Span::new(text, style_dim)])
  } else {
    DetailLine::plain(text, style_default)
  }
}

///|
/// 分组标签吸顶：滚过组名后组名留在内容区首行，视口顶行就是组名时不重复吸。
async test "sticky group label stays on top after scrolling past it" {
  let lines : Array[DetailLine] = [
    sticky_line("hdr", false),
    sticky_line("[- builtin (2)]", true),
    sticky_line("Host h", false),
    sticky_line("Accept */*", false),
    sticky_line("[custom]", true),
    sticky_line("[*] X-A 1", false),
  ]
  // 还没滚动：组名本来就在顶行，不吸顶
  assert_eq(sticky_group_label_line(lines, 1, 0), None)
  // 顶行是 builtin 组的条目：吸 `[- builtin (2)]`
  assert_eq(sticky_group_label_line(lines, 1, 1), Some(1))
  assert_eq(sticky_group_label_line(lines, 1, 2), Some(1))
  // 顶行自己就是 `[custom]`：不重复吸
  assert_eq(sticky_group_label_line(lines, 1, 3), None)
  // 顶行是 custom 组的条目：吸 `[custom]`
  assert_eq(sticky_group_label_line(lines, 1, 4), Some(4))
  // 越过最后一行：不吸顶，也不越界
  assert_eq(sticky_group_label_line(lines, 1, 9), None)
  assert_eq(sticky_group_label_rows(lines, 1, 1), 1)
  assert_eq(sticky_group_label_rows(lines, 1, 0), 0)
}

///|
/// 吸顶行占一行时，滚动窗口要少一行；可见行映射与鼠标命中跟着对齐。
async test "sticky row shifts the visible window and click mapping" {
  let lines : Array[DetailLine] = [
    sticky_line("hdr", false),
    sticky_line("[- builtin (2)]", true),
    sticky_line("Host h", false),
    sticky_line("Accept */*", false),
    sticky_line("[custom]", true),
    sticky_line("[*] X-A 1", false),
  ]
  // 内容区高 4 行（含 1 行固定头部）：未吸顶时窗口 3 行，吸顶后 2 行
  assert_eq(request_scroll_window(lines, 1, 0, 4), 3)
  assert_eq(request_scroll_window(lines, 1, 1, 4), 2)
  // 固定头部照旧
  assert_eq(request_visible_line(lines, 1, 1, 0), Some(0))
  // 吸顶行显示的是被滚上去的组名 `[- builtin (2)]`
  assert_eq(request_visible_line(lines, 1, 1, 1), Some(1))
  // 吸顶行占掉一行，正文从 offset 之后开始：lines[2] = Host、lines[3] = Accept
  assert_eq(request_visible_line(lines, 1, 1, 2), Some(2))
  assert_eq(request_visible_line(lines, 1, 1, 3), Some(3))
  // 越过内容末尾的空白行给 None
  assert_eq(request_visible_line(lines, 1, 1, 6), None)
  // 鼠标命中的内容行号（不含固定头部）：吸顶行是组名行 0，Host 是 1，Accept 是 2
  assert_eq(request_content_row(lines, 1, 1, 1), Some(0))
  assert_eq(request_content_row(lines, 1, 1, 2), Some(1))
  assert_eq(request_content_row(lines, 1, 1, 3), Some(2))
  assert_eq(request_content_row(lines, 1, 1, 0), None)
}
