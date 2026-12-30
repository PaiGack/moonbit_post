///|
/// 设置浮层：`s` 打开，改请求限制与安全选项（总超时 / 连接超时 / 响应体上限 /
/// 是否校验 TLS 证书 / 是否跟随重定向）。
///
/// 与 env 编辑器同款路子：`tui` 包不碰磁盘，`Ctrl+S` 只挂 `Effect::SaveSettings`，
/// 由 `cmd/mpost` 的 `Backend` 写进 `workspace.json` 的 `settings` 段。
///
/// 前三个字段是正整数输入（只吃数字键，粘贴也先滤一遍）；后两个是布尔开关
/// （`Space` / `Enter` / `←→` 切换）。校验失败留在浮层里给一行红字，
/// **不关浮层、不挂副作用**（不静默回退）。

///|
/// 设置浮层的保存目标：workspace 默认限制（落 `workspace.json`）或当前选中的单条请求
/// （落该请求文件的 `x-mpost-settings`，路径 + 原生 id 用来保存后找回光标）。
#derive(Eq, Debug)
pub(all) enum SettingsTarget {
  Workspace
  Request(String, String?)
}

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
/// 设置浮层交给后端的草稿（字段都已经校验过）。
#derive(Eq, Debug)
pub(all) struct SettingsDraft {
  timeout_ms : Int32
  connect_timeout_ms : Int32
  max_body_bytes : Int32
  verify_tls : Bool
  follow_redirects : Bool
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
/// 设置浮层 → 单请求设置（五个字段都写成显式值）。
pub fn SettingsDraft::to_request_settings(
  self : SettingsDraft,
) -> @collection.RequestSettings {
  {
    timeout_ms: Some(self.timeout_ms),
    connect_timeout_ms: Some(self.connect_timeout_ms),
    max_body_bytes: Some(self.max_body_bytes),
    verify_tls: Some(self.verify_tls),
    follow_redirects: Some(self.follow_redirects),
  }
}

///|
/// 浮层里的五个字段，顺序与 `values()` / `draft()` 一致。
pub let settings_field_count : Int32 = 5

///|
/// 前三个是数值字段，后两个是布尔字段。
let settings_numeric_field_count : Int32 = 3

///|
/// 字段名（报错文案与浮层标签共用）。
pub fn settings_field_name(index : Int32) -> String {
  match index {
    0 => "timeout_ms"
    1 => "connect_timeout_ms"
    2 => "max_body_bytes"
    3 => "verify_tls"
    _ => "follow_redirects"
  }
}

///|
/// 该字段是不是布尔开关（`verify_tls` / `follow_redirects`）。
pub fn settings_field_is_bool(index : Int32) -> Bool {
  index >= settings_numeric_field_count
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
  target : SettingsTarget
}

///|
/// 从当前生效的限制铺出 workspace 设置浮层：打开就能看见「现在生效的是多少」。
pub fn SettingsEditorState::from_limits(
  limits : RequestLimits,
) -> SettingsEditorState {
  let fields = [
    TextBuffer::from_string(limits.timeout_ms.to_string()),
    TextBuffer::from_string(limits.connect_timeout_ms.to_string()),
    TextBuffer::from_string(limits.max_body_bytes.to_string()),
    TextBuffer::from_string(settings_bool_text(limits.verify_tls)),
    TextBuffer::from_string(settings_bool_text(limits.follow_redirects)),
  ]
  { fields, active: 0, error: None, target: SettingsTarget::Workspace, }
}

///|
/// 从当前请求的覆盖设置 + workspace 默认值铺出单请求设置浮层。
pub fn SettingsEditorState::from_request(
  path : String,
  id : String?,
  settings : @collection.RequestSettings,
  defaults : RequestLimits,
) -> SettingsEditorState {
  let limits = defaults.with_request_settings(settings)
  let fields = [
    TextBuffer::from_string(limits.timeout_ms.to_string()),
    TextBuffer::from_string(limits.connect_timeout_ms.to_string()),
    TextBuffer::from_string(limits.max_body_bytes.to_string()),
    TextBuffer::from_string(settings_bool_text(limits.verify_tls)),
    TextBuffer::from_string(settings_bool_text(limits.follow_redirects)),
  ]
  { fields, active: 0, error: None, target: SettingsTarget::Request(path, id), }
}

///|
/// 当前浮层的保存目标。
pub fn SettingsEditorState::target(
  self : SettingsEditorState,
) -> SettingsTarget {
  self.target
}

///|
/// 浮层标题：workspace 设置或 `request settings · /<path>`。
pub fn SettingsEditorState::title(self : SettingsEditorState) -> String {
  match self.target {
    SettingsTarget::Workspace => "workspace settings"
    SettingsTarget::Request(path, _) =>
      if path.has_prefix("/") {
        "request settings · " + path
      } else {
        "request settings · /" + path
      }
  }
}

///|
pub fn SettingsEditorState::active_buffer(
  self : SettingsEditorState,
) -> TextBuffer {
  self.fields[self.active]
}

///|
/// 当前选中的是不是布尔开关。
pub fn SettingsEditorState::active_is_bool(self : SettingsEditorState) -> Bool {
  settings_field_is_bool(self.active)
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
/// 切换当前布尔字段（`Space` / `Enter` / `←→`）；数值字段上无操作。
pub fn SettingsEditorState::toggle_active(self : SettingsEditorState) -> Unit {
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
/// 往当前数值字段塞字符：只吃数字（粘贴时把别的字符滤掉）；布尔字段忽略。
pub fn SettingsEditorState::insert_digits(
  self : SettingsEditorState,
  text : String,
) -> Unit {
  if self.active_is_bool() {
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
  })
}

///|
pub extend SettingsEditorState with Eq::{equal, not_equal}

///|
pub extend SettingsEditorState with @debug.Debug::{to_repr}
