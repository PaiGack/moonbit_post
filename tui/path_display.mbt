///|
/// 命令带路径的显示模式：自动在「cwd 相对 / 用户目录相对 / 绝对路径」里
/// 选最短的；也可手动固定成某一种（`P` 浮层里切换）。
#derive(Eq, Debug)
pub(all) enum PathDisplayMode {
  Auto
  Cwd
  Home
  Absolute
}

///|
/// 浮层与测试里用的短标签。
pub fn PathDisplayMode::label(self : PathDisplayMode) -> String {
  match self {
    PathDisplayMode::Auto => "auto"
    PathDisplayMode::Cwd => "cwd"
    PathDisplayMode::Home => "home"
    PathDisplayMode::Absolute => "abs"
  }
}

///|
pub fn PathDisplayMode::next(self : PathDisplayMode) -> PathDisplayMode {
  match self {
    PathDisplayMode::Auto => PathDisplayMode::Cwd
    PathDisplayMode::Cwd => PathDisplayMode::Home
    PathDisplayMode::Home => PathDisplayMode::Absolute
    PathDisplayMode::Absolute => PathDisplayMode::Auto
  }
}

///|
pub fn PathDisplayMode::prev(self : PathDisplayMode) -> PathDisplayMode {
  match self {
    PathDisplayMode::Auto => PathDisplayMode::Absolute
    PathDisplayMode::Cwd => PathDisplayMode::Auto
    PathDisplayMode::Home => PathDisplayMode::Cwd
    PathDisplayMode::Absolute => PathDisplayMode::Home
  }
}

///|
/// 统一用 `/` 展示（Windows 的 `\` 也换掉），路径比较与显示都走这一份。
fn path_with_slashes(path : String) -> String {
  let builder = StringBuilder()
  for ch in path {
    builder.write_char(if ch == '\\' { '/' } else { ch })
  }
  builder.to_string()
}

///|
/// 是不是 Windows 盘符路径（`C:/...`）；只用来做盘符大小写不敏感比较。
fn is_drive_path(path : String) -> Bool {
  if path.length() < 2 || path[1] != ':' {
    return false
  }
  let first = path[0]
  (first >= 'A' && first <= 'Z') || (first >= 'a' && first <= 'z')
}

///|
/// 去掉尾部分隔符；`/` 与 `C:/` 这种根保留。
fn trim_trailing_slash(path : String) -> String {
  let p = path_with_slashes(path)
  if p == "" || p == "/" {
    return p
  }
  let mut end = p.length()
  while end > 1 && p[end - 1] == '/' {
    if end == 3 && is_drive_path(p) {
      break
    }
    end = end - 1
  }
  p[:end].to_owned()
}

///|
/// `target` 在 `base` 之下时返回不带前导 `./` 的相对路径（不含 `..`）；
/// 不在下面返回 `None`。这样 cwd 相对永远不会出现多级 `../..`。
fn relative_under(base : String, target : String) -> String? {
  let b = trim_trailing_slash(base)
  let t = trim_trailing_slash(target)
  if b == "" || t == "" {
    return None
  }
  // Windows 盘符路径大小写不敏感；POSIX 保持原样比较
  let both_drive = is_drive_path(b) && is_drive_path(t)
  let b_cmp = if both_drive { b.to_lower() } else { b }
  let t_cmp = if both_drive { t.to_lower() } else { t }
  if t_cmp == b_cmp {
    return Some(".")
  }
  let prefix = if b_cmp.has_suffix("/") { b_cmp } else { b_cmp + "/" }
  if !t_cmp.has_prefix(prefix) {
    return None
  }
  Some(t[prefix.length():].to_owned())
}

///|
/// 绝对路径展示形：统一斜杠、去尾部斜杠。
fn absolute_display(path : String) -> String {
  trim_trailing_slash(path)
}

///|
/// cwd 相对（只接受 target 在 cwd 之下的情况，因此不会产生 `../..`）。
fn cwd_relative_display(target : String, cwd : String) -> String? {
  relative_under(cwd, target)
}

///|
/// 用户目录相对：`~/...`；不在 home 下返回 `None`。
fn home_relative_display(target : String, home : String) -> String? {
  match relative_under(home, target) {
    Some(rel) => Some(if rel == "." { "~" } else { "~/" + rel })
    None => None
  }
}

///|
/// 按菜单带模式把路径格式化成展示串：
///
/// - `Auto`：在 cwd 相对 / `~/` 相对 / 绝对路径里取显示宽度最短的，
///   并列时 cwd 优先，其次 home，最后绝对路径；
/// - `Cwd` / `Home`：能用对应相对形就用，不能用回退绝对路径；
/// - `Absolute`：始终绝对路径。
///
/// cwd 相对不会走出 cwd（不允许 `../..`）；Windows 不同盘符自然回退绝对路径。
pub fn display_path(
  path : String,
  cwd~ : String? = None,
  home~ : String? = None,
  mode~ : PathDisplayMode = PathDisplayMode::Auto,
) -> String {
  let abs = absolute_display(path)
  match mode {
    PathDisplayMode::Absolute => abs
    PathDisplayMode::Cwd =>
      match cwd {
        Some(base) => cwd_relative_display(path, base).unwrap_or(abs)
        None => abs
      }
    PathDisplayMode::Home =>
      match home {
        Some(base) => home_relative_display(path, base).unwrap_or(abs)
        None => abs
      }
    PathDisplayMode::Auto => {
      let mut best = abs
      let mut best_w = display_width(best)
      let mut best_rank = 2
      match cwd {
        Some(base) =>
          match cwd_relative_display(path, base) {
            Some(text) => {
              let w = display_width(text)
              if w < best_w || (w == best_w && 0 < best_rank) {
                best = text
                best_w = w
                best_rank = 0
              }
            }
            None => ()
          }
        None => ()
      }
      match home {
        Some(base) =>
          match home_relative_display(path, base) {
            Some(text) => {
              let w = display_width(text)
              if w < best_w || (w == best_w && 1 < best_rank) {
                best = text
                best_w = w
                best_rank = 1
              }
            }
            None => ()
          }
        None => ()
      }
      best
    }
  }
}

///|
/// 激活 env 只显示名称：`/ws/.mpost/env/dev.json` → `dev`。
fn env_display_name(path : String) -> String {
  let norm = trim_trailing_slash(path)
  if norm == "" {
    return "(none)"
  }
  let base = match norm.rev_find("/") {
    Some(index) => norm[index + 1:].to_owned()
    None => norm
  }
  if base.has_suffix(".json") {
    base[:base.length() - 5].to_owned()
  } else {
    base
  }
}
