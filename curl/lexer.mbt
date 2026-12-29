///|
/// shell 词法切分：把一段 `curl ...` 文本切成「多条命令 × 每条命令的词列表」。
///
/// 支持真实现场（浏览器 DevTools「Copy as cURL」）会出现的写法：
///
/// - 行续行 `\` + 换行（`\r\n` 也认）
/// - 单引号 `'...'`：原样保留，不处理任何转义
/// - 双引号 `"..."`：只认 `\"` `\\` `\$` `` \` `` 与行续行
/// - ANSI-C 引号 `$'...'`：`\n` `\r` `\t` `\'` `\"` `\\` `\xHH` 等
/// - 无引号词里的 `\` 转义
/// - 行首 `#` 注释（到行尾）
/// - 未加引号的 `;` / `&&` / `||` / `|` / 换行切多条命令
///
/// 不做变量展开、不做命令替换（`$(...)` 原样当字面量）：导入产出的是可复制的
/// 请求模型，不是 shell 解释器。
priv enum Tok {
  Word(String)
  Sep
}

///|
fn is_blank(c : Char) -> Bool {
  c == ' ' || c == '\t'
}

///|
fn is_line_break(c : Char) -> Bool {
  c == '\n' || c == '\r'
}

///|
fn is_hex_digit(c : Char) -> Bool {
  (c >= '0' && c <= '9') || (c >= 'a' && c <= 'f') || (c >= 'A' && c <= 'F')
}

///|
fn hex_value(c : Char) -> Int32 {
  if c >= '0' && c <= '9' {
    c.to_int() - '0'.to_int()
  } else if c >= 'a' && c <= 'f' {
    c.to_int() - 'a'.to_int() + 10
  } else {
    c.to_int() - 'A'.to_int() + 10
  }
}

///|
/// ANSI-C 转义：返回 `(字符, 消费的字符数)`；认不出的转义按字面量原样返回。
fn ansi_c_escape(chars : Array[Char], at : Int32) -> (Char, Int32) {
  if at >= chars.length() {
    return ('\\', 0)
  }
  let c = chars[at]
  match c {
    'n' => ('\n', 1)
    'r' => ('\r', 1)
    't' => ('\t', 1)
    'a' => ('\u{07}', 1)
    'b' => ('\u{08}', 1)
    'f' => ('\u{0C}', 1)
    'v' => ('\u{0B}', 1)
    'e' | 'E' => ('\u{1B}', 1)
    '\\' => ('\\', 1)
    '\'' => ('\'', 1)
    '"' => ('"', 1)
    '?' => ('?', 1)
    'x' => {
      let mut value = 0
      let mut used = 0
      while used < 2 &&
            at + 1 + used < chars.length() &&
            is_hex_digit(chars[at + 1 + used]) {
        value = value * 16 + hex_value(chars[at + 1 + used])
        used = used + 1
      }
      if used == 0 {
        ('x', 1)
      } else {
        (value.to_char().unwrap_or('?'), 1 + used)
      }
    }
    '0' | '1' | '2' | '3' | '4' | '5' | '6' | '7' => {
      let mut value = c.to_int() - '0'.to_int()
      let mut used = 0
      while used < 2 &&
            at + 1 + used < chars.length() &&
            chars[at + 1 + used] >= '0' &&
            chars[at + 1 + used] <= '7' {
        value = value * 8 + (chars[at + 1 + used].to_int() - '0'.to_int())
        used = used + 1
      }
      (value.to_char().unwrap_or('?'), 1 + used)
    }
    _ => (c, 1)
  }
}

///|
/// 读 `$'...'`：`i` 指向 `'`，返回下一个位置。
fn scan_ansi_c(
  chars : Array[Char],
  start : Int32,
  buf : StringBuilder,
) -> Int32 raise CurlError {
  let n = chars.length()
  let mut i = start
  while i < n {
    let c = chars[i]
    if c == '\'' {
      return i + 1
    }
    if c == '\\' {
      let (decoded, used) = ansi_c_escape(chars, i + 1)
      buf.write_char(decoded)
      i = i + 1 + (if used == 0 { 1 } else { used })
      continue
    }
    buf.write_char(c)
    i = i + 1
  }
  raise Syntax("unterminated $'...' quote")
}

///|
/// 读 `"..."`：`i` 指向开头的 `"`，返回下一个位置。
fn scan_double(
  chars : Array[Char],
  start : Int32,
  buf : StringBuilder,
) -> Int32 raise CurlError {
  let n = chars.length()
  let mut i = start
  while i < n {
    let c = chars[i]
    if c == '"' {
      return i + 1
    }
    if c == '\\' && i + 1 < n {
      let next = chars[i + 1]
      match next {
        '"' | '\\' | '$' | '`' => {
          buf.write_char(next)
          i = i + 2
        }
        '\n' => i = i + 2
        '\r' =>
          i = if i + 2 < n && chars[i + 2] == '\n' { i + 3 } else { i + 2 }
        _ => {
          buf.write_char('\\')
          buf.write_char(next)
          i = i + 2
        }
      }
      continue
    }
    buf.write_char(c)
    i = i + 1
  }
  raise Syntax("unterminated double quote")
}

///|
/// 词法切分：命令之间以 `Sep` 分隔，空命令不产出。
fn tokenize(text : String) -> Array[Tok] raise CurlError {
  let chars = text.to_array()
  let n = chars.length()
  let toks : Array[Tok] = []
  let buf = StringBuilder()
  let mut in_word = false
  let mut i = 0
  while i < n {
    let c = chars[i]
    // 行续行：`\` 紧跟换行直接吞掉
    if c == '\\' &&
      i + 1 < n &&
      (
        chars[i + 1] == '\n' ||
        (chars[i + 1] == '\r' && i + 2 < n && chars[i + 2] == '\n')
      ) {
      i = i + (if chars[i + 1] == '\r' { 3 } else { 2 })
      continue
    }
    if is_blank(c) {
      if in_word {
        toks.push(Word(buf.to_string()))
        buf.reset()
        in_word = false
      }
      i = i + 1
      continue
    }
    if is_line_break(c) {
      if in_word {
        toks.push(Word(buf.to_string()))
        buf.reset()
        in_word = false
      }
      toks.push(Sep)
      i = if c == '\r' && i + 1 < n && chars[i + 1] == '\n' {
        i + 2
      } else {
        i + 1
      }
      continue
    }
    if c == ';' || c == '|' || (c == '&' && i + 1 < n && chars[i + 1] == '&') {
      if in_word {
        toks.push(Word(buf.to_string()))
        buf.reset()
        in_word = false
      }
      toks.push(Sep)
      while i < n && (chars[i] == ';' || chars[i] == '|' || chars[i] == '&') {
        i = i + 1
      }
      continue
    }
    if c == '#' && !in_word {
      while i < n && !is_line_break(chars[i]) {
        i = i + 1
      }
      continue
    }
    if c == '\'' {
      in_word = true
      let mut j = i + 1
      let mut closed = false
      while j < n {
        if chars[j] == '\'' {
          closed = true
          j = j + 1
          break
        }
        buf.write_char(chars[j])
        j = j + 1
      }
      if !closed {
        raise Syntax("unterminated single quote")
      }
      i = j
      continue
    }
    if c == '$' && i + 1 < n && chars[i + 1] == '\'' {
      in_word = true
      i = scan_ansi_c(chars, i + 2, buf)
      continue
    }
    if c == '"' {
      in_word = true
      i = scan_double(chars, i + 1, buf)
      continue
    }
    if c == '\\' {
      if i + 1 < n {
        buf.write_char(chars[i + 1])
        in_word = true
      }
      i = i + 2
      continue
    }
    buf.write_char(c)
    in_word = true
    i = i + 1
  }
  if in_word {
    toks.push(Word(buf.to_string()))
  }
  toks
}

///|
/// 词法 + 按命令分组：`可能夹着注释 / 非 curl 命令的 shell 脚本 → 每条 curl 一个词列表`。
///
/// 只留首词是 `curl` 的命令（`set -e` / `echo` 这类直接跳过）。
pub fn split_commands(
  text : StringView,
) -> Array[Array[String]] raise CurlError {
  let toks = tokenize(text.to_owned())
  let commands : Array[Array[String]] = []
  let current : Array[String] = []
  fn flush(current : Array[String], commands : Array[Array[String]]) -> Unit {
    if current.is_empty() {
      return
    }
    if current[0] == "curl" {
      commands.push(current.copy())
    }
    current.clear()
  }
  for tok in toks {
    match tok {
      Word(w) => current.push(w)
      Sep => flush(current, commands)
    }
  }
  flush(current, commands)
  commands
}

///|
/// 去掉前导空白与 `#` 注释行后，首个词是 `curl` 就算 curl 命令文本。
pub fn looks_like_curl(text : StringView) -> Bool {
  let s = text.to_owned()
  let mut i = 0
  let n = s.length()
  while i < n {
    while i < n &&
          (
            s.code_unit_at(i) == ' ' ||
            s.code_unit_at(i) == '\t' ||
            s.code_unit_at(i) == '\n' ||
            s.code_unit_at(i) == '\r'
          ) {
      i = i + 1
    }
    if i >= n {
      return false
    }
    // 注释行整行跳过
    if s.code_unit_at(i) == '#' {
      while i < n && s.code_unit_at(i) != '\n' {
        i = i + 1
      }
      continue
    }
    let start = i
    while i < n &&
          s.code_unit_at(i) != ' ' &&
          s.code_unit_at(i) != '\t' &&
          s.code_unit_at(i) != '\n' &&
          s.code_unit_at(i) != '\r' {
      i = i + 1
    }
    return s[start:i].to_owned() == "curl"
  }
  false
}
