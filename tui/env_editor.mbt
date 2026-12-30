///|
/// 环境 / 工作区变量编辑器：`v` 编辑工作区变量，`V` 管理器里 `e` 编辑环境文件。
/// 一段 `KEY=VALUE` 多行文本，`Ctrl+S` 写回；`tui` 包不碰磁盘，只挂
/// `Effect::SaveVariables(pairs, baseline)` 或 `Effect::SaveEnv(name, pairs, baseline)`。
///
/// `baseline` 是打开编辑器时实际展示的启用变量 key：后端只删除“基线里有、本次
/// 提交里没有”的变量，避免磁盘新增或未展示的变量被误删。
///
/// 文本格式：值含换行 / 制表符 / 首尾空白或以引号开头时写成带转义的双引号形式，
/// 保证 `parse_env_lines(format_env_lines(pairs)) == pairs`（对可表示的 key）。

///|
#derive(Eq, Debug)
pub(all) enum EnvTarget {
  Workspace
  EnvFile(String)
}

///|
#derive(Eq, Debug)
pub(all) struct EnvEditorState {
  target : EnvTarget
  /// 打开时实际展示的启用变量 key（保存时作为删除基线）
  baseline : Array[String]
  buf : TextBuffer
}

///|
/// 环境名规则（与 workspace `is_valid_env_name` 一致；tui 不依赖 workspace 包）：
/// 长度 1..64，只允许小写 `[a-z0-9_-]`。
pub fn valid_env_name(name : String) -> Bool {
  let len = name.length()
  if len == 0 || len > 64 {
    return false
  }
  for ch in name {
    let lower = ch >= 'a' && ch <= 'z'
    let digit = ch >= '0' && ch <= '9'
    let symbol = ch == '_' || ch == '-'
    if !(lower || digit || symbol) {
      return false
    }
  }
  true
}

///|
/// 这个 key 能安全地写进 `KEY=VALUE` 文本行（解析后能原样回来）。
fn key_representable(key : String) -> Bool {
  if key == "" || key.has_prefix("#") || key.trim().to_owned() != key {
    return false
  }
  for ch in key {
    match ch {
      '=' | '\n' | '\r' => return false
      _ => ()
    }
  }
  true
}

///|
/// 过滤出可展示的启用变量对。
fn display_pairs(
  variables : Array[@collection.Variable],
) -> Array[(String, String)] {
  let pairs : Array[(String, String)] = []
  for variable in variables {
    if variable.disabled || !key_representable(variable.key) {
      continue
    }
    pairs.push((variable.key, variable.value))
  }
  pairs
}

///|
/// 从工作区变量建编辑器：`target = Workspace`，`baseline` = 展示出来的启用 key。
pub fn EnvEditorState::from_variables(
  variables : Array[@collection.Variable],
) -> EnvEditorState {
  let pairs = display_pairs(variables)
  {
    target: Workspace,
    baseline: pairs.map(fn(pair) { pair.0 }),
    buf: TextBuffer::from_string(format_env_lines(pairs)),
  }
}

///|
/// 从环境文件的键值对建编辑器：`target = EnvFile(name)`。
pub fn EnvEditorState::from_env_pairs(
  name : String,
  pairs : Array[(String, String)],
) -> EnvEditorState {
  let shown = pairs.filter(fn(pair) { key_representable(pair.0) })
  {
    target: EnvFile(name),
    baseline: shown.map(fn(pair) { pair.0 }),
    buf: TextBuffer::from_string(format_env_lines(shown)),
  }
}

///|
/// env 文本 → 键值对。空行 / 注释 / 没 `=` 的行跳过；同 key 只认最后一次。
pub fn parse_env_lines(text : String) -> Array[(String, String)] {
  let out : Array[(String, String)] = []
  for line in text.split("\n") {
    let raw = trim_cr_end(line)
    let trimmed = raw.trim()
    if trimmed == "" || trimmed.has_prefix("#") {
      continue
    }
    match trimmed.find("=") {
      Some(eq) => {
        let key = trimmed[:eq].trim().to_owned()
        if key == "" {
          continue
        }
        let value = parse_env_value(trimmed[eq + 1:])
        let mut replaced = false
        for i = 0; i < out.length(); i = i + 1 {
          if out[i].0 == key {
            out[i] = (key, value)
            replaced = true
          }
        }
        if !replaced {
          out.push((key, value))
        }
      }
      None => ()
    }
  }
  out
}

///|
/// 解析 `=` 右边的值：先 trim；以 `"` 开头按带转义的双引号串解析
/// （`\\` `\"` `\n` `\r` `\t`），未闭合按普通文本；否则去成对单引号。
fn parse_env_value(raw : StringView) -> String {
  let text = raw.trim().to_owned()
  if text.has_prefix("\"") {
    match parse_double_quoted(text) {
      Some(value) => return value
      None => ()
    }
  }
  unquote(text)
}

///|
/// 解析完整的双引号串（必须以 `"` 收尾且后面没有多余字符）。
fn parse_double_quoted(text : String) -> String? {
  let chars = text.to_array()
  if chars.length() < 2 || chars[0] != '"' {
    return None
  }
  let out = StringBuilder()
  let mut i = 1
  let mut closed = false
  while i < chars.length() {
    let ch = chars[i]
    if ch == '"' {
      if i == chars.length() - 1 {
        closed = true
      }
      break
    }
    if ch == '\\' && i + 1 < chars.length() {
      match chars[i + 1] {
        '\\' => {
          out.write_char('\\')
          i = i + 2
        }
        '"' => {
          out.write_char('"')
          i = i + 2
        }
        'n' => {
          out.write_char('\n')
          i = i + 2
        }
        'r' => {
          out.write_char('\r')
          i = i + 2
        }
        't' => {
          out.write_char('\t')
          i = i + 2
        }
        _ => {
          out.write_char('\\')
          i = i + 1
        }
      }
    } else {
      out.write_char(ch)
      i = i + 1
    }
  }
  if closed {
    Some(out.to_string())
  } else {
    None
  }
}

///|
/// `format_env_lines` 用：值是否需要双引号包裹。
fn value_needs_quotes(value : String) -> Bool {
  value != value.trim().to_owned() ||
  value.contains("\n") ||
  value.contains("\r") ||
  value.contains("\t") ||
  value.has_prefix("\"") ||
  value.has_prefix("'")
}

///|
/// 双引号转义写出一个值。
fn quote_value(value : String) -> String {
  let out = StringBuilder()
  out.write_char('"')
  for ch in value {
    match ch {
      '\\' => out.write_string("\\\\")
      '"' => out.write_string("\\\"")
      '\n' => out.write_string("\\n")
      '\r' => out.write_string("\\r")
      '\t' => out.write_string("\\t")
      other => out.write_char(other)
    }
  }
  out.write_char('"')
  out.to_string()
}

///|
fn trim_cr_end(view : StringView) -> String {
  let text = view.to_owned()
  if text.has_suffix("\r") {
    text[:text.length() - 1].to_owned()
  } else {
    text
  }
}

///|
/// 去掉成对引号（兼容旧的 `'v'` 写法）。
fn unquote(text : String) -> String {
  if text.length() >= 2 {
    let first = text.get_char(0)
    let last = text.get_char(text.length() - 1)
    if (first == Some('"') && last == Some('"')) ||
      (first == Some('\'') && last == Some('\'')) {
      return text[1:text.length() - 1].to_owned()
    }
  }
  text
}

///|
/// 键值对 → env 文本（写进编辑器 / 单测用）；不可表示的 key 跳过。
pub fn format_env_lines(pairs : Array[(String, String)]) -> String {
  let lines : Array[String] = []
  for (key, value) in pairs {
    if !key_representable(key) {
      continue
    }
    let rendered = if value_needs_quotes(value) {
      quote_value(value)
    } else {
      value
    }
    lines.push("\{key}=\{rendered}")
  }
  lines.join("\n")
}
