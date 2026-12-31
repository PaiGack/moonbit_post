// Derived from PaiGack/moonbit_dive tui/model.mbt
// https://github.com/PaiGack/moonbit_dive/blob/main/tui/model.mbt
// Apache-2.0 (见仓库根 LICENSE / NOTICE)
// 改写：数据源由 image_analysis 换成 collection（请求/响应详情）

///|
/// 「collection → 详情数据源」：把选中的 item 变成右侧面板要的 `DetailSource`，
/// 并把一条请求翻译成发送器要的 `SendRequest`。
///
/// 这一层不碰 IO：`tui` 包里没有 HTTP 实现，发送由 `cmd/mpost` 以回调注入
/// （`Sender`）。于是「按 Enter 之后状态变成 Sending」这件事本身可单测，
/// 不用真发请求。

///|
/// 应用版本号（与 `moon.mod` 同步，集中供顶栏、Welcome 引导卡与 `--version` 使用）。
pub let app_version : String = "0.4.0"

///|
/// 自定义请求头条目（含启用状态）。
#derive(Eq, Debug)
pub(all) struct HeaderItem {
  key : String
  value : String
  enabled : Bool
}

///|
/// 一条插值后的请求描述（发送器要的全部输入）。
#derive(Eq, Debug)
pub(all) struct SendRequest {
  http_method : String
  url : String
  headers : Array[(String, String)]
  disabled_builtins : Array[String]
  body : String?
  body_config : BodyConfig
  /// 单请求设置覆盖（未设置的字段按 workspace 限制 / 默认值走）
  request_settings : @collection.RequestSettings
}

///|
/// 响应时间线条目类型：`*` 信息、`>` 请求、`<` 响应。
#derive(Eq, Debug)
pub(all) enum TimelineKind {
  Info
  Request
  Response
}

///|
/// 响应时间线单条记录。
#derive(Eq, Debug)
pub(all) struct TimelineEntry {
  kind : TimelineKind
  text : String
}

///|
/// 一次请求的响应结果。
///
/// P3 换成「原始字节 + 总大小」：响应可能是二进制（要十六进制 dump）、
/// 也可能大到要截断（只解析前 64KB），字符串视图交给 `text()` 现算。
#derive(Eq, Debug)
pub(all) struct SendOutcome {
  status : Int32
  reason : String
  headers : Array[(String, String)]
  /// 响应体原始字节（可能已被客户端按上限截断）
  body : Bytes
  /// 响应体总字节数（`Content-Length` 或实际读到的字节数）；未知时 `None`
  body_total : Int32?
  /// 读取时被截断过（超过上限）
  truncated : Bool
  elapsed_ms : Int32
  /// 请求/响应过程时间线
  timeline : Array[TimelineEntry]
}

///|
/// 响应体的字符串视图（坏字节替换成 U+FFFD）。
pub fn SendOutcome::text(self : SendOutcome) -> String {
  @utf8.decode_lossy(self.body)
}

///|
/// 响应体总大小：知道总数用总数，否则用手上的字节数。
pub fn SendOutcome::size(self : SendOutcome) -> Int32 {
  match self.body_total {
    Some(total) => max(total, self.body.length())
    None => self.body.length()
  }
}

///|
/// 取一个响应头的值（大小写不敏感，同名多值取最后一个之前合并的语义）。
pub fn outcome_header(self : SendOutcome, name : String) -> String? {
  let wanted = name.to_lower()
  for (key, value) in self.headers {
    if key.to_lower() == wanted {
      return Some(value)
    }
  }
  None
}

///|
/// 一条流最多在内存里留多少条事件：再多就把老的丢掉（`dropped` 计数），
/// 免得一个跑一整天的流把内存吃光。
pub let max_stream_events : Int32 = 2000

///|
/// 一条 SSE 事件（TUI 侧视图，`http_client` 的 `SseEvent` 由发送器翻译过来）。
#derive(Eq, Debug)
pub(all) struct StreamEvent {
  /// 事件名；没有 `event:` 字段时按规范是 `message`
  event : String
  /// `data:` 拼接后的内容
  data : String
  id : String?
  retry : Int32?
  /// 事件到达时刻（相对流开始的毫秒数）
  at_ms : Int32
}

///|
/// 流式响应的快照：响应头 + 已经收到的全部事件 + 是否还在跑。
#derive(Eq, Debug)
pub(all) struct StreamOutcome {
  status : Int32
  reason : String
  headers : Array[(String, String)]
  events : Array[StreamEvent]
  /// 事件 data 累计字节数
  bytes : Int32
  /// 超出上限被丢掉的老事件数（`events` 只留最近 `max_stream_events` 条）
  dropped : Int32
  elapsed_ms : Int32
  timeline : Array[TimelineEntry]
  /// 流还在跑（`false` = 已结束：对端关闭 / 用户停止 / 出错）
  running : Bool
  /// 结束说明（`None` = 还在跑）
  ending : String?
}

///|
/// 一条 WS 消息日志的种类：`↓` 收到文本 / 收到二进制 / `↑` 发出文本 / 系统行。
#derive(Eq, Debug)
pub(all) enum WsFrameKind {
  InText
  InBinary
  OutText
  Info
}

///|
/// 一条 WS 消息日志（TUI 侧视图，`http_client` 的 `WsMessage` 由发送器翻译过来）。
#derive(Eq, Debug)
pub(all) struct WsFrame {
  kind : WsFrameKind
  /// 文本帧内容 / 二进制帧的十六进制预览 / 系统行文本
  data : String
  /// 载荷字节数（`Info` 行为 0）
  size : Int32
  /// 到达时刻（相对连接建立的毫秒数）
  at_ms : Int32
}

///|
/// WebSocket 连接的快照：握手响应 + 已经收发的全部消息 + 是否还在跑。
#derive(Eq, Debug)
pub(all) struct WsOutcome {
  status : Int32
  reason : String
  headers : Array[(String, String)]
  frames : Array[WsFrame]
  /// 收发帧累计字节数
  bytes : Int32
  /// 超出上限被丢掉的旧日志条数（`frames` 只留最近 `max_stream_events` 条）
  dropped : Int32
  elapsed_ms : Int32
  timeline : Array[TimelineEntry]
  /// 连接还在（`false` = 已结束：对端关闭 / 用户停止 / 出错）
  running : Bool
  /// 结束说明（`None` = 还在）
  ending : String?
}

///|
/// 响应状态：普通响应给 `Received`，`text/event-stream` 给 `Streaming`，
/// `ws://` / `wss://` 给 `Ws`。
#derive(Eq, Debug)
pub(all) enum ResponseState {
  Idle
  Sending
  Received(SendOutcome)
  /// `text/event-stream`：响应头已到，事件还在往里来（或已流完）
  Streaming(StreamOutcome)
  /// WebSocket：握手完成，消息在收发
  Ws(WsOutcome)
  Failed(String)
}

///|
/// 按请求键缓存的响应记录（用于跨重命名保留与切换环境/编辑后标记过期）。
#derive(Eq, Debug)
pub(all) struct ResponseEntry {
  request_key : String
  request_revision : Int32
  environment_id : String?
  state : ResponseState
  received_at : Int64
}

///|
pub fn ResponseEntry::new(
  request_key : String,
  state : ResponseState,
  request_revision~ : Int32 = 0,
  environment_id~ : String? = None,
  received_at~ : Int64 = 0L,
) -> ResponseEntry {
  { request_key, request_revision, environment_id, state, received_at, }
}

///|
pub fn ResponseEntry::is_stale(
  self : ResponseEntry,
  current_revision : Int32,
  current_env : String?,
) -> Bool {
  match self.state {
    Idle | Sending => false
    _ =>
      self.request_revision != current_revision ||
      self.environment_id != current_env
  }
}

///|
/// 流式发送过程中回传的更新。
#derive(Eq, Debug)
pub(all) enum StreamUpdate {
  /// SSE 流已建立：响应头 + 时间线到了
  Opened(Int32, String, Array[(String, String)], Array[TimelineEntry])
  /// 一条 SSE 事件
  Event(StreamEvent)
  /// WS 握手完成（101）
  WsOpened(Int32, String, Array[(String, String)], Array[TimelineEntry])
  /// 一条 WS 日志（收 / 发 / 系统行）
  WsFrame(WsFrame)
  /// 不是 SSE / WS：整条响应读完了（走原来的 `Received` 路径）
  Completed(SendOutcome)
  /// 本次响应链写入了 N 条 Cookie（状态行提示用）
  CookiesStored(Int32)
}

///|
/// 流的终结原因（`Completed` 的正常响应也给 `Closed`）。
#derive(Eq, Debug)
pub(all) enum StreamEnd {
  /// 正常结束：对端关闭 / 流读完
  Closed
  /// 用户按 `x` 停止
  Stopped
  /// 读失败 / 解析失败
  Failed(String)
}

///|
/// WebSocket 发送队列：主循环把输入行的内容塞进来（`push`），发送 task 取出来
/// 发一帧文本再回传 `WsFrame(OutText)`。
///
/// `tui` 不碰 IO，所以连接在发送器那边；队列是两边唯一的交接点。
#warnings("-pub_struct_all_private")
pub struct WsOutbox {
  priv queue : @aqueue.Queue[String]
}

///|
pub fn WsOutbox::new() -> WsOutbox {
  { queue: Queue(kind=Unbounded), }
}

///|
/// 塞一条待发文本（队列不设上限，塞不进去只是主循环已经不在了）。
pub fn WsOutbox::push(self : WsOutbox, text : String) -> Unit {
  ignore(self.queue.try_put(text) catch { _ => false })
}

///|
/// 取一条待发文本（发送 task 用）。
pub async fn WsOutbox::take(self : WsOutbox) -> String {
  self.queue.get()
}

///|
/// 队列里已经攒着的下一条（不阻塞；单测断言用）。
pub fn WsOutbox::take_ready(self : WsOutbox) -> String? {
  self.queue.try_get() catch {
    _ => None
  }
}

///|
/// 发送器：由 `cmd/mpost` 注入（读到 `<collection.json>` 的程序知道怎么发请求）。
///
/// 流式响应通过 `on_update` 逐条回传（`Opened` → 若干 `Event`）；普通响应只给
/// 一条 `Completed`。返回值说明流怎么结束的。
///
/// `outbox` 是 WebSocket 的发送入口：非 WS 请求不用它，WS 请求从它取主循环
/// 塞进来的文本发出去。
pub type Sender = async (
  SendRequest,
  RequestLimits,
  (StreamUpdate) -> Unit,
  WsOutbox,
) -> StreamEnd

///|
/// 选中项的详情数据源。`request` 为 `None` 表示选中的是文件夹（或空列表），
/// 这时展示 `message`。
#derive(Debug)
pub(all) struct DetailSource {
  /// 选中行的名字（文件夹名 / 请求名）
  name : String
  /// 选中行的层级路径
  path : String
  /// 工作区原生请求 id（非空 = 这条请求能真落盘，`i` 编辑后写回工作区）
  id : String?
  /// 插值后的请求；文件夹为 `None`
  request : PreparedRequest?
  /// 插值里没定义到的变量名（渲染标红用）
  undefined_vars : Array[String]
  /// 没有请求可看时给的一句话
  message : String?
  /// 当前请求对应的 curl 命令文本（未插值，`{{var}}` 原样保留）；
  /// 文件夹 / 无请求时为 `None`
  curl_text : String?
  /// 脱敏后的 curl 文本（Secret 变量转 `${VAR}`，敏感头字面量转 `<REDACTED>`）
  masked_curl_text : String?
  /// 显式显示密钥时的 curl 文本（仅 Secret 变量展开为实际值，普通 `{{var}}` 保留）
  revealed_curl_text : String?
  /// 当前生效的 workspace 默认限制（Settings 标签显示 `(inherited)` 值时用）
  effective_limits : RequestLimits
}

///|
/// 支持的认证方式。
#derive(Eq, Debug)
pub(all) enum AuthType {
  NoAuth
  Bearer
  Basic
  ApiKey
}

///|
pub fn AuthType::label(self : AuthType) -> String {
  match self {
    NoAuth => "none"
    Bearer => "bearer"
    Basic => "basic"
    ApiKey => "apikey"
  }
}

///|
pub fn AuthType::from_label(label : String) -> AuthType {
  match label.trim().to_lower() {
    "bearer" => Bearer
    "basic" => Basic
    "apikey" => ApiKey
    _ => NoAuth
  }
}

///|
/// 认证配置（由 `collection.Auth` 规整而来，或由编辑器编辑）。
#derive(Eq, Debug)
pub(all) struct AuthConfig {
  auth_type : AuthType
  token : String
  username : String
  password : String
  key : String
  value : String
  in_location : String
}

///|
pub fn AuthConfig::none() -> AuthConfig {
  {
    auth_type: NoAuth,
    token: "",
    username: "",
    password: "",
    key: "",
    value: "",
    in_location: "header",
  }
}

///|
pub fn AuthConfig::from_collection(auth : @collection.Auth?) -> AuthConfig {
  match auth {
    None => AuthConfig::none()
    Some(a) => {
      let auth_type = AuthType::from_label(a.type_)
      {
        auth_type,
        token: a.params.get("token").unwrap_or(""),
        username: a.params.get("username").unwrap_or(""),
        password: a.params.get("password").unwrap_or(""),
        key: a.params.get("key").unwrap_or(""),
        value: a.params.get("value").unwrap_or(""),
        in_location: match a.params.get("in") {
          Some(loc) if loc.trim().to_lower() == "query" => "query"
          _ => "header"
        },
      }
    }
  }
}

///|
pub fn AuthConfig::to_collection_auth(self : AuthConfig) -> @collection.Auth? {
  match self.auth_type {
    NoAuth => None
    Bearer =>
      Some(@collection.Auth::make("bearer", Map([("token", self.token)])))
    Basic =>
      Some(
        @collection.Auth::make(
          "basic",
          Map([("username", self.username), ("password", self.password)]),
        ),
      )
    ApiKey =>
      Some(
        @collection.Auth::make(
          "apikey",
          Map([
            ("key", self.key),
            ("value", self.value),
            ("in", self.in_location),
          ]),
        ),
      )
  }
}

///|
pub fn AuthConfig::interpolate(
  self : AuthConfig,
  vars : @collection.VarScope,
  undefined : Array[String],
) -> AuthConfig {
  match self.auth_type {
    NoAuth => self
    Bearer => { ..self, token: interpolate_into(self.token, vars, undefined), }
    Basic =>
      {
        ..self,
        username: interpolate_into(self.username, vars, undefined),
        password: interpolate_into(self.password, vars, undefined),
      }
    ApiKey =>
      {
        ..self,
        key: interpolate_into(self.key, vars, undefined),
        value: interpolate_into(self.value, vars, undefined),
      }
  }
}

///|
/// 计算 auth 自动生成的请求头（`apikey` 在 `query` 位置时返回 `None`）。
pub fn AuthConfig::header(self : AuthConfig) -> (String, String)? {
  match self.auth_type {
    NoAuth => None
    Bearer => Some(("Authorization", "Bearer " + self.token))
    Basic => {
      let raw = self.username + ":" + self.password
      Some(("Authorization", "Basic " + @base64.encode(@utf8.encode(raw))))
    }
    ApiKey =>
      if self.in_location == "query" {
        None
      } else {
        let k = self.key.trim().to_owned()
        if k == "" {
          None
        } else {
          Some((k, self.value))
        }
      }
  }
}

///|
/// 计算 auth 自动生成的 query 参数（仅 `apikey` 且 `in == "query"` 时非空）。
pub fn AuthConfig::query_param(self : AuthConfig) -> (String, String)? {
  match self.auth_type {
    ApiKey if self.in_location == "query" => {
      let k = self.key.trim().to_owned()
      if k == "" {
        None
      } else {
        Some((k, self.value))
      }
    }
    _ => None
  }
}

///|
/// 认证敏感字段的遮蔽文本：每个字符换成一个 `*`（空串仍为空串），
/// 保持与原文相同的字符数，掩码输入框里光标位置仍然对得上。
pub fn mask_auth_secret(text : String) -> String {
  let buf = StringBuilder()
  for _ch in text {
    buf.write_char('*')
  }
  buf.to_string()
}

///|
/// auth 敏感字段隐藏/显示的切换按钮文案。
pub fn auth_secrets_toggle_label(shown : Bool) -> String {
  if shown {
    "[hide secrets]"
  } else {
    "[show secrets]"
  }
}

///|
/// 点击列（相对面板内容区）是否落在 auth 类型行末尾的切换按钮上。
/// `prefix_width` 是类型徽标前的宽度（编辑态有 `> ` / `  ` 两列，浏览态 0）。
pub fn auth_reveal_button_at_col(
  auth_label : String,
  prefix_width : Int32,
  col_in_pane : Int32,
) -> Bool {
  let start = prefix_width + 1 + display_width(auth_label) + 1 + 2
  let width = display_width(auth_secrets_toggle_label(false))
  col_in_pane >= start && col_in_pane < start + width
}

///|
/// 遮蔽一份 auth 配置里的敏感字段（token / password / apikey 的 key 与 value）。
/// 其它字段（类型、用户名、apikey 的 in 位置）保持原样。
pub fn AuthConfig::masked(self : AuthConfig) -> AuthConfig {
  match self.auth_type {
    NoAuth => self
    Bearer => { ..self, token: mask_auth_secret(self.token), }
    Basic => { ..self, password: mask_auth_secret(self.password), }
    ApiKey =>
      {
        ..self,
        key: mask_auth_secret(self.key),
        value: mask_auth_secret(self.value),
      }
  }
}

///|
/// 内置 auth 头在界面上的显示键值：隐藏时保留 `Bearer ` / `Basic ` scheme，
/// 只把凭据部分替换成 `*`；apikey 在 header 位置的 key 也是敏感项，一并遮蔽。
pub fn auth_header_display_pair(
  key : String,
  value : String,
  auth_type : AuthType,
  show_secrets : Bool,
) -> (String, String) {
  if show_secrets {
    return (key, value)
  }
  match auth_type {
    NoAuth => (key, value)
    Bearer =>
      if value.has_prefix("Bearer ") {
        (key, "Bearer " + mask_auth_secret(value[7:].to_owned()))
      } else {
        (key, mask_auth_secret(value))
      }
    Basic =>
      if value.has_prefix("Basic ") {
        (key, "Basic " + mask_auth_secret(value[6:].to_owned()))
      } else {
        (key, mask_auth_secret(value))
      }
    ApiKey => (mask_auth_secret(key), mask_auth_secret(value))
  }
}

///|
/// 请求头条目在界面上的显示键值：只有 auth 自动生成的头会按当前开关遮蔽。
pub fn displayed_header_entry(
  entry : HeaderEntry,
  auth : AuthConfig,
  show_secrets : Bool,
) -> (String, String) {
  if show_secrets || entry.source != Auth {
    (entry.key, entry.value)
  } else {
    auth_header_display_pair(entry.key, entry.value, auth.auth_type, false)
  }
}

///|
/// 支持的请求体模式。
#derive(Eq, Debug)
pub(all) enum BodyMode {
  None
  Raw
  Json
  Xml
  UrlEncoded
  FormData
  File
  GraphQL
}

///|
pub fn BodyMode::label(self : BodyMode) -> String {
  match self {
    None => "none"
    Raw => "raw"
    Json => "json"
    Xml => "xml"
    UrlEncoded => "urlencoded"
    FormData => "formdata"
    File => "file"
    GraphQL => "graphql"
  }
}

///|
pub fn BodyMode::from_label(label : String) -> BodyMode {
  match label.trim().to_lower() {
    "raw" => Raw
    "json" => Json
    "xml" => Xml
    "urlencoded" => UrlEncoded
    "formdata" => FormData
    "file" => File
    "graphql" => GraphQL
    _ => None
  }
}

///|
/// `formdata` 单行字段类型：文本 / 文件。
#derive(Eq, Debug)
pub(all) enum FormFieldKind {
  Text
  File
}

///|
pub fn FormFieldKind::label(self : FormFieldKind) -> String {
  match self {
    Text => "text"
    File => "file"
  }
}

///|
pub fn FormFieldKind::toggle(self : FormFieldKind) -> FormFieldKind {
  match self {
    Text => File
    File => Text
  }
}

///|
/// `formdata` 表单项（名称、文本值或文件路径、类型）。
#derive(Eq, Debug)
pub(all) struct FormField {
  key : String
  value : String
  kind : FormFieldKind
}

///|
/// 请求体结构化配置（由 `collection.Body` 规整而来，或由编辑器编辑）。
#derive(Eq, Debug)
pub(all) struct BodyConfig {
  mode : BodyMode
  raw : String
  raw_language : String?
  urlencoded : Array[(String, String)]
  formdata : Array[FormField]
  file_src : String
  /// `graphql` 模式的 query 文本（`{{var}}` 与其它字段同一条插值路径）
  graphql_query : String
  /// `graphql` 模式的 variables 文本，必须是一段 JSON（对象或数组）
  graphql_variables : String
}

///|
pub fn BodyConfig::none() -> BodyConfig {
  {
    mode: None,
    raw: "",
    raw_language: None,
    urlencoded: [],
    formdata: [],
    file_src: "",
    graphql_query: "",
    graphql_variables: "",
  }
}

///|
/// 规范化 `raw_language`：trim + lower，用来把 `raw + json/xml` 提升成显式格式。
fn normalize_raw_language(language : String?) -> String? {
  match language {
    Some(lang) => {
      let normalized = lang.trim().to_lower().to_owned()
      if normalized == "" {
        None
      } else {
        Some(normalized)
      }
    }
    None => None
  }
}

///|
pub fn BodyConfig::from_collection(body : @collection.Body?) -> BodyConfig {
  match body {
    None => BodyConfig::none()
    Some(b) =>
      match b.mode {
        "raw" =>
          match normalize_raw_language(b.raw_language) {
            Some("json") =>
              { ..BodyConfig::none(), mode: Json, raw: b.raw.unwrap_or(""), }
            Some("xml") =>
              { ..BodyConfig::none(), mode: Xml, raw: b.raw.unwrap_or(""), }
            _ =>
              {
                ..BodyConfig::none(),
                mode: Raw,
                raw: b.raw.unwrap_or(""),
                raw_language: b.raw_language,
              }
          }
        "urlencoded" => {
          let pairs : Array[(String, String)] = []
          for p in b.urlencoded {
            if !p.disabled {
              pairs.push((p.key, p.value))
            }
          }
          { ..BodyConfig::none(), mode: UrlEncoded, urlencoded: pairs, }
        }
        "formdata" => {
          let fields : Array[FormField] = []
          for p in b.formdata {
            if !p.disabled {
              if p.is_file() {
                fields.push({ key: p.key, value: p.file_src(), kind: File, })
              } else {
                fields.push({ key: p.key, value: p.value, kind: Text, })
              }
            }
          }
          { ..BodyConfig::none(), mode: FormData, formdata: fields, }
        }
        "file" =>
          {
            ..BodyConfig::none(),
            mode: File,
            file_src: b.file_src.unwrap_or(""),
          }
        "graphql" =>
          {
            ..BodyConfig::none(),
            mode: GraphQL,
            graphql_query: b.graphql_query.unwrap_or(""),
            graphql_variables: b.graphql_variables.unwrap_or(""),
          }
        _ => BodyConfig::none()
      }
  }
}

///|
pub fn BodyConfig::to_collection_body(self : BodyConfig) -> @collection.Body? {
  match self.mode {
    None => None
    Json =>
      Some(@collection.Body::make("raw", raw=self.raw, raw_language="json"))
    Xml => Some(@collection.Body::make("raw", raw=self.raw, raw_language="xml"))
    Raw =>
      if self.raw == "" && self.raw_language is None {
        None
      } else {
        Some(
          @collection.Body::make(
            "raw",
            raw=self.raw,
            raw_language=self.raw_language.unwrap_or(""),
          ),
        )
      }
    UrlEncoded => {
      let params = self.urlencoded.map(fn(kv) {
        @collection.Param::make(kv.0, kv.1)
      })
      Some(@collection.Body::make("urlencoded", urlencoded=params))
    }
    FormData => {
      let params = self.formdata.map(fn(f) {
        match f.kind {
          Text => @collection.Param::make(f.key, f.value)
          File => @collection.Param::make_file(f.key, f.value)
        }
      })
      Some(@collection.Body::make("formdata", formdata=params))
    }
    File => Some(@collection.Body::make("file", file_src=self.file_src))
    GraphQL =>
      Some(
        @collection.Body::make(
          "graphql",
          graphql_query=self.graphql_query,
          graphql_variables=self.graphql_variables,
        ),
      )
  }
}

///|
pub fn BodyConfig::interpolate(
  self : BodyConfig,
  vars : @collection.VarScope,
  undefined : Array[String],
) -> BodyConfig {
  match self.mode {
    None => self
    Raw | Json | Xml =>
      { ..self, raw: interpolate_into(self.raw, vars, undefined), }
    UrlEncoded => {
      let pairs : Array[(String, String)] = []
      for (k, v) in self.urlencoded {
        pairs.push(
          (
            interpolate_into(k, vars, undefined),
            interpolate_into(v, vars, undefined),
          ),
        )
      }
      { ..self, urlencoded: pairs, }
    }
    FormData => {
      let fields : Array[FormField] = []
      for f in self.formdata {
        fields.push({
          key: interpolate_into(f.key, vars, undefined),
          value: interpolate_into(f.value, vars, undefined),
          kind: f.kind,
        })
      }
      { ..self, formdata: fields, }
    }
    File =>
      { ..self, file_src: interpolate_into(self.file_src, vars, undefined), }
    // query / variables 里的 `{{var}}` 与其它字段同一条路径展开
    GraphQL =>
      {
        ..self,
        graphql_query: interpolate_into(self.graphql_query, vars, undefined),
        graphql_variables: interpolate_into(
          self.graphql_variables,
          vars,
          undefined,
        ),
      }
  }
}

///|
pub fn BodyConfig::is_empty(self : BodyConfig) -> Bool {
  match self.mode {
    None => true
    Raw | Json | Xml => self.raw == ""
    UrlEncoded => self.urlencoded.is_empty()
    FormData => self.formdata.is_empty()
    File => self.file_src.trim().is_empty()
    GraphQL =>
      self.graphql_query.trim().is_empty() &&
      self.graphql_variables.trim().is_empty()
  }
}

///|
/// 兼容旧 `body : String?` 的文本视图。
pub fn BodyConfig::summary_text(self : BodyConfig) -> String? {
  match self.mode {
    None => None
    Raw | Json | Xml => if self.raw == "" { None } else { Some(self.raw) }
    UrlEncoded =>
      if self.urlencoded.is_empty() {
        None
      } else {
        Some(self.urlencoded.map(fn(kv) { "\{kv.0}=\{kv.1}" }).join("&"))
      }
    FormData =>
      if self.formdata.is_empty() {
        None
      } else {
        Some(
          self.formdata
          .map(fn(f) {
            match f.kind {
              Text => "\{f.key}=\{f.value}"
              File => "\{f.key}=@\{f.value}"
            }
          })
          .join("&"),
        )
      }
    File =>
      if self.file_src.trim().is_empty() {
        None
      } else {
        Some("@" + self.file_src.trim().to_owned())
      }
    // 文本视图给 `{"query":...}` 的成品外壳，发送与预览同一份内容
    GraphQL => graphql_body_json(self.graphql_query, self.graphql_variables)
  }
}

///|
/// `graphql` 的文本形态：`{"query":"...","variables":{...}}`，两样都空给 `None`
/// （实现见 `collection`，与 `http_client` / curl 导出共用一份）。
pub fn graphql_body_json(query : String, variables : String) -> String? {
  @collection.graphql_body_json(query, variables)
}

///|
/// `graphql` variables 的校验：空或合法 JSON 对象/数组算通过。
pub fn graphql_variables_error(variables : String) -> String? {
  @collection.graphql_variables_error(variables)
}

///|
/// 编辑态用：variables 的**模板**校验 —— `{{var}}` 还没展开，先按占位替成 `0`
/// 再判 JSON，免得用户刚打出 `{"id": {{userId}}}` 就被报「不合法」。
pub fn graphql_variables_template_error(variables : String) -> String? {
  let buf = StringBuilder()
  let chars = variables.to_array()
  let n = chars.length()
  let mut i = 0
  while i < n {
    if i + 1 < n && chars[i] == '{' && chars[i + 1] == '{' {
      let mut end = -1
      let mut j = i + 2
      while j + 1 < n {
        if chars[j] == '}' && chars[j + 1] == '}' {
          end = j
          break
        }
        j = j + 1
      }
      if end >= 0 {
        buf.write_char('0')
        i = end + 2
        continue
      }
    }
    buf.write_char(chars[i])
    i = i + 1
  }
  graphql_variables_error(buf.to_string())
}

///|
/// `graphql` 待展示的行：`("query"|"variables", 文本)`，空块不出行。
/// 浏览态渲染与「哪一行属于哪个字段」共用它，避免两处各算一遍行号。
pub fn BodyConfig::graphql_rows(self : BodyConfig) -> Array[(String, String)] {
  let rows : Array[(String, String)] = []
  if self.graphql_query.trim() != "" {
    for line in self.graphql_query.split("\n") {
      rows.push(("query", trim_cr(line)))
    }
  }
  if self.graphql_variables.trim() != "" {
    for line in self.graphql_variables.split("\n") {
      rows.push(("variables", trim_cr(line)))
    }
  }
  rows
}

///|
/// 浏览态 `body` 内容行 → 该行属于 `graphql` 的哪个字段（双击进对应文本框）。
/// 内容行 0 是 `[graphql]` 徽标行，其后按 `graphql_rows()` 的顺序排列。
pub fn BodyConfig::graphql_field_at_row(
  self : BodyConfig,
  content_row : Int32,
) -> EditField {
  let rows = self.graphql_rows()
  let index = content_row - 1
  if index >= 0 && index < rows.length() {
    match rows[index].0 {
      "variables" => GraphQLVariables
      _ => GraphQLQuery
    }
  } else {
    GraphQLQuery
  }
}

///|
fn infer_file_mime(path : String) -> String {
  let trimmed = path.trim().to_owned()
  let base = match trimmed.rev_find("/") {
    Some(i) if i + 1 < trimmed.length() => trimmed[i + 1:].to_owned()
    _ => trimmed
  }
  let lower = base.to_lower()
  match lower.rev_find(".") {
    Some(dot) if dot + 1 < lower.length() =>
      match lower[dot + 1:] {
        "json" => "application/json"
        "xml" => "application/xml"
        "html" | "htm" => "text/html"
        "txt" | "log" | "md" => "text/plain"
        "csv" => "text/csv"
        "png" => "image/png"
        "jpg" | "jpeg" => "image/jpeg"
        "gif" => "image/gif"
        "webp" => "image/webp"
        "svg" => "image/svg+xml"
        "pdf" => "application/pdf"
        "zip" => "application/zip"
        _ => "application/octet-stream"
      }
    _ => "application/octet-stream"
  }
}

///|
/// 按 body 模式与内容推断默认的 `Content-Type`。
pub fn BodyConfig::content_type(self : BodyConfig) -> String? {
  match self.mode {
    None => None
    Json => Some("application/json")
    Xml => Some("application/xml")
    Raw =>
      match normalize_raw_language(self.raw_language) {
        Some("json") => Some("application/json")
        Some("xml") => Some("application/xml")
        Some("html") => Some("text/html")
        Some("text") => Some("text/plain")
        _ => detect_body_content_type(Some(self.raw))
      }
    UrlEncoded => Some("application/x-www-form-urlencoded")
    FormData =>
      Some("multipart/form-data; boundary=----moonbitpost7MA4YWxkTrZu0gW")
    File =>
      if self.file_src.trim().is_empty() {
        None
      } else {
        Some(infer_file_mime(self.file_src))
      }
    GraphQL => Some("application/json")
  }
}

///|
/// 从 URL 字符串中解析 query 参数（保留 `{{var}}` 原文）。
pub fn parse_url_query_pairs(url : String) -> Array[(String, String)] {
  let no_frag = match url.find("#") {
    Some(i) => url[:i]
    None => url[:]
  }
  let q_part = match no_frag.find("?") {
    Some(i) => no_frag[i + 1:]
    None => return []
  }
  let out : Array[(String, String)] = []
  for seg in q_part.split("&") {
    if seg.is_empty() {
      continue
    }
    match seg.find("=") {
      Some(eq) => out.push((seg[:eq].to_owned(), seg[eq + 1:].to_owned()))
      None => out.push((seg.to_owned(), ""))
    }
  }
  out
}

///|
/// 用结构化 query 参数替换 URL 中的 `?query` 部分（保留 base 与 `#fragment`）。
pub fn replace_url_query_pairs(
  url : String,
  pairs : Array[(String, String)],
) -> String {
  let (before_frag, frag) = match url.find("#") {
    Some(i) => (url[:i].to_owned(), url[i:].to_owned())
    None => (url, "")
  }
  let base = match before_frag.find("?") {
    Some(i) => before_frag[:i].to_owned()
    None => before_frag
  }
  let parts : Array[String] = []
  for (k, v) in pairs {
    let key = k.trim().to_owned()
    if key == "" {
      continue
    }
    parts.push("\{key}=\{v}")
  }
  if parts.is_empty() {
    base + frag
  } else {
    base + "?" + parts.join("&") + frag
  }
}

///|
/// 合并 `url.raw` 中的 query 与结构化的 `url.query`（跳过 disabled）。
pub fn merge_url_and_query(
  url_raw : String,
  url_query : Array[@collection.Param],
) -> (String, Array[(String, String)]) {
  let pairs = parse_url_query_pairs(url_raw)
  let mut added = false
  for q in url_query {
    if q.disabled {
      continue
    }
    let mut exists = false
    for (ek, ev) in pairs {
      if ek == q.key && ev == q.value {
        exists = true
        break
      }
    }
    if !exists {
      pairs.push((q.key, q.value))
      added = true
    }
  }
  let merged_url = if added {
    replace_url_query_pairs(url_raw, pairs)
  } else {
    url_raw
  }
  (merged_url, pairs)
}

///|
/// 插值后的请求详情（展示用）。
#derive(Eq, Debug)
pub(all) struct PreparedRequest {
  http_method : String
  url : String
  /// 发送时用于历史记录的脱敏 URL（含 auth 注入参数的脱敏值）
  redacted_url : String
  query_params : Array[(String, String)]
  headers : Array[(String, String)]
  header_items : Array[HeaderItem]
  disabled_builtins : Array[String]
  body : String?
  body_config : BodyConfig
  auth : AuthConfig
  description : String?
  /// WebSocket 发送输入行的内容（`ws://` 请求才有意义；`{{var}}` 已插值）
  ws_message : String
  /// 预设消息（编辑态里存下来的）
  ws_presets : Array[String]
  /// 单请求设置（存在请求文件 `x-mpost-settings` 里，未设置走 workspace 默认）
  request_settings : @collection.RequestSettings
}

///|
/// 从选中的行 + collection 建详情数据源。空选择（collection 一条请求都没有）
/// 返回 `None`，渲染层据此画「(no selection)」。
pub fn detail_source_of(
  collection : @collection.Collection,
  row : Row?,
  vars : @collection.VarScope,
) -> DetailSource? {
  match row {
    None => None
    Some(row) => {
      let item = find_item_for_row(collection.items, row)
      match item {
        None => None
        Some(item) =>
          match item.request {
            None =>
              Some({
                name: item.name,
                path: row.path,
                id: None,
                request: None,
                undefined_vars: [],
                message: Some("(folder: pick a request under it)"),
                curl_text: None,
                masked_curl_text: None,
                revealed_curl_text: None,
                effective_limits: RequestLimits::default(),
              })
            Some(request) => {
              let secret_values = collection.secret_variable_values()
              let (prepared, undefined_vars) = prepare_request(
                request, vars, secret_values,
              )
              let secret_keys = collection.secret_variable_keys()
              let curl_text = @curl.curl_of(request)
              Some({
                name: item.name,
                path: row.path,
                id: item.id,
                request: Some(prepared),
                undefined_vars,
                message: None,
                curl_text: Some(curl_text),
                masked_curl_text: Some(
                  @curl.curl_of_redacted(request, secret_keys~),
                ),
                revealed_curl_text: Some(
                  expand_secret_vars_for_curl(curl_text, vars, secret_keys),
                ),
                effective_limits: RequestLimits::default(),
              })
            }
          }
      }
    }
  }
}

///|
/// 仅展开 `secret_keys` 里的 `{{key}}` 为当前变量作用域的实际值；
/// 普通 `{{var}}` 与未定义的 Secret 变量原样保留。
fn expand_secret_vars_for_curl(
  text : String,
  vars : @collection.VarScope,
  secret_keys : Array[String],
) -> String {
  if secret_keys.is_empty() || !text.contains("{{") {
    return text
  }
  let out = StringBuilder()
  let mut rest = text[:]
  for ;; {
    guard rest.find("{{") is Some(start) else {
      out.write_stringview(rest)
      break
    }
    out.write_stringview(rest[:start])
    let after = rest[start + 2:]
    guard after.find("}}") is Some(end) else {
      out.write_stringview(rest[start:])
      break
    }
    let name = after[:end].trim().to_owned()
    if secret_keys.contains(name) {
      match vars.env.get(name) {
        Some(v) => out.write_string(v)
        None =>
          match vars.collection.get(name) {
            Some(v) => out.write_string(v)
            None => {
              out.write_string("{{")
              out.write_stringview(after[:end])
              out.write_string("}}")
            }
          }
      }
    } else {
      out.write_string("{{")
      out.write_stringview(after[:end])
      out.write_string("}}")
    }
    rest = after[end + 2:]
  }
  out.to_string()
}

///|
/// 详情草稿 / 缓存用的稳定键：工作区请求用请求 id，否则退回显示路径。
pub fn detail_key(details : DetailSource) -> String {
  match details.id {
    Some(id) => id
    None => details.path
  }
}

///|
/// 按节点 id 或显示路径找回行对应的 `Item`。
fn find_item_for_row(
  items : Array[@collection.Item],
  row : Row,
) -> @collection.Item? {
  match row.node_id {
    Some(id) =>
      match find_item_by_id(items, id) {
        Some(item) => Some(item)
        None => find_item(items, row.path)
      }
    None => find_item(items, row.path)
  }
}

///|
fn find_item_by_id(
  items : Array[@collection.Item],
  id : String,
) -> @collection.Item? {
  for item in items {
    if item.id is Some(found) && found == id {
      return Some(item)
    }
    if item.is_folder() {
      match find_item_by_id(item.items, id) {
        Some(found) => return Some(found)
        None => ()
      }
    }
  }
  None
}

///|
/// 按稳定键（请求 id / 文件夹 id）或显示路径取**未插值**的请求（编辑器用）：
/// 存回磁盘时得留着 `{{var}}` 原文，不能把插值后的结果写进去。
pub fn raw_request_of_key(
  collection : @collection.Collection,
  key : String,
) -> PreparedRequest? {
  let item = match find_item_by_id(collection.items, key) {
    Some(item) => Some(item)
    None => find_item(collection.items, key)
  }
  match item {
    None => None
    Some(item) => prepared_of_item(item)
  }
}

///|
/// 按层级路径取**未插值**的请求（兼容旧入口 / 测试）。
pub fn raw_request_of(
  collection : @collection.Collection,
  path : String,
) -> PreparedRequest? {
  match find_item(collection.items, path) {
    None => None
    Some(item) => prepared_of_item(item)
  }
}

///|
fn prepared_of_item(item : @collection.Item) -> PreparedRequest? {
  match item.request {
    None => None
    Some(request) => {
      let headers : Array[(String, String)] = []
      let header_items : Array[HeaderItem] = []
      for header in request.headers {
        header_items.push({
          key: header.key,
          value: header.value,
          enabled: !header.disabled,
        })
        if !header.disabled {
          headers.push((header.key, header.value))
        }
      }
      let (url, query_params) = merge_url_and_query(
        request.url.to_string(),
        request.url.query,
      )
      let body_config = BodyConfig::from_collection(request.body)
      Some({
        http_method: request.http_method,
        url,
        redacted_url: url,
        query_params,
        headers,
        header_items,
        disabled_builtins: request.disabled_builtins(),
        body: body_config.summary_text(),
        body_config,
        auth: AuthConfig::from_collection(request.auth),
        description: request.description,
        ws_message: request.ws_message(),
        ws_presets: request.ws_presets(),
        request_settings: request.request_settings(),
      })
    }
  }
}

///|
/// 按层级路径找回 `Item`（路径口径与 `list_view` 的 `join_path` / 重名后缀一致：
/// `父/子/...`，同层重名按出现顺序带 `#2` / `#3` 后缀）。
///
/// 不能直接 `path.split("/")`：curl 导入（`/echo`）或 OpenAPI 路径（`GET /pets/{id}`）
/// 的请求名本身就带 `/`，硬切会把 `/echo` 拆成 `["", "echo"]` 而漏掉。
fn find_item(
  items : Array[@collection.Item],
  path : String,
) -> @collection.Item? {
  find_item_under(items, "", path)
}

///|
/// 按 `list_view.walk_items` 同一套规则重算每个兄弟节点的 `path`（同名追加
/// `#2` / `#3`），保证重名请求 / 文件夹能选中正确的那一个。
fn find_item_under(
  items : Array[@collection.Item],
  parent : String,
  path : String,
) -> @collection.Item? {
  let seen : Array[String] = []
  for item in items {
    let base = join_path(parent, item.name)
    let mut candidate = base
    let mut suffix = 2
    while seen.contains(candidate) {
      candidate = "\{base}#\{suffix}"
      suffix = suffix + 1
    }
    seen.push(candidate)
    if candidate == path {
      return Some(item)
    }
    if path.has_prefix(candidate + "/") {
      match find_item_under(item.items, candidate, path) {
        Some(found) => return Some(found)
        None => ()
      }
    }
  }
  None
}

///|
/// 把一条 collection 请求插值成可发送的形态：url 用 `raw`、header 跳过 disabled、
/// body 按 `mode` 取。未定义的变量原样保留，同时把名字报出来。
fn prepare_request(
  request : @collection.Request,
  vars : @collection.VarScope,
  secret_values : Array[String],
) -> (PreparedRequest, Array[String]) {
  let undefined : Array[String] = []
  let (raw_url, raw_query) = merge_url_and_query(
    request.url.to_string(),
    request.url.query,
  )
  let url = interpolate_into(raw_url, vars, undefined)
  let query_params : Array[(String, String)] = []
  for (k, v) in raw_query {
    query_params.push(
      (
        interpolate_into(k, vars, undefined),
        interpolate_into(v, vars, undefined),
      ),
    )
  }
  let headers : Array[(String, String)] = []
  let header_items : Array[HeaderItem] = []
  for header in request.headers {
    if header.disabled {
      let disabled_val = interpolate_into(header.value, vars, [])
      header_items.push({
        key: header.key,
        value: disabled_val,
        enabled: false,
      })
    } else {
      let val = interpolate_into(header.value, vars, undefined)
      headers.push((header.key, val))
      header_items.push({ key: header.key, value: val, enabled: true, })
    }
  }
  let body_config = BodyConfig::from_collection(request.body).interpolate(
    vars, undefined,
  )
  let auth = AuthConfig::from_collection(request.auth).interpolate(
    vars, undefined,
  )
  let redacted_url = build_redacted_url(url, auth, secret_values)
  let ws_message = interpolate_into(request.ws_message(), vars, undefined)
  let ws_presets : Array[String] = []
  for preset in request.ws_presets() {
    ws_presets.push(interpolate_into(preset, vars, undefined))
  }
  (
    {
      http_method: request.http_method,
      url,
      redacted_url,
      query_params,
      headers,
      header_items,
      disabled_builtins: request.disabled_builtins(),
      body: body_config.summary_text(),
      body_config,
      auth,
      description: request.description,
      ws_message,
      ws_presets,
      request_settings: request.request_settings(),
    },
    undefined,
  )
}

///|
/// 构造历史/展示用的脱敏 URL：先替换 Secret 变量值并脱敏 userinfo 与敏感
/// query 参数；auth 注入的 query 参数值无论键名一律写 `<REDACTED>`。
fn build_redacted_url(
  url : String,
  auth : AuthConfig,
  secret_values : Array[String],
) -> String {
  let redacted = @history.redact_url(
    @history.redact_secret_values(url, secret_values),
  )
  let with_auth = match auth.query_param() {
    Some((key, _value)) => {
      let sep = if url.contains("?") { "&" } else { "?" }
      let safe_key = @history.redact_secret_values(key, secret_values)
      redacted + sep + safe_key + "=" + @history.redacted_placeholder
    }
    None => redacted
  }
  @history.redact_url(with_auth)
}

///|
/// 插值一段文本，把没定义到的变量名并进 `undefined`（去重）。
fn interpolate_into(
  text : String,
  vars : @collection.VarScope,
  undefined : Array[String],
) -> String {
  let resolution = try @collection.interpolate(text[:], vars) catch {
    _ => return text
  } noraise {
    resolution => resolution
  }
  for name in resolution.undefined {
    if !undefined.contains(name) {
      undefined.push(name)
    }
  }
  resolution.text
}

///|
fn has_header_ci(headers : Array[(String, String)], name : String) -> Bool {
  let wanted = name.to_lower()
  for (key, _) in headers {
    if key.to_lower() == wanted {
      return true
    }
  }
  false
}

///|
fn extract_host_header(url : String) -> String? {
  let lower = url.to_lower()
  let rest = if lower.has_prefix("https://") {
    url[8:].to_owned()
  } else if lower.has_prefix("http://") {
    url[7:].to_owned()
  } else {
    return None
  }
  let mut end = rest.length()
  for i = 0; i < rest.length(); i = i + 1 {
    let ch = rest.code_unit_at(i)
    if ch == '/' || ch == '?' || ch == '#' {
      end = i
      break
    }
  }
  let authority = rest[:end].to_owned()
  let hostport = match authority.rev_find("@") {
    Some(idx) => authority[idx + 1:].to_owned()
    None => authority
  }
  if hostport == "" || hostport.contains("{{") {
    None
  } else {
    Some(hostport)
  }
}

///|
/// 若请求体是良构 JSON 或 XML，自动推断对应的 `Content-Type` 请求头。
pub fn detect_body_content_type(body : String?) -> String? {
  match body {
    Some(text) => {
      if text.trim().is_empty() {
        return None
      }
      if !should_skip_json_parse(text) && try_json_parse(text) is Some(_) {
        Some("application/json")
      } else if !should_skip_xml_parse(text) && try_xml_parse(text) is Some(_) {
        Some("application/xml")
      } else {
        None
      }
    }
    None => None
  }
}

///|
/// 请求头来源：用户显式设置 / auth 自动生成 / req body 类型设置 / mpost 内置默认头。
#derive(Eq, Debug)
pub(all) enum HeaderSource {
  Explicit
  Auth
  Body
  Mpost
}

///|
pub fn HeaderSource::label(self : HeaderSource) -> String {
  match self {
    Explicit => "custom"
    Auth => "auth"
    Body => "body"
    Mpost => "mpost"
  }
}

///|
/// 带来源标记的请求头条目（含启用状态与是否被自定义头覆盖）。
#derive(Eq, Debug)
pub(all) struct HeaderEntry {
  key : String
  value : String
  source : HeaderSource
  enabled : Bool
  overridden : Bool
}

///|
fn has_entry_ci(entries : Array[HeaderEntry], name : String) -> Bool {
  let wanted = name.to_lower()
  for entry in entries {
    if entry.key.to_lower() == wanted {
      return true
    }
  }
  false
}

///|
pub fn is_header_disabled_ci(
  disabled_names : Array[String],
  name : String,
) -> Bool {
  let wanted = name.to_lower()
  for item in disabled_names {
    if item.to_lower() == wanted {
      return true
    }
  }
  false
}

///|
fn enabled_custom_names_ci(items : Array[HeaderItem]) -> Array[String] {
  let out : Array[String] = []
  for item in items {
    if item.enabled && item.key.trim() != "" {
      let lower = item.key.trim().to_lower().to_owned()
      if !out.contains(lower) {
        out.push(lower)
      }
    }
  }
  out
}

///|
/// 计算请求头完整条目列表（内置请求头始终在前，自定义请求头在后）：
/// 1. `Auth` 自动生成的头
/// 2. `Body` 类型设置 / 推断的 `Content-Type`
/// 3. `Mpost` 内置默认头 (`Host`/`Connection`/`Accept`/`Accept-Encoding`/`User-Agent`/`Content-Length`)
/// 4. `Explicit` 用户自定义头（启用且同名的自定义头会覆盖对应的内置头，被覆盖的内置头标记 `overridden = true`）
pub fn resolve_effective_headers(
  custom_items : Array[HeaderItem],
  auth : AuthConfig,
  body_config : BodyConfig,
  body_text : String?,
  url : String,
  http_method : String,
  disabled_builtins~ : Array[String] = [],
) -> Array[HeaderEntry] {
  let out : Array[HeaderEntry] = []
  let overridden_names = enabled_custom_names_ci(custom_items)
  fn push_builtin(key : String, value : String, source : HeaderSource) -> Unit {
    if has_entry_ci(out, key) {
      return
    }
    let lower = key.to_lower()
    let overridden = overridden_names.contains(lower) ||
      (
        lower == "content-length" &&
        overridden_names.contains("transfer-encoding")
      )
    let enabled = !is_header_disabled_ci(disabled_builtins, key)
    out.push({ key, value, source, enabled, overridden, })
  }
  match auth.header() {
    Some((key, value)) => push_builtin(key, value, Auth)
    None => ()
  }
  let inferred_ct = match body_config.content_type() {
    Some(ct) => Some(ct)
    None =>
      if body_config.mode == None {
        detect_body_content_type(body_text)
      } else {
        None
      }
  }
  match inferred_ct {
    Some(ct) => push_builtin("Content-Type", ct, Body)
    None => ()
  }
  match extract_host_header(url) {
    Some(host) => push_builtin("Host", host, Mpost)
    None => ()
  }
  push_builtin("Connection", "close", Mpost)
  push_builtin("Accept", "*/*", Mpost)
  push_builtin("Accept-Encoding", "gzip, deflate", Mpost)
  push_builtin("User-Agent", "mpost", Mpost)
  match body_config.mode {
    Raw | Json | Xml =>
      if body_config.raw != "" {
        push_builtin(
          "Content-Length",
          @utf8.encode(body_config.raw).length().to_string(),
          Mpost,
        )
      } else {
        let m = http_method.to_upper()
        if m == "POST" || m == "PUT" || m == "PATCH" {
          push_builtin("Content-Length", "0", Mpost)
        }
      }
    UrlEncoded =>
      match body_config.summary_text() {
        Some(b) if b != "" =>
          push_builtin(
            "Content-Length",
            @utf8.encode(b).length().to_string(),
            Mpost,
          )
        _ => {
          let m = http_method.to_upper()
          if m == "POST" || m == "PUT" || m == "PATCH" {
            push_builtin("Content-Length", "0", Mpost)
          }
        }
      }
    GraphQL =>
      match body_config.summary_text() {
        Some(b) if b != "" =>
          push_builtin(
            "Content-Length",
            @utf8.encode(b).length().to_string(),
            Mpost,
          )
        _ => {
          let m = http_method.to_upper()
          if m == "POST" || m == "PUT" || m == "PATCH" {
            push_builtin("Content-Length", "0", Mpost)
          }
        }
      }
    File | FormData => ()
    None =>
      match body_text {
        Some(b) if b != "" =>
          push_builtin(
            "Content-Length",
            @utf8.encode(b).length().to_string(),
            Mpost,
          )
        _ => {
          let m = http_method.to_upper()
          if m == "POST" || m == "PUT" || m == "PATCH" {
            push_builtin("Content-Length", "0", Mpost)
          }
        }
      }
  }
  for item in custom_items {
    out.push({
      key: item.key,
      value: item.value,
      source: Explicit,
      enabled: item.enabled,
      overridden: false,
    })
  }
  out
}

///|
/// 把请求头拆成「用户自定义」与「内置生成（auth / body / mpost）」两组。
pub fn split_header_entries(
  entries : Array[HeaderEntry],
) -> (Array[HeaderEntry], Array[HeaderEntry]) {
  let explicit : Array[HeaderEntry] = []
  let builtin : Array[HeaderEntry] = []
  for entry in entries {
    match entry.source {
      Explicit => explicit.push(entry)
      Auth | Body | Mpost => builtin.push(entry)
    }
  }
  (explicit, builtin)
}

///|
/// 统计 `(启用的自定义数, 生效的内置数, 内置总数)`。
pub fn header_counts(entries : Array[HeaderEntry]) -> (Int32, Int32, Int32) {
  let mut active_custom : Int32 = 0
  let mut active_builtin : Int32 = 0
  let mut builtin_total : Int32 = 0
  for entry in entries {
    match entry.source {
      Explicit => if entry.enabled { active_custom = active_custom + 1 }
      Auth | Body | Mpost => {
        builtin_total = builtin_total + 1
        if entry.enabled && !entry.overridden {
          active_builtin = active_builtin + 1
        }
      }
    }
  }
  (active_custom, active_builtin, builtin_total)
}

///|
/// URL 是不是 WebSocket 地址（只看 scheme 前缀，大小写不敏感）。
pub fn is_websocket_url(url : String) -> Bool {
  let lower = url.trim().to_lower()
  lower.has_prefix("ws://") || lower.has_prefix("wss://")
}

///|
/// 这条请求是不是 WebSocket（`ws://` / `wss://`）。
pub fn PreparedRequest::is_websocket(self : PreparedRequest) -> Bool {
  is_websocket_url(self.url)
}

///|
/// 取规范化后的自定义请求头列表（兼容旧 `headers` 构造）。
pub fn PreparedRequest::custom_header_items(
  self : PreparedRequest,
) -> Array[HeaderItem] {
  if !self.header_items.is_empty() {
    self.header_items
  } else {
    self.headers.map(fn(kv) { { key: kv.0, value: kv.1, enabled: true, } })
  }
}

///|
/// 实际发送时的完整请求头（含来源、启用状态与覆盖标记）。
pub fn PreparedRequest::effective_header_entries(
  self : PreparedRequest,
) -> Array[HeaderEntry] {
  resolve_effective_headers(
    self.custom_header_items(),
    self.auth,
    self.body_config,
    self.body,
    self.url,
    self.http_method,
    disabled_builtins=self.disabled_builtins,
  )
}

///|
/// 实际发送时生效的请求头（跳过被禁用与被覆盖的条目）。
pub fn PreparedRequest::effective_headers(
  self : PreparedRequest,
) -> Array[(String, String)] {
  let out : Array[(String, String)] = []
  let entries = self.effective_header_entries()
  for entry in entries {
    match entry.source {
      Explicit => if entry.enabled { out.push((entry.key, entry.value)) }
      Auth | Body | Mpost =>
        if entry.enabled && !entry.overridden {
          out.push((entry.key, entry.value))
        }
    }
  }
  out
}

///|
/// 详情数据源 → 发送器要的请求。没有请求（文件夹）时给 `None`。
pub fn PreparedRequest::to_send_request(self : PreparedRequest) -> SendRequest {
  let custom = self.custom_header_items()
  let headers : Array[(String, String)] = []
  for item in custom {
    if item.enabled {
      headers.push((item.key, item.value))
    }
  }
  let entries = self.effective_header_entries()
  let disabled_builtins : Array[String] = []
  for entry in entries {
    match entry.source {
      Auth | Body =>
        if !entry.enabled {
          let lower = entry.key.to_lower()
          if !disabled_builtins.contains(lower) {
            disabled_builtins.push(lower)
          }
        } else if !entry.overridden && !has_header_ci(headers, entry.key) {
          headers.push((entry.key, entry.value))
        }
      Mpost =>
        if !entry.enabled {
          let lower = entry.key.to_lower()
          if !disabled_builtins.contains(lower) {
            disabled_builtins.push(lower)
          }
        }
      Explicit => ()
    }
  }
  let url = match self.auth.query_param() {
    Some((key, value)) => {
      let sep = if self.url.contains("?") { "&" } else { "?" }
      "\{self.url}\{sep}\{key}=\{value}"
    }
    None => self.url
  }
  {
    http_method: self.http_method,
    url,
    headers,
    disabled_builtins,
    body: self.body,
    body_config: self.body_config,
    request_settings: self.request_settings,
  }
}

///|
pub extend SendRequest with Eq::{equal, not_equal}

///|
pub extend SendRequest with @debug.Debug::{to_repr}

///|
pub extend SendOutcome with Eq::{equal, not_equal}

///|
pub extend SendOutcome with @debug.Debug::{to_repr}

///|
pub extend StreamEvent with Eq::{equal, not_equal}

///|
pub extend StreamOutcome with Eq::{equal, not_equal}

///|
pub extend StreamUpdate with Eq::{equal, not_equal}

///|
pub extend StreamEnd with Eq::{equal, not_equal}

///|
pub extend WsFrame with Eq::{equal, not_equal}

///|
pub extend WsFrame with @debug.Debug::{to_repr}

///|
pub extend WsOutcome with Eq::{equal, not_equal}

///|
pub extend WsOutcome with @debug.Debug::{to_repr}

///|
pub extend ResponseState with Eq::{equal, not_equal}

///|
pub extend ResponseState with @debug.Debug::{to_repr}

///|
pub extend DetailSource with @debug.Debug::{to_repr}

///|
pub extend PreparedRequest with Eq::{equal, not_equal}

///|
pub extend PreparedRequest with @debug.Debug::{to_repr}
