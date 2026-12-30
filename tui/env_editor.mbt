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
/// 结构化变量编辑行（`Key` / `Value` / `[secret]`）。
#derive(Eq, Debug)
pub(all) struct EnvVarRow {
  key : TextBuffer
  value : TextBuffer
  mut secret : Bool
}

///|
pub fn EnvVarRow::new(
  key : String,
  value : String,
  secret~ : Bool = false,
) -> EnvVarRow {
  {
    key: TextBuffer::from_string(key),
    value: TextBuffer::from_string(value),
    secret,
  }
}

///|
#derive(Eq, Debug)
pub(all) struct EnvEditorState {
  target : EnvTarget
  /// 打开时实际展示的启用变量 key（保存时作为删除基线）
  baseline : Array[String]
  buf : TextBuffer
  /// 结构化 `Key / Value / [secret]` 表格行
  rows : Array[EnvVarRow]
  /// 当前行下标（`rows.length()` 表示 `+ add variable` 动作行）
  mut cursor : Int32
  /// 当前列：0 = Key，1 = Value，2 = Secret 开关
  mut col : Int32
  /// 是否正在单元格文本输入态（第 2 层）
  mut editing_cell : Bool
  /// 是否明文展示 Secret 值
  mut show_secrets : Bool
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
  let rows : Array[EnvVarRow] = []
  for variable in variables {
    if variable.disabled || !key_representable(variable.key) {
      continue
    }
    rows.push(
      EnvVarRow::new(
        variable.key,
        variable.value,
        secret=variable.type_ == Some("secret"),
      ),
    )
  }
  {
    target: Workspace,
    baseline: pairs.map(fn(pair) { pair.0 }),
    buf: TextBuffer::from_string(format_env_lines(pairs)),
    rows,
    cursor: 0,
    col: 0,
    editing_cell: false,
    show_secrets: false,
  }
}

///|
/// 从环境文件的键值对建编辑器：`target = EnvFile(name)`。
pub fn EnvEditorState::from_env_pairs(
  name : String,
  pairs : Array[(String, String)],
  secrets~ : Array[String] = [],
) -> EnvEditorState {
  let shown = pairs.filter(fn(pair) { key_representable(pair.0) })
  let rows = shown.map(fn(pair) {
    EnvVarRow::new(pair.0, pair.1, secret=secrets.contains(pair.0))
  })
  {
    target: EnvFile(name),
    baseline: shown.map(fn(pair) { pair.0 }),
    buf: TextBuffer::from_string(format_env_lines(shown)),
    rows,
    cursor: 0,
    col: 0,
    editing_cell: false,
    show_secrets: false,
  }
}

///|
pub fn EnvEditorState::to_items(self : EnvEditorState) -> Array[EnvVarItem] {
  let out : Array[EnvVarItem] = []
  for row in self.rows {
    let key = row.key.text().trim().to_owned()
    if key == "" {
      continue
    }
    out.push({ key, value: row.value.text(), secret: row.secret, })
  }
  out
}

///|
pub fn EnvEditorState::sync_buf_from_rows(self : EnvEditorState) -> Unit {
  let pairs : Array[(String, String)] = []
  for row in self.rows {
    let key = row.key.text().trim().to_owned()
    if key != "" {
      pairs.push((key, row.value.text()))
    }
  }
  self.buf.set_text(format_env_lines(pairs))
}

///|
pub fn EnvEditorState::move_row(self : EnvEditorState, delta : Int32) -> Unit {
  self.cursor = clamp(self.cursor + delta, 0, self.rows.length())
  if self.cursor == self.rows.length() {
    self.col = 0
  }
}

///|
pub fn EnvEditorState::cycle_col(self : EnvEditorState, delta : Int32) -> Unit {
  if self.cursor >= self.rows.length() {
    return
  }
  self.col = ((self.col + delta) % 4 + 4) % 4
}

///|
pub fn EnvEditorState::add_row(self : EnvEditorState) -> Unit {
  self.rows.push(EnvVarRow::new("", ""))
  self.cursor = self.rows.length() - 1
  self.col = 0
  self.editing_cell = true
  self.sync_buf_from_rows()
}

///|
pub fn EnvEditorState::delete_current_row(self : EnvEditorState) -> Unit {
  if self.cursor < 0 || self.cursor >= self.rows.length() {
    return
  }
  ignore(self.rows.remove(self.cursor))
  self.cursor = clamp(self.cursor, 0, self.rows.length())
  self.editing_cell = false
  self.sync_buf_from_rows()
}

///|
pub fn EnvEditorState::toggle_current_secret(self : EnvEditorState) -> Unit {
  if self.cursor >= 0 && self.cursor < self.rows.length() {
    self.rows[self.cursor].secret = !self.rows[self.cursor].secret
  }
}

///|
pub fn EnvEditorState::active_cell_buffer(self : EnvEditorState) -> TextBuffer? {
  if self.cursor < 0 || self.cursor >= self.rows.length() {
    return None
  }
  match self.col {
    0 => Some(self.rows[self.cursor].key)
    1 => Some(self.rows[self.cursor].value)
    _ => None
  }
}

///|
/// 批量粘贴多行 `KEY=VALUE` 到结构化变量表。
pub fn EnvEditorState::paste_lines(
  self : EnvEditorState,
  text : String,
) -> Unit {
  if self.editing_cell {
    match self.active_cell_buffer() {
      Some(buf) => {
        let flat = text
          .split("\n")
          .map(fn(line) { trim_cr_end(line) })
          .join(" ")
        buf.insert_text(flat)
        self.sync_buf_from_rows()
        return
      }
      None => ()
    }
  }
  let pairs = parse_env_lines(text)
  if pairs.is_empty() {
    return
  }
  for (key, value) in pairs {
    let mut updated = false
    for row in self.rows {
      if row.key.text().trim() == key {
        row.value.set_text(value)
        updated = true
        break
      }
    }
    if !updated {
      self.rows.push(EnvVarRow::new(key, value))
    }
  }
  self.sync_buf_from_rows()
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
