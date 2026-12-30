// Derived from PaiGack/moonbit_dive tui/style.mbt
// https://github.com/PaiGack/dive/blob/main/tui/style.mbt
// Apache-2.0 (见仓库根 LICENSE / NOTICE)

///|
/// 画布上的样式层。
///
/// `Screen` 每格除了字符还带一份 `Style`；样式在**画的时候**跟着格子落进去，
/// 「这一帧长什么样」与「怎么把差异吐出去」两件事仍然分得开：
/// `style.mbt` 只说「一份样式对应哪些 SGR 命令」，`terminal.mbt` 负责
/// 「哪些格子要重画、脏段里怎么插复位」。
///
/// 颜色刻意不用 RGB 字面量：深色终端上 `#ff5555` 好看，浅色终端上糊成一片。
/// 用 ANSI 的 16 色槽（`BrightGreen` 之类），终端自己会把槽映射成适合
/// 当前配色的取值——深浅两种终端都读得清，这是本轮「不做主题」的前提。
///
/// `fg` / `bg` 都用 `Default`：绝大多数格子应当是终端默认色，
/// 只有 diff 的 added / modified / removed 三类上色，其余保持原样。
#derive(Eq, Debug)
pub(all) enum ThemeMode {
  Dark
  Light
  HighContrast
}

///|
pub fn ThemeMode::label(self : ThemeMode) -> String {
  match self {
    Dark => "dark"
    Light => "light"
    HighContrast => "high-contrast"
  }
}

///|
#derive(Eq, Debug)
pub(all) struct Style {
  fg : @tty_color.Color
  bg : @tty_color.Color
  bold : Bool
  dim : Bool
  underline : Bool
  reverse : Bool
}

///|
pub fn Style::make(
  fg~ : @tty_color.Color = @tty_color.Default,
  bg~ : @tty_color.Color = @tty_color.Default,
  bold~ : Bool = false,
  dim~ : Bool = false,
  underline~ : Bool = false,
  reverse~ : Bool = false,
) -> Style {
  { fg, bg, bold, dim, underline, reverse, }
}

///|
/// 终端默认样式。
pub let style_default : Style = {
  fg: @tty_color.Default,
  bg: @tty_color.Default,
  bold: false,
  dim: false,
  underline: false,
  reverse: false,
}

///|
/// 主焦点 / 自定义覆盖 / WS 徽标：亮青（≤4 语义强调色之一）。
pub let style_focus : Style = {
  fg: @tty_color.Basic(@tty_color.BrightCyan),
  bg: @tty_color.Default,
  bold: true,
  dim: false,
  underline: false,
  reverse: false,
}

///|
/// 本层新增 / 成功 / 安全方法（2xx / ✓ / GET·HEAD·OPTIONS）：亮绿。
pub let style_added : Style = {
  fg: @tty_color.Basic(@tty_color.BrightGreen),
  bg: @tty_color.Default,
  bold: false,
  dim: false,
  underline: false,
  reverse: false,
}

///|
/// 本层改写 / 编辑态 / 警告 / 写入方法（3xx / 流式 / POST·PUT·PATCH）：亮黄。
pub let style_modified : Style = {
  fg: @tty_color.Basic(@tty_color.BrightYellow),
  bg: @tty_color.Default,
  bold: false,
  dim: false,
  underline: false,
  reverse: false,
}

///|
/// 未变 / 次要元信息：真实 ANSI dim（`\e[2m`），适配深浅终端且无色时仍有效。
pub let style_dim : Style = {
  fg: @tty_color.Default,
  bg: @tty_color.Default,
  bold: false,
  dim: true,
  underline: false,
  reverse: false,
}

///|
/// 亮红：响应失败 / 4xx·5xx 状态码 / 未定义变量 / DELETE 方法。
pub let style_removed : Style = {
  fg: @tty_color.Basic(@tty_color.BrightRed),
  bg: @tty_color.Default,
  bold: false,
  dim: false,
  underline: false,
  reverse: false,
}

///|
/// 面板标题：加粗，不换色。
pub let style_title : Style = {
  fg: @tty_color.Default,
  bg: @tty_color.Default,
  bold: true,
  dim: false,
  underline: false,
  reverse: false,
}

///|
/// 激活 Tab：亮青 + 加粗 + 下划线（无颜色冗余表达）。
pub let style_tab_active : Style = {
  fg: @tty_color.Basic(@tty_color.BrightCyan),
  bg: @tty_color.Default,
  bold: true,
  dim: false,
  underline: true,
  reverse: false,
}

///|
/// 选中行反显高亮（无颜色终端仍清晰）。
pub let style_selected : Style = {
  fg: @tty_color.Default,
  bg: @tty_color.Default,
  bold: true,
  dim: false,
  underline: false,
  reverse: true,
}

///|
/// 是不是终端默认样式（不必下发任何 SGR）。
pub fn Style::is_default(self : Style) -> Bool {
  self == style_default
}

///|
/// 按主题与 `NO_COLOR` 规整样式：
/// - `no_color` 时清除所有前/背景色，保留 `bold` / `dim` / `underline` / `reverse`
/// - `HighContrast` 收敛为终端基本色/高对比字重
/// - `Light` 将亮青/亮黄调为在浅底更易读的常规 Cyan / Yellow（不改变语义色槽）
pub fn Style::resolved(
  self : Style,
  theme~ : ThemeMode = ThemeMode::Dark,
  no_color~ : Bool = false,
) -> Style {
  if no_color {
    return { ..self, fg: @tty_color.Default, bg: @tty_color.Default, }
  }
  match theme {
    Dark => self
    Light => {
      let fg = match self.fg {
        @tty_color.Basic(@tty_color.BrightCyan) =>
          @tty_color.Basic(@tty_color.Cyan)
        @tty_color.Basic(@tty_color.BrightYellow) =>
          @tty_color.Basic(@tty_color.Yellow)
        @tty_color.Basic(@tty_color.BrightGreen) =>
          @tty_color.Basic(@tty_color.Green)
        @tty_color.Basic(@tty_color.BrightRed) =>
          @tty_color.Basic(@tty_color.Red)
        other => other
      }
      { ..self, fg, }
    }
    HighContrast => {
      let fg = match self.fg {
        @tty_color.Basic(@tty_color.Magenta)
        | @tty_color.Basic(@tty_color.BrightBlue) =>
          @tty_color.Basic(@tty_color.BrightCyan)
        other => other
      }
      {
        ..self,
        fg,
        bold: self.bold || self.fg != @tty_color.Default,
        dim: false,
      }
    }
  }
}

///|
/// 一份样式要下发的 SGR 命令。
pub fn Style::commands(
  self : Style,
  no_color~ : Bool = false,
) -> Array[@tty.Command] {
  let effective = if no_color { self.resolved(no_color=true) } else { self }
  let commands : Array[@tty.Command] = []
  if effective.fg != @tty_color.Default {
    commands.push(@tty.Command::SetForeground(effective.fg))
  }
  if effective.bg != @tty_color.Default {
    commands.push(@tty.Command::SetBackground(effective.bg))
  }
  if effective.bold {
    commands.push(@tty.Command::SetBold)
  }
  if effective.dim {
    commands.push(@tty.Command::Print("\u{1b}[2m"))
  }
  if effective.underline {
    commands.push(@tty.Command::SetUnderline)
  }
  if effective.reverse {
    commands.push(@tty.Command::SetReverse)
  }
  commands
}

///|
/// 下发给某格的样式串（可直接拼进 `Print`）。
///
/// 空的默认样式给空串：调用方据此判断「这段里根本没有样式切换」。
pub fn Style::sgr(self : Style, no_color~ : Bool = false) -> String {
  let effective = if no_color { self.resolved(no_color=true) } else { self }
  let builder = StringBuilder()
  if effective.fg != @tty_color.Default {
    builder.write_string(color_sgr(effective.fg, false))
  }
  if effective.bg != @tty_color.Default {
    builder.write_string(color_sgr(effective.bg, true))
  }
  if effective.bold {
    builder.write_string("\u{1b}[1m")
  }
  if effective.dim {
    builder.write_string("\u{1b}[2m")
  }
  if effective.underline {
    builder.write_string("\u{1b}[4m")
  }
  if effective.reverse {
    builder.write_string("\u{1b}[7m")
  }
  builder.to_string()
}

///|
/// 复位所有 SGR 属性的字节序列（`\e[0m`）。
///
/// 与 `style_default` 对应：一次复位就把前景、背景、加粗全带回终端默认，
/// 不必逐项发 `\e[39m` / `\e[49m` / `\e[22m`。
pub fn sgr_reset() -> String {
  "\u{1b}[0m"
}

///|
/// 单个颜色的 SGR 序列。
///
/// 只支持 16 色槽与默认色：`Color::Rgb` / `Indexed` 是 tty 的能力，
/// 本轮不用，真要用时在这里补，别让调用方各自拼字节。
fn color_sgr(color : @tty_color.Color, background : Bool) -> String {
  match color {
    @tty_color.Default => if background { "\u{1b}[49m" } else { "\u{1b}[39m" }
    @tty_color.Basic(basic) => {
      let code = basic_color_code(basic)
      // 背景 = 前景码 + 10（ECMA-48 的老规矩，90+ 那组同样成立）
      let shifted = if background { code + 10 } else { code }
      "\u{1b}[\{shifted}m"
    }
    @tty_color.Indexed(index) =>
      if background {
        "\u{1b}[48;5;\{index}m"
      } else {
        "\u{1b}[38;5;\{index}m"
      }
    @tty_color.Rgb(red, green, blue) =>
      if background {
        "\u{1b}[48;2;\{red};\{green};\{blue}m"
      } else {
        "\u{1b}[38;2;\{red};\{green};\{blue}m"
      }
  }
}

///|
/// 16 色槽的 SGR 参数，对齐 ECMA-48 / tty 的 `basic_foreground_code`。
fn basic_color_code(color : @tty_color.BasicColor) -> Int32 {
  match color {
    @tty_color.Black => 30
    @tty_color.Red => 31
    @tty_color.Green => 32
    @tty_color.Yellow => 33
    @tty_color.Blue => 34
    @tty_color.Magenta => 35
    @tty_color.Cyan => 36
    @tty_color.White => 37
    @tty_color.BrightBlack => 90
    @tty_color.BrightRed => 91
    @tty_color.BrightGreen => 92
    @tty_color.BrightYellow => 93
    @tty_color.BrightBlue => 94
    @tty_color.BrightMagenta => 95
    @tty_color.BrightCyan => 96
    @tty_color.BrightWhite => 97
  }
}

///|
pub extend Style with Eq::{equal, not_equal}

///|
pub extend Style with @debug.Debug::{to_repr}

///|
/// 未定义变量的提示色：亮红 + 下划线（用于「`{{token}}` 未定义」逐段标红）。
pub let style_warn : Style = {
  fg: @tty_color.Basic(@tty_color.BrightRed),
  bg: @tty_color.Default,
  bold: true,
  dim: false,
  underline: true,
  reverse: false,
}

///|
/// JSON/XML 语法着色与编辑光标。
pub let style_key : Style = {
  fg: @tty_color.Basic(@tty_color.BrightCyan),
  bg: @tty_color.Default,
  bold: false,
  dim: false,
  underline: false,
  reverse: false,
}

///|
pub let style_string : Style = {
  fg: @tty_color.Basic(@tty_color.Green),
  bg: @tty_color.Default,
  bold: false,
  dim: false,
  underline: false,
  reverse: false,
}

///|
pub let style_number : Style = {
  fg: @tty_color.Basic(@tty_color.Yellow),
  bg: @tty_color.Default,
  bold: false,
  dim: false,
  underline: false,
  reverse: false,
}

///|
pub let style_bool : Style = {
  fg: @tty_color.Basic(@tty_color.Magenta),
  bg: @tty_color.Default,
  bold: false,
  dim: false,
  underline: false,
  reverse: false,
}

///|
/// 编辑光标（反白一格）。
pub let style_cursor : Style = {
  fg: @tty_color.Default,
  bg: @tty_color.Default,
  bold: false,
  dim: false,
  underline: false,
  reverse: true,
}

///|
/// 发送按钮可用态：亮绿加粗（发送中退回 `style_dim` 表示不可点击）。
pub let style_send : Style = {
  fg: @tty_color.Basic(@tty_color.BrightGreen),
  bg: @tty_color.Default,
  bold: true,
  dim: false,
  underline: false,
  reverse: false,
}

///|
/// 当前编辑字段 / 当前项 / 主焦点的标记色（亮青加粗，≤4 强调色之一）。
pub let style_active : Style = {
  fg: @tty_color.Basic(@tty_color.BrightCyan),
  bg: @tty_color.Default,
  bold: true,
  dim: false,
  underline: false,
  reverse: false,
}
