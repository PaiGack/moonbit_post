///|
/// workspace 设置浮层（`S` / 点 workspace 面板底部 `[settings]`）：改整个 workspace 的
/// 默认限制与安全选项（总超时 / 连接超时 / 响应体上限 / 是否校验 TLS 证书 / 是否跟随重定向）。
/// 单请求设置改在 req 页 `settings` 标签里**就地编辑**（见 `editor.mbt` / `editor_view.mbt`），
/// 不弹这个浮层。
///
/// 与 env 编辑器同款路子：`tui` 包不碰磁盘，`Ctrl+S` 只挂 `Effect::SaveSettings`，
/// 由 `cmd/mpost` 的 `Backend` 写进 `workspace.json` 的 `settings` 段。
///
/// 前三个字段是正整数输入（只吃数字键，粘贴也先滤一遍）；后两个是布尔开关
/// （`Space` / `Enter` / `←→` 切换）。校验失败留在浮层里给一行红字，
/// **不关浮层、不挂副作用**（不静默回退）。

///|
/// 一组生效的请求限制（与 `workspace.json` 的 `settings` 段同口径）。
#derive(Eq, Debug)
pub(all) struct RequestLimits {
  timeout_ms : Int32
  connect_timeout_ms : Int32
  max_body_bytes : Int32
  verify_tls : Bool
  follow_redirects : Bool
}

///|
pub fn RequestLimits::default() -> RequestLimits {
  {
    timeout_ms: 30_000,
    connect_timeout_ms: 10_000,
    max_body_bytes: 4 * 1024 * 1024,
    verify_tls: true,
    follow_redirects: true,
  }
}

///|
/// workspace 设置浮层交给后端的草稿（字段都已经校验过）。
#derive(Eq, Debug)
pub(all) struct SettingsDraft {
  timeout_ms : Int32
  connect_timeout_ms : Int32
  max_body_bytes : Int32
  verify_tls : Bool
  follow_redirects : Bool
  path_mode : PathDisplayMode
}

///|
pub fn SettingsDraft::to_limits(self : SettingsDraft) -> RequestLimits {
  {
    timeout_ms: self.timeout_ms,
    connect_timeout_ms: self.connect_timeout_ms,
    max_body_bytes: self.max_body_bytes,
    verify_tls: self.verify_tls,
    follow_redirects: self.follow_redirects,
  }
}

///|
/// workspace 默认限制 ← 单请求覆盖：Some 的字段用请求自己的值，其余仍走 workspace。
pub fn RequestLimits::with_request_settings(
  self : RequestLimits,
  settings : @collection.RequestSettings,
) -> RequestLimits {
  {
    timeout_ms: settings.timeout_ms.unwrap_or(self.timeout_ms),
    connect_timeout_ms: settings.connect_timeout_ms.unwrap_or(
      self.connect_timeout_ms,
    ),
    max_body_bytes: settings.max_body_bytes.unwrap_or(self.max_body_bytes),
    verify_tls: settings.verify_tls.unwrap_or(self.verify_tls),
    follow_redirects: settings.follow_redirects.unwrap_or(self.follow_redirects),
  }
}

///|
/// 浮层里的六个字段（5 项请求限制 + 路径显示模式）。
pub let settings_field_count : Int32 = 6

///|
/// 前三个是数值字段，3..4 是布尔开关，5 是路径显示模式。
let settings_numeric_field_count : Int32 = 3

///|
/// 字段名（报错文案与浮层标签共用）。
pub fn settings_field_name(index : Int32) -> String {
  match index {
    0 => "timeout_ms"
    1 => "connect_timeout_ms"
    2 => "max_body_bytes"
    3 => "verify_tls"
    4 => "follow_redirects"
    _ => "path_display"
  }
}

///|
/// 该字段是不是布尔开关（`verify_tls` / `follow_redirects`）。
pub fn settings_field_is_bool(index : Int32) -> Bool {
  index == 3 || index == 4
}

///|
pub fn settings_field_is_path_mode(index : Int32) -> Bool {
  index == 5
}

///|
fn settings_bool_text(value : Bool) -> String {
  if value {
    "true"
  } else {
    "false"
  }
}

///|
#derive(Eq, Debug)
pub(all) struct SettingsEditorState {
  fields : Array[TextBuffer]
  mut active : Int32
  mut error : String?
  mut path_mode : PathDisplayMode
}

///|
/// 从当前生效的限制铺出 workspace 设置浮层：打开就能看见「现在生效的是多少」。
pub fn SettingsEditorState::from_limits(
  limits : RequestLimits,
  path_mode~ : PathDisplayMode = PathDisplayMode::Auto,
) -> SettingsEditorState {
  let fields = [
    TextBuffer::from_string(limits.timeout_ms.to_string()),
    TextBuffer::from_string(limits.connect_timeout_ms.to_string()),
    TextBuffer::from_string(limits.max_body_bytes.to_string()),
    TextBuffer::from_string(settings_bool_text(limits.verify_tls)),
    TextBuffer::from_string(settings_bool_text(limits.follow_redirects)),
  ]
  { fields, active: 0, error: None, path_mode, }
}

///|
/// 浮层标题。
pub fn SettingsEditorState::title(self : SettingsEditorState) -> String {
  ignore(self)
  "Workspace Settings"
}

///|
pub fn SettingsEditorState::active_buffer(
  self : SettingsEditorState,
) -> TextBuffer {
  let idx = clamp(self.active, 0, self.fields.length() - 1)
  self.fields[idx]
}

///|
/// 当前选中的是不是布尔开关。
pub fn SettingsEditorState::active_is_bool(self : SettingsEditorState) -> Bool {
  settings_field_is_bool(self.active)
}

///|
pub fn SettingsEditorState::active_is_path_mode(
  self : SettingsEditorState,
) -> Bool {
  settings_field_is_path_mode(self.active)
}

///|
pub fn SettingsEditorState::cycle_path_mode(
  self : SettingsEditorState,
  delta : Int32,
) -> Unit {
  if !self.active_is_path_mode() {
    return
  }
  self.path_mode = if delta >= 0 {
    self.path_mode.next()
  } else {
    self.path_mode.prev()
  }
  self.error = None
}

///|
/// 把当前布尔字段设成指定值（不是布尔字段时无操作）。
pub fn SettingsEditorState::set_active_bool(
  self : SettingsEditorState,
  value : Bool,
) -> Unit {
  if self.active_is_bool() {
    self.fields[self.active].set_text(settings_bool_text(value))
    self.error = None
  }
}

///|
/// 切换当前布尔字段（`Space` / `Enter` / `←→`）；路径模式向前切换。
pub fn SettingsEditorState::toggle_active(self : SettingsEditorState) -> Unit {
  if self.active_is_path_mode() {
    self.cycle_path_mode(1)
    return
  }
  if !self.active_is_bool() {
    return
  }
  let current = parse_setting_bool(self.fields[self.active].text()) ==
    Some(true)
  self.set_active_bool(!current)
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
/// 往当前数值字段塞字符：只吃数字（粘贴时把别的字符滤掉）；布尔/路径字段忽略。
pub fn SettingsEditorState::insert_digits(
  self : SettingsEditorState,
  text : String,
) -> Unit {
  if self.active_is_bool() || self.active_is_path_mode() {
    return
  }
  let buf = self.active_buffer()
  for ch in text {
    if ch >= '0' && ch <= '9' {
      buf.insert(ch)
    }
  }
  self.error = None
}

///|
/// 粘贴文本：数值字段只留数字；布尔字段认 `true` / `false`（也认 1/0、yes/no）。
pub fn SettingsEditorState::insert_text(
  self : SettingsEditorState,
  text : String,
) -> Unit {
  if self.active_is_bool() {
    match parse_setting_bool(text) {
      Some(value) => self.set_active_bool(value)
      None => ()
    }
  } else {
    self.insert_digits(text)
  }
}

///|
/// 布尔值解析（true/false/1/0/yes/no/on/off，不区分大小写）：认不出给 `None`。
pub fn parse_setting_bool(text : String) -> Bool? {
  match text.trim().to_lower() {
    "true" | "1" | "yes" | "on" => Some(true)
    "false" | "0" | "no" | "off" => Some(false)
    _ => None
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
  for i in 0..<settings_numeric_field_count {
    let text = self.fields[i].text()
    match parse_setting_value(text) {
      Some(n) => values.push(n)
      None =>
        return Err(
          "\{settings_field_name(i)}: expected a positive integer, got \"\{text}\"",
        )
    }
  }
  let verify_text = self.fields[3].text()
  let verify_tls = match parse_setting_bool(verify_text) {
    Some(value) => value
    None =>
      return Err(
        "\{settings_field_name(3)}: expected true or false, got \"\{verify_text}\"",
      )
  }
  let follow_text = self.fields[4].text()
  let follow_redirects = match parse_setting_bool(follow_text) {
    Some(value) => value
    None =>
      return Err(
        "\{settings_field_name(4)}: expected true or false, got \"\{follow_text}\"",
      )
  }
  Ok({
    timeout_ms: values[0],
    connect_timeout_ms: values[1],
    max_body_bytes: values[2],
    verify_tls,
    follow_redirects,
    path_mode: self.path_mode,
  })
}

///|
pub extend SettingsEditorState with Eq::{equal, not_equal}

///|
pub extend SettingsEditorState with @debug.Debug::{to_repr}
