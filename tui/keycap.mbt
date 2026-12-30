///|
/// 快捷键提示里按键名的规范化写法：功能键 / 修饰键首字母大写
/// （`Enter` / `Esc` / `Tab` / `Space` / `Ctrl`），单个字母键保持小写（`y` / `m` / `w`）；
/// `↑↓←→`、`[ ]`、`/`、`?` 等符号原样保留。
pub fn keycap_label(key : String) -> String {
  let t = key.trim().to_owned()
  if t == "" {
    return ""
  }
  let out = StringBuilder()
  for i, part in t.split("/") {
    if i > 0 {
      out.write_char('/')
    }
    out.write_string(normalize_key_token(part))
  }
  out.to_string()
}

///|
/// 单个按键记号（可能带 `+` 组合，如 `ctrl+enter`）：按 `+` 拆开后逐段规范化。
fn normalize_key_token(token : StringView) -> String {
  let out = StringBuilder()
  for i, seg in token.split("+") {
    if i > 0 {
      out.write_char('+')
    }
    out.write_string(canonical_key_name(seg))
  }
  out.to_string()
}

///|
/// 需要首字母大写的键名（其余键名保持小写）。
let named_keys : Array[String] = [
  "enter", "esc", "escape", "tab", "space", "ctrl", "control", "shift", "alt", "meta",
  "pageup", "pagedown", "home", "end", "backspace", "delete", "insert",
]

///|
/// 一个键名：命中功能键表时首字母大写（`Enter` / `Ctrl`）；
/// 其余（单个字母键 / 连续字母键 `jk`）保持小写。
fn canonical_key_name(word : StringView) -> String {
  let lower = word.trim().to_owned().to_lower()
  if lower == "" {
    return ""
  }
  if named_keys.contains(lower) {
    lower[0:1].to_upper().to_owned() + lower[1:].to_owned()
  } else {
    lower
  }
}
