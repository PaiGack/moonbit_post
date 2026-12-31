// Derived from PaiGack/moonbit_dive tui/components.mbt
// https://github.com/PaiGack/moonbit_dive/blob/main/tui/components.mbt
// Apache-2.0 (见仓库根 LICENSE / NOTICE)

///|
/// L2 组件层：统一绘制闭合圆角框（`╭ ╮ ╰ ╯ ─ │`）、双通道焦点标题与右边框滚动条。
pub fn paint_pane(screen : Screen, pane : Pane, focused : Bool) -> Unit {
  paint_pane_styled(screen, pane, focused)
}

///|
/// 绘制带焦点状态、编辑态边框色、顶边右侧摘要与右边框滚动条的圆角面板。
pub fn paint_pane_styled(
  screen : Screen,
  pane : Pane,
  focused : Bool,
  editing~ : Bool = false,
  title_suffix~ : String = "",
  right_summary~ : String = "",
  right_summary_style~ : Style = style_default,
  scroll_offset~ : Int32 = 0,
  scroll_total~ : Int32 = 0,
  scroll_window~ : Int32 = 0,
  ascii~ : Bool = false,
) -> Unit {
  if pane.bordered {
    paint_border(
      screen,
      pane,
      focused,
      editing~,
      title_suffix~,
      right_summary~,
      right_summary_style~,
      scroll_offset~,
      scroll_total~,
      scroll_window~,
      ascii~,
    )
  }
}

///|
/// 画一圈闭合圆角框（`╭ ╮ ╰ ╯`）+ 双通道标题（普通暗灰 / 焦点亮青 + `▸` 加粗 /
/// 编辑态亮黄 + `(editing)`）+ 可选顶边右侧摘要 + 右边框滚动条 `┃`/`│`。
fn paint_border(
  screen : Screen,
  pane : Pane,
  focused : Bool,
  editing~ : Bool = false,
  title_suffix~ : String = "",
  right_summary~ : String = "",
  right_summary_style~ : Style = style_default,
  scroll_offset~ : Int32 = 0,
  scroll_total~ : Int32 = 0,
  scroll_window~ : Int32 = 0,
  ascii~ : Bool = false,
) -> Unit {
  let rect = pane.rect
  if rect.width() < 2 || rect.height() < 2 {
    return
  }
  let (left, right) = (rect.left, rect.right)
  let (top, bottom) = (rect.top, rect.bottom)
  let border_style = if editing {
    style_modified
  } else if focused {
    style_focus
  } else {
    style_dim
  }
  let tl = if ascii { "+" } else { "╭" }
  let tr = if ascii { "+" } else { "╮" }
  let bl = if ascii { "+" } else { "╰" }
  let br = if ascii { "+" } else { "╯" }
  let h = if ascii { "-" } else { "─" }
  let v = if ascii { "|" } else { "│" }
  for col = left + 1; col < right; col = col + 1 {
    screen.set_styled(col, top, h, border_style)
    screen.set_styled(col, bottom, h, border_style)
  }
  for row = top + 1; row < bottom; row = row + 1 {
    screen.set_styled(left, row, v, border_style)
    screen.set_styled(right, row, v, border_style)
  }
  screen.set_styled(left, top, tl, border_style)
  screen.set_styled(left, bottom, bl, border_style)
  screen.set_styled(right, top, tr, border_style)
  screen.set_styled(right, bottom, br, border_style)
  // 右边框滚动条：当内容超出窗口时在右竖边绘制 `┃` 滑块
  paint_scrollbar(
    screen,
    right,
    top + 1,
    bottom - 1,
    scroll_offset,
    scroll_total,
    scroll_window,
    ascii~,
    style=border_style,
  )
  // 先算右侧摘要占宽，给左侧标题留出保护空间
  let mut right_reserve : Int32 = 0
  if right_summary != "" && rect.width() >= 16 {
    let max_sum_w = max(rect.width() - 10, 4)
    let sum_shown = truncate_to_width(right_summary, max_sum_w, ascii~)
    let sum_text = " " + sum_shown + " "
    let sum_w = display_width(sum_text)
    let sum_start = right - 1 - sum_w
    if sum_start > left + 4 {
      screen.write_styled(sum_start, top, sum_text, right_summary_style)
      right_reserve = sum_w + 1
    }
  }
  if pane.title.is_empty() {
    return
  }
  let full_title = pane.title + title_suffix
  let lead = if focused { if ascii { "> " } else { "▸ " } } else { "" }
  let title_style = if editing {
    style_modified
  } else if focused {
    style_title
  } else {
    style_default
  }
  let budget = rect.width() - 5 - display_width(lead) - right_reserve
  if budget <= 0 {
    return
  }
  let shown = truncate_to_width(full_title, budget, ascii~)
  let text = " " + lead + shown + " "
  screen.write_styled(left + 2, top, text, title_style)
}

///|
/// 在指定列画竖向滚动条滑块（`┃` / ASCII `#`）；内容超出窗口时才显示。
pub fn paint_scrollbar(
  screen : Screen,
  col : Int32,
  top : Int32,
  bottom : Int32,
  offset : Int32,
  total : Int32,
  window : Int32,
  ascii~ : Bool = false,
  style~ : Style = style_default,
) -> Unit {
  let track_h = bottom - top + 1
  if track_h < 2 || total <= window || window <= 0 {
    return
  }
  let thumb = if ascii { "#" } else { "┃" }
  let thumb_h = clamp(window * track_h / total, 1, track_h)
  let max_scroll = max(total - window, 1)
  let max_pos = max(track_h - thumb_h, 0)
  let thumb_start = clamp(offset * max_pos / max_scroll, 0, max_pos)
  for i = 0; i < thumb_h; i = i + 1 {
    screen.set_styled(col, top + thumb_start + i, thumb, style)
  }
}

///|
/// 面板内容区逐行清空。带框的面板只清内容区，别把框擦掉。
pub fn clear_pane(screen : Screen, pane : Pane) -> Unit {
  let top = pane.inner_top()
  let bottom = pane.inner_bottom()
  let left = pane.inner_left()
  let right = pane.inner_right()
  if right < left {
    return
  }
  for row = top; row <= bottom; row = row + 1 {
    for col = left; col <= right; col = col + 1 {
      screen.set(col, row, " ")
    }
  }
}

///|
/// 面板内容区放不下的行数提示（`3/120`），画在右下角。
pub fn paint_overflow_hint(
  screen : Screen,
  pane : Pane,
  shown : Int32,
  total : Int32,
) -> Unit {
  if total <= shown || shown <= 0 {
    return
  }
  let hint = "\{shown}/\{total}"
  let width = pane.inner_width()
  let hint_width = display_width(hint)
  if hint_width >= width {
    return
  }
  screen.write_text(
    pane.inner_right() - hint_width + 1,
    pane.inner_bottom(),
    hint,
  )
}
