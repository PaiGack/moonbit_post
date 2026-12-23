///|
/// P3 请求编辑（内存态）：在 TUI 里改 URL / method / headers / body。
///
/// 编辑器是模态的（`AppState.editor` 非空时吃下所有按键），改完按 `Ctrl+S`
/// 存成一份 `Draft` 挂在 `AppState` 上；`draft` 按路径匹配，只有当前选中的
/// 请求会用它覆盖插值后的请求。**不写回 collection.json**（方案 §8 第 4 条）。
///
/// 这一层是纯数据 + 纯函数，单测直接喂字符就行。

///|
/// 四个可编辑字段。
#derive(Eq, Debug)
pub(all) enum EditField {
  Method
  Url
  Headers
  Body
}

///|
/// 字段顺序（Tab / ↑↓ 轮转用）。
pub fn edit_field_order() -> Array[EditField] {
  [EditField::Method, EditField::Url, EditField::Headers, EditField::Body]
}

///|
pub fn EditField::label(self : EditField) -> String {
  match self {
    Method => "method"
    Url => "url"
    Headers => "headers"
    Body => "body"
  }
}

///|
/// 单字段的文本缓冲：字符数组 + 光标（字符下标）。
#derive(Eq, Debug)
pub(all) struct TextBuffer {
  chars : Array[Char]
  mut caret : Int32
}

///|
pub fn TextBuffer::from_string(text : String) -> TextBuffer {
  let chars : Array[Char] = text.to_array()
  { chars, caret: chars.length(), }
}

///|
pub fn TextBuffer::text(self : TextBuffer) -> String {
  let buf = StringBuilder()
  for ch in self.chars {
    buf.write_char(ch)
  }
  buf.to_string()
}

///|
pub fn TextBuffer::length(self : TextBuffer) -> Int32 {
  self.chars.length()
}

///|
pub fn TextBuffer::is_empty(self : TextBuffer) -> Bool {
  self.chars.is_empty()
}

///|
/// 在光标处插入一个字符。
pub fn TextBuffer::insert(self : TextBuffer, ch : Char) -> Unit {
  self.chars.insert(self.caret, ch)
  self.caret = self.caret + 1
}

///|
/// 插入一段文本（粘贴 / 预填）。
pub fn TextBuffer::insert_text(self : TextBuffer, text : String) -> Unit {
  for ch in text {
    self.insert(ch)
  }
}

///|
/// 退格：删光标前一个字符。
pub fn TextBuffer::backspace(self : TextBuffer) -> Unit {
  if self.caret > 0 {
    ignore(self.chars.remove(self.caret - 1))
    self.caret = self.caret - 1
  }
}

///|
/// Delete：删光标处字符。
pub fn TextBuffer::delete(self : TextBuffer) -> Unit {
  if self.caret < self.chars.length() {
    ignore(self.chars.remove(self.caret))
  }
}

///|
pub fn TextBuffer::move_left(self : TextBuffer) -> Unit {
  if self.caret > 0 {
    self.caret = self.caret - 1
  }
}

///|
pub fn TextBuffer::move_right(self : TextBuffer) -> Unit {
  if self.caret < self.chars.length() {
    self.caret = self.caret + 1
  }
}

///|
pub fn TextBuffer::move_home(self : TextBuffer) -> Unit {
  self.caret = 0
}

///|
pub fn TextBuffer::move_end(self : TextBuffer) -> Unit {
  self.caret = self.chars.length()
}

///|
/// 编辑器状态：四个字段 + 当前字段 + 正在编辑哪条请求（按路径回写）。
#derive(Eq, Debug)
pub(all) struct EditorState {
  /// 正在编辑的请求的路径（存回草稿时用）
  path : String
  verb : TextBuffer
  url : TextBuffer
  headers : TextBuffer
  body : TextBuffer
  mut active : EditField
}

///|
/// 从插值后的请求建编辑器：headers 一行一条 `K: V`，body 为空串表示没有 body。
pub fn EditorState::from_prepared(
  path : String,
  request : PreparedRequest,
) -> EditorState {
  let header_lines : Array[String] = []
  for (key, value) in request.headers {
    header_lines.push("\{key}: \{value}")
  }
  {
    path,
    verb: TextBuffer::from_string(request.http_method),
    url: TextBuffer::from_string(request.url),
    headers: TextBuffer::from_string(header_lines.join("\n")),
    body: TextBuffer::from_string(request.body.unwrap_or("")),
    active: EditField::Url,
  }
}

///|
/// 取某个字段的缓冲。
pub fn EditorState::buffer(self : EditorState, field : EditField) -> TextBuffer {
  match field {
    Method => self.verb
    Url => self.url
    Headers => self.headers
    Body => self.body
  }
}

///|
/// 当前正在编辑的字段的缓冲。
pub fn EditorState::active_buffer(self : EditorState) -> TextBuffer {
  self.buffer(self.active)
}

///|
/// 下一个字段（Tab / Enter，跳过最后一个后回到第一个）。
pub fn EditorState::next_field(self : EditorState) -> Unit {
  let order = edit_field_order()
  let mut index = 0
  for i, field in order {
    if field == self.active {
      index = i
    }
  }
  self.active = order[(index + 1) % order.length()]
}

///|
/// 上一个字段（Shift+Tab）。
pub fn EditorState::prev_field(self : EditorState) -> Unit {
  let order = edit_field_order()
  let mut index = 0
  for i, field in order {
    if field == self.active {
      index = i
    }
  }
  self.active = order[(index - 1 + order.length()) % order.length()]
}

///|
/// 把 headers 文本按行拆回键值对：`K: V`，空行 / 没冒号的行跳过。
pub fn parse_header_lines(text : String) -> Array[(String, String)] {
  let out : Array[(String, String)] = []
  for line in text.split("\n") {
    let raw = trim_line_end(line)
    let trimmed = raw.trim()
    if trimmed == "" {
      continue
    }
    match trimmed.find(":") {
      Some(colon) => {
        let key = trimmed[:colon].trim().to_owned()
        let value = trimmed[colon + 1:].trim().to_owned()
        if key != "" {
          out.push((key, value))
        }
      }
      None => ()
    }
  }
  out
}

///|
fn trim_line_end(view : StringView) -> String {
  let text = view.to_owned()
  if text.has_suffix("\r") {
    text[:text.length() - 1].to_owned()
  } else {
    text
  }
}

///|
/// 编辑器内容 → 待发请求。
pub fn EditorState::to_send_request(self : EditorState) -> SendRequest {
  let body_text = self.body.text()
  {
    http_method: self.verb.text().trim().to_owned().to_upper(),
    url: self.url.text().trim().to_owned(),
    headers: parse_header_lines(self.headers.text()),
    body: if body_text == "" {
      None
    } else {
      Some(body_text)
    },
  }
}

///|
/// 编辑器内容 → 草稿（存进 `AppState.draft`，覆盖显示与发送）。
pub fn EditorState::to_draft(self : EditorState) -> Draft {
  let send = self.to_send_request()
  {
    path: self.path,
    http_method: send.http_method,
    url: send.url,
    headers: send.headers,
    body: send.body,
  }
}

///|
/// 内存里的编辑草稿：只对 `path` 匹配的那条请求生效。
#derive(Eq, Debug)
pub(all) struct Draft {
  path : String
  http_method : String
  url : String
  headers : Array[(String, String)]
  body : String?
}

///|
/// 把草稿套到详情数据源上：草稿里的文本（可能含 `{{var}}`）走同一条插值路径，
/// 未定义变量照样原样保留并标红（与 collection 里来的请求一个口径）。
///
/// 路径不匹配 / 没有草稿时原样返回。
pub fn apply_draft(
  details : DetailSource?,
  draft : Draft?,
  vars : @collection.VarScope,
) -> DetailSource? {
  match (details, draft) {
    (Some(details), Some(draft)) =>
      if details.path != draft.path {
        Some(details)
      } else {
        let undefined : Array[String] = []
        let url = interpolate_into(draft.url, vars, undefined)
        let headers : Array[(String, String)] = []
        for (key, value) in draft.headers {
          headers.push((key, interpolate_into(value, vars, undefined)))
        }
        let body = match draft.body {
          Some(body) => Some(interpolate_into(body, vars, undefined))
          None => None
        }
        Some({
          ..details,
          request: Some({
            http_method: draft.http_method,
            url,
            headers,
            body,
            description: None,
          }),
          undefined_vars: undefined,
          message: None,
        })
      }
    _ => details
  }
}
