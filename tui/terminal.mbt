// Derived from PaiGack/moonbit_dive tui/terminal.mbt
// https://github.com/PaiGack/dive/blob/main/tui/terminal.mbt
// Apache-2.0 (见仓库根 LICENSE / NOTICE)

///|
/// 把画布变成终端字节流的一层。
///
/// 与 `Screen` 的分工：`Screen` 负责「这一帧长什么样」，这里负责「怎么把差异吐出去」。
/// 首帧（或 resize 后）按需重画整屏，之后的帧只动脏格子——
/// 全量重画在慢终端上会肉眼可见地闪。
///
/// 脏格判定看两件事：**字符**与**样式**（`Style`）。只比字符的话，
/// 「同一个字换了颜色」不会触发重画，画面会停在旧配色上（issue #53）。
///
/// 输出走 tty 的 `Command`，不手拼 ANSI 转义：转义序列的坑（末尾是否复位、
/// 半角/全角光标推进）由 tty 兜住，这边只管坐标。唯一的例外是**脏段内的 SGR**：
/// 一段里可能有多种样式，逐格插样式串比逐格发 `Command` 省掉一堆定位序列，
/// 切样式时插入 `\e[0m` 复位即可回默认色——复位是这里必须做对的事，
/// 漏一次就会把颜色渗到同一行后面的内容上。
///
/// 每一帧把「同步更新开始 / 整帧内容 / 光标停放 / 同步更新结束」拼成一个
/// 命令数组、**一次写入**下发：Windows 上每次 `Tty::write` 都要过线程池/ConPTY，
/// 拆成多次写会让每一帧都变慢。
#derive(Debug)
pub(all) struct Painter {
  /// 上一帧的画布；`None` 表示还没有可对比的基线（下一帧全量重画）
  mut previous : Screen?
  /// 上一帧终端光标停在哪一格（0 基）；没变时不必为光标单独下发
  mut cursor : (Int32, Int32)?
  /// 上一帧硬件光标是否可见（`None` 表示尚未同步）
  mut cursor_visible : Bool?
  /// 一个格子都没写过时不必下发任何字节
  mut painted : Bool
}

///|
pub fn Painter::new() -> Painter {
  { previous: None, cursor: None, cursor_visible: None, painted: false, }
}

///|
/// 画一帧。
///
/// 有基线时逐格比对：只把变化的格子按「定位光标 → 写字」下发，连续变化的格子
/// 合并成一段（同一行的脏格子拼成一个字符串，省掉重复的定位序列）。
/// 没有基线（首帧 / resize）或尺寸变了就整屏重画。
///
/// `cursor` 是这一帧结束后终端光标要停的格子（`(row, col)`，0 基；越界会被夹进
/// 屏幕内）。它和整帧内容、同步更新标记一起拼进同一次 `Tty::execute`，既不多写
/// 一次终端，也避免拆分成多次写带来的延迟。
/// 画面与光标都没变时直接返回，一次终端写入都不发。
/// 不传 `cursor` 时保持旧行为（整屏重画回左上角，增量重画停在最后一个脏格）。
pub async fn Painter::paint(
  self : Painter,
  tty : @tty.Tty,
  screen : Screen,
  cursor~ : (Int32, Int32)? = None,
  show_cursor~ : Bool = true,
  no_color~ : Bool = false,
) -> Unit {
  let target : (Int32, Int32)? = match cursor {
    Some((row, col)) =>
      Some(
        (
          clamp(row, 0, max(screen.rows - 1, 0)),
          clamp(col, 0, max(screen.cols - 1, 0)),
        ),
      )
    None => None
  }
  let full_redraw = match self.previous {
    None => true
    Some(previous) =>
      previous.cols != screen.cols || previous.rows != screen.rows
  }
  let cursor_vis_changed = self.cursor_visible != Some(show_cursor)
  let cursor_pos_changed = show_cursor && target != self.cursor
  let changed = if full_redraw || cursor_vis_changed || cursor_pos_changed {
    true
  } else {
    let previous = self.previous.unwrap()
    let mut dirty = false
    for row = 0; row < screen.rows && !dirty; row = row + 1 {
      for col = 0; col < screen.cols; col = col + 1 {
        if is_dirty(screen, previous, col, row) {
          dirty = true
          break
        }
      }
    }
    dirty
  }
  if !changed {
    return
  }
  let commands : Array[@tty.Command] = [@tty.Command::BeginSynchronizedUpdate]
  if !show_cursor && (full_redraw || cursor_vis_changed) {
    commands.push(@tty.Command::HideCursor)
  }
  if full_redraw {
    push_full_commands(commands, screen, no_color~)
  } else {
    push_diff_commands(commands, self.previous.unwrap(), screen, no_color~)
  }
  if show_cursor {
    match target {
      Some((row, col)) =>
        commands.push(@tty.Command::CursorPosition(row + 1, col + 1))
      None =>
        if full_redraw {
          commands.push(@tty.Command::CursorPosition(1, 1))
        }
    }
    if cursor_vis_changed {
      commands.push(@tty.Command::ShowCursor)
    }
  }
  commands.push(@tty.Command::EndSynchronizedUpdate)
  tty.execute(commands)
  self.previous = Some(clone_screen(screen))
  self.cursor = if show_cursor { target } else { None }
  self.cursor_visible = Some(show_cursor)
  self.painted = true
}

///|
/// 整屏重画的命令：清屏 → 逐行输出。
///
/// 行尾不补空格的逻辑交给终端（写满一行的最后一个字符后终端会自己换行），
/// 这里对每行都输出 `cols` 个字符后换行，保证光标落在下一行行首。
/// 样式跟着格子走，因此逐格拼 SGR；一行拼完补一次复位，
/// 免得最后一段的颜色渗到换行之后。
fn push_full_commands(
  commands : Array[@tty.Command],
  screen : Screen,
  no_color~ : Bool = false,
) -> Unit {
  commands.push(@tty.Command::EraseDisplay)
  let buffer = StringBuilder()
  for row = 0; row < screen.rows; row = row + 1 {
    buffer.write_string(styled_row(screen, row, no_color~))
    if row + 1 < screen.rows {
      buffer.write_string("\r\n")
    }
  }
  commands.push(@tty.Command::Print(buffer.to_string()))
}

///|
/// 一整行连样式一起拼出来：只在样式变化处插 SGR，回默认时插一次复位。
///
/// 占位格（宽字符后半格）跳过内容但仍参与样式判定——它的样式跟着宽字符走，
/// 不为它单独切样式。
fn styled_row(screen : Screen, row : Int32, no_color~ : Bool = false) -> String {
  let builder = StringBuilder()
  let mut current = style_default
  for col = 0; col < screen.cols; col = col + 1 {
    let index = row * screen.cols + col
    let style = screen.styles[index]
    if style != current {
      builder.write_string(style_switch(style, no_color~))
      current = style
    }
    builder.write_string(screen.cells[index])
  }
  if current != style_default {
    builder.write_string(sgr_reset())
  }
  builder.to_string()
}

///|
/// 从任意样式切到 `style` 要写的字节：先复位再上色，避免两段样式叠加
/// （`\e[92m` 之后再来 `\e[93m` 虽然也能盖住，但前景与背景各切一次就乱了）。
fn style_switch(style : Style, no_color~ : Bool = false) -> String {
  let effective = if no_color { style.resolved(no_color=true) } else { style }
  if effective.is_default() {
    return sgr_reset()
  }
  "\{sgr_reset()}\{effective.sgr(no_color~)}"
}

///|
/// 增量重画：只动脏格子。
///
/// `dirty` 是画布自带的位图（`Screen::set` 时置位），基线里已经一致的格子不会被标记，
/// 所以这里不用再逐格比字符+样式，只按位图找连续段。
fn push_diff_commands(
  commands : Array[@tty.Command],
  previous : Screen,
  screen : Screen,
  no_color~ : Bool = false,
) -> Unit {
  for row = 0; row < screen.rows; row = row + 1 {
    let mut col = 0
    while col < screen.cols {
      if !is_dirty(screen, previous, col, row) {
        col = col + 1
        continue
      }
      // 找连续脏段的右端
      let start = col
      while col < screen.cols && is_dirty(screen, previous, col, row) {
        col = col + 1
      }
      let segment = segment_string(screen, start, col - 1, row, no_color~)
      // 终端坐标从 1 起
      commands.push(@tty.Command::CursorPosition(row + 1, start + 1))
      commands.push(@tty.Command::Print(segment))
    }
  }
}

///|
/// 该格是否需要重画：与基线不同即重画（包括本帧未写而退回默认空格的情况，
/// 免得面板收起或内容变短后留下上一帧的残留字符）。
/// 「不同」包括字符不同**与样式不同**——字符一样的格子换了颜色也必须重画。
fn is_dirty(
  screen : Screen,
  previous : Screen,
  col : Int32,
  row : Int32,
) -> Bool {
  if col >= previous.cols || row >= previous.rows {
    return true
  }
  let index = row * screen.cols + col
  let previous_index = row * previous.cols + col
  screen.cells[index] != previous.cells[previous_index] ||
  screen.styles[index] != previous.styles[previous_index]
}

///|
/// 取某行 `[start, end]`（闭区间）的格子拼成串。
///
/// 未写过的格子是空格，照常吐出去：宽度正好等于区间列数，终端光标按列推进，
/// 后面内容不会左移；宽字符的占位格是空串，本来就吐不出东西。
///
/// 样式在段内逐格判定：变了就插一段切换序列，段尾一律补复位——
/// 不然这段的颜色会渗到同一行还没被重画的格子上。
fn segment_string(
  screen : Screen,
  start : Int32,
  end : Int32,
  row : Int32,
  no_color~ : Bool = false,
) -> String {
  let builder = StringBuilder()
  // 逐格切样式：以默认样式起算（上一段的复位已经把终端带回了默认）
  let mut current = style_default
  for col = start; col <= end; col = col + 1 {
    let index = row * screen.cols + col
    let style = screen.styles[index]
    if style != current {
      builder.write_string(style_switch(style, no_color~))
      current = style
    }
    builder.write_string(screen.cells[index])
  }
  if current != style_default {
    builder.write_string(sgr_reset())
  }
  builder.to_string()
}

///|
/// 拷一份画布，作为下一帧的对比基线。
///
/// 新基线不带脏标记：基线只用来比字符与样式，`dirty` 属于「这一帧写过什么」，
/// 拷过去会让下一帧把这一帧的脏格全部重画。
fn clone_screen(screen : Screen) -> Screen {
  let size = screen.cols * screen.rows
  let cells = Array::make(size, " ")
  let styles = Array::make(size, style_default)
  for index = 0; index < screen.cells.length(); index = index + 1 {
    cells[index] = screen.cells[index]
    styles[index] = screen.styles[index]
  }
  {
    cols: screen.cols,
    rows: screen.rows,
    cells,
    styles,
    dirty: Array::make(size, false),
  }
}

///|
pub extend Painter with @debug.Debug::{to_repr}
