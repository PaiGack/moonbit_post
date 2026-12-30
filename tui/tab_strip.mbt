///|
/// L1 标签行水平滚动模型（issue #62）：请求区与响应区的标签行共用同一份算法。
///
/// 渲染（`tab_row_line`）与点击命中（`TabStrip::hit_at`）都从同一个 `TabStrip`
/// 取数，避免「画一套宽度、点另一套宽度」错位。
/// 不溢出时 `hscroll = 0`、无箭头，画面与引入滚动前逐字符一致。
#derive(Eq, Debug)
pub(all) enum TabStripHit {
  /// 命中第 `i` 个标签（`-` 或 `+` 都算）
  Tab(Int32)
  /// 命中左箭头 `‹`：标签条向左滚一档
  LeftArrow
  /// 命中右箭头 `›`：标签条向右滚一档
  RightArrow
  None
}

///|
/// 一条标签行的布局结果：内容坐标列区间 + 夹紧后的偏移 + 两侧箭头。
#derive(Eq, Debug)
pub(all) struct TabStrip {
  /// 每个标签在「内容坐标系」里的 `[start, end)` 列区间
  items : Array[(Int32, Int32)]
  /// 整条内容宽（不含箭头）
  total : Int32
  /// 面板可用列数（含箭头占列）
  width : Int32
  /// 夹紧后的水平偏移（内容坐标）
  hscroll : Int32
  /// 最大偏移：尾部对齐时右端正好贴边
  max_hscroll : Int32
  /// 左侧被裁 → 画 `‹`
  left_arrow : Bool
  /// 右侧被裁 → 画 `›`
  right_arrow : Bool
  /// 扣掉箭头占列后的内容可视列数
  visible_width : Int32
}

///|
/// 内容坐标系里当前可见区间（右端不含）。
pub fn TabStrip::visible_end(self : TabStrip) -> Int32 {
  self.hscroll + self.visible_width
}

///|
/// 按标签文本、可用宽度与期望偏移算出整条标签行的布局。
///
/// 规则：不溢出 → 无箭头、`hscroll = 0`；溢出 → 左侧被裁画 `‹`（占 1 列）、
/// 右侧被裁画 `›`（占 1 列）；偏移夹在 `[0, max_hscroll]`。
/// 单个标签比可视宽还宽时按列裁它，不回退到降级（不砍标签文字）。
pub fn tab_strip(
  labels : Array[String],
  width : Int32,
  hscroll : Int32,
) -> TabStrip {
  tab_strip_with_gap(labels, width, hscroll, gap_width=3)
}

///|
/// 面板内列坐标 → 命中结果（箭头优先，其次按 `内容列 = 列 - 左箭头 + 偏移` 反查标签）。
pub fn TabStrip::hit_at(self : TabStrip, col : Int32) -> TabStripHit {
  if col < 0 || col >= self.width {
    return TabStripHit::None
  }
  if self.left_arrow && col == 0 {
    return TabStripHit::LeftArrow
  }
  if self.right_arrow && col == self.width - 1 {
    return TabStripHit::RightArrow
  }
  let lead = if self.left_arrow { 1 } else { 0 }
  let content_col = col - lead + self.hscroll
  for i, item in self.items {
    if content_col >= item.0 && content_col < item.1 {
      return TabStripHit::Tab(i)
    }
  }
  TabStripHit::None
}

///|
/// 让第 `index` 个标签完整可见的最小偏移（已展开的标签永不留在视野外）。
pub fn TabStrip::reveal_index(self : TabStrip, index : Int32) -> Int32 {
  if self.max_hscroll <= 0 {
    return 0
  }
  if index < 0 || index >= self.items.length() {
    return self.hscroll
  }
  let (start, end) = self.items[index]
  let mut hs = self.hscroll
  if end > hs + self.visible_width {
    hs = end - self.visible_width
  }
  if start < hs {
    hs = start
  }
  clamp(hs, 0, self.max_hscroll)
}

///|
/// 一档步进后的偏移：`dir > 0` 右滚（对齐下一个完全看不见的标签右边界），
/// `dir < 0` 左滚（对齐左侧最近被裁标签的左边界）。
pub fn TabStrip::step(self : TabStrip, dir : Int32) -> Int32 {
  if self.max_hscroll <= 0 {
    return 0
  }
  let hs = self.hscroll
  if dir > 0 {
    if !self.right_arrow {
      return hs
    }
    let mut target = self.max_hscroll
    let end = self.hscroll + self.visible_width
    for item in self.items {
      if item.0 >= end {
        target = clamp(item.1 - self.visible_width, hs + 1, self.max_hscroll)
        break
      }
    }
    target
  } else if dir < 0 {
    if !self.left_arrow {
      return hs
    }
    let mut target = 0
    for item in self.items {
      if item.0 < hs {
        target = item.0
      }
    }
    clamp(target, 0, hs - 1)
  } else {
    hs
  }
}

///|
/// 按列窗口 `[start, start + width)` 切一段 spans，样式跟着走；
/// 宽字符被切掉的那半边用空格占位（与 `write_spans_offset` 同口径）。
fn slice_spans(
  spans : Array[Span],
  start : Int32,
  width : Int32,
) -> Array[Span] {
  let out : Array[Span] = []
  if width <= 0 {
    return out
  }
  let end = start + width
  let mut col = 0
  for span in spans {
    if col >= end {
      break
    }
    let builder = StringBuilder()
    for cluster in graphemes(span.text) {
      let cw = display_width(cluster)
      if cw == 0 {
        continue
      }
      let c0 = col
      col = col + cw
      if col <= start {
        continue
      }
      if c0 >= end {
        break
      }
      if c0 >= start && col <= end {
        builder.write_string(cluster.to_owned())
      } else {
        let keep = min(col, end) - max(c0, start)
        if keep > 0 {
          builder.write_string(spaces(keep))
        }
      }
    }
    let text = builder.to_string()
    if text != "" {
      out.push(Span::new(text, span.style))
    }
  }
  out
}

///|
/// 标签行的水平滚动渲染：激活项使用亮青加粗下划线 `style_tab_active`（`▸` 标记由标签文字携带），
/// 非激活项使用 `style_dim`；溢出时在两端画 `‹` / `›`（`style_dim`，可点击），内容按 `hscroll` 裁切。
pub fn tab_row_line(
  tabs : Array[(String, Bool)],
  width : Int32,
  hscroll : Int32,
  gap~ : String = "   ",
) -> DetailLine {
  let labels = tabs.map(fn(t) { t.0 })
  let strip = tab_strip_with_gap(
    labels,
    width,
    hscroll,
    gap_width=display_width(gap),
  )
  let content : Array[Span] = []
  for i, tab in tabs {
    let (label, shown) = tab
    if i > 0 {
      content.push(Span::new(gap, style_dim))
    }
    content.push(
      Span::new(label, if shown { style_tab_active } else { style_dim }),
    )
  }
  let spans : Array[Span] = []
  if strip.left_arrow {
    spans.push(Span::new("‹", style_dim))
  }
  if strip.total <= strip.width {
    for span in content {
      spans.push(span)
    }
  } else {
    for span in slice_spans(content, strip.hscroll, strip.visible_width) {
      spans.push(span)
    }
  }
  if strip.right_arrow {
    spans.push(Span::new("›", style_dim))
  }
  DetailLine::new(spans, None)
}

///|
/// 带右侧对齐分组的标签条布局（如左侧 `Params / Body / Auth / Headers`，右侧 `Settings / cURL`）。
///
/// 优先使用 `gap_width`（默认 3）并将右侧 `right_count` 个标签右对齐贴边；
/// 放不下时依次收窄间距到 2、1 以保证常用宽度（如 80 列）下两侧标签都完整可见；
/// 即使间距为 1 仍溢出时，退回到常规 `tab_strip_with_gap` 水平滚动模式。
pub fn tab_strip_split(
  labels : Array[String],
  width : Int32,
  hscroll : Int32,
  right_count~ : Int32 = 0,
  gap_width~ : Int32 = 3,
) -> TabStrip {
  let n = labels.length()
  if right_count <= 0 || right_count >= n {
    return tab_strip_with_gap(labels, width, hscroll, gap_width~)
  }
  let left_count = n - right_count
  let w = max(width, 1)
  let widths = labels.map(fn(l) { display_width(l) })
  let mut left_sum : Int32 = 0
  for i = 0; i < left_count; i = i + 1 {
    left_sum = left_sum + widths[i]
  }
  let mut right_sum : Int32 = 0
  for i = left_count; i < n; i = i + 1 {
    right_sum = right_sum + widths[i]
  }
  let candidates : Array[Int32] = if gap_width >= 3 {
    [gap_width, 2, 1]
  } else if gap_width == 2 {
    [2, 1]
  } else {
    [max(gap_width, 1)]
  }
  for gap in candidates {
    let left_total = left_sum + max(left_count - 1, 0) * gap
    let right_total = right_sum + max(right_count - 1, 0) * gap
    if left_total + gap + right_total <= w {
      let items : Array[(Int32, Int32)] = []
      let mut cursor : Int32 = 0
      for i = 0; i < left_count; i = i + 1 {
        if i > 0 {
          cursor = cursor + gap
        }
        items.push((cursor, cursor + widths[i]))
        cursor = cursor + widths[i]
      }
      let mut r_cursor : Int32 = w - right_total
      for i = left_count; i < n; i = i + 1 {
        if i > left_count {
          r_cursor = r_cursor + gap
        }
        items.push((r_cursor, r_cursor + widths[i]))
        r_cursor = r_cursor + widths[i]
      }
      return {
        items,
        total: w,
        width: w,
        hscroll: 0,
        max_hscroll: 0,
        left_arrow: false,
        right_arrow: false,
        visible_width: w,
      }
    }
  }
  tab_strip_with_gap(labels, width, hscroll, gap_width~)
}

///|
/// 带右侧对齐分组的标签行渲染，直接复用 `tab_strip_split` 的区间坐标，保证渲染与命中零错位。
pub fn tab_row_line_split(
  tabs : Array[(String, Bool)],
  width : Int32,
  hscroll : Int32,
  right_count~ : Int32 = 0,
  gap~ : String = "   ",
) -> DetailLine {
  let labels = tabs.map(fn(t) { t.0 })
  let gap_w = display_width(gap)
  let strip = tab_strip_split(
    labels,
    width,
    hscroll,
    right_count~,
    gap_width=gap_w,
  )
  if strip.max_hscroll == 0 && !strip.left_arrow && !strip.right_arrow {
    let spans : Array[Span] = []
    for i, tab in tabs {
      let (label, shown) = tab
      if i > 0 {
        let sep = strip.items[i].0 - strip.items[i - 1].1
        if sep > 0 {
          spans.push(Span::new(spaces(sep), style_dim))
        }
      }
      spans.push(
        Span::new(label, if shown { style_tab_active } else { style_dim }),
      )
    }
    return DetailLine::new(spans, None)
  }
  tab_row_line(tabs, width, hscroll, gap~)
}

///|
pub fn tab_strip_with_gap(
  labels : Array[String],
  width : Int32,
  hscroll : Int32,
  gap_width~ : Int32 = 3,
) -> TabStrip {
  let items : Array[(Int32, Int32)] = []
  let mut cursor = 0
  for i, label in labels {
    if i > 0 {
      cursor = cursor + gap_width
    }
    let w = display_width(label)
    items.push((cursor, cursor + w))
    cursor = cursor + w
  }
  let total = cursor
  let w = max(width, 1)
  if total <= w {
    return {
      items,
      total,
      width: w,
      hscroll: 0,
      max_hscroll: 0,
      left_arrow: false,
      right_arrow: false,
      visible_width: w,
    }
  }
  let max_hscroll = max(total - (w - 1), 0)
  let hs = clamp(hscroll, 0, max_hscroll)
  let left = hs > 0
  let no_right = max(w - (if left { 1 } else { 0 }), 1)
  let right = hs + no_right < total
  let cw = max(no_right - (if right { 1 } else { 0 }), 1)
  {
    items,
    total,
    width: w,
    hscroll: hs,
    max_hscroll,
    left_arrow: left,
    right_arrow: right,
    visible_width: cw,
  }
}
