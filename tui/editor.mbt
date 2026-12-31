///|
/// P3 请求编辑（内存态）：在 TUI 里改 URL / method / headers / body。
///
/// 编辑器是**就地**的（#53）：`i` 之后右栏 `request` 面板自己变成表单，不再盖一块
/// 模态浮层——左栏请求树照旧可见，右栏的响应区在退出编辑后立刻回来。
/// 按键层面仍是模态的（`AppState.editor` 非空时吃下所有键）。
///
/// `Esc` 退出编辑模式（有未保存改动时弹 `Unsaved Changes` 确认框），
/// `Ctrl+s` 保存并留在编辑态，`Ctrl+Enter` 保存并立刻发送。
/// 工作区请求落盘写回 `.mpost/requests/<id>.json`，一次性入口（`mpost <file>`）的请求
/// 存成一份 `Draft` 挂在 `AppState` 上——`draft` 按路径匹配，只有当前选中的请求会
/// 用它覆盖插值后的请求。**不写回 collection.json**（方案 §8 第 4 条）。
///
/// 重排要点（方案 §3.5）：`method` 在第 0 行，整行完整 `url` 在第 1 行；
/// `name` 移出主表单；`headers` 是结构化 k/v 编辑（key、value 各自独立 `TextBuffer`），
/// 与 `body` 共同受 `[- body] [+ headers (n)]` 单选标签控制。

///|
/// 编辑焦点：请求行、URL 行、`[- body] [+ headers] [+ auth] [+ params]` 标签行、
/// headers / params / body(mode, text, file, form) / auth 字段。
#derive(Eq, Debug)
pub(all) enum EditField {
  /// 请求名称（标题行就地编辑，不占新行）
  Name
  Method
  Url
  Tab
  HeaderCheck
  HeaderKey
  HeaderValue
  HeaderDelete
  HeaderAdd
  BuiltinHeaders
  BuiltinItem
  ParamKey
  ParamValue
  ParamAdd
  BodyMode
  Body
  BodyTree
  BodyFile
  FormKey
  FormKind
  FormValue
  GraphQLQuery
  GraphQLVariables
  AuthType
  AuthField1
  AuthField2
  AuthIn
  /// WebSocket 发送输入行（多行文本，`Enter` 换行）
  WsMessage
  /// WebSocket 预设消息行（`Enter` 载入 / 末行 `[+ save as preset]` 存当前消息）
  WsPreset
  /// 单请求设置（req 页 settings 标签里直接编辑）
  SettingTimeout
  SettingConnectTimeout
  SettingMaxBody
  SettingVerifyTls
  SettingFollowRedirects
}

///|
/// 标签行 / 请求行 / k/v 字段的顺序（`Tab` / `Alt+←→` 用）。
pub fn edit_field_order() -> Array[EditField] {
  [Name, Tab, Method, Url, Body]
}

///|
/// 这个字段是不是下拉/切换选择（不是文本输入）。
pub fn EditField::is_select(self : EditField) -> Bool {
  match self {
    AuthType
    | AuthIn
    | BodyMode
    | FormKind
    | BuiltinHeaders
    | BuiltinItem
    | HeaderCheck
    | SettingVerifyTls
    | SettingFollowRedirects => true
    Tab
    | Name
    | Method
    | Url
    | HeaderKey
    | HeaderValue
    | HeaderDelete
    | HeaderAdd
    | ParamKey
    | ParamValue
    | ParamAdd
    | Body
    | BodyTree
    | BodyFile
    | FormKey
    | FormValue
    | GraphQLQuery
    | GraphQLVariables
    | AuthField1
    | AuthField2
    | WsMessage
    | WsPreset
    | SettingTimeout
    | SettingConnectTimeout
    | SettingMaxBody => false
  }
}

///|
/// 整数输入的单请求设置字段（只吃数字键）。
pub fn EditField::is_numeric_setting(self : EditField) -> Bool {
  match self {
    SettingTimeout | SettingConnectTimeout | SettingMaxBody => true
    _ => false
  }
}

///|
/// 布尔开关的单请求设置字段（`Space` / `Enter` / `←→` 切换）。
pub fn EditField::is_bool_setting(self : EditField) -> Bool {
  match self {
    SettingVerifyTls | SettingFollowRedirects => true
    _ => false
  }
}

///|
pub fn EditField::label(self : EditField) -> String {
  match self {
    Name => "name"
    Method => "method"
    Url => "url"
    Tab => "tab"
    HeaderCheck => "header_enabled"
    HeaderKey => "key"
    HeaderValue => "value"
    HeaderDelete => "header_delete"
    HeaderAdd => "header_add"
    BuiltinHeaders => "builtin_headers"
    BuiltinItem => "builtin_item"
    ParamKey => "param_key"
    ParamValue => "param_value"
    ParamAdd => "param_add"
    BodyMode => "body_mode"
    Body => "body"
    BodyTree => "body_tree"
    BodyFile => "file"
    FormKey => "form_key"
    FormKind => "form_kind"
    FormValue => "form_value"
    GraphQLQuery => "query"
    GraphQLVariables => "variables"
    AuthType => "auth"
    AuthField1 => "field1"
    AuthField2 => "field2"
    AuthIn => "in"
    WsMessage => "ws_message"
    WsPreset => "ws_preset"
    SettingTimeout => "timeout_ms"
    SettingConnectTimeout => "connect_timeout_ms"
    SettingMaxBody => "max_body_bytes"
    SettingVerifyTls => "verify_tls"
    SettingFollowRedirects => "follow_redirects"
  }
}

///|
/// 请求体模式的下拉候选。
pub fn body_mode_options() -> Array[String] {
  ["none", "raw", "json", "xml", "urlencoded", "formdata", "file", "graphql"]
}

///|
/// `formdata` 字段类型的选项。
pub fn form_kind_options() -> Array[String] {
  ["text", "file"]
}

///|
/// 请求方式的下拉候选（`←→` / `Space` 在这些里轮转）。
pub fn http_method_options() -> Array[String] {
  ["GET", "POST", "PUT", "PATCH", "DELETE", "HEAD", "OPTIONS"]
}

///|
/// 认证方式的下拉候选。
pub fn auth_type_options() -> Array[String] {
  ["none", "bearer", "basic", "apikey"]
}

///|
/// API Key 放置位置的下拉候选。
pub fn auth_in_options() -> Array[String] {
  ["header", "query"]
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
/// 光标前的子串（用于精确计算终端输入法物理光标列）。
pub fn TextBuffer::before_caret(self : TextBuffer) -> String {
  let buf = StringBuilder()
  let limit = clamp(self.caret, 0, self.chars.length())
  for i = 0; i < limit; i = i + 1 {
    buf.write_char(self.chars[i])
  }
  buf.to_string()
}

///|
pub fn TextBuffer::is_empty(self : TextBuffer) -> Bool {
  self.chars.is_empty()
}

///|
/// 整段替换缓冲内容（光标落到末尾）。
pub fn TextBuffer::set_text(self : TextBuffer, text : String) -> Unit {
  self.chars.clear()
  for ch in text {
    self.chars.push(ch)
  }
  self.caret = self.chars.length()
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
/// 删除光标之前的所有字符（`Ctrl+U`）。
pub fn TextBuffer::kill_to_start(self : TextBuffer) -> Unit {
  if self.caret <= 0 {
    return
  }
  let keep : Array[Char] = []
  for i = self.caret; i < self.chars.length(); i = i + 1 {
    keep.push(self.chars[i])
  }
  self.chars.clear()
  for ch in keep {
    self.chars.push(ch)
  }
  self.caret = 0
}

///|
/// 删除光标及之后的所有字符（`Ctrl+K`）。
pub fn TextBuffer::kill_to_end(self : TextBuffer) -> Unit {
  while self.chars.length() > self.caret {
    ignore(self.chars.pop())
  }
}

///|
fn is_url_word_sep(ch : Char) -> Bool {
  match ch {
    '/' | '?' | '&' | '=' | ':' | '.' | '-' | '_' | ' ' | '\t' | '\n' => true
    _ => false
  }
}

///|
/// 向前删除一个词/路径段（`Ctrl+W`）：先跳过光标前连续的分隔符，再删到上一个分隔符为止。
pub fn TextBuffer::delete_word_backward(self : TextBuffer) -> Unit {
  if self.caret <= 0 {
    return
  }
  let mut pos = self.caret
  while pos > 0 && is_url_word_sep(self.chars[pos - 1]) {
    pos = pos - 1
  }
  while pos > 0 && !is_url_word_sep(self.chars[pos - 1]) {
    pos = pos - 1
  }
  let removed = self.caret - pos
  for _i = 0; _i < removed; _i = _i + 1 {
    ignore(self.chars.remove(pos))
  }
  self.caret = pos
}

///|
/// 一条结构化 header：key 与 value 各自独立的编辑缓冲，切换标签或切到 body
/// 再回来都不丢内容。
#derive(Eq, Debug)
pub(all) struct HeaderRow {
  key : TextBuffer
  value : TextBuffer
  mut enabled : Bool
}

///|
pub fn HeaderRow::from_pair(
  key : String,
  value : String,
  enabled~ : Bool = true,
) -> HeaderRow {
  {
    key: TextBuffer::from_string(key),
    value: TextBuffer::from_string(value),
    enabled,
  }
}

///|
pub fn HeaderRow::snapshot(self : HeaderRow) -> String {
  let flag = if self.enabled { "1" } else { "0" }
  "\{flag}\t\{self.key.text()}\t\{self.value.text()}"
}

///|
/// 一条结构化表单行（`urlencoded` / `formdata` 共用，`kind` 区分 `text` / `file`）。
#derive(Eq, Debug)
pub(all) struct FormRow {
  key : TextBuffer
  value : TextBuffer
  mut kind : FormFieldKind
}

///|
pub fn FormRow::from_pair(
  key : String,
  value : String,
  kind~ : FormFieldKind = Text,
) -> FormRow {
  {
    key: TextBuffer::from_string(key),
    value: TextBuffer::from_string(value),
    kind,
  }
}

///|
pub fn FormRow::snapshot(self : FormRow) -> String {
  "\{self.kind.label()}\t\{self.key.text()}\t\{self.value.text()}"
}

///|
/// 编辑器状态：请求行三字段 + 单选内容标签 + 结构化 headers / params + body（多模式）+ auth，
/// 外加当前字段、当前行下标与正在编辑哪条请求（按稳定节点键回写）。
#derive(Eq, Debug)
pub(all) struct EditorState {
  /// 正在编辑的请求的稳定键 / 显示路径（草稿匹配用）
  path : String
  /// 原生请求 id；`None` = 非工作区请求（一次性入口导入的），只能存内存草稿
  id : String?
  /// 新建请求挂到哪个文件夹节点（`None` = 顶层）
  parent_id : String?
  /// `a` / `n` 新建出来的：保存时新建一条原生请求
  is_new : Bool
  /// `name` 保留给 `to_request_draft` 用（新建请求的名称从 URI 末段派生）
  name : TextBuffer
  /// 请求方法（Issue #92）：可键入任意方法名，光标可编辑；`verb()` 取归一化后的大写值
  verb_buf : TextBuffer
  /// 完整 URL（含协议或环境变量前缀，例如 `https://...` / `{{baseUrl}}/login`）
  url : TextBuffer
  /// 当前显示的内容标签（支持全部折叠：`None` 表示内容区收起）
  mut tab : RequestTab?
  /// 结构化 k/v 表；key/value 各自独立缓冲
  headers : Array[HeaderRow]
  /// 打开编辑器时已加载的自定义 header key（含禁用项，用于删除防复活）
  initial_header_keys : Array[String]
  /// 当前选中的 header 行下标
  mut header_index : Int32
  /// 是否展开显示内置请求头（默认隐藏）
  mut show_builtin_headers : Bool
  /// 当前选中的内置请求头行下标
  mut builtin_index : Int32
  /// 被禁用的内置请求头名称（小写）
  disabled_builtins : Array[String]
  /// 结构化 query 参数表（与 `url` 的 `?k=v` 双向同步）
  params : Array[HeaderRow]
  /// 当前选中的 param 行下标
  mut param_index : Int32
  /// 当前 body 模式
  mut body_mode : BodyMode
  /// 原始 `raw_language`（如 `json` / `xml`）；粘贴 curl 时会被改写
  mut body_raw_language : String?
  /// `raw` 模式多行文本缓冲（json/xml 文本回退时也用它）
  body : TextBuffer
  /// json/xml 模式的节点编辑器状态；`None` 表示文本回退 / 未初始化
  mut body_tree : BodyTreeState?
  /// json/xml 树解析失败 / 超限时的提示文案
  mut body_tree_error : String?
  /// `file` 模式本地文件路径缓冲
  body_file : TextBuffer
  /// `urlencoded` 模式 k/v 行
  urlencoded : Array[FormRow]
  /// `formdata` 模式表单行（支持 `text` / `file`）
  formdata : Array[FormRow]
  /// 当前选中的表单行下标
  mut form_index : Int32
  /// `graphql` 模式 query 多行文本
  graphql_query : TextBuffer
  /// `graphql` 模式 variables 多行文本（一段 JSON）
  graphql_variables : TextBuffer
  mut auth_type : AuthType
  auth_token : TextBuffer
  auth_username : TextBuffer
  auth_password : TextBuffer
  auth_key : TextBuffer
  auth_value : TextBuffer
  mut auth_in : String
  /// 是否显示 auth 敏感字段（默认隐藏；点 auth 类型行末尾的按钮切换）
  mut show_auth_secrets : Bool
  /// WebSocket 发送输入行（`ws://` 请求用，`{{var}}` 原样保留）
  ws_message : TextBuffer
  /// WebSocket 预设消息（编辑态里存下来的）
  ws_presets : Array[String]
  /// 单请求设置（req 页 settings 标签直接编辑）
  settings_timeout : TextBuffer
  settings_connect_timeout : TextBuffer
  settings_max_body : TextBuffer
  mut settings_verify_tls : Bool
  mut settings_follow_redirects : Bool
  /// 打开编辑器时的 workspace 默认限制（判断设置字段是否偏离默认值）
  settings_defaults : RequestLimits
  /// 打开编辑器时请求已有的显式覆盖（没改动的字段保持原覆盖或继续继承默认）
  mut original_request_settings : @collection.RequestSettings
  /// 当前选中的预设行下标；`== ws_presets.length()` 表示末行的 `[+ save as preset]`
  mut ws_preset_index : Int32
  mut active : EditField
  /// 请求方法下拉菜单是否展开
  mut method_menu_open : Bool
  /// 请求方法下拉菜单当前高亮下标
  mut method_menu_index : Int32
  /// auth 类型下拉菜单是否展开
  mut auth_menu_open : Bool
  /// auth 类型下拉菜单当前高亮下标
  mut auth_menu_index : Int32
  /// body 模式下拉菜单是否展开
  mut body_menu_open : Bool
  /// body 模式下拉菜单当前高亮下标
  mut body_menu_index : Int32
  /// 是否正处于第 2 层文本单元格输入态（`Esc` 先退回第 3 层结构化浏览）。
  mut cell_editing : Bool
  /// 打开编辑器那一刻的字段快照：`Esc` 时拿它判「有没有改过」，
  /// 没改过就只关掉、不做无意义的落盘（`is_new` 的新建请求永远算改过）。
  mut original : String
}

///|
/// 从插值后的请求建编辑器：headers / params / body(多模式) 各自独立缓冲。
pub fn EditorState::from_prepared(
  path : String,
  request : PreparedRequest,
  name~ : String = "",
  id~ : String? = None,
  parent_id~ : String? = None,
  is_new~ : Bool = false,
  initial_tab~ : RequestTab? = None,
  defaults~ : RequestLimits = RequestLimits::default(),
) -> EditorState {
  let effective_settings = defaults.with_request_settings(
    request.request_settings,
  )
  let headers : Array[HeaderRow] = []
  let initial_header_keys : Array[String] = []
  for item in request.custom_header_items() {
    headers.push(
      HeaderRow::from_pair(item.key, item.value, enabled=item.enabled),
    )
    if !initial_header_keys.contains(item.key) {
      initial_header_keys.push(item.key)
    }
  }
  let disabled_builtins = request.disabled_builtins.map(fn(s) { s.to_lower() })
  let raw_params = if request.query_params.is_empty() {
    parse_url_query_pairs(request.url)
  } else {
    request.query_params
  }
  let params : Array[HeaderRow] = []
  for (key, value) in raw_params {
    params.push(HeaderRow::from_pair(key, value))
  }
  let body_cfg = if request.body_config.mode == None &&
    request.body is Some(b) &&
    b != "" {
    { ..BodyConfig::none(), mode: Raw, raw: b, }
  } else {
    request.body_config
  }
  let urlencoded : Array[FormRow] = []
  for (k, v) in body_cfg.urlencoded {
    urlencoded.push(FormRow::from_pair(k, v))
  }
  let formdata : Array[FormRow] = []
  for f in body_cfg.formdata {
    formdata.push(FormRow::from_pair(f.key, f.value, kind=f.kind))
  }
  let auth = request.auth
  let tab = match initial_tab {
    Some(t) => Some(t)
    None =>
      if !body_cfg.is_empty() {
        Some(Body)
      } else if !headers.is_empty() {
        Some(Headers)
      } else if auth.auth_type != NoAuth {
        Some(Auth)
      } else if !params.is_empty() {
        Some(Params)
      } else {
        Some(Body)
      }
  }
  let active = match initial_tab {
    Some(Auth) =>
      if auth.auth_type == NoAuth {
        EditField::AuthType
      } else {
        AuthField1
      }
    Some(Settings) => SettingTimeout
    _ => Url
  }
  let editor = {
    path,
    id,
    parent_id,
    is_new,
    name: TextBuffer::from_string(name),
    verb_buf: TextBuffer::from_string(
      @collection.normalize_http_method(request.http_method),
    ),
    url: TextBuffer::from_string(request.url),
    tab,
    headers,
    initial_header_keys,
    header_index: 0,
    show_builtin_headers: false,
    builtin_index: 0,
    disabled_builtins,
    params,
    param_index: 0,
    body_mode: body_cfg.mode,
    body_raw_language: body_cfg.raw_language,
    body: TextBuffer::from_string(body_cfg.raw),
    body_tree: None,
    body_tree_error: None,
    body_file: TextBuffer::from_string(body_cfg.file_src),
    urlencoded,
    formdata,
    form_index: 0,
    graphql_query: TextBuffer::from_string(body_cfg.graphql_query),
    graphql_variables: TextBuffer::from_string(body_cfg.graphql_variables),
    auth_type: auth.auth_type,
    auth_token: TextBuffer::from_string(auth.token),
    auth_username: TextBuffer::from_string(auth.username),
    auth_password: TextBuffer::from_string(auth.password),
    auth_key: TextBuffer::from_string(auth.key),
    auth_value: TextBuffer::from_string(auth.value),
    auth_in: auth.in_location,
    show_auth_secrets: false,
    ws_message: TextBuffer::from_string(request.ws_message),
    ws_presets: request.ws_presets.copy(),
    settings_timeout: TextBuffer::from_string(
      effective_settings.timeout_ms.to_string(),
    ),
    settings_connect_timeout: TextBuffer::from_string(
      effective_settings.connect_timeout_ms.to_string(),
    ),
    settings_max_body: TextBuffer::from_string(
      effective_settings.max_body_bytes.to_string(),
    ),
    settings_verify_tls: effective_settings.verify_tls,
    settings_follow_redirects: effective_settings.follow_redirects,
    settings_defaults: defaults,
    original_request_settings: request.request_settings,
    ws_preset_index: 0,
    active,
    method_menu_open: false,
    method_menu_index: 0,
    auth_menu_open: false,
    auth_menu_index: 0,
    body_menu_open: false,
    body_menu_index: 0,
    cell_editing: false,
    original: "",
  }
  editor.init_body_tree_for_mode()
  editor.original = editor.snapshot()
  editor
}

///|
/// 新建请求时的空编辑器：方式 GET、URL 预填 `https://`，光标落在末尾。
/// 新请求直接挂到 `parent_id` 文件夹节点（`None` = 顶层），名称是不透明字符串。
pub fn EditorState::blank(
  parent_id~ : String? = None,
  name_prefix~ : String = "",
  defaults~ : RequestLimits = RequestLimits::default(),
) -> EditorState {
  // `name_prefix` 只为旧测试调用保留，不再作为目录语法解析
  ignore(name_prefix)
  let editor = {
    path: "",
    id: None,
    parent_id,
    is_new: true,
    name: TextBuffer::from_string(""),
    verb_buf: TextBuffer::from_string("GET"),
    url: TextBuffer::from_string("https://"),
    tab: Some(Body),
    headers: [],
    initial_header_keys: [],
    header_index: 0,
    show_builtin_headers: false,
    builtin_index: 0,
    disabled_builtins: [],
    params: [],
    param_index: 0,
    body_mode: None,
    body_raw_language: None,
    body: TextBuffer::from_string(""),
    body_tree: None,
    body_tree_error: None,
    body_file: TextBuffer::from_string(""),
    urlencoded: [],
    formdata: [],
    form_index: 0,
    graphql_query: TextBuffer::from_string(""),
    graphql_variables: TextBuffer::from_string(""),
    auth_type: NoAuth,
    auth_token: TextBuffer::from_string(""),
    auth_username: TextBuffer::from_string(""),
    auth_password: TextBuffer::from_string(""),
    auth_key: TextBuffer::from_string(""),
    auth_value: TextBuffer::from_string(""),
    auth_in: "header",
    show_auth_secrets: false,
    ws_message: TextBuffer::from_string(""),
    ws_presets: [],
    settings_timeout: TextBuffer::from_string(defaults.timeout_ms.to_string()),
    settings_connect_timeout: TextBuffer::from_string(
      defaults.connect_timeout_ms.to_string(),
    ),
    settings_max_body: TextBuffer::from_string(
      defaults.max_body_bytes.to_string(),
    ),
    settings_verify_tls: defaults.verify_tls,
    settings_follow_redirects: defaults.follow_redirects,
    settings_defaults: defaults,
    original_request_settings: @collection.RequestSettings::empty(),
    ws_preset_index: 0,
    active: Name,
    method_menu_open: false,
    method_menu_index: 0,
    auth_menu_open: false,
    auth_menu_index: 0,
    body_menu_open: false,
    body_menu_index: 0,
    cell_editing: false,
    original: "",
  }
  editor.original = editor.snapshot()
  editor
}

///|
/// 编辑器当前 body 配置。
pub fn EditorState::body_config(self : EditorState) -> BodyConfig {
  let urlencoded : Array[(String, String)] = []
  for row in self.urlencoded {
    let k = row.key.text().trim().to_owned()
    if k != "" {
      urlencoded.push((k, row.value.text()))
    }
  }
  let formdata : Array[FormField] = []
  for row in self.formdata {
    let k = row.key.text().trim().to_owned()
    if k != "" {
      formdata.push({ key: k, value: row.value.text(), kind: row.kind, })
    }
  }
  let raw_language = match self.body_mode {
    Json => Some("json")
    Xml => Some("xml")
    _ => self.body_raw_language
  }
  {
    mode: self.body_mode,
    raw: self.body.text(),
    raw_language,
    urlencoded,
    formdata,
    file_src: self.body_file.text().trim().to_owned(),
    graphql_query: self.graphql_query.text(),
    graphql_variables: self.graphql_variables.text(),
  }
}

///|
/// 编辑态 `body` 内容行 → `graphql` 的哪个文本框（点击落焦点用）。
/// 内容行 0 是模式徽标行，1 是 `query:` 标签，随后是 query 各行，再是
/// `variables:` 标签与 variables 各行。
pub fn EditorState::graphql_field_for_content_row(
  self : EditorState,
  content_row : Int32,
) -> EditField {
  let query_lines = buffer_line_count(self.graphql_query)
  if content_row <= 1 + query_lines {
    GraphQLQuery
  } else {
    GraphQLVariables
  }
}

///|
/// 切换 auth 敏感字段的显示/隐藏（不改变编辑内容，也不影响脏标记）。
pub fn EditorState::toggle_auth_secrets(self : EditorState) -> Unit {
  self.show_auth_secrets = !self.show_auth_secrets
}

///|
/// 编辑器当前认证配置。
pub fn EditorState::auth_config(self : EditorState) -> AuthConfig {
  {
    auth_type: self.auth_type,
    token: self.auth_token.text(),
    username: self.auth_username.text(),
    password: self.auth_password.text(),
    key: self.auth_key.text(),
    value: self.auth_value.text(),
    in_location: self.auth_in,
  }
}

///|
/// 编辑器当前内容的快照（判「改没改过」用）：所有字段拼成一段文本。
pub fn EditorState::snapshot(self : EditorState) -> String {
  let header_part = StringBuilder()
  for row in self.headers {
    header_part.write_string(row.snapshot())
    header_part.write_char('\n')
  }
  let param_part = StringBuilder()
  for row in self.params {
    param_part.write_string(row.snapshot())
    param_part.write_char('\n')
  }
  let urlencoded_part = StringBuilder()
  for row in self.urlencoded {
    urlencoded_part.write_string(row.snapshot())
    urlencoded_part.write_char('\n')
  }
  let formdata_part = StringBuilder()
  for row in self.formdata {
    formdata_part.write_string(row.snapshot())
    formdata_part.write_char('\n')
  }
  let auth = self.auth_config()
  let auth_part = "\{auth.auth_type.label()}\t\{auth.token}\t\{auth.username}\t\{auth.password}\t\{auth.key}\t\{auth.value}\t\{auth.in_location}"
  let raw_lang = self.body_raw_language.unwrap_or("")
  let ws_part = StringBuilder()
  for preset in self.ws_presets {
    ws_part.write_string(preset)
    ws_part.write_char('\u{1}')
  }
  let disabled_sorted = self.disabled_builtins.copy()
  disabled_sorted.sort()
  let disabled_part = disabled_sorted.join("\u{1}")
  let settings_part = "\{self.settings_timeout.text()}\t\{self.settings_connect_timeout.text()}\t\{self.settings_max_body.text()}\t\{self.settings_verify_tls}\t\{self.settings_follow_redirects}"
  "\{self.name.text()}\n\{self.verb_buf.text()}\n\{self.url.text()}\n\{header_part.to_string()}\{param_part.to_string()}\{auth_part}\n\{self.body_mode.label()}\n\{raw_lang}\n\{self.body.text()}\n\{self.body_file.text()}\n\{urlencoded_part.to_string()}\{formdata_part.to_string()}\{self.graphql_query.text()}\t\{self.graphql_variables.text()}\n\{self.ws_message.text()}\n\{ws_part.to_string()}\n\{disabled_part}\n\{settings_part}"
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
    Method => self.verb()
    AuthType => self.auth_type.label()
    AuthIn => self.auth_in
    BodyMode => self.body_mode.label()
    FormKind => {
      let rows = self.active_form_rows()
      if self.form_index >= 0 && self.form_index < rows.length() {
        rows[self.form_index].kind.label()
      } else {
        "text"
      }
    }
    BuiltinHeaders => if self.show_builtin_headers { "shown" } else { "hidden" }
    BuiltinItem => {
      let builtin = self.builtin_headers()
      if self.builtin_index >= 0 && self.builtin_index < builtin.length() {
        if builtin[self.builtin_index].enabled {
          "enabled"
        } else {
          "disabled"
        }
      } else {
        ""
      }
    }
    HeaderCheck =>
      if self.header_index >= 0 && self.header_index < self.headers.length() {
        if self.headers[self.header_index].enabled {
          "enabled"
        } else {
          "disabled"
        }
      } else {
        ""
      }
    _ => ""
  }
}

///|
/// 切换当前选中的内置请求头启用/禁用状态。
pub fn EditorState::toggle_current_builtin(self : EditorState) -> Unit {
  let builtin = self.builtin_headers()
  if self.builtin_index < 0 || self.builtin_index >= builtin.length() {
    return
  }
  self.toggle_builtin_by_name(builtin[self.builtin_index].key)
}

///|
/// 按名称切换内置请求头启用/禁用状态（大小写不敏感）。
pub fn EditorState::toggle_builtin_by_name(
  self : EditorState,
  name : String,
) -> Unit {
  let lower = name.trim().to_lower().to_owned()
  if lower == "" {
    return
  }
  let mut found : Int32 = -1
  for i, item in self.disabled_builtins {
    if item == lower {
      found = i
      break
    }
  }
  if found >= 0 {
    ignore(self.disabled_builtins.remove(found))
  } else {
    self.disabled_builtins.push(lower)
  }
}

///|
/// 切换当前选中的自定义请求头启用/禁用状态。
pub fn EditorState::toggle_current_header_enabled(self : EditorState) -> Unit {
  if self.header_index >= 0 && self.header_index < self.headers.length() {
    self.headers[self.header_index].enabled = !self.headers[self.header_index].enabled
  }
}

///|
/// 下一个候选（`→` / `Space`）：只对下拉/切换字段有意义。
pub fn EditorState::cycle_next(self : EditorState) -> Unit {
  match self.active {
    Method => self.cycle_method(1)
    SettingVerifyTls => self.settings_verify_tls = !self.settings_verify_tls
    SettingFollowRedirects =>
      self.settings_follow_redirects = !self.settings_follow_redirects
    AuthType =>
      self.auth_type = AuthType::from_label(
        cycle_option(auth_type_options(), self.auth_type.label(), 1),
      )
    AuthIn => self.auth_in = cycle_option(auth_in_options(), self.auth_in, 1)
    BodyMode => {
      let next = BodyMode::from_label(
        cycle_option(body_mode_options(), self.body_mode.label(), 1),
      )
      self.switch_body_mode(next)
    }
    FormKind =>
      if self.body_mode == FormData &&
        self.form_index >= 0 &&
        self.form_index < self.formdata.length() {
        self.formdata[self.form_index].kind = self.formdata[self.form_index].kind.toggle()
      }
    BuiltinHeaders => self.show_builtin_headers = !self.show_builtin_headers
    BuiltinItem => self.toggle_current_builtin()
    HeaderCheck => self.toggle_current_header_enabled()
    _ => ()
  }
}

///|
/// 上一个候选（`←`）：只对下拉/切换字段有意义。
pub fn EditorState::cycle_prev(self : EditorState) -> Unit {
  match self.active {
    Method => self.cycle_method(-1)
    SettingVerifyTls => self.settings_verify_tls = !self.settings_verify_tls
    SettingFollowRedirects =>
      self.settings_follow_redirects = !self.settings_follow_redirects
    AuthType =>
      self.auth_type = AuthType::from_label(
        cycle_option(auth_type_options(), self.auth_type.label(), -1),
      )
    AuthIn => self.auth_in = cycle_option(auth_in_options(), self.auth_in, -1)
    BodyMode => {
      let next = BodyMode::from_label(
        cycle_option(body_mode_options(), self.body_mode.label(), -1),
      )
      self.switch_body_mode(next)
    }
    FormKind =>
      if self.body_mode == FormData &&
        self.form_index >= 0 &&
        self.form_index < self.formdata.length() {
        self.formdata[self.form_index].kind = self.formdata[self.form_index].kind.toggle()
      }
    BuiltinHeaders => self.show_builtin_headers = !self.show_builtin_headers
    BuiltinItem => self.toggle_current_builtin()
    HeaderCheck => self.toggle_current_header_enabled()
    _ => ()
  }
}

///|
/// 请求方法归一化后的大写值（空串按 `GET` 兜底，与 collection 默认一致）。
pub fn EditorState::verb(self : EditorState) -> String {
  let raw = self.verb_buf.text().trim().to_owned()
  if raw == "" {
    "GET"
  } else {
    raw.to_upper()
  }
}

///|
/// 请求方法校验错误文案；空串（回退 `GET`）与合法值都给 `None`。
pub fn EditorState::verb_error(self : EditorState) -> String? {
  let raw = self.verb_buf.text().trim().to_owned()
  if raw == "" {
    return None
  }
  if @collection.is_valid_http_method(raw) {
    return None
  }
  Some(
    "invalid method: \{raw}（只能 tchar 字符且 ≤\{@collection.max_http_method_len()} 位）",
  )
}

///|
/// 清空请求方法，方便直接键入自定义方法名（`Ctrl+U`）。
pub fn EditorState::clear_verb(self : EditorState) -> Unit {
  self.verb_buf.set_text("")
}

///|
/// 删除请求方法里光标前一个字符（`Backspace`）。
pub fn EditorState::backspace_verb(self : EditorState) -> Unit {
  self.verb_buf.backspace()
}

///|
/// 向请求方法插入一个字符：只收 RFC 7230 tchar（空间 / 控制符丢弃），小写自动转大写，
/// 超过 32 位上限丢弃。
pub fn EditorState::append_verb_char(self : EditorState, ch : Char) -> Bool {
  if !@collection.is_http_method_tchar(ch) {
    return false
  }
  if self.verb_buf.length() >= @collection.max_http_method_len() {
    return false
  }
  let upper = if ch >= 'a' && ch <= 'z' {
    (ch.to_int() - 32).unsafe_to_char()
  } else {
    ch
  }
  self.verb_buf.insert(upper)
  true
}

///|
/// 整段替换请求方法（curl 导入 / draft 回填用）：只保留合法 tchar，转大写，截到 32 位。
pub fn EditorState::set_verb_text(self : EditorState, text : String) -> Unit {
  self.verb_buf.set_text("")
  self.insert_verb_text(text)
}

///|
/// 在光标处插入一段文本（粘贴用）：只收合法 tchar（空格 / 控制符 / 换行丢弃），
/// 小写转大写，总长截到 32 位。
pub fn EditorState::insert_verb_text(self : EditorState, text : String) -> Unit {
  for ch in text {
    ignore(self.append_verb_char(ch))
  }
}

///|
/// `←→` 在方法字段上：在 7 项标准方法里找当前值的下标轮转；
/// 当前是自定义方法（不在候选里）时**保持原值不动**，绝不回退成 `GET`。
fn EditorState::cycle_method(self : EditorState, delta : Int32) -> Unit {
  let options = http_method_options()
  let current = self.verb()
  let mut found : Int32 = -1
  for i, option in options {
    if option == current {
      found = i
      break
    }
  }
  if found < 0 {
    return
  }
  let n = options.length()
  self.verb_buf.set_text(options[((found + delta) % n + n) % n])
}

///|
/// 展开请求方法下拉菜单：高亮当前选中的标准方法；当前是自定义方法时
/// 索引给 -1（菜单里无高亮，回车不动作，也不改值）。
pub fn EditorState::open_method_menu(self : EditorState) -> Unit {
  let options = http_method_options()
  let current = self.verb()
  let mut idx : Int32 = -1
  for i, option in options {
    if option == current {
      idx = i
      break
    }
  }
  self.method_menu_index = idx
  self.method_menu_open = true
}

///|
/// 收起请求方法下拉菜单。
pub fn EditorState::close_method_menu(self : EditorState) -> Unit {
  self.method_menu_open = false
}

///|
/// 切换请求方法下拉菜单的展开/收起。
pub fn EditorState::toggle_method_menu(self : EditorState) -> Unit {
  if self.method_menu_open {
    self.close_method_menu()
  } else {
    self.open_method_menu()
  }
}

///|
/// 在请求方法下拉菜单中上下移动高亮项（循环）；菜单无高亮时从首 / 末项起。
pub fn EditorState::move_method_menu(self : EditorState, delta : Int32) -> Unit {
  let n = http_method_options().length()
  if n == 0 {
    return
  }
  if self.method_menu_index < 0 || self.method_menu_index >= n {
    self.method_menu_index = if delta >= 0 { 0 } else { n - 1 }
    return
  }
  self.method_menu_index = ((self.method_menu_index + delta) % n + n) % n
}

///|
/// 选中请求方法下拉菜单中的第 `index` 项，收起菜单并把焦点移到 URL；
/// 下标越界（自定义方法开着菜单直接回车）时**不动方法值**。
pub fn EditorState::select_method_index(
  self : EditorState,
  index : Int32,
) -> Unit {
  let options = http_method_options()
  if index >= 0 && index < options.length() {
    self.verb_buf.set_text(options[index])
  }
  self.method_menu_open = false
  self.active = Url
}

///|
/// 展开 auth 类型下拉菜单，高亮当前选中的类型。
pub fn EditorState::open_auth_menu(self : EditorState) -> Unit {
  let options = auth_type_options()
  let current = self.auth_type.label()
  let mut idx : Int32 = 0
  for i, option in options {
    if option == current {
      idx = i
      break
    }
  }
  self.auth_menu_index = idx
  self.auth_menu_open = true
}

///|
/// 收起 auth 类型下拉菜单。
pub fn EditorState::close_auth_menu(self : EditorState) -> Unit {
  self.auth_menu_open = false
}

///|
/// 切换 auth 类型下拉菜单的展开/收起。
pub fn EditorState::toggle_auth_menu(self : EditorState) -> Unit {
  if self.auth_menu_open {
    self.close_auth_menu()
  } else {
    self.open_auth_menu()
  }
}

///|
/// 在 auth 类型下拉菜单中上下移动高亮项（循环）。
pub fn EditorState::move_auth_menu(self : EditorState, delta : Int32) -> Unit {
  let n = auth_type_options().length()
  if n == 0 {
    return
  }
  self.auth_menu_index = ((self.auth_menu_index + delta) % n + n) % n
}

///|
/// 选中 auth 类型下拉菜单中的第 `index` 项，收起菜单；非 `none` 时焦点进首个参数输入框。
pub fn EditorState::select_auth_index(
  self : EditorState,
  index : Int32,
) -> Unit {
  let options = auth_type_options()
  if index >= 0 && index < options.length() {
    self.auth_type = AuthType::from_label(options[index])
  }
  self.auth_menu_open = false
  if self.auth_type != NoAuth {
    self.active = AuthField1
  }
}

///|
/// 展开 body 模式下拉菜单，高亮当前选中的模式。
pub fn EditorState::open_body_menu(self : EditorState) -> Unit {
  let options = body_mode_options()
  let current = self.body_mode.label()
  let mut idx : Int32 = 0
  for i, option in options {
    if option == current {
      idx = i
      break
    }
  }
  self.body_menu_index = idx
  self.body_menu_open = true
}

///|
pub fn EditorState::close_body_menu(self : EditorState) -> Unit {
  self.body_menu_open = false
}

///|
pub fn EditorState::toggle_body_menu(self : EditorState) -> Unit {
  if self.body_menu_open {
    self.close_body_menu()
  } else {
    self.open_body_menu()
  }
}

///|
pub fn EditorState::move_body_menu(self : EditorState, delta : Int32) -> Unit {
  let n = body_mode_options().length()
  if n == 0 {
    return
  }
  self.body_menu_index = ((self.body_menu_index + delta) % n + n) % n
}

///|
/// 选中 body 模式下拉菜单中的第 `index` 项，收起菜单；非 `none` 时焦点进对应内容区。
pub fn EditorState::select_body_index(
  self : EditorState,
  index : Int32,
) -> Unit {
  let options = body_mode_options()
  if index >= 0 && index < options.length() {
    let next = BodyMode::from_label(options[index])
    self.switch_body_mode(next)
  }
  self.body_menu_open = false
  match self.body_mode {
    None => ()
    Raw => self.active = Body
    Json | Xml => self.active = self.body_content_field()
    GraphQL => self.active = GraphQLQuery
    File => self.active = BodyFile
    UrlEncoded | FormData =>
      if self.active_form_rows().is_empty() {
        self.add_form_row()
      } else {
        self.form_index = clamp(
          self.form_index,
          0,
          self.active_form_rows().length() - 1,
        )
        self.active = FormKey
      }
  }
}

///|
/// 当前模式对应的表单行列表（`urlencoded` 或 `formdata`）。
pub fn EditorState::active_form_rows(self : EditorState) -> Array[FormRow] {
  match self.body_mode {
    UrlEncoded => self.urlencoded
    FormData => self.formdata
    _ => []
  }
}

///|
/// 当前聚焦字段是不是 `file` / `formdata [file]` 路径格（可打开文件选择器浮层）。
pub fn EditorState::can_pick_file(self : EditorState) -> Bool {
  match self.active {
    BodyFile => true
    FormValue =>
      self.body_mode == FormData &&
      self.form_index >= 0 &&
      self.form_index < self.formdata.length() &&
      self.formdata[self.form_index].kind == File
    _ => false
  }
}

///|
/// 取某个文本字段的缓冲。下拉字段与标签行没有文本缓冲，给一个空缓冲兜底。
pub fn EditorState::buffer(self : EditorState, field : EditField) -> TextBuffer {
  match field {
    Method => self.verb_buf
    Tab
    | AuthType
    | AuthIn
    | BodyMode
    | FormKind
    | BuiltinHeaders
    | BuiltinItem
    | HeaderCheck
    | HeaderDelete
    | HeaderAdd
    | ParamAdd
    | SettingVerifyTls
    | SettingFollowRedirects => TextBuffer::from_string("")
    Name => self.name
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
    ParamKey =>
      if self.param_index >= 0 && self.param_index < self.params.length() {
        self.params[self.param_index].key
      } else {
        TextBuffer::from_string("")
      }
    ParamValue =>
      if self.param_index >= 0 && self.param_index < self.params.length() {
        self.params[self.param_index].value
      } else {
        TextBuffer::from_string("")
      }
    Body => self.body
    GraphQLQuery => self.graphql_query
    GraphQLVariables => self.graphql_variables
    BodyTree =>
      match self.tree_editing_buffer() {
        Some(buf) => buf
        None => TextBuffer::from_string("")
      }
    BodyFile => self.body_file
    FormKey => {
      let rows = self.active_form_rows()
      if self.form_index >= 0 && self.form_index < rows.length() {
        rows[self.form_index].key
      } else {
        TextBuffer::from_string("")
      }
    }
    FormValue => {
      let rows = self.active_form_rows()
      if self.form_index >= 0 && self.form_index < rows.length() {
        rows[self.form_index].value
      } else {
        TextBuffer::from_string("")
      }
    }
    AuthField1 =>
      match self.auth_type {
        Bearer => self.auth_token
        Basic => self.auth_username
        ApiKey => self.auth_key
        NoAuth => TextBuffer::from_string("")
      }
    AuthField2 =>
      match self.auth_type {
        Basic => self.auth_password
        ApiKey => self.auth_value
        NoAuth | Bearer => TextBuffer::from_string("")
      }
    WsMessage => self.ws_message
    WsPreset => TextBuffer::from_string("")
    SettingTimeout => self.settings_timeout
    SettingConnectTimeout => self.settings_connect_timeout
    SettingMaxBody => self.settings_max_body
  }
}

///|
/// 当前焦点是否是一个文本输入单元格。
pub fn EditorState::is_text_cell(self : EditorState) -> Bool {
  match self.active {
    Name
    | Url
    | HeaderKey
    | HeaderValue
    | ParamKey
    | ParamValue
    | Body
    | BodyFile
    | FormKey
    | FormValue
    | AuthField1
    | AuthField2
    | GraphQLQuery
    | GraphQLVariables
    | WsMessage
    | SettingTimeout
    | SettingConnectTimeout
    | SettingMaxBody => true
    BodyTree =>
      match self.body_tree {
        Some(tree) => tree.editing is Some(_)
        None => false
      }
    _ => false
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
  self.url.text().trim().to_owned()
}

///|
/// 快速切换 URL 协议前缀（供命令面板 `Toggle http/https` 调用）：`https://` ↔ `http://`；
/// 没有协议前缀时补上 `https://`，并同步调整光标位置。
pub fn EditorState::toggle_url_scheme(self : EditorState) -> Unit {
  let raw = self.url.text()
  let old_caret = self.url.caret
  let (next_url, delta) = if raw.has_prefix("https://") {
    ("http://" + raw[8:].to_owned(), -1)
  } else if raw.has_prefix("http://") {
    ("https://" + raw[7:].to_owned(), 1)
  } else {
    ("https://" + raw, 8)
  }
  self.url.chars.clear()
  for ch in next_url {
    self.url.chars.push(ch)
  }
  self.url.caret = clamp(old_caret + delta, 0, self.url.chars.length())
}

///|
/// 把编辑态各字段换成一段 curl 命令解析出来的内容（编辑态粘贴 curl 用）。
///
/// 只认第一条命令（粘贴进单条请求的编辑器）；解析失败返回 `false`，
/// 调用方退回普通的文本粘贴。`{{var}}` 原样保留，query 拆进 `params`。
pub fn EditorState::apply_curl(self : EditorState, text : String) -> Bool {
  let collection = @curl.import_curl(text[:]) catch { _ => return false }
  let items = collection.request_items()
  if items.is_empty() {
    return false
  }
  guard items[0].request is Some(request) else { return false }
  let (url, _) = merge_url_and_query(request.url.to_string(), request.url.query)
  self.verb_buf.set_text(@collection.normalize_http_method(request.http_method))
  self.url.set_text(url)
  self.sync_params_from_url()
  self.headers.clear()
  for header in request.headers {
    if !header.disabled {
      self.headers.push(HeaderRow::from_pair(header.key, header.value))
    }
  }
  self.header_index = 0
  let body_cfg = BodyConfig::from_collection(request.body)
  self.body_tree = None
  self.body_tree_error = None
  self.body_mode = body_cfg.mode
  self.body_raw_language = body_cfg.raw_language
  self.body.set_text(body_cfg.raw)
  match body_cfg.mode {
    Json | Xml => self.init_body_tree_for_mode()
    _ => ()
  }
  self.body_file.set_text(body_cfg.file_src)
  self.graphql_query.set_text(body_cfg.graphql_query)
  self.graphql_variables.set_text(body_cfg.graphql_variables)
  self.urlencoded.clear()
  for (k, v) in body_cfg.urlencoded {
    self.urlencoded.push(FormRow::from_pair(k, v))
  }
  self.formdata.clear()
  for field in body_cfg.formdata {
    self.formdata.push(
      FormRow::from_pair(field.key, field.value, kind=field.kind),
    )
  }
  self.form_index = 0
  let auth = AuthConfig::from_collection(request.auth)
  self.auth_type = auth.auth_type
  self.auth_token.set_text(auth.token)
  self.auth_username.set_text(auth.username)
  self.auth_password.set_text(auth.password)
  self.auth_key.set_text(auth.key)
  self.auth_value.set_text(auth.value)
  self.auth_in = auth.in_location
  // 标签落到有内容的那一格（与 `from_prepared` 同口径）
  self.tab = Some(
    if !body_cfg.is_empty() {
      Body
    } else if !self.headers.is_empty() {
      Headers
    } else if self.auth_type != NoAuth {
      Auth
    } else if !self.params.is_empty() {
      Params
    } else {
      Body
    },
  )
  true
}

///|
/// 兜底：终端没开 bracketed paste 时，粘贴的 curl 会被逐字符打进 URL 框
/// （还会叠在 `blank()` 预填的 `https://` 后面）。提交前再认一次，
/// 是 curl 命令就地转成表单字段。返回是否转过。
pub fn EditorState::absorb_curl_in_url(self : EditorState) -> Bool {
  let trimmed = self.url.text().trim().to_owned()
  let candidate = if trimmed.has_prefix("https://") {
    trimmed[8:].to_owned()
  } else if trimmed.has_prefix("http://") {
    trimmed[7:].to_owned()
  } else {
    trimmed
  }
  if !@curl.looks_like_curl(candidate[:]) {
    return false
  }
  self.apply_curl(candidate)
}

///|
/// 展开指定的内容标签（`Some(tab)`）。
pub fn EditorState::set_tab(self : EditorState, tab : RequestTab) -> Unit {
  self.tab = Some(tab)
  if tab == Headers && self.headers.is_empty() {
    self.add_header()
  }
}

///|
/// 切换指定内容标签：已展开则折叠为 `None`，未展开则展开它。
pub fn EditorState::toggle_tab(self : EditorState, tab : RequestTab) -> Unit {
  if self.tab == Some(tab) {
    self.tab = None
    match self.active {
      Method | Url | Tab => ()
      _ => self.active = Tab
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
  self.active = HeaderKey
  self.cell_editing = true
}

///|
/// 删除指定下标的 header 行（供 `Ctrl+D` 与 `[-]` 按钮共用）。
pub fn EditorState::remove_header_at(self : EditorState, index : Int32) -> Unit {
  if index < 0 || index >= self.headers.length() {
    return
  }
  ignore(self.headers.remove(index))
  self.header_index = clamp(index, 0, self.headers.length() - 1)
  if self.headers.is_empty() {
    self.active = Tab
  } else if self.active == HeaderDelete {
    self.active = HeaderKey
  }
}

///|
/// 删除当前 header 行（`Ctrl+D`；空行不落盘）。
pub fn EditorState::remove_current_header(self : EditorState) -> Unit {
  self.remove_header_at(self.header_index)
}

///|
/// 根据 URL 的 `?query` 同步更新 `params` 列表。
pub fn EditorState::sync_params_from_url(self : EditorState) -> Unit {
  let pairs = parse_url_query_pairs(self.url.text())
  self.params.clear()
  for (k, v) in pairs {
    self.params.push(HeaderRow::from_pair(k, v))
  }
  self.param_index = clamp(
    self.param_index,
    0,
    max(self.params.length() - 1, 0),
  )
}

///|
/// 根据 `params` 列表同步更新顶部 `url` 中的 `?query` 部分。
pub fn EditorState::sync_url_from_params(self : EditorState) -> Unit {
  let next_url = replace_url_query_pairs(self.url.text(), self.param_pairs())
  self.url.chars.clear()
  for ch in next_url {
    self.url.chars.push(ch)
  }
  self.url.caret = clamp(self.url.caret, 0, self.url.chars.length())
}

///|
/// 当前 WS 发送输入行的内容（`ws://` 请求才有意义）。
pub fn EditorState::ws_message_text(self : EditorState) -> String {
  self.ws_message.text()
}

///|
/// 把当前发送输入行的内容存成一条预设消息（已存在相同内容就不重复加）。
/// 存完把选中行落到新加的那条上。
pub fn EditorState::save_ws_preset(self : EditorState) -> Unit {
  let text = self.ws_message.text()
  for i, preset in self.ws_presets {
    if preset == text {
      self.ws_preset_index = i
      return
    }
  }
  self.ws_presets.push(text)
  self.ws_preset_index = self.ws_presets.length() - 1
}

///|
/// 删除当前选中的预设消息（末行 `[+ save as preset]` 不是预设，删不了）。
pub fn EditorState::remove_current_ws_preset(self : EditorState) -> Unit {
  guard self.ws_preset_index >= 0 &&
    self.ws_preset_index < self.ws_presets.length() else {
    return
  }
  ignore(self.ws_presets.remove(self.ws_preset_index))
  self.ws_preset_index = clamp(
    self.ws_preset_index,
    0,
    self.ws_presets.length(),
  )
}

///|
/// 把选中的预设消息载入发送输入行（光标落到末尾）。
pub fn EditorState::load_current_ws_preset(self : EditorState) -> Bool {
  guard self.ws_preset_index >= 0 &&
    self.ws_preset_index < self.ws_presets.length() else {
    return false
  }
  self.ws_message.set_text(self.ws_presets[self.ws_preset_index])
  true
}

///|
/// 预设消息列表的选中行数（含末行 `[+ save as preset]`）。
pub fn EditorState::ws_preset_row_count(self : EditorState) -> Int32 {
  self.ws_presets.length() + 1
}

///|
/// 新增一条空 query 参数行并聚焦其 key 格。
pub fn EditorState::add_param(self : EditorState) -> Unit {
  self.params.push(HeaderRow::from_pair("", ""))
  self.param_index = self.params.length() - 1
  self.active = ParamKey
  self.cell_editing = true
}

///|
/// 删除当前 query 参数行（`Ctrl+D`）并同步 URL。
pub fn EditorState::remove_current_param(self : EditorState) -> Unit {
  if self.param_index < 0 || self.param_index >= self.params.length() {
    return
  }
  ignore(self.params.remove(self.param_index))
  self.param_index = clamp(self.param_index, 0, self.params.length() - 1)
  self.sync_url_from_params()
  if self.params.is_empty() {
    self.active = Tab
  }
}

///|
/// 新增一条表单项（`urlencoded` 或 `formdata`）并聚焦 key 格。
pub fn EditorState::add_form_row(self : EditorState) -> Unit {
  match self.body_mode {
    UrlEncoded => {
      self.urlencoded.push(FormRow::from_pair("", ""))
      self.form_index = self.urlencoded.length() - 1
      self.active = FormKey
      self.cell_editing = true
    }
    FormData => {
      self.formdata.push(FormRow::from_pair("", ""))
      self.form_index = self.formdata.length() - 1
      self.active = FormKey
      self.cell_editing = true
    }
    _ => ()
  }
}

///|
/// 删除当前表单项（`Ctrl+D`）。
pub fn EditorState::remove_current_form_row(self : EditorState) -> Unit {
  let rows = self.active_form_rows()
  if self.form_index < 0 || self.form_index >= rows.length() {
    return
  }
  ignore(rows.remove(self.form_index))
  self.form_index = clamp(self.form_index, 0, rows.length() - 1)
  if rows.is_empty() {
    self.active = BodyMode
  }
}

///|
/// 在当前结构化表格（Headers / Params / urlencoded / formdata）末尾新增一行并聚焦，
/// 供 `Ctrl+N` 等直接新增快捷键使用。
pub fn EditorState::add_current_table_row(self : EditorState) -> Unit {
  match self.tab {
    Some(Headers) => self.add_header()
    Some(Params) => self.add_param()
    Some(Body) =>
      match self.body_mode {
        UrlEncoded | FormData => self.add_form_row()
        _ => ()
      }
    _ => ()
  }
}

///|
/// 结构化 k/v 行内左右切格（`←→`，非单元格编辑态）：Headers 在勾选框 / key / value /
/// 删除按钮之间移动，Params 在 key / value 之间移动，urlencoded / formdata 在
/// key / (kind) / value 之间移动。返回是否已处理。
pub fn EditorState::move_row_side(self : EditorState, delta : Int32) -> Bool {
  match self.active {
    HeaderCheck => {
      if delta > 0 {
        self.active = HeaderKey
      }
      true
    }
    HeaderKey => {
      if delta < 0 {
        self.active = HeaderCheck
      } else {
        self.active = HeaderValue
      }
      true
    }
    HeaderValue => {
      if delta < 0 {
        self.active = HeaderKey
      } else {
        self.active = HeaderDelete
      }
      true
    }
    HeaderDelete => {
      if delta < 0 {
        self.active = HeaderValue
      }
      true
    }
    ParamKey => {
      if delta > 0 {
        self.active = ParamValue
      }
      true
    }
    ParamValue => {
      if delta < 0 {
        self.active = ParamKey
      }
      true
    }
    FormKey => {
      if delta > 0 {
        self.active = if self.body_mode == FormData {
          FormKind
        } else {
          FormValue
        }
      }
      true
    }
    FormKind => {
      if delta < 0 {
        self.active = FormKey
      } else {
        self.active = FormValue
      }
      true
    }
    FormValue => {
      if delta < 0 {
        self.active = if self.body_mode == FormData {
          FormKind
        } else {
          FormKey
        }
      }
      true
    }
    _ => false
  }
}

///|
/// 在同一个 header 行内 key ↔ value 切换（`Tab` / `Alt+←→`）。
pub fn EditorState::toggle_header_side(self : EditorState) -> Unit {
  if self.headers.is_empty() {
    return
  }
  self.header_index = clamp(self.header_index, 0, self.headers.length() - 1)
  self.active = if self.active == HeaderKey { HeaderValue } else { HeaderKey }
}

///|
/// 下一个字段（Tab / Alt+→）：顺序为
/// `Tab → Name → Method → Url`，Url 之后按当前标签进入内容区。
pub fn EditorState::next_field(self : EditorState) -> Unit {
  self.cell_editing = false
  match self.active {
    Tab => self.active = Name
    Name => self.active = Method
    Method => self.active = Url
    Url =>
      match self.tab {
        Some(Headers) =>
          if self.builtin_header_count() > 0 {
            self.active = BuiltinHeaders
          } else if self.headers.is_empty() {
            self.add_header()
          } else {
            self.active = HeaderKey
          }
        Some(Params) =>
          if self.params.is_empty() {
            self.add_param()
          } else {
            self.active = ParamKey
          }
        Some(Body) => self.active = BodyMode
        Some(Auth) => self.active = AuthType
        Some(Ws) => self.active = WsMessage
        Some(Settings) => self.active = SettingTimeout
        Some(Curl) | None => self.active = Tab
      }
    HeaderCheck => self.active = HeaderKey
    HeaderKey => self.active = HeaderValue
    HeaderValue => self.active = HeaderDelete
    HeaderDelete => self.active = HeaderAdd
    HeaderAdd => self.active = Tab
    BuiltinHeaders => {
      let builtin = self.builtin_headers()
      if self.show_builtin_headers && !builtin.is_empty() {
        self.builtin_index = clamp(self.builtin_index, 0, builtin.length() - 1)
        self.active = BuiltinItem
      } else if self.headers.is_empty() {
        self.active = HeaderAdd
      } else {
        self.active = HeaderKey
      }
    }
    BuiltinItem =>
      if self.headers.is_empty() {
        self.active = HeaderAdd
      } else {
        self.active = HeaderKey
      }
    ParamKey => self.active = ParamValue
    ParamValue => self.active = ParamAdd
    ParamAdd => self.active = Tab
    BodyMode =>
      match self.body_mode {
        None => self.active = Tab
        Raw => self.active = Body
        Json | Xml => self.active = self.body_content_field()
        GraphQL => self.active = GraphQLQuery
        File => self.active = BodyFile
        UrlEncoded | FormData =>
          if self.active_form_rows().is_empty() {
            self.add_form_row()
          } else {
            self.form_index = clamp(
              self.form_index,
              0,
              self.active_form_rows().length() - 1,
            )
            self.active = FormKey
          }
      }
    GraphQLQuery => self.active = GraphQLVariables
    GraphQLVariables => self.active = Tab
    FormKey =>
      if self.body_mode == FormData {
        self.active = FormKind
      } else {
        self.active = FormValue
      }
    FormKind => self.active = FormValue
    AuthType =>
      match self.auth_type {
        NoAuth => self.active = Tab
        Bearer | Basic | ApiKey => self.active = AuthField1
      }
    AuthField1 =>
      match self.auth_type {
        Basic | ApiKey => self.active = AuthField2
        NoAuth | Bearer => self.active = Tab
      }
    AuthField2 =>
      match self.auth_type {
        ApiKey => self.active = AuthIn
        NoAuth | Bearer | Basic => self.active = Tab
      }
    WsMessage => self.active = WsPreset
    SettingTimeout => self.active = SettingConnectTimeout
    SettingConnectTimeout => self.active = SettingMaxBody
    SettingMaxBody => self.active = SettingVerifyTls
    SettingVerifyTls => self.active = SettingFollowRedirects
    SettingFollowRedirects => self.active = Tab
    AuthIn | Body | BodyTree | BodyFile | FormValue | WsPreset =>
      self.active = Tab
  }
}

///|
/// 上一个字段（Shift+Tab / Alt+←）。
pub fn EditorState::prev_field(self : EditorState) -> Unit {
  self.cell_editing = false
  match self.active {
    Tab =>
      match self.tab {
        Some(Body) =>
          match self.body_mode {
            None => self.active = BodyMode
            Raw => self.active = Body
            Json | Xml => self.active = self.body_content_field()
            GraphQL => self.active = GraphQLVariables
            File => self.active = BodyFile
            UrlEncoded | FormData =>
              if self.active_form_rows().is_empty() {
                self.active = BodyMode
              } else {
                self.active = FormValue
              }
          }
        Some(Headers) => self.active = HeaderAdd
        Some(Params) => self.active = ParamAdd
        Some(Auth) =>
          match self.auth_type {
            NoAuth => self.active = AuthType
            Bearer => self.active = AuthField1
            Basic => self.active = AuthField2
            ApiKey => self.active = AuthIn
          }
        Some(Ws) => self.active = WsPreset
        Some(Settings) => self.active = SettingFollowRedirects
        Some(Curl) | None => self.active = Url
      }
    Method => self.active = Name
    Name => self.active = Tab
    Url => self.active = Method
    BodyMode => self.active = Url
    Body | BodyTree | BodyFile => self.active = BodyMode
    GraphQLQuery => self.active = BodyMode
    GraphQLVariables => self.active = GraphQLQuery
    FormKey => self.active = BodyMode
    FormKind => self.active = FormKey
    FormValue =>
      if self.body_mode == FormData {
        self.active = FormKind
      } else {
        self.active = FormKey
      }
    HeaderAdd =>
      if !self.headers.is_empty() {
        self.header_index = self.headers.length() - 1
        self.active = HeaderDelete
      } else if self.show_builtin_headers && self.builtin_header_count() > 0 {
        self.builtin_index = max(self.builtin_header_count() - 1, 0)
        self.active = BuiltinItem
      } else if self.builtin_header_count() > 0 {
        self.active = BuiltinHeaders
      } else {
        self.active = Url
      }
    HeaderDelete => self.active = HeaderValue
    HeaderCheck =>
      if self.show_builtin_headers && self.builtin_header_count() > 0 {
        self.builtin_index = max(self.builtin_header_count() - 1, 0)
        self.active = BuiltinItem
      } else if self.builtin_header_count() > 0 {
        self.active = BuiltinHeaders
      } else {
        self.active = Url
      }
    HeaderKey => self.active = HeaderCheck
    HeaderValue => self.active = HeaderKey
    BuiltinHeaders => self.active = Url
    BuiltinItem => self.active = BuiltinHeaders
    ParamAdd =>
      if !self.params.is_empty() {
        self.param_index = self.params.length() - 1
        self.active = ParamValue
      } else {
        self.active = Url
      }
    ParamKey => self.active = Url
    ParamValue => self.active = ParamKey
    AuthType => self.active = Url
    AuthField1 => self.active = AuthType
    AuthField2 => self.active = AuthField1
    AuthIn => self.active = AuthField2
    WsMessage => self.active = Url
    WsPreset => self.active = WsMessage
    SettingTimeout => self.active = Url
    SettingConnectTimeout => self.active = SettingTimeout
    SettingMaxBody => self.active = SettingConnectTimeout
    SettingVerifyTls => self.active = SettingMaxBody
    SettingFollowRedirects => self.active = SettingVerifyTls
  }
}

///|
/// 结构化 header 表 → 启用的键值对数组（空 key 或禁用行不发送）。
pub fn EditorState::header_pairs(self : EditorState) -> Array[(String, String)] {
  let out : Array[(String, String)] = []
  for row in self.headers {
    if !row.enabled {
      continue
    }
    let key = row.key.text().trim().to_owned()
    if key != "" {
      out.push((key, row.value.text().trim().to_owned()))
    }
  }
  out
}

///|
/// 结构化 header 表 → 完整自定义条目列表（保留启用/禁用状态用于持久化与展示）。
pub fn EditorState::header_items(self : EditorState) -> Array[HeaderItem] {
  let out : Array[HeaderItem] = []
  for row in self.headers {
    let key = row.key.text().trim().to_owned()
    if key != "" {
      out.push({
        key,
        value: row.value.text().trim().to_owned(),
        enabled: row.enabled,
      })
    }
  }
  out
}

///|
/// 结构化 query 参数表 → 键值对数组（空 key 不落盘）。
pub fn EditorState::param_pairs(self : EditorState) -> Array[(String, String)] {
  kv_pairs_of(self.params, trim_value=false)
}

///|
fn kv_pairs_of(
  rows : Array[HeaderRow],
  trim_value~ : Bool,
) -> Array[(String, String)] {
  let out : Array[(String, String)] = []
  for row in rows {
    let key = row.key.text().trim().to_owned()
    if key != "" {
      let value = if trim_value {
        row.value.text().trim().to_owned()
      } else {
        row.value.text()
      }
      out.push((key, value))
    }
  }
  out
}

///|
/// 编辑器当前生效的完整请求头（含来源、启用状态与覆盖标记）。
pub fn EditorState::effective_header_entries(
  self : EditorState,
) -> Array[HeaderEntry] {
  let body_cfg = self.body_config()
  resolve_effective_headers(
    self.header_items(),
    self.auth_config(),
    body_cfg,
    body_cfg.summary_text(),
    self.url_text(),
    self.verb(),
    disabled_builtins=self.disabled_builtins,
  )
}

///|
/// 编辑器当前的内置请求头列表（auth / body / mpost）。
pub fn EditorState::builtin_headers(self : EditorState) -> Array[HeaderEntry] {
  let (_, builtin) = split_header_entries(self.effective_header_entries())
  builtin
}

///|
/// 编辑器当前的内置请求头数量。
pub fn EditorState::builtin_header_count(self : EditorState) -> Int32 {
  self.builtin_headers().length()
}

///|
/// 编辑器顶部 headers 标签文本（与鼠标点击列宽共用）。
pub fn EditorState::headers_tab_label(
  self : EditorState,
  shown : Bool,
) -> String {
  let (active_custom, active_builtin, builtin_total) = header_counts(
    self.effective_header_entries(),
  )
  headers_tab_label(
    shown,
    active_custom,
    builtin_count=active_builtin,
    has_builtin=builtin_total > 0,
  )
}

///|
/// 编辑器里的单请求设置 → `RequestSettings`：只保留**原有覆盖**与这次**改动过**的字段，
/// 没动过的字段继续缺省（发送时按 workspace 默认补齐），避免编辑 URL 就把当前默认值固化进请求。
pub fn EditorState::request_settings(
  self : EditorState,
) -> @collection.RequestSettings {
  let defaults = self.settings_defaults
  let original = self.original_request_settings
  let timeout = parse_setting_value(self.settings_timeout.text()).unwrap_or(
    defaults.timeout_ms,
  )
  let connect = parse_setting_value(self.settings_connect_timeout.text()).unwrap_or(
    defaults.connect_timeout_ms,
  )
  let max_body = parse_setting_value(self.settings_max_body.text()).unwrap_or(
    defaults.max_body_bytes,
  )
  {
    timeout_ms: match original.timeout_ms {
      Some(v) if v == timeout => Some(v)
      None if timeout == defaults.timeout_ms => None
      _ => Some(timeout)
    },
    connect_timeout_ms: match original.connect_timeout_ms {
      Some(v) if v == connect => Some(v)
      None if connect == defaults.connect_timeout_ms => None
      _ => Some(connect)
    },
    max_body_bytes: match original.max_body_bytes {
      Some(v) if v == max_body => Some(v)
      None if max_body == defaults.max_body_bytes => None
      _ => Some(max_body)
    },
    verify_tls: match original.verify_tls {
      Some(v) if v == self.settings_verify_tls => Some(v)
      None if self.settings_verify_tls == defaults.verify_tls => None
      _ => Some(self.settings_verify_tls)
    },
    follow_redirects: match original.follow_redirects {
      Some(v) if v == self.settings_follow_redirects => Some(v)
      None if self.settings_follow_redirects == defaults.follow_redirects =>
        None
      _ => Some(self.settings_follow_redirects)
    },
  }
}

///|
/// 单请求设置字段是否覆盖了工作区默认值（显示 `[custom]` 标记）。
pub fn EditorState::is_setting_overridden(
  self : EditorState,
  field : EditField,
) -> Bool {
  let req = self.request_settings()
  match field {
    SettingTimeout => req.timeout_ms is Some(_)
    SettingConnectTimeout => req.connect_timeout_ms is Some(_)
    SettingMaxBody => req.max_body_bytes is Some(_)
    SettingVerifyTls => req.verify_tls is Some(_)
    SettingFollowRedirects => req.follow_redirects is Some(_)
    _ => false
  }
}

///|
/// 按 `ctrl+d` 将当前单请求设置覆盖重置回工作区继承默认值。
pub fn EditorState::reset_current_setting(self : EditorState) -> Bool {
  let defaults = self.settings_defaults
  let orig = self.original_request_settings
  match self.active {
    SettingTimeout => {
      self.settings_timeout.set_text(defaults.timeout_ms.to_string())
      self.original_request_settings = { ..orig, timeout_ms: None, }
      true
    }
    SettingConnectTimeout => {
      self.settings_connect_timeout.set_text(
        defaults.connect_timeout_ms.to_string(),
      )
      self.original_request_settings = { ..orig, connect_timeout_ms: None, }
      true
    }
    SettingMaxBody => {
      self.settings_max_body.set_text(defaults.max_body_bytes.to_string())
      self.original_request_settings = { ..orig, max_body_bytes: None, }
      true
    }
    SettingVerifyTls => {
      self.settings_verify_tls = defaults.verify_tls
      self.original_request_settings = { ..orig, verify_tls: None, }
      true
    }
    SettingFollowRedirects => {
      self.settings_follow_redirects = defaults.follow_redirects
      self.original_request_settings = { ..orig, follow_redirects: None, }
      true
    }
    _ => false
  }
}

///|
/// 单请求设置字段校验：数值必须是正整数；非法给红字提示文案（`None` 表示通过）。
pub fn EditorState::settings_error(self : EditorState) -> String? {
  match parse_setting_value(self.settings_timeout.text()) {
    None =>
      return Some(
        "timeout_ms: expected a positive integer, got \"\{self.settings_timeout.text()}\"",
      )
    Some(_) => ()
  }
  match parse_setting_value(self.settings_connect_timeout.text()) {
    None =>
      return Some(
        "connect_timeout_ms: expected a positive integer, got \"\{self.settings_connect_timeout.text()}\"",
      )
    Some(_) => ()
  }
  match parse_setting_value(self.settings_max_body.text()) {
    None =>
      return Some(
        "max_body_bytes: expected a positive integer, got \"\{self.settings_max_body.text()}\"",
      )
    Some(_) => ()
  }
  None
}

///|
/// 编辑器内容 → 待发请求。
pub fn EditorState::to_send_request(self : EditorState) -> SendRequest {
  let body_cfg = self.body_config()
  let prepared : PreparedRequest = {
    http_method: self.verb(),
    url: self.url_text(),
    redacted_url: self.url_text(),
    query_params: self.param_pairs(),
    headers: self.header_pairs(),
    header_items: self.header_items(),
    disabled_builtins: self.disabled_builtins.copy(),
    body: body_cfg.summary_text(),
    body_config: body_cfg,
    auth: self.auth_config(),
    description: None,
    ws_message: self.ws_message.text(),
    ws_presets: self.ws_presets.copy(),
    request_settings: self.request_settings(),
  }
  prepared.to_send_request()
}

///|
/// 编辑器内容 → 交给后端的请求草稿（`id` 为空表示新建）。请求名是不透明字符串，
/// 不再按 `/` 拆目录；新请求挂到编辑器记录的 `parent_id` 文件夹节点。
pub fn EditorState::to_request_draft(self : EditorState) -> RequestDraft {
  let body_cfg = self.body_config()
  let raw_name = self.name.text().trim().to_owned()
  let fallback = match self.url.text().rev_find("/") {
    Some(index) if index + 1 < self.url.text().length() =>
      self.url.text()[index + 1:].to_owned()
    _ => "untitled"
  }
  {
    id: self.id,
    parent_id: self.parent_id,
    name: if raw_name != "" {
      raw_name
    } else if fallback != "" {
      fallback
    } else {
      "untitled"
    },
    http_method: self.verb(),
    url: self.url_text(),
    query_params: self.param_pairs(),
    headers: self.header_pairs(),
    header_items: self.header_items(),
    header_baseline: self.initial_header_keys.copy(),
    disabled_builtins: self.disabled_builtins.copy(),
    body: body_cfg.summary_text(),
    body_config: body_cfg,
    auth: self.auth_config(),
    ws_message: self.ws_message.text(),
    ws_presets: self.ws_presets.copy(),
    request_settings: self.request_settings(),
  }
}

///|
/// 编辑器内容 → 草稿（存进 `AppState.draft`，覆盖显示与发送）。
pub fn EditorState::to_draft(self : EditorState) -> Draft {
  let body_cfg = self.body_config()
  {
    path: self.path,
    name: self.name.text().trim().to_owned(),
    http_method: self.verb(),
    url: self.url_text(),
    query_params: self.param_pairs(),
    headers: self.header_pairs(),
    header_items: self.header_items(),
    disabled_builtins: self.disabled_builtins.copy(),
    body: body_cfg.summary_text(),
    body_config: body_cfg,
    auth: self.auth_config(),
    ws_message: self.ws_message.text(),
    ws_presets: self.ws_presets.copy(),
    request_settings: self.request_settings(),
  }
}

///|
/// 内存里的编辑草稿：只对 `path` 匹配的那条请求生效。
#derive(Eq, Debug)
pub(all) struct Draft {
  path : String
  /// 改名后的显示名（空串表示不改名，沿用树上的名称）
  name : String
  http_method : String
  url : String
  query_params : Array[(String, String)]
  headers : Array[(String, String)]
  header_items : Array[HeaderItem]
  disabled_builtins : Array[String]
  body : String?
  body_config : BodyConfig
  auth : AuthConfig
  /// WebSocket 发送输入行的内容
  ws_message : String
  /// WebSocket 预设消息
  ws_presets : Array[String]
  /// 单请求设置（`x-mpost-settings`）
  request_settings : @collection.RequestSettings
}

///|
/// 把内存草稿套回编辑器（重开编辑态时用）：上次 `Esc` / `Ctrl+S` 存下的改动
/// 只挂在 `AppState.draft` 上，若重新进入编辑态还按 collection 原文建编辑器，
/// 用户看到的就不是自己刚改的内容，接着编辑会把改动丢掉。
///
/// 套完刷新 `original` 快照：刚套上来的草稿算「已提交」，不动就再按 `Esc`
/// 不会重复落盘。
pub fn EditorState::apply_draft(self : EditorState, draft : Draft) -> Unit {
  if draft.name != "" {
    self.name.set_text(draft.name)
  }
  self.verb_buf.set_text(@collection.normalize_http_method(draft.http_method))
  self.url.set_text(draft.url)
  self.params.clear()
  for (k, v) in draft.query_params {
    self.params.push(HeaderRow::from_pair(k, v))
  }
  self.headers.clear()
  let items = if !draft.header_items.is_empty() {
    draft.header_items
  } else {
    draft.headers.map(fn(kv) { { key: kv.0, value: kv.1, enabled: true, } })
  }
  for item in items {
    self.headers.push(
      HeaderRow::from_pair(item.key, item.value, enabled=item.enabled),
    )
  }
  self.disabled_builtins.clear()
  for name in draft.disabled_builtins {
    self.disabled_builtins.push(name)
  }
  let body_cfg = draft.body_config
  self.body_mode = body_cfg.mode
  self.body_raw_language = body_cfg.raw_language
  self.body.set_text(body_cfg.raw)
  self.body_file.set_text(body_cfg.file_src)
  self.graphql_query.set_text(body_cfg.graphql_query)
  self.graphql_variables.set_text(body_cfg.graphql_variables)
  self.urlencoded.clear()
  for (k, v) in body_cfg.urlencoded {
    self.urlencoded.push(FormRow::from_pair(k, v))
  }
  self.formdata.clear()
  for f in body_cfg.formdata {
    self.formdata.push(FormRow::from_pair(f.key, f.value, kind=f.kind))
  }
  self.body_tree = None
  self.body_tree_error = None
  match body_cfg.mode {
    Json | Xml => self.init_body_tree_for_mode()
    _ => ()
  }
  let auth = draft.auth
  self.auth_type = auth.auth_type
  self.auth_token.set_text(auth.token)
  self.auth_username.set_text(auth.username)
  self.auth_password.set_text(auth.password)
  self.auth_key.set_text(auth.key)
  self.auth_value.set_text(auth.value)
  self.auth_in = auth.in_location
  self.ws_message.set_text(draft.ws_message)
  self.ws_presets.clear()
  for preset in draft.ws_presets {
    self.ws_presets.push(preset)
  }
  self.ws_preset_index = 0
  match draft.request_settings.timeout_ms {
    Some(ms) => self.settings_timeout.set_text(ms.to_string())
    None => ()
  }
  match draft.request_settings.connect_timeout_ms {
    Some(ms) => self.settings_connect_timeout.set_text(ms.to_string())
    None => ()
  }
  match draft.request_settings.max_body_bytes {
    Some(n) => self.settings_max_body.set_text(n.to_string())
    None => ()
  }
  match draft.request_settings.verify_tls {
    Some(v) => self.settings_verify_tls = v
    None => ()
  }
  match draft.request_settings.follow_redirects {
    Some(v) => self.settings_follow_redirects = v
    None => ()
  }
  self.original_request_settings = draft.request_settings
  self.original = self.snapshot()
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
  apply_draft_with_secrets(details, draft, vars, [])
}

///|
/// 把草稿套到详情数据源上，并同时产出按 Secret 变量值脱敏的 URL。
pub fn apply_draft_with_secrets(
  details : DetailSource?,
  draft : Draft?,
  vars : @collection.VarScope,
  secret_values : Array[String],
) -> DetailSource? {
  match (details, draft) {
    (Some(details), Some(draft)) =>
      if detail_key(details) != draft.path {
        Some(details)
      } else {
        let undefined : Array[String] = []
        let url = interpolate_into(draft.url, vars, undefined)
        let query_params : Array[(String, String)] = []
        for (k, v) in draft.query_params {
          query_params.push(
            (
              interpolate_into(k, vars, undefined),
              interpolate_into(v, vars, undefined),
            ),
          )
        }
        let items = if !draft.header_items.is_empty() {
          draft.header_items
        } else {
          draft.headers.map(fn(kv) {
            { key: kv.0, value: kv.1, enabled: true, }
          })
        }
        let headers : Array[(String, String)] = []
        let header_items : Array[HeaderItem] = []
        for item in items {
          if item.enabled {
            let val = interpolate_into(item.value, vars, undefined)
            headers.push((item.key, val))
            header_items.push({ key: item.key, value: val, enabled: true, })
          } else {
            let val = interpolate_into(item.value, vars, [])
            header_items.push({ key: item.key, value: val, enabled: false, })
          }
        }
        let body_config = draft.body_config.interpolate(vars, undefined)
        let auth = draft.auth.interpolate(vars, undefined)
        let redacted_url = build_redacted_url(url, auth, secret_values)
        let ws_message = interpolate_into(draft.ws_message, vars, undefined)
        let ws_presets : Array[String] = []
        for preset in draft.ws_presets {
          ws_presets.push(interpolate_into(preset, vars, undefined))
        }
        Some({
          ..details,
          name: if draft.name != "" {
            draft.name
          } else {
            details.name
          },
          request: Some({
            http_method: draft.http_method,
            url,
            redacted_url,
            query_params,
            headers,
            header_items,
            disabled_builtins: draft.disabled_builtins.copy(),
            body: body_config.summary_text(),
            body_config,
            auth,
            description: None,
            ws_message,
            ws_presets,
            request_settings: draft.request_settings,
          }),
          undefined_vars: undefined,
          message: None,
        })
      }
    _ => details
  }
}
