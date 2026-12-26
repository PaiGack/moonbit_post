///|
/// P3 请求编辑（内存态）：在 TUI 里改 URL / method / headers / body。
///
/// 编辑器是**就地**的（#53）：`i` 之后右栏 `request` 面板自己变成表单，不再盖一块
/// 模态浮层——左栏请求树照旧可见，右栏的响应区在退出编辑后立刻回来。
/// 按键层面仍是模态的（`AppState.editor` 非空时吃下所有键）。
///
/// `Esc` 保存并退出编辑模式（退出后 `Enter` 直接发送），`Ctrl+Enter` 保存并立刻发送。
/// 工作区请求落盘写回 `.mpost/requests/<id>.json`，一次性入口（`mpost <file>`）的请求
/// 存成一份 `Draft` 挂在 `AppState` 上——`draft` 按路径匹配，只有当前选中的请求会
/// 用它覆盖插值后的请求。**不写回 collection.json**（方案 §8 第 4 条）。
///
/// 重排要点（方案 §3.5）：`method / protocol / uri` 在同一行；`name` 移出主表单；
/// `headers` 是结构化 k/v 编辑（key、value 各自独立 `TextBuffer`），
/// 与 `body` 共同受 `[- body] [+ headers (n)]` 单选标签控制。

///|
/// 编辑焦点：请求行三格、`[- body] [+ headers]` 标签行、headers 的 key / value 格、body。
#derive(Eq, Debug)
pub(all) enum EditField {
  Method
  Scheme
  Url
  Tab
  HeaderKey
  HeaderValue
  Body
}

///|
/// 标签行 / 请求行 / k/v 字段的顺序（`Tab` / `Alt+←→` 用）。
pub fn edit_field_order() -> Array[EditField] {
  [Tab, Method, Scheme, Url, Body]
}

///|
/// 这个字段是不是下拉选择（不是文本输入）：`method` / `protocol`。
pub fn EditField::is_select(self : EditField) -> Bool {
  match self {
    Method | Scheme => true
    Tab | Url | HeaderKey | HeaderValue | Body => false
  }
}

///|
pub fn EditField::label(self : EditField) -> String {
  match self {
    Method => "method"
    Scheme => "protocol"
    Url => "uri"
    Tab => "tab"
    HeaderKey => "key"
    HeaderValue => "value"
    Body => "body"
  }
}

///|
/// 请求方式的下拉候选（`←→` / `Space` 在这些里轮转）。
pub fn http_method_options() -> Array[String] {
  ["GET", "POST", "PUT", "PATCH", "DELETE", "HEAD", "OPTIONS"]
}

///|
/// 协议的下拉候选。空串 = 「跟着 url 原文走」（url 里没写 scheme，比如
/// `{{baseUrl}}/login`）：这时不改写原文，插值后原样发。
pub fn scheme_options() -> Array[String] {
  ["https", "http", ""]
}

///|
/// 下拉候选里的显示文本。
pub fn scheme_label(scheme : String) -> String {
  if scheme == "" {
    "(as-is)"
  } else {
    scheme
  }
}

///|
/// 在候选里轮转一个值：`delta` 为 1 下一个、-1 上一个；当前值不在候选里
/// （手写进来的非常规值）从第一个 / 最后一个起。空串候选按「(as-is)」算一个位置。
fn cycle_option(
  options : Array[String],
  current : String,
  delta : Int32,
) -> String {
  let n = options.length()
  if n == 0 {
    return current
  }
  let mut index = -1
  for i, option in options {
    if option == current {
      index = i
    }
  }
  if index < 0 {
    return if delta >= 0 { options[0] } else { options[n - 1] }
  }
  options[((index + delta) % n + n) % n]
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
/// 一条结构化 header：key 与 value 各自独立的编辑缓冲，切换标签或切到 body
/// 再回来都不丢内容。
#derive(Eq, Debug)
pub(all) struct HeaderRow {
  key : TextBuffer
  value : TextBuffer
}

///|
pub fn HeaderRow::from_pair(key : String, value : String) -> HeaderRow {
  { key: TextBuffer::from_string(key), value: TextBuffer::from_string(value), }
}

///|
pub fn HeaderRow::snapshot(self : HeaderRow) -> String {
  "\{self.key.text()}\t\{self.value.text()}"
}

///|
/// 编辑器状态：请求行三字段 + 单选内容标签 + 结构化 headers + body，
/// 外加当前字段、当前 header 行与正在编辑哪条请求（按路径回写）。
#derive(Eq, Debug)
pub(all) struct EditorState {
  /// 正在编辑的请求的路径（存回草稿时用）
  path : String
  /// 原生请求 id；`None` = 非工作区请求（一次性入口导入的），只能存内存草稿
  id : String?
  /// `a` / `n` 新建出来的：保存时新建一条原生请求
  is_new : Bool
  /// `name` 保留给 `to_request_draft` 用（新建请求的名称从 URI 末段派生）
  name : TextBuffer
  mut verb : String
  /// `""` = 不改写 url 原文里的协议
  mut scheme : String
  /// 协议之后的地址部分（`host[:port]/path?query`）
  url : TextBuffer
  /// 当前显示的内容标签（支持全部折叠：`None` 表示 body 与 headers 都收起）
  mut tab : RequestTab?
  /// 结构化 k/v 表；key/value 各自独立缓冲
  headers : Array[HeaderRow]
  /// 当前选中的 header 行下标
  mut header_index : Int32
  body : TextBuffer
  mut active : EditField
  /// 打开编辑器那一刻的字段快照：`Esc` 时拿它判「有没有改过」，
  /// 没改过就只关掉、不做无意义的落盘（`is_new` 的新建请求永远算改过）。
  mut original : String
}

///|
/// 把一段 url 拆成「协议 + 其余」：只认 `http://` / `https://` 开头，
/// 别的一律按 `""` + 原文（比如 `{{baseUrl}}/login`）。
pub fn split_url_scheme(url : String) -> (String, String) {
  if url.has_prefix("https://") {
    ("https", url[8:].to_owned())
  } else if url.has_prefix("http://") {
    ("http", url[7:].to_owned())
  } else {
    ("", url)
  }
}

///|
/// 「协议 + uri」→ 完整 url：选中的协议盖掉 uri 里可能手写的前缀；
/// 协议是 `(as-is)` 时原样返回 uri。
pub fn compose_url(scheme : String, uri : String) -> String {
  if scheme == "" {
    return uri
  }
  let (_, rest) = split_url_scheme(uri)
  scheme + "://" + rest
}

///|
/// 从插值后的请求建编辑器：headers 拆成独立 k/v 缓冲，body 为空串表示没有 body。
pub fn EditorState::from_prepared(
  path : String,
  request : PreparedRequest,
  name~ : String = "",
  id~ : String? = None,
  is_new~ : Bool = false,
) -> EditorState {
  let headers : Array[HeaderRow] = []
  for (key, value) in request.headers {
    headers.push(HeaderRow::from_pair(key, value))
  }
  let (scheme, uri) = split_url_scheme(request.url)
  let editor = {
    path,
    id,
    is_new,
    name: TextBuffer::from_string(name),
    verb: request.http_method.to_upper(),
    scheme,
    url: TextBuffer::from_string(uri),
    tab: if request.body.unwrap_or("") != "" {
      Some(RequestTab::Body)
    } else if !headers.is_empty() {
      Some(RequestTab::Headers)
    } else {
      Some(RequestTab::Body)
    },
    headers,
    header_index: 0,
    body: TextBuffer::from_string(request.body.unwrap_or("")),
    active: EditField::Url,
    original: "",
  }
  editor.original = editor.snapshot()
  editor
}

///|
/// 新建请求时的空编辑器：方式 GET、协议默认 `https`、uri 空、光标落在 uri 上。
pub fn EditorState::blank() -> EditorState {
  let editor = {
    path: "",
    id: None,
    is_new: true,
    name: TextBuffer::from_string(""),
    verb: "GET",
    scheme: "https",
    url: TextBuffer::from_string(""),
    tab: Some(RequestTab::Body),
    headers: [],
    header_index: 0,
    body: TextBuffer::from_string(""),
    active: EditField::Url,
    original: "",
  }
  editor.original = editor.snapshot()
  editor
}

///|
/// 编辑器当前内容的快照（判「改没改过」用）：所有字段拼成一段文本。
pub fn EditorState::snapshot(self : EditorState) -> String {
  let header_part = StringBuilder()
  for row in self.headers {
    header_part.write_string(row.snapshot())
    header_part.write_char('\n')
  }
  "\{self.name.text()}\n\{self.verb}\n\{self.scheme}\n\{self.url.text()}\n\{header_part.to_string()}\{self.body.text()}"
}

///|
/// 这一轮编辑有没有改动过内容（与打开编辑器那一刻的快照比）。
pub fn EditorState::is_dirty(self : EditorState) -> Bool {
  self.snapshot() != self.original
}

///|
/// 下拉字段当前的选中值（渲染 `[ GET v ]` 与保存都用它）。
pub fn EditorState::select_value(
  self : EditorState,
  field : EditField,
) -> String {
  match field {
    Method => self.verb
    Scheme => scheme_label(self.scheme)
    _ => ""
  }
}

///|
/// 下一个候选（`→` / `Space`）：只对下拉字段有意义。
pub fn EditorState::cycle_next(self : EditorState) -> Unit {
  match self.active {
    Method => self.verb = cycle_option(http_method_options(), self.verb, 1)
    Scheme => self.scheme = cycle_option(scheme_options(), self.scheme, 1)
    _ => ()
  }
}

///|
/// 上一个候选（`←`）：只对下拉字段有意义。
pub fn EditorState::cycle_prev(self : EditorState) -> Unit {
  match self.active {
    Method => self.verb = cycle_option(http_method_options(), self.verb, -1)
    Scheme => self.scheme = cycle_option(scheme_options(), self.scheme, -1)
    _ => ()
  }
}

///|
/// 取某个文本字段的缓冲。下拉字段（`Method` / `Scheme`）与标签行没有文本缓冲，
/// 给一个空缓冲兜底（定位用；真正的取值走 `method` / `scheme` / `tab` 字段）。
pub fn EditorState::buffer(self : EditorState, field : EditField) -> TextBuffer {
  match field {
    Method | Scheme | Tab => TextBuffer::from_string("")
    Url => self.url
    HeaderKey =>
      if self.header_index >= 0 && self.header_index < self.headers.length() {
        self.headers[self.header_index].key
      } else {
        TextBuffer::from_string("")
      }
    HeaderValue =>
      if self.header_index >= 0 && self.header_index < self.headers.length() {
        self.headers[self.header_index].value
      } else {
        TextBuffer::from_string("")
      }
    Body => self.body
  }
}

///|
/// 当前正在编辑的字段的缓冲。
pub fn EditorState::active_buffer(self : EditorState) -> TextBuffer {
  self.buffer(self.active)
}

///|
/// 编辑器里拼出来的完整 url（预览 / 保存 / 发送都走它）。
pub fn EditorState::url_text(self : EditorState) -> String {
  compose_url(self.scheme, self.url.text().trim().to_owned())
}

///|
/// 展开指定的内容标签（`Some(tab)`）。
pub fn EditorState::set_tab(self : EditorState, tab : RequestTab) -> Unit {
  self.tab = Some(tab)
  if tab == RequestTab::Headers && self.headers.is_empty() {
    self.add_header()
  }
}

///|
/// 切换指定内容标签：已展开则折叠为 `None`，未展开则展开它。
pub fn EditorState::toggle_tab(self : EditorState, tab : RequestTab) -> Unit {
  if self.tab == Some(tab) {
    self.tab = None
    if self.active == EditField::Body ||
      self.active == EditField::HeaderKey ||
      self.active == EditField::HeaderValue {
      self.active = EditField::Tab
    }
  } else {
    self.set_tab(tab)
  }
}

///|
/// 新增一条空 header 并聚焦其 key 格（也用于空表点击 `add header`）。
pub fn EditorState::add_header(self : EditorState) -> Unit {
  self.headers.push(HeaderRow::from_pair("", ""))
  self.header_index = self.headers.length() - 1
  self.active = EditField::HeaderKey
}

///|
/// 删除当前 header 行（`Ctrl+D`；空行不落盘）。
pub fn EditorState::remove_current_header(self : EditorState) -> Unit {
  if self.header_index < 0 || self.header_index >= self.headers.length() {
    return
  }
  ignore(self.headers.remove(self.header_index))
  self.header_index = clamp(self.header_index, 0, self.headers.length() - 1)
  if self.headers.is_empty() {
    self.active = EditField::Tab
  }
}

///|
/// 在同一个 header 行内 key ↔ value 切换（`Tab` / `Alt+←→`）。
pub fn EditorState::toggle_header_side(self : EditorState) -> Unit {
  if self.headers.is_empty() {
    return
  }
  self.header_index = clamp(self.header_index, 0, self.headers.length() - 1)
  self.active = if self.active == EditField::HeaderKey {
    EditField::HeaderValue
  } else {
    EditField::HeaderKey
  }
}

///|
/// 下一个字段（Tab / Alt+→）：标签行与请求行顺序为
/// `Tab → Method → Scheme → Url`，Url 之后按当前标签去 `Body` 或 `HeaderKey`。
/// 焦点在 header k/v 表内时只在 `key ↔ value` 与上下行间移动，不线性穿过整张表。
pub fn EditorState::next_field(self : EditorState) -> Unit {
  match self.active {
    Tab => self.active = EditField::Method
    Method => self.active = EditField::Scheme
    Scheme => self.active = EditField::Url
    Url =>
      match self.tab {
        Some(RequestTab::Headers) =>
          if self.headers.is_empty() {
            self.add_header()
          } else {
            self.active = EditField::HeaderKey
          }
        Some(RequestTab::Body) => self.active = EditField::Body
        None => self.active = EditField::Tab
      }
    HeaderKey => self.active = EditField::HeaderValue
    HeaderValue | Body => self.active = EditField::Tab
  }
}

///|
/// 上一个字段（Shift+Tab / Alt+←）。
pub fn EditorState::prev_field(self : EditorState) -> Unit {
  match self.active {
    Tab =>
      match self.tab {
        Some(RequestTab::Body) => self.active = EditField::Body
        Some(RequestTab::Headers) =>
          if self.headers.is_empty() {
            self.active = EditField::Url
          } else {
            self.active = EditField::HeaderValue
          }
        None => self.active = EditField::Url
      }
    Method => self.active = EditField::Tab
    Scheme => self.active = EditField::Method
    Url => self.active = EditField::Scheme
    Body =>
      if self.tab == Some(RequestTab::Headers) {
        self.active = EditField::HeaderValue
      } else {
        self.active = EditField::Url
      }
    HeaderKey => self.active = EditField::Url
    HeaderValue => self.active = EditField::HeaderKey
  }
}

///|
/// 结构化 header 表 → 键值对数组（空 key 或空行不落盘）。
pub fn EditorState::header_pairs(self : EditorState) -> Array[(String, String)] {
  let out : Array[(String, String)] = []
  for row in self.headers {
    let key = row.key.text()
    let value = row.value.text()
    let trimmed : String = key.trim().to_owned()
    if trimmed != "" {
      let trimmed_value : String = value.trim().to_owned()
      out.push((trimmed, trimmed_value))
    }
  }
  out
}

///|
/// 编辑器内容 → 待发请求。
pub fn EditorState::to_send_request(self : EditorState) -> SendRequest {
  let body_text = self.body.text()
  {
    http_method: self.verb,
    url: self.url_text(),
    headers: self.header_pairs(),
    body: if body_text == "" {
      None
    } else {
      Some(body_text)
    },
  }
}

///|
/// 编辑器内容 → 交给后端的请求草稿（`id` 为空表示新建）。
pub fn EditorState::to_request_draft(self : EditorState) -> RequestDraft {
  let send = self.to_send_request()
  let name = self.name.text().trim()
  let fallback = match self.url.text().rev_find("/") {
    Some(index) if index + 1 < self.url.text().length() =>
      self.url.text()[index + 1:].to_owned()
    _ => "untitled"
  }
  {
    id: self.id,
    name: if name != "" {
      name.to_owned()
    } else if fallback != "" {
      fallback
    } else {
      "untitled"
    },
    http_method: send.http_method,
    url: send.url,
    headers: send.headers,
    body: send.body,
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
