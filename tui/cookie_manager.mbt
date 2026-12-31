///|
/// Cookie 管理器（`b`）的纯状态：列表快照、光标、编辑表单与确认模式。
///
/// `tui` 不碰磁盘；管理器直接读写 `AppState.cookie_jar`（与发送器共享的纯内存
/// `@cookie.CookieJar`），持久化由 `cmd/mpost` 退出时负责。

///|
pub let cookie_field_count : Int32 = 8

///|
/// 编辑表单字段名：0 Name / 1 Value / 2 Domain / 3 Path / 4 Expires /
/// 5 Secure / 6 HttpOnly / 7 SameSite。
pub fn cookie_field_name(index : Int32) -> String {
  match index {
    0 => "Name"
    1 => "Value"
    2 => "Domain"
    3 => "Path"
    4 => "Expires (ms)"
    5 => "Secure"
    6 => "HttpOnly"
    _ => "SameSite"
  }
}

///|
pub fn cookie_field_is_bool(index : Int32) -> Bool {
  index == 5 || index == 6
}

///|
fn bool_text(value : Bool) -> String {
  if value {
    "true"
  } else {
    "false"
  }
}

///|
fn bool_of_text(text : String) -> Bool {
  let lower = text.trim().to_lower()
  lower == "true" || lower == "1" || lower == "yes"
}

///|
#derive(Eq, Debug)
pub(all) struct CookieEditorState {
  fields : Array[TextBuffer]
  mut active : Int32
  mut error : String?
  /// 编辑已有条目时的原 key `(name, domain, path)`；新建为 `None`
  original_key : (String, String, String)?
  host_only : Bool
  created_at : Int64
}

///|
pub fn CookieEditorState::from_cookie(
  cookie : @cookie.Cookie,
) -> CookieEditorState {
  let expires = match cookie.expires_at {
    Some(t) => t.to_string()
    None => ""
  }
  {
    fields: [
      TextBuffer::from_string(cookie.name),
      TextBuffer::from_string(cookie.value),
      TextBuffer::from_string(cookie.domain),
      TextBuffer::from_string(cookie.path),
      TextBuffer::from_string(expires),
      TextBuffer::from_string(bool_text(cookie.secure)),
      TextBuffer::from_string(bool_text(cookie.http_only)),
      TextBuffer::from_string(cookie.same_site.unwrap_or("")),
    ],
    active: 0,
    error: None,
    original_key: Some((cookie.name, cookie.domain, cookie.path)),
    host_only: cookie.host_only,
    created_at: cookie.created_at,
  }
}

///|
pub fn CookieEditorState::blank(domain_hint : String) -> CookieEditorState {
  {
    fields: [
      TextBuffer::from_string(""),
      TextBuffer::from_string(""),
      TextBuffer::from_string(domain_hint),
      TextBuffer::from_string("/"),
      TextBuffer::from_string(""),
      TextBuffer::from_string("false"),
      TextBuffer::from_string("false"),
      TextBuffer::from_string(""),
    ],
    active: 0,
    error: None,
    original_key: None,
    host_only: true,
    created_at: 0L,
  }
}

///|
pub fn CookieEditorState::active_buffer(self : CookieEditorState) -> TextBuffer {
  let idx = clamp(self.active, 0, self.fields.length() - 1)
  self.fields[idx]
}

///|
pub fn CookieEditorState::active_is_bool(self : CookieEditorState) -> Bool {
  cookie_field_is_bool(self.active)
}

///|
pub fn CookieEditorState::move_field(
  self : CookieEditorState,
  delta : Int32,
) -> Unit {
  let n = self.fields.length()
  if n <= 0 {
    return
  }
  let mut next = self.active + delta
  while next < 0 {
    next = next + n
  }
  self.active = next % n
  self.error = None
}

///|
pub fn CookieEditorState::set_active_bool(
  self : CookieEditorState,
  value : Bool,
) -> Unit {
  if self.active_is_bool() {
    self.fields[self.active].set_text(bool_text(value))
    self.error = None
  }
}

///|
pub fn CookieEditorState::toggle_active(self : CookieEditorState) -> Unit {
  if self.active_is_bool() {
    let current = bool_of_text(self.active_buffer().text())
    self.set_active_bool(!current)
  }
}

///|
/// 单行文本插入（粘贴时把换行压成空格；Expires 只留数字）。
pub fn CookieEditorState::insert_text(
  self : CookieEditorState,
  text : String,
) -> Unit {
  if self.active_is_bool() {
    return
  }
  let flat = text.split("\n").map(fn(line) { trim_cr(line) }).join(" ")
  let buf = self.active_buffer()
  if self.active == 4 {
    for ch in flat {
      if ch >= '0' && ch <= '9' {
        buf.insert(ch)
      }
    }
  } else {
    for ch in flat {
      let n = ch.to_int()
      if n >= 32 && n != 127 {
        buf.insert(ch)
      }
    }
  }
  self.error = None
}

///|
fn valid_same_site_text(text : String) -> Bool {
  for ch in text {
    let n = ch.to_int()
    if n < 32 || n == 127 || ch == ';' {
      return false
    }
  }
  true
}

///|
/// 校验表单并生成 Cookie。失败返回一句话错误文案，不修改状态。
pub fn CookieEditorState::build_cookie(
  self : CookieEditorState,
  now : Int64,
) -> Result[@cookie.Cookie, String] {
  let name = self.fields[0].text().trim().to_owned()
  let value = self.fields[1].text()
  let raw_domain = self.fields[2].text().trim().to_owned()
  let mut domain = raw_domain.to_lower()
  let mut domain_cookie = false
  while domain.has_prefix(".") {
    domain = domain[1:].to_owned()
    domain_cookie = true
  }
  let raw_path = self.fields[3].text().trim().to_owned()
  let path = if raw_path == "" { "/" } else { raw_path }
  let expires_text = self.fields[4].text().trim().to_owned()
  let same_site_text = self.fields[7].text().trim().to_owned()
  if !@cookie.valid_cookie_name(name) {
    return Err("invalid cookie name")
  }
  if !@cookie.valid_cookie_value(value) {
    return Err("invalid cookie value (control chars or ';' are not allowed)")
  }
  if !@cookie.valid_cookie_domain(domain) {
    return Err("invalid domain")
  }
  if !path.has_prefix("/") {
    return Err("path must start with '/'")
  }
  if !valid_same_site_text(same_site_text) {
    return Err("invalid SameSite value")
  }
  let expires_at : Int64? = if expires_text == "" {
    None
  } else {
    if expires_text.length() > 16 {
      return Err("expires must be epoch milliseconds or empty")
    }
    let parsed : Int64 = @string.from_str(expires_text) catch {
      _ => return Err("expires must be epoch milliseconds or empty")
    }
    if parsed <= 0L {
      return Err("expires must be positive epoch ms or empty")
    }
    Some(parsed)
  }
  let host_only = if domain_cookie { false } else { self.host_only }
  let created_at = match self.original_key {
    Some(_) => self.created_at
    None => now
  }
  Ok(
    @cookie.Cookie::new(
      name,
      value,
      domain,
      path,
      expires_at~,
      secure=bool_of_text(self.fields[5].text()),
      http_only=bool_of_text(self.fields[6].text()),
      same_site=if same_site_text == "" { None } else { Some(same_site_text) },
      host_only~,
      created_at~,
    ),
  )
}

///|
#derive(Eq, Debug)
pub(all) enum CookieManagerMode {
  Browse
  Edit(CookieEditorState)
  ConfirmDelete(String, String, String)
  ConfirmClear
}

///|
#derive(Eq, Debug)
pub(all) struct CookieManagerState {
  mut cookies : Array[@cookie.Cookie]
  mut cursor : Int32
  mut mode : CookieManagerMode
  mut error : String?
  /// 值默认遮蔽，`m` 切换显示明文
  mut show_values : Bool
}

///|
pub fn CookieManagerState::new(
  cookies : Array[@cookie.Cookie],
) -> CookieManagerState {
  { cookies, cursor: 0, mode: Browse, error: None, show_values: false, }
}

///|
fn same_cookie_key(
  a : @cookie.Cookie,
  name : String,
  domain : String,
  path : String,
) -> Bool {
  a.name == name && a.domain == domain && a.path == path
}

///|
pub fn CookieManagerState::refresh(
  self : CookieManagerState,
  jar : @cookie.CookieJar,
) -> Unit {
  let selected = self.selected()
  self.cookies = jar.cookies()
  match selected {
    Some(cookie) =>
      match
        find_cookie_index(self.cookies, cookie.name, cookie.domain, cookie.path) {
        Some(index) => self.cursor = index
        None => self.clamp_cursor()
      }
    None => self.clamp_cursor()
  }
}

///|
fn find_cookie_index(
  cookies : Array[@cookie.Cookie],
  name : String,
  domain : String,
  path : String,
) -> Int32? {
  for i, cookie in cookies {
    if same_cookie_key(cookie, name, domain, path) {
      return Some(i)
    }
  }
  None
}

///|
fn CookieManagerState::clamp_cursor(self : CookieManagerState) -> Unit {
  if self.cookies.is_empty() {
    self.cursor = 0
  } else {
    self.cursor = clamp(self.cursor, 0, self.cookies.length() - 1)
  }
}

///|
pub fn CookieManagerState::selected(
  self : CookieManagerState,
) -> @cookie.Cookie? {
  if self.cursor < 0 || self.cursor >= self.cookies.length() {
    None
  } else {
    Some(self.cookies[self.cursor])
  }
}

///|
pub fn CookieManagerState::move_by(
  self : CookieManagerState,
  delta : Int32,
) -> Unit {
  if self.cookies.is_empty() {
    self.cursor = 0
    return
  }
  self.cursor = clamp(self.cursor + delta, 0, self.cookies.length() - 1)
}

///|
pub fn CookieManagerState::visible_start(
  self : CookieManagerState,
  height : Int32,
) -> Int32 {
  let total = self.cookies.length()
  let h = max(height, 1)
  if total <= h {
    return 0
  }
  let start = if self.cursor >= h { self.cursor - h + 1 } else { 0 }
  clamp(start, 0, total - h)
}

///|
pub fn CookieManagerState::toggle_values(self : CookieManagerState) -> Unit {
  self.show_values = !self.show_values
}

///|
pub fn CookieManagerState::begin_new(self : CookieManagerState) -> Unit {
  let hint = match self.selected() {
    Some(cookie) => cookie.domain
    None => ""
  }
  self.mode = Edit(CookieEditorState::blank(hint))
  self.error = None
}

///|
pub fn CookieManagerState::begin_edit(self : CookieManagerState) -> Unit {
  match self.selected() {
    Some(cookie) => {
      self.mode = Edit(CookieEditorState::from_cookie(cookie))
      self.error = None
    }
    None => ()
  }
}

///|
pub fn CookieManagerState::begin_delete(self : CookieManagerState) -> Unit {
  match self.selected() {
    Some(cookie) =>
      self.mode = ConfirmDelete(cookie.name, cookie.domain, cookie.path)
    None => ()
  }
}

///|
pub fn CookieManagerState::begin_clear(self : CookieManagerState) -> Unit {
  if !self.cookies.is_empty() {
    self.mode = ConfirmClear
    self.error = None
  }
}

///|
pub fn CookieManagerState::cancel_mode(self : CookieManagerState) -> Unit {
  self.mode = Browse
  self.error = None
}

///|
/// 从编辑模式保存：校验通过后写共享 jar（改 key 时先删旧条目），刷新列表。
pub fn CookieManagerState::save_edit(
  self : CookieManagerState,
  jar : @cookie.CookieJar,
  now : Int64,
) -> Unit {
  match self.mode {
    Edit(editor) =>
      match editor.build_cookie(now) {
        Ok(cookie) => {
          match editor.original_key {
            Some((old_name, old_domain, old_path)) =>
              if old_name != cookie.name ||
                old_domain != cookie.domain ||
                old_path != cookie.path {
                ignore(jar.remove(old_name, old_domain, old_path))
              }
            None => ()
          }
          ignore(jar.store(cookie, now))
          self.refresh(jar)
          self.mode = Browse
          self.error = None
        }
        Err(message) => {
          editor.error = Some(message)
          self.mode = Edit(editor)
        }
      }
    _ => ()
  }
}

///|
pub fn CookieManagerState::confirm_delete(
  self : CookieManagerState,
  jar : @cookie.CookieJar,
) -> Unit {
  match self.mode {
    ConfirmDelete(name, domain, path) => {
      ignore(jar.remove(name, domain, path))
      self.refresh(jar)
      self.mode = Browse
      self.error = None
    }
    _ => ()
  }
}

///|
pub fn CookieManagerState::confirm_clear(
  self : CookieManagerState,
  jar : @cookie.CookieJar,
) -> Unit {
  match self.mode {
    ConfirmClear => {
      jar.clear()
      self.refresh(jar)
      self.mode = Browse
      self.error = None
    }
    _ => ()
  }
}
