///|
/// HTTP 方法名的归一化与校验（Issue #92 自定义方法）。
///
/// 放在 `collection` 里给 `http_client`（发送前兜底）与 `tui`（编辑态校验）
/// 共用一份口径，不各写一套再走偏。

///|
/// 方法名长度上限：够 `PROPFIND` / `VERSION-CONTROL` 这类，也堵超大垃圾串。
pub fn max_http_method_len() -> Int32 {
  32
}

///|
/// RFC 7230 tchar：`! # $ % & ' * + - . ^ _ ` | ~ DIGIT ALPHA`。
pub fn is_http_method_tchar(ch : Char) -> Bool {
  let c = ch.to_int()
  if c >= 48 && c <= 57 {
    return true
  }
  if c >= 65 && c <= 90 {
    return true
  }
  if c >= 97 && c <= 122 {
    return true
  }
  match ch {
    '!'
    | '#'
    | '$'
    | '%'
    | '&'
    | '\''
    | '*'
    | '+'
    | '-'
    | '.'
    | '^'
    | '_'
    | '`'
    | '|'
    | '~' => true
    _ => false
  }
}

///|
/// 归一化：去掉首尾空白并统一大写（`propfind` → `PROPFIND`）。
pub fn normalize_http_method(raw : String) -> String {
  raw.trim().to_owned().to_upper()
}

///|
/// 方法名是否合法：1..=32 个 tchar，不含空格 / 控制字符 / 换行。
pub fn is_valid_http_method(verb : String) -> Bool {
  let chars = verb.to_array()
  if chars.is_empty() || chars.length() > max_http_method_len() {
    return false
  }
  for ch in chars {
    if !is_http_method_tchar(ch) {
      return false
    }
  }
  true
}
