///|
/// 分组标签吸顶（issue #61）。
///
/// `headers` 标签下的内容行分成 builtin / custom 两组，组名 `▸ Builtin (n)` /
/// `  Custom (n)` 各占一行。内容比视口长时组名会滚出屏幕：看到第 10 行时
/// 就看不出这行是内置头还是自定义头了。所以组名滚出顶部后，把它吸在内容区首行。
///
/// 行的组织沿用 `detail_view` / `editor_view` 的口径：`lines` 前 `header_rows` 行是
/// 固定头部（请求行 / 标签行 / 横线），其后是滚动内容，`offset` 是滚动偏移。

///|
/// 内容区第 `index` 行（相对内容区首行，`0` 起）是不是分组标签。
fn content_is_group_label(
  lines : Array[DetailLine],
  header_rows : Int32,
  index : Int32,
) -> Bool {
  let line_index = header_rows + index
  line_index >= 0 &&
  line_index < lines.length() &&
  lines[line_index].group_label
}

///|
/// 当前视口顶部要吸顶的分组标签行在 `lines` 里的下标；不需要吸顶时给 `None`。
///
/// 两种情况不吸顶：还没滚动（组名本来就在顶部），以及顶部那一行自己就是组名。
pub fn sticky_group_label_line(
  lines : Array[DetailLine],
  header_rows : Int32,
  offset : Int32,
) -> Int32? {
  let top = max(offset, 0)
  if top <= 0 || header_rows + top >= lines.length() {
    return None
  }
  if content_is_group_label(lines, header_rows, top) {
    return None
  }
  let mut found : Int32? = None
  for i = 0; i < top; i = i + 1 {
    if content_is_group_label(lines, header_rows, i) {
      found = Some(header_rows + i)
    }
  }
  found
}

///|
/// 吸顶行占掉的内容区行数（`0` 或 `1`）：滚动窗口要相应减掉，正文不会被挤出视口。
pub fn sticky_group_label_rows(
  lines : Array[DetailLine],
  header_rows : Int32,
  offset : Int32,
) -> Int32 {
  match sticky_group_label_line(lines, header_rows, offset) {
    Some(_) => 1
    None => 0
  }
}

///|
/// 面板内容区第 `row_in_pane` 行（`0` 起，含 `header_rows` 固定行）对应 `lines` 的哪一行；
/// 该行是空白（内容不够填满视口）时给 `None`。
///
/// 渲染、光标高亮、鼠标命中都用这一套映射，免得吸顶行与正文错位。
pub fn request_visible_line(
  lines : Array[DetailLine],
  header_rows : Int32,
  offset : Int32,
  row_in_pane : Int32,
) -> Int32? {
  if row_in_pane < 0 {
    return None
  }
  if row_in_pane < header_rows {
    return if row_in_pane < lines.length() { Some(row_in_pane) } else { None }
  }
  let sticky = sticky_group_label_line(lines, header_rows, offset)
  if row_in_pane == header_rows {
    match sticky {
      Some(index) => return Some(index)
      None => ()
    }
  }
  let shift = if sticky is Some(_) { 1 } else { 0 }
  let index = max(offset, 0) + row_in_pane - shift
  if index < lines.length() {
    Some(index)
  } else {
    None
  }
}

///|
/// 面板内容区第 `row_in_pane` 行对应的内容行号（`0` 起，不含固定头部）；
/// 落在固定头部或空白行时给 `None`。鼠标命中与键位落点共用。
pub fn request_content_row(
  lines : Array[DetailLine],
  header_rows : Int32,
  offset : Int32,
  row_in_pane : Int32,
) -> Int32? {
  match request_visible_line(lines, header_rows, offset, row_in_pane) {
    Some(index) if index >= header_rows => Some(index - header_rows)
    _ => None
  }
}

///|
/// 请求区滚动窗口行数：内容区高度扣掉固定头部与吸顶行，保底 1 行。
pub fn request_scroll_window(
  lines : Array[DetailLine],
  header_rows : Int32,
  offset : Int32,
  height : Int32,
) -> Int32 {
  let sticky = sticky_group_label_rows(lines, header_rows, offset)
  max(height - header_rows - sticky, 1)
}
