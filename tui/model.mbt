// Derived from PaiGack/moonbit_dive tui/model.mbt
// https://github.com/PaiGack/dive/blob/main/tui/model.mbt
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
/// 一条插值后的请求描述（发送器要的全部输入）。
#derive(Eq, Debug)
pub(all) struct SendRequest {
  http_method : String
  url : String
  headers : Array[(String, String)]
  body : String?
  body_config : BodyConfig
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
/// 响应状态：P2 只做「发出去 → 显示响应」。
#derive(Eq, Debug)
pub(all) enum ResponseState {
  Idle
  Sending
  Received(SendOutcome)
  Failed(String)
}

///|
/// 发送器：由 `cmd/mpost` 注入（读到 `<collection.json>` 的程序知道怎么发请求）。
pub type Sender = async (SendRequest) -> SendOutcome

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
    auth_type: AuthType::NoAuth,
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
/// 支持的请求体模式。
#derive(Eq, Debug)
pub(all) enum BodyMode {
  None
  Raw
  UrlEncoded
  FormData
  File
}

///|
pub fn BodyMode::label(self : BodyMode) -> String {
  match self {
    None => "none"
    Raw => "raw"
    UrlEncoded => "urlencoded"
    FormData => "formdata"
    File => "file"
  }
}

///|
pub fn BodyMode::from_label(label : String) -> BodyMode {
  match label.trim().to_lower() {
    "raw" => Raw
    "urlencoded" => UrlEncoded
    "formdata" => FormData
    "file" => File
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
}

///|
pub fn BodyConfig::none() -> BodyConfig {
  {
    mode: BodyMode::None,
    raw: "",
    raw_language: None,
    urlencoded: [],
    formdata: [],
    file_src: "",
  }
}

///|
pub fn BodyConfig::from_collection(body : @collection.Body?) -> BodyConfig {
  match body {
    None => BodyConfig::none()
    Some(b) =>
      match b.mode {
        "raw" =>
          {
            ..BodyConfig::none(),
            mode: BodyMode::Raw,
            raw: b.raw.unwrap_or(""),
            raw_language: b.raw_language,
          }
        "urlencoded" => {
          let pairs : Array[(String, String)] = []
          for p in b.urlencoded {
            if !p.disabled {
              pairs.push((p.key, p.value))
            }
          }
          {
            ..BodyConfig::none(),
            mode: BodyMode::UrlEncoded,
            urlencoded: pairs,
          }
        }
        "formdata" => {
          let fields : Array[FormField] = []
          for p in b.formdata {
            if !p.disabled {
              if p.is_file() {
                fields.push({
                  key: p.key,
                  value: p.file_src(),
                  kind: FormFieldKind::File,
                })
              } else {
                fields.push({
                  key: p.key,
                  value: p.value,
                  kind: FormFieldKind::Text,
                })
              }
            }
          }
          { ..BodyConfig::none(), mode: BodyMode::FormData, formdata: fields, }
        }
        "file" =>
          {
            ..BodyConfig::none(),
            mode: BodyMode::File,
            file_src: b.file_src.unwrap_or(""),
          }
        _ => BodyConfig::none()
      }
  }
}

///|
pub fn BodyConfig::to_collection_body(self : BodyConfig) -> @collection.Body? {
  match self.mode {
    None => None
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
    Raw => { ..self, raw: interpolate_into(self.raw, vars, undefined), }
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
  }
}

///|
pub fn BodyConfig::is_empty(self : BodyConfig) -> Bool {
  match self.mode {
    None => true
    Raw => self.raw == ""
    UrlEncoded => self.urlencoded.is_empty()
    FormData => self.formdata.is_empty()
    File => self.file_src.trim().is_empty()
  }
}

///|
/// 兼容旧 `body : String?` 的文本视图。
pub fn BodyConfig::summary_text(self : BodyConfig) -> String? {
  match self.mode {
    None => None
    Raw => if self.raw == "" { None } else { Some(self.raw) }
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
    Raw =>
      match self.raw_language {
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
  query_params : Array[(String, String)]
  headers : Array[(String, String)]
  body : String?
  body_config : BodyConfig
  auth : AuthConfig
  description : String?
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
      let item = find_item(collection.items, row.path)
      match item {
        None => None
        Some(item) =>
          match item.request {
            None =>
              Some({
                name: item.name,
                path: row.path,
                id: item.id,
                request: None,
                undefined_vars: [],
                message: Some("(folder: pick a request under it)"),
              })
            Some(request) => {
              let (prepared, undefined_vars) = prepare_request(request, vars)
              Some({
                name: item.name,
                path: row.path,
                id: item.id,
                request: Some(prepared),
                undefined_vars,
                message: None,
              })
            }
          }
      }
    }
  }
}

///|
/// 按层级路径取**未插值**的请求（编辑器用）：存回磁盘时得留着 `{{var}}` 原文，
/// 不能把插值后的结果写进去。找不到 / 选中的是文件夹给 `None`。
pub fn raw_request_of(
  collection : @collection.Collection,
  path : String,
) -> PreparedRequest? {
  let item = match find_item(collection.items, path) {
    None => return None
    Some(item) => item
  }
  match item.request {
    None => None
    Some(request) => {
      let headers : Array[(String, String)] = []
      for header in request.headers {
        if header.disabled {
          continue
        }
        headers.push((header.key, header.value))
      }
      let (url, query_params) = merge_url_and_query(
        request.url.to_string(),
        request.url.query,
      )
      let body_config = BodyConfig::from_collection(request.body)
      Some({
        http_method: request.http_method,
        url,
        query_params,
        headers,
        body: body_config.summary_text(),
        body_config,
        auth: AuthConfig::from_collection(request.auth),
        description: request.description,
      })
    }
  }
}

///|
/// 按层级路径找回 `Item`（路径口径与 `list_view` 的 `join_path` 一致：
/// `父/子/...`，同层重名带 `#2` 后缀）。
fn find_item(
  items : Array[@collection.Item],
  path : String,
) -> @collection.Item? {
  let segments : Array[String] = path
    .split("/")
    .map(fn(s) { s.to_owned() })
    .collect()
  find_segment(items, segments, 0)
}

///|
fn find_segment(
  items : Array[@collection.Item],
  segments : Array[String],
  index : Int32,
) -> @collection.Item? {
  if index >= segments.length() {
    return None
  }
  let wanted = strip_suffix_index(segments[index])
  for item in items {
    if item.name == wanted {
      if index + 1 >= segments.length() {
        return Some(item)
      }
      return find_segment(item.items, segments, index + 1)
    }
  }
  None
}

///|
/// 去掉 `#2` 这类重名后缀。
fn strip_suffix_index(segment : String) -> String {
  // 后缀形如 `#<数字>`，只认末尾那一段
  let mut index = segment.length() - 1
  while index > 0 {
    if segment.code_unit_at(index) == '#' {
      return segment[:index].to_owned()
    }
    index = index - 1
  }
  segment
}

///|
/// 把一条 collection 请求插值成可发送的形态：url 用 `raw`、header 跳过 disabled、
/// body 按 `mode` 取。未定义的变量原样保留，同时把名字报出来。
fn prepare_request(
  request : @collection.Request,
  vars : @collection.VarScope,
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
  for header in request.headers {
    if header.disabled {
      continue
    }
    headers.push((header.key, interpolate_into(header.value, vars, undefined)))
  }
  let body_config = BodyConfig::from_collection(request.body).interpolate(
    vars, undefined,
  )
  let auth = AuthConfig::from_collection(request.auth).interpolate(
    vars, undefined,
  )
  (
    {
      http_method: request.http_method,
      url,
      query_params,
      headers,
      body: body_config.summary_text(),
      body_config,
      auth,
      description: request.description,
    },
    undefined,
  )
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
/// 实际发送时的完整请求头：主动设置的 headers + auth 自动生成的头 +
/// json/xml 自动推断的 `Content-Type` + 内置默认头
///（`Host`、`Connection`、`Accept`、`Accept-Encoding`、`User-Agent: mpost`、`Content-Length`）。
/// 同名头（大小写不敏感）以主动设置的为准，不重复追加。
pub fn PreparedRequest::effective_headers(
  self : PreparedRequest,
) -> Array[(String, String)] {
  let out : Array[(String, String)] = self.headers.copy()
  match self.auth.header() {
    Some((key, value)) => if !has_header_ci(out, key) { out.push((key, value)) }
    None => ()
  }
  let inferred_ct = match self.body_config.content_type() {
    Some(ct) => Some(ct)
    None =>
      if self.body_config.mode == BodyMode::None {
        detect_body_content_type(self.body)
      } else {
        None
      }
  }
  match inferred_ct {
    Some(ct) =>
      if !has_header_ci(out, "Content-Type") {
        out.push(("Content-Type", ct))
      }
    None => ()
  }
  match extract_host_header(self.url) {
    Some(host) => if !has_header_ci(out, "Host") { out.push(("Host", host)) }
    None => ()
  }
  if !has_header_ci(out, "Connection") {
    out.push(("Connection", "close"))
  }
  if !has_header_ci(out, "Accept") {
    out.push(("Accept", "*/*"))
  }
  if !has_header_ci(out, "Accept-Encoding") {
    out.push(("Accept-Encoding", "gzip, deflate"))
  }
  if !has_header_ci(out, "User-Agent") {
    out.push(("User-Agent", "mpost"))
  }
  if !has_header_ci(out, "Content-Length") &&
    !has_header_ci(out, "Transfer-Encoding") {
    match self.body_config.mode {
      Raw =>
        if self.body_config.raw != "" {
          out.push(
            (
              "Content-Length",
              @utf8.encode(self.body_config.raw).length().to_string(),
            ),
          )
        } else {
          let m = self.http_method.to_upper()
          if m == "POST" || m == "PUT" || m == "PATCH" {
            out.push(("Content-Length", "0"))
          }
        }
      UrlEncoded =>
        match self.body_config.summary_text() {
          Some(b) if b != "" =>
            out.push(("Content-Length", @utf8.encode(b).length().to_string()))
          _ => {
            let m = self.http_method.to_upper()
            if m == "POST" || m == "PUT" || m == "PATCH" {
              out.push(("Content-Length", "0"))
            }
          }
        }
      File | FormData => ()
      None =>
        match self.body {
          Some(b) if b != "" =>
            out.push(("Content-Length", @utf8.encode(b).length().to_string()))
          _ => {
            let m = self.http_method.to_upper()
            if m == "POST" || m == "PUT" || m == "PATCH" {
              out.push(("Content-Length", "0"))
            }
          }
        }
    }
  }
  out
}

///|
/// 详情数据源 → 发送器要的请求。没有请求（文件夹）时给 `None`。
pub fn PreparedRequest::to_send_request(self : PreparedRequest) -> SendRequest {
  let headers : Array[(String, String)] = self.headers.copy()
  match self.auth.header() {
    Some((key, value)) =>
      if !has_header_ci(headers, key) {
        headers.push((key, value))
      }
    None => ()
  }
  let inferred_ct = match self.body_config.content_type() {
    Some(ct) => Some(ct)
    None =>
      if self.body_config.mode == BodyMode::None {
        detect_body_content_type(self.body)
      } else {
        None
      }
  }
  match inferred_ct {
    Some(ct) =>
      if !has_header_ci(headers, "Content-Type") {
        headers.push(("Content-Type", ct))
      }
    None => ()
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
    body: self.body,
    body_config: self.body_config,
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
pub extend ResponseState with Eq::{equal, not_equal}

///|
pub extend ResponseState with @debug.Debug::{to_repr}

///|
pub extend DetailSource with @debug.Debug::{to_repr}

///|
pub extend PreparedRequest with Eq::{equal, not_equal}

///|
pub extend PreparedRequest with @debug.Debug::{to_repr}
