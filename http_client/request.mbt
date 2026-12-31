///|
/// 请求：从 collection 的 `Request` 组装成能直接写到 socket 上的字节流。
///
/// 拼装规则（RFC 7230）：
/// - 请求行 `METHOD <target> HTTP/1.1`
/// - `Host` 必带，非默认端口带 `:port`，IPv6 加方括号
/// - 有 body 用 `Content-Length`；`chunked = true` 时改用 `Transfer-Encoding: chunked`
/// - `Accept-Encoding: gzip, deflate` 必须显式带上，否则拿不到压缩体
/// - 已经有同名的头（调用方显式设了）就不覆盖

///|

///|
pub struct HttpRequest {
  /// 请求方法（`GET` / `POST` ...），构造时统一转大写
  verb : String
  url : HttpUrl
  headers : Array[Header]
  /// 被用户显式禁用的内置默认请求头名称（小写）
  suppressed_headers : Array[String]
  mut body : Bytes?
  /// 用 `Transfer-Encoding: chunked` 发 body（而不是 `Content-Length`）
  mut chunked : Bool
}

///|
/// 发送选项。
pub struct RequestOptions {
  /// 整个请求（连接 + 发送 + 读完响应）的毫秒上限，超时抛 `Timeout`
  timeout_ms : Int32
  /// 建立连接（TCP + TLS 握手）单独的毫秒上限，超时抛 `ConnectTimeout`
  connect_timeout_ms : Int32
  /// 响应体最多读多少字节，超出部分丢弃并标记 `truncated`
  max_body_bytes : Int32
  /// 响应头最多多少字节，超了抛 `BadResponse("response head too large")`
  max_head_bytes : Int32
  /// 验证 TLS 证书（测试里连本地自签服务时可关）
  verify_tls : Bool
  /// 是否自动跟随 301/302/303/307/308 重定向
  follow_redirects : Bool
  /// 最多跟随多少跳重定向
  max_redirects : Int32
  /// 可选的共享 Cookie Jar（None = 不自动收发 Cookie）
  cookie_jar : @cookie.CookieJar?
}

///|
pub fn RequestOptions::default() -> RequestOptions {
  {
    timeout_ms: 30_000,
    connect_timeout_ms: 10_000,
    max_body_bytes: 4 * 1024 * 1024,
    max_head_bytes: 64 * 1024,
    verify_tls: true,
    follow_redirects: true,
    max_redirects: 10,
    cookie_jar: None,
  }
}

///|
pub fn RequestOptions::with_timeout(
  self : RequestOptions,
  ms : Int32,
) -> RequestOptions {
  { ..self, timeout_ms: ms, }
}

///|
pub fn RequestOptions::with_connect_timeout(
  self : RequestOptions,
  ms : Int32,
) -> RequestOptions {
  { ..self, connect_timeout_ms: ms, }
}

///|
pub fn RequestOptions::with_max_head_bytes(
  self : RequestOptions,
  n : Int32,
) -> RequestOptions {
  { ..self, max_head_bytes: n, }
}

///|
pub fn RequestOptions::with_max_body_bytes(
  self : RequestOptions,
  n : Int32,
) -> RequestOptions {
  { ..self, max_body_bytes: n, }
}

///|
pub fn RequestOptions::with_verify_tls(
  self : RequestOptions,
  verify : Bool,
) -> RequestOptions {
  { ..self, verify_tls: verify, }
}

///|
pub fn RequestOptions::with_follow_redirects(
  self : RequestOptions,
  follow : Bool,
) -> RequestOptions {
  { ..self, follow_redirects: follow, }
}

///|
pub fn RequestOptions::with_max_redirects(
  self : RequestOptions,
  max : Int32,
) -> RequestOptions {
  { ..self, max_redirects: max, }
}

///|
/// 挂上共享 Cookie Jar（`None` 关闭自动收发）。
pub fn RequestOptions::with_cookie_jar(
  self : RequestOptions,
  jar : @cookie.CookieJar?,
) -> RequestOptions {
  { ..self, cookie_jar: jar, }
}

///|
/// 归一化 HTTP 方法名：去首尾空白 + 转大写（保留任意方法名，供自定义方法用）。
pub fn normalize_http_method(raw : String) -> String {
  @collection.normalize_http_method(raw)
}

///|
/// 方法名是否可用：1..=32 个 RFC 7230 tchar，不含空格 / 控制字符 / 换行。
pub fn is_valid_http_method(verb : String) -> Bool {
  @collection.is_valid_http_method(verb)
}

///|
pub fn HttpRequest::new(verb : String, url : HttpUrl) -> HttpRequest {
  {
    verb: normalize_http_method(verb),
    url,
    headers: [],
    suppressed_headers: [],
    body: None,
    chunked: false,
  }
}

///|
/// 标记禁用某个自动补齐的内置请求头（大小写不敏感）。
pub fn HttpRequest::suppress_header(self : HttpRequest, name : String) -> Unit {
  let lower = name.trim().to_lower().to_owned()
  if lower != "" && !self.suppressed_headers.contains(lower) {
    self.suppressed_headers.push(lower)
  }
}

///|
pub fn HttpRequest::is_header_suppressed(
  self : HttpRequest,
  name : String,
) -> Bool {
  self.suppressed_headers.contains(name.to_lower())
}

///|
/// 加/换一个头（大小写不敏感地替换同名头）。
pub fn HttpRequest::set_header(
  self : HttpRequest,
  name : String,
  value : String,
) -> Unit {
  for i, h in self.headers {
    if header_name_eq(h.name, name) {
      self.headers[i] = { name, value, }
      return
    }
  }
  self.headers.push({ name, value, })
}

///|
pub fn HttpRequest::header(self : HttpRequest, name : String) -> String? {
  header_merged(self.headers, name)
}

///|
pub fn HttpRequest::has_header(self : HttpRequest, name : String) -> Bool {
  !headers_named(self.headers, name).is_empty()
}

///|
/// 追加 `Content-Length` / `Host` / `Accept-Encoding` 这些必需头（已有的不动）。
fn HttpRequest::apply_defaults(self : HttpRequest) -> Unit {
  if !self.has_header("Host") && !self.is_header_suppressed("Host") {
    // `Host` 放第一行（RFC 7230 推荐，也方便人读原始报文）
    self.headers.insert(0, Header::new("Host", self.url.host_header()))
  }
  if !self.has_header("Connection") && !self.is_header_suppressed("Connection") {
    self.set_header("Connection", "close")
  }
  if !self.has_header("Accept") && !self.is_header_suppressed("Accept") {
    self.set_header("Accept", "*/*")
  }
  if !self.has_header("Accept-Encoding") &&
    !self.is_header_suppressed("Accept-Encoding") {
    self.set_header("Accept-Encoding", "gzip, deflate")
  }
  if !self.has_header("User-Agent") && !self.is_header_suppressed("User-Agent") {
    self.set_header("User-Agent", "mpost")
  }
  match self.body {
    Some(body) =>
      if self.chunked {
        if !self.has_header("Transfer-Encoding") {
          self.set_header("Transfer-Encoding", "chunked")
        }
      } else if !self.has_header("Content-Length") &&
        !self.has_header("Transfer-Encoding") &&
        !self.is_header_suppressed("Content-Length") {
        self.set_header("Content-Length", body.length().to_string())
      }
    None =>
      if self.has_method_body() &&
        !self.has_header("Content-Length") &&
        !self.has_header("Transfer-Encoding") &&
        !self.is_header_suppressed("Content-Length") {
        self.set_header("Content-Length", "0")
      }
  }
}

///|
fn HttpRequest::has_method_body(self : HttpRequest) -> Bool {
  self.verb == "POST" || self.verb == "PUT" || self.verb == "PATCH"
}

///|
/// chunked 编码：每块 `hex(len)\r\n` + 数据 + `\r\n`，最后 `0\r\n\r\n`。
pub fn encode_chunked(data : Bytes, chunk_size : Int32) -> Bytes {
  let size = if chunk_size <= 0 { 1 } else { chunk_size }
  let out = @buffer.Buffer()
  let total = data.length()
  for offset = 0; offset < total; {
    let len = @cmp.minimum(size, total - offset)
    out.write_string_utf8(len.to_string(radix=16))
    out.write_string_utf8("\r\n")
    out.write_bytesview(data[offset:offset + len])
    out.write_string_utf8("\r\n")
    continue offset + len
  }
  out.write_string_utf8("0\r\n\r\n")
  out.to_bytes()
}

///|
/// 请求的最终字节流：请求行 + 头 + 空行 + body。
pub fn HttpRequest::to_bytes(self : HttpRequest) -> Bytes {
  self.apply_defaults()
  let head = StringBuilder()
  head.write_string(self.verb)
  head.write_char(' ')
  head.write_string(self.url.request_target())
  head.write_string(" HTTP/1.1\r\n")
  for h in self.headers {
    head.write_string(h.name)
    head.write_string(": ")
    head.write_string(h.value)
    head.write_string("\r\n")
  }
  head.write_string("\r\n")
  let out = @buffer.Buffer()
  out.write_string_utf8(head.to_string())
  match self.body {
    None => ()
    Some(body) =>
      if self.chunked {
        out.write_bytesview(encode_chunked(body, 8192))
      } else {
        out.write_bytesview(body)
      }
  }
  out.to_bytes()
}

///|
/// 只算出「请求头」文本，单测里断言用。
pub fn HttpRequest::head_text(self : HttpRequest) -> String {
  let bytes = self.to_bytes()
  match bytes.find(b"\r\n\r\n") {
    Some(i) => @utf8.decode_lossy(bytes[:i + 4])
    None => @utf8.decode_lossy(bytes)
  }
}

///|
fn interp(
  text : String,
  scope : @collection.VarScope,
) -> String raise HttpError {
  @collection.interpolate_strict(text[:], scope) catch {
    e => raise Variable(var_error_text(e))
  }
}

///|
/// 组装 URL / header / auth（不含 body，供同步与异步构造共用）。
fn build_base_request(
  req : @collection.Request,
  scope : @collection.VarScope,
) -> HttpRequest raise HttpError {
  let raw_url = interp(req.url.raw, scope)
  let parsed = if raw_url != "" {
    HttpUrl::parse(raw_url[:])
  } else {
    let url = req.url
    let scheme = url.protocol.unwrap_or("http")
    let port = url.port.unwrap_or("")
    let host = url.host
    let path_parts : Array[String] = []
    for seg in url.path {
      path_parts.push(interp(seg, scope))
    }
    let path = if path_parts.length() > 0 {
      "/" + path_parts.join("/")
    } else {
      "/"
    }
    let query_parts : Array[String] = []
    for q in url.query {
      if !q.disabled {
        query_parts.push(
          percent_encode(interp(q.key, scope)[:]) +
          "=" +
          percent_encode(interp(q.value, scope)[:]),
        )
      }
    }
    let query = query_parts.join("&")
    let authority = if port == "" { host } else { host + ":" + port }
    let assembled = scheme + "://" + authority + path
    let full = if query == "" { assembled } else { assembled + "?" + query }
    HttpUrl::parse(full[:])
  }
  let out = HttpRequest::new(req.http_method, parsed)
  for name in req.disabled_builtins() {
    out.suppress_header(name)
  }
  for h in req.headers {
    if !h.disabled {
      out.headers.push(
        Header::new(interp(h.key, scope), interp(h.value, scope)),
      )
    }
  }
  // 结构化 query（在 url.raw 里没有、但单独列了 query 的情况）追加到 url
  for q in parsed_query(req.url, scope) {
    let mut exists = false
    for existing in out.url.query {
      if existing.key == q.key && existing.value == q.value {
        exists = true
        break
      }
    }
    if !exists {
      out.url.query.push(q)
    }
  }
  match apply_auth(req.auth, scope) {
    Some((name, value)) =>
      if !out.has_header(name) {
        out.headers.push(Header::new(name, value))
      }
    None => ()
  }
  match req.auth {
    Some(a) if a.type_ == "apikey" &&
      a.params.get("in").unwrap_or("header") == "query" => {
      let key = interp(a.params.get("key").unwrap_or(""), scope)
      let value = interp(a.params.get("value").unwrap_or(""), scope)
      if key != "" {
        let mut exists = false
        for existing in out.url.query {
          if existing.key == key && existing.value == value {
            exists = true
            break
          }
        }
        if !exists {
          out.url.query.push({ key, value, })
        }
      }
    }
    _ => ()
  }
  out
}

///|
fn apply_resolved_body(
  out : HttpRequest,
  resolved : (Bytes?, String?, Bool),
) -> HttpRequest {
  let (bytes, content_type, chunked) = resolved
  out.body = bytes
  match content_type {
    Some(ct) =>
      if !out.has_header("Content-Type") &&
        !out.is_header_suppressed("Content-Type") {
        out.headers.push(Header::new("Content-Type", ct))
      }
    None => ()
  }
  out.chunked = chunked
  out
}

///|
/// 把 collection 的一条 `Request`（+ 变量作用域）组装成 `HttpRequest`。
/// URL / header / body / auth 里的 `{{var}}` 都用同一份作用域快照展开，
/// 未定义变量直接报错（不静默成空串）。
pub fn HttpRequest::from_collection(
  req : @collection.Request,
  scope : @collection.VarScope,
) -> HttpRequest raise HttpError {
  let out = build_base_request(req, scope)
  match req.body {
    None => out
    Some(body) => apply_resolved_body(out, body_bytes(body, scope))
  }
}

///|
/// 异步组装 `HttpRequest`：与 `from_collection` 一致，额外支持读取本地文件
///（`mode: "file"` 以及 `formdata` 中的文件字段）。
pub async fn HttpRequest::from_collection_async(
  req : @collection.Request,
  scope : @collection.VarScope,
) -> HttpRequest raise HttpError {
  let out = build_base_request(req, scope)
  match req.body {
    None => out
    Some(body) => out.with_collection_body_async(body, scope~)
  }
}

///|
/// 异步套用 `collection.Body`（支持 `raw` / `urlencoded` / `formdata` 含文件 / `file`）。
pub async fn HttpRequest::with_collection_body_async(
  self : HttpRequest,
  body : @collection.Body,
  scope~ : @collection.VarScope = @collection.VarScope::new(),
) -> HttpRequest raise HttpError {
  let resolved = body_bytes_async(body, scope)
  apply_resolved_body(self, resolved)
}

///|
fn parsed_query(
  url : @collection.Url,
  scope : @collection.VarScope,
) -> Array[QueryParam] raise HttpError {
  let out : Array[QueryParam] = []
  for q in url.query {
    if !q.disabled {
      out.push({ key: interp(q.key, scope), value: interp(q.value, scope), })
    }
  }
  out
}

///|
/// auth → 一个请求头。
fn apply_auth(
  auth : @collection.Auth?,
  scope : @collection.VarScope,
) -> (String, String)? raise HttpError {
  match auth {
    None => None
    Some(a) =>
      match a.type_ {
        "noauth" | "" => None
        "basic" => {
          let user = interp(a.params.get("username").unwrap_or(""), scope)
          let pass = interp(a.params.get("password").unwrap_or(""), scope)
          let token = @base64.encode(@utf8.encode(user + ":" + pass))
          Some(("Authorization", "Basic " + token))
        }
        "bearer" => {
          let token = interp(a.params.get("token").unwrap_or(""), scope)
          Some(("Authorization", "Bearer " + token))
        }
        "apikey" => {
          let key = interp(a.params.get("key").unwrap_or(""), scope)
          let value = interp(a.params.get("value").unwrap_or(""), scope)
          let location = a.params.get("in").unwrap_or("header")
          if location == "header" && key != "" {
            Some((key, value))
          } else {
            None
          }
        }
        other => raise UnsupportedBody("auth:" + other)
      }
  }
}

///|
/// 返回 `(body 字节, Content-Type, 是否用 chunked)`。
fn body_bytes(
  body : @collection.Body,
  scope : @collection.VarScope,
) -> (Bytes?, String?, Bool) raise HttpError {
  match body.mode {
    "none" => (None, None, false)
    "raw" => {
      let text = interp(body.raw.unwrap_or(""), scope)
      let ct = match body.raw_language {
        Some("json") => Some("application/json")
        Some("xml") => Some("application/xml")
        Some("html") => Some("text/html")
        Some("text") => Some("text/plain")
        _ => infer_raw_content_type(text)
      }
      (Some(@utf8.encode(text)), ct, false)
    }
    "urlencoded" => {
      let pairs : Array[String] = []
      for p in body.urlencoded {
        if !p.disabled {
          pairs.push(
            percent_encode(interp(p.key, scope)[:]) +
            "=" +
            percent_encode(interp(p.value, scope)[:]),
          )
        }
      }
      (
        Some(@utf8.encode(pairs.join("&"))),
        Some("application/x-www-form-urlencoded"),
        false,
      )
    }
    "formdata" => {
      let boundary = "----moonbitpost7MA4YWxkTrZu0gW"
      let buf = @buffer.Buffer()
      for p in body.formdata {
        if !p.disabled {
          if p.is_file() {
            raise UnsupportedBody("formdata:file")
          }
          buf.write_string_utf8("--" + boundary + "\r\n")
          buf.write_string_utf8(
            "Content-Disposition: form-data; name=\"" +
            sanitize_multipart_token(interp(p.key, scope)) +
            "\"\r\n\r\n",
          )
          buf.write_string_utf8(interp(p.value, scope))
          buf.write_string_utf8("\r\n")
        }
      }
      buf.write_string_utf8("--" + boundary + "--\r\n")
      (
        Some(buf.to_bytes()),
        Some("multipart/form-data; boundary=" + boundary),
        false,
      )
    }
    "file" => raise UnsupportedBody("file")
    "graphql" => {
      let text = graphql_body_text(body, scope)
      (Some(@utf8.encode(text)), Some("application/json"), false)
    }
    other => raise UnsupportedBody(other)
  }
}

///|
/// `graphql` body → `{"query":"...","variables":{...}}` 的 JSON 文本。
///
/// query / variables 里的 `{{var}}` 与其它模式同一条插值路径。variables 必须是
/// JSON（对象或数组）：解不出就报错拦下，不原样当字符串发出去；空则省略该键。
/// 外壳的拼装与 TUI 预览、curl 导出共用 `@collection.graphql_body_json`，
/// 保证「预览看到的」就是「发出去的」。
fn graphql_body_text(
  body : @collection.Body,
  scope : @collection.VarScope,
) -> String raise HttpError {
  let query = interp(body.graphql_query.unwrap_or(""), scope)
  let variables = interp(body.graphql_variables.unwrap_or(""), scope)
  match @collection.graphql_variables_error(variables) {
    Some(_) => raise InvalidGraphQLVariables(variables.trim().to_owned())
    None => ()
  }
  match @collection.graphql_body_json(query, variables) {
    Some(json) => json
    None => "{\"query\":\"\"}"
  }
}

///|
fn sanitize_multipart_token(text : String) -> String {
  let out = StringBuilder()
  for ch in text {
    let code = ch.to_int()
    let control = code < 0x20 || code == 0x7f || (code >= 0x80 && code <= 0x9f)
    if control || ch == '"' {
      out.write_char('_')
    } else {
      out.write_char(ch)
    }
  }
  out.to_string()
}

///|
/// 请求体字节上限（默认 8MB）：`file` / `formdata` 整文件读进内存前先查大小，
/// 超了直接报错，不等 OOM。
pub let max_request_body_bytes_default : Int32 = 8 * 1024 * 1024

///|
/// 读一个本地文件当 body。先看大小再读：特大文件在读之前就挡掉。
async fn read_body_file(
  path : String,
  label : String,
  limit : Int32,
) -> Bytes raise HttpError {
  // 只读普通文件：FIFO / 设备文件 / 目录的 size 不可信，直接 read_file 可能挂死或 OOM
  let kind = @async_fs.kind(path, follow_symlink=true) catch {
    err =>
      raise Io("cannot read " + label + " " + path + ": " + err.to_string())
  }
  if kind != @async_fs.FileKind::Regular {
    raise Io("cannot read " + label + " " + path + ": not a regular file")
  }
  let size = @async_fs.file_size(path) catch {
    err =>
      raise Io("cannot read " + label + " " + path + ": " + err.to_string())
  }
  if size > limit.to_int64() {
    raise Io(
      "request body too large: " +
      label +
      " " +
      path +
      " is " +
      size.to_string() +
      " bytes (max_request_body_bytes=" +
      limit.to_string() +
      ")",
    )
  }
  @async_fs.read_file(path).binary() catch {
    err =>
      raise Io("cannot read " + label + " " + path + ": " + err.to_string())
  }
}

///|
/// 异步版本：支持 `file` 模式以及 `formdata` 中的文件字段读取。
async fn body_bytes_async(
  body : @collection.Body,
  scope : @collection.VarScope,
) -> (Bytes?, String?, Bool) raise HttpError {
  match body.mode {
    "file" => {
      let src = interp(body.file_src.unwrap_or(""), scope).trim().to_owned()
      if src == "" {
        raise Io("missing file path for file body")
      }
      let data = read_body_file(
        src, "body file", max_request_body_bytes_default,
      )
      (Some(data), Some(infer_file_content_type(src)), false)
    }
    "formdata" => {
      let boundary = "----moonbitpost7MA4YWxkTrZu0gW"
      let buf = @buffer.Buffer()
      for p in body.formdata {
        if p.disabled {
          continue
        }
        let key = interp(p.key, scope)
        buf.write_string_utf8("--" + boundary + "\r\n")
        if p.is_file() {
          let src = interp(p.file_src(), scope).trim().to_owned()
          if src == "" {
            raise Io("missing file path for formdata field " + key)
          }
          let remaining = @cmp.maximum(
            max_request_body_bytes_default - buf.length(),
            0,
          )
          let data = read_body_file(src, "formdata file", remaining)
          let filename = sanitize_multipart_token(file_basename(src))
          let part_ct = infer_file_content_type(src)
          buf.write_string_utf8(
            "Content-Disposition: form-data; name=\"" +
            sanitize_multipart_token(key) +
            "\"; filename=\"" +
            filename +
            "\"\r\n",
          )
          buf.write_string_utf8("Content-Type: " + part_ct + "\r\n\r\n")
          buf.write_bytesview(data)
          buf.write_string_utf8("\r\n")
        } else {
          buf.write_string_utf8(
            "Content-Disposition: form-data; name=\"" +
            sanitize_multipart_token(key) +
            "\"\r\n\r\n",
          )
          buf.write_string_utf8(interp(p.value, scope))
          buf.write_string_utf8("\r\n")
        }
      }
      buf.write_string_utf8("--" + boundary + "--\r\n")
      (
        Some(buf.to_bytes()),
        Some("multipart/form-data; boundary=" + boundary),
        false,
      )
    }
    _ => body_bytes(body, scope)
  }
}

///|
fn file_basename(path : String) -> String {
  let slash = path.rev_find("/")
  let backslash = path.rev_find("\\")
  let split_at = match (slash, backslash) {
    (Some(a), Some(b)) => Some(@cmp.maximum(a, b))
    (Some(a), None) => Some(a)
    (None, Some(b)) => Some(b)
    (None, None) => None
  }
  match split_at {
    Some(idx) if idx + 1 < path.length() => path[idx + 1:].to_owned()
    _ => path
  }
}

///|
fn infer_file_content_type(path : String) -> String {
  let base = file_basename(path).to_lower()
  match base.rev_find(".") {
    Some(dot) if dot + 1 < base.length() =>
      match base[dot + 1:] {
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
fn infer_raw_content_type(text : String) -> String? {
  let trimmed = text.trim()
  if trimmed.is_empty() {
    return None
  }
  if trimmed.has_prefix("{") || trimmed.has_prefix("[") {
    let ok = try @json.parse(trimmed) catch {
      _ => false
    } noraise {
      _ => true
    }
    if ok {
      return Some("application/json")
    }
  }
  if trimmed.has_prefix("<") {
    let lower = trimmed.to_lower()
    if !lower.has_prefix("<!doctype html") && !lower.has_prefix("<html") {
      if @xml.xml_from_string(trimmed.to_owned()) is Some(_) {
        return Some("application/xml")
      }
    }
  }
  None
}

///|
/// 用 chunked 传输时，给请求设上 `chunked` 标记。
pub fn HttpRequest::with_chunked(
  self : HttpRequest,
  chunked : Bool,
) -> HttpRequest {
  { ..self, chunked, }
}

///|
/// 设 body（返回新值，`HttpRequest` 的字段对包外是只读的）。
pub fn HttpRequest::with_body(self : HttpRequest, body : Bytes) -> HttpRequest {
  { ..self, body: Some(body), }
}
