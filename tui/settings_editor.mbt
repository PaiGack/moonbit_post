///|
/// 设置浮层：`s` 打开，改请求的三项限制（总超时 / 连接超时 / 响应体上限）。
///
/// 与 env 编辑器同款路子：`tui` 包不碰磁盘，`Ctrl+S` 只挂 `Effect::SaveSettings`，
/// 由 `cmd/mpost` 的 `Backend` 写进 `workspace.json` 的 `settings` 段。
///
/// 三个字段都是正整数输入（只吃数字键，粘贴也先滤一遍），校验失败留在浮层里
/// 给一行红字，**不关浮层、不挂副作用**（不静默回退）。

///|
/// 一组生效的请求限制（与 `workspace.json` 的 `settings` 段同口径）。
#derive(Eq, Debug)
pub(all) struct RequestLimits {
  timeout_ms : Int32
  connect_timeout_ms : Int32
  max_body_bytes : Int32
}

///|
pub fn RequestLimits::default() -> RequestLimits {
  {
    timeout_ms: 30_000,
    connect_timeout_ms: 10_000,
    max_body_bytes: 4 * 1024 * 1024,
  }
}

///|
/// 设置浮层交给后端的草稿（三项都已经是校验过的正整数）。
#derive(Eq, Debug)
pub(all) struct SettingsDraft {
  timeout_ms : Int32
  connect_timeout_ms : Int32
  max_body_bytes : Int32
}

///|
pub fn SettingsDraft::to_limits(self : SettingsDraft) -> RequestLimits {
  {
    timeout_ms: self.timeout_ms,
    connect_timeout_ms: self.connect_timeout_ms,
    max_body_bytes: self.max_body_bytes,
  }
}

///|
/// 浮层里的三个字段，顺序与 `values()` / `draft()` 一致。
pub let settings_field_count : Int32 = 3

///|
/// 字段名（报错文案与浮层标签共用）。
pub fn settings_field_name(index : Int32) -> String {
  match index {
    0 => "timeout_ms"
    1 => "connect_timeout_ms"
    _ => "max_body_bytes"
  }
}

///|
#derive(Eq, Debug)
pub(all) struct SettingsEditorState {
  fields : Array[TextBuffer]
  mut active : Int32
  mut error : String?
}

///|
/// 从当前生效的三项铺出浮层：打开就能看见「现在生效的是多少」。
pub fn SettingsEditorState::from_limits(
  limits : RequestLimits,
) -> SettingsEditorState {
  let fields = [
    TextBuffer::from_string(limits.timeout_ms.to_string()),
    TextBuffer::from_string(limits.connect_timeout_ms.to_string()),
    TextBuffer::from_string(limits.max_body_bytes.to_string()),
  ]
  { fields, active: 0, error: None, }
}

///|
pub fn SettingsEditorState::active_buffer(
  self : SettingsEditorState,
) -> TextBuffer {
  self.fields[self.active]
}

///|
/// 在字段间移动（`↑↓` / `Tab`）：到头就停，不循环。
pub fn SettingsEditorState::move_field(
  self : SettingsEditorState,
  delta : Int32,
) -> Unit {
  let next = clamp(self.active + delta, 0, settings_field_count - 1)
  if next != self.active {
    self.active = next
    self.error = None
  }
}

///|
/// 往当前字段塞字符：只吃数字（粘贴时把别的字符滤掉）。
pub fn SettingsEditorState::insert_digits(
  self : SettingsEditorState,
  text : String,
) -> Unit {
  let buf = self.active_buffer()
  for ch in text {
    if ch >= '0' && ch <= '9' {
      buf.insert(ch)
    }
  }
}

///|
/// 正整数解析：空串 / 非数字 / `<= 0` / 超 Int32 都给 `None`。
pub fn parse_setting_value(text : String) -> Int32? {
  let t = text.trim()
  if t == "" {
    return None
  }
  let n = @string.parse_int64(t, radix=10) catch { _ => return None }
  if n <= 0L || n > 2147483647L {
    None
  } else {
    Some(n.to_int())
  }
}

///|
/// 浮层 → 草稿。任一字段不合法就返回那一行报错（调用方留在浮层里显示）。
pub fn SettingsEditorState::to_draft(
  self : SettingsEditorState,
) -> Result[SettingsDraft, String] {
  let values : Array[Int32] = []
  for i, buf in self.fields {
    let text = buf.text()
    match parse_setting_value(text) {
      Some(n) => values.push(n)
      None =>
        return Err(
          "\{settings_field_name(i)}: expected a positive integer, got \"\{text}\"",
        )
    }
  }
  Ok({
    timeout_ms: values[0],
    connect_timeout_ms: values[1],
    max_body_bytes: values[2],
  })
}

///|
pub extend SettingsEditorState with Eq::{equal, not_equal}

///|
pub extend SettingsEditorState with @debug.Debug::{to_repr}
