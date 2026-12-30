///|
/// P3：详情面板的「行」由若干带样式片段（span）拼成，好让 JSON 语法着色
/// 在同一行里把 key / 字符串 / 数字分开上色。
///
/// P2 时一行只有 `text + style` 两样；P3 升级成 `spans` + `fold_path`：
/// `fold_path` 记这一行对应哪个可折叠的 JSON 节点（路径），详情面板光标落在
/// 这行时 `←→` / `Space` 就能折叠它。
#derive(Eq, Debug)
pub(all) struct Span {
  text : String
  style : Style
}

///|
pub fn Span::new(text : String, style : Style) -> Span {
  { text, style, }
}

///|
#derive(Eq, Debug)
pub(all) struct DetailLine {
  spans : Array[Span]
  /// 可折叠 JSON 节点的路径；普通行给 `None`
  fold_path : String?
  /// 分组标签行（`▸ Builtin (n)` / `  Custom (n)`）：滚动出视口时吸顶显示（issue #61）
  group_label : Bool
}

///|
pub fn DetailLine::plain(text : String, style : Style) -> DetailLine {
  { spans: [Span::new(text, style)], fold_path: None, group_label: false, }
}

///|
pub fn DetailLine::new(spans : Array[Span], fold_path : String?) -> DetailLine {
  { spans, fold_path, group_label: false, }
}

///|
/// 分组标签行：滚动时该行的分组信息会吸顶保留，别让用户看不出当前行的归属。
pub fn DetailLine::group_label_line(spans : Array[Span]) -> DetailLine {
  { spans, fold_path: None, group_label: true, }
}

///|
pub fn DetailLine::empty() -> DetailLine {
  { spans: [], fold_path: None, group_label: false, }
}

///|
/// 整行的纯文本（测试断言 / 宽度计算用）。
pub fn DetailLine::text(self : DetailLine) -> String {
  let builder = StringBuilder()
  for span in self.spans {
    builder.write_string(span.text)
  }
  builder.to_string()
}

///|
/// 行尾追加一段文本（逗号 / 折叠标记）。
pub fn DetailLine::append(
  self : DetailLine,
  text : String,
  style : Style,
) -> Unit {
  self.spans.push(Span::new(text, style))
}

///|
/// 把一行的片段写进画布；超出 `max_width` 就停，不画省略号。
///
/// 内部按 grapheme 落格、控制字符换成 `?`，与 `Screen::write_styled` 一个口径
/// （外部输入直接进终端会注入 CSI/OSC）。
pub fn write_spans(
  screen : Screen,
  col : Int32,
  row : Int32,
  max_width : Int32,
  spans : Array[Span],
) -> Unit {
  write_spans_offset(screen, col, row, max_width, 0, spans)
}

///|
/// 把一行的片段按水平偏移 `hscroll` 写进画布；跳过前 `hscroll` 列后超出 `max_width` 就停。
pub fn write_spans_offset(
  screen : Screen,
  col : Int32,
  row : Int32,
  max_width : Int32,
  hscroll : Int32,
  spans : Array[Span],
) -> Unit {
  let limit = col + max_width
  let mut x = col
  let mut skip = max(hscroll, 0)
  for span in spans {
    if x >= limit {
      break
    }
    for cluster in graphemes(span.text) {
      if x >= limit {
        break
      }
      let safe = sanitize_span_cluster(cluster)
      let width = display_width(safe[:])
      if width == 0 {
        continue
      }
      if skip > 0 {
        if width <= skip {
          skip = skip - width
          continue
        }
        // 宽字符被水平滚动劈半时，补 1 个空格占位
        let rem = width - skip
        skip = 0
        if x + rem > limit {
          break
        }
        screen.set_styled(x, row, " ", span.style)
        x += rem
        continue
      }
      if x + width > limit {
        break
      }
      screen.set_styled(x, row, safe[:], span.style)
      if width == 2 {
        screen.set_styled(x + 1, row, "", span.style)
      }
      x += width
    }
  }
}

///|
/// 控制字符换成可见占位符（TAB → 空格，其余 C0 / C1 → `?`）。
fn sanitize_span_cluster(cluster : StringView) -> String {
  let mut dirty = false
  for ch in cluster {
    let code = ch.to_int()
    if code == 0x09 || code < 0x20 || (code >= 0x7f && code <= 0x9f) {
      dirty = true
    }
  }
  if !dirty {
    return cluster.to_owned()
  }
  let builder = StringBuilder()
  for ch in cluster {
    let code = ch.to_int()
    if code == 0x09 {
      builder.write_char(' ')
    } else if code < 0x20 || (code >= 0x7f && code <= 0x9f) {
      builder.write_char('?')
    } else {
      builder.write_char(ch)
    }
  }
  builder.to_string()
}
