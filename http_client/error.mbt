///|
/// `http_client` 的统一错误类型。每个 variant 对应一类可预期的失败，
/// `Show` 实现给出给人看的中文/英文短句（TUI 直接显示）。

///|

///|
pub suberror HttpError {
  /// URL 不合法（缺 host、端口越界、IPv6 未闭合等）
  InvalidUrl(String)
  /// scheme 不是 http / https
  UnsupportedScheme(String)
  /// TCP 连接失败（DNS、拒绝连接、网络不可达）
  Connect(String)
  /// TLS 握手 / 证书校验失败
  Tls(String)
  /// 连接已建立后的读写失败（含对端提前断开）
  Io(String)
  /// 整个请求超过了配置的 deadline
  Timeout(Int32)
  /// 建立连接（TCP + TLS）超过了 connect_timeout
  ConnectTimeout(Int32)
  /// 状态行 / header / content-length 解析不了
  BadResponse(String)
  /// chunked 编码的字节流不合法
  BadChunked(String)
  /// gzip / deflate 解压失败
  Decompress(String)
  /// 变量插值失败（未定义 / 循环引用）
  Variable(String)
  /// collection 里 body 的 mode 还不支持
  UnsupportedBody(String)
  /// `graphql` body 的 variables 不是合法 JSON（对象 / 数组），参数是那段文本
  InvalidGraphQLVariables(String)
  /// 请求方法名不合法（空串 / 非 tchar / 超过 32 位），参数是原始值
  InvalidMethod(String)
}

///|
pub impl Show for HttpError with fn to_string(self) {
  match self {
    InvalidUrl(msg) => "invalid url: " + msg
    UnsupportedScheme(s) => "unsupported scheme: " + s
    Connect(msg) => "connect failed: " + msg
    Tls(msg) => "tls failed: " + msg
    Io(msg) => "io error: " + msg
    Timeout(ms) => "timed out after " + ms.to_string() + "ms"
    ConnectTimeout(ms) => "connect timed out after " + ms.to_string() + "ms"
    BadResponse(msg) => "bad response: " + msg
    BadChunked(msg) => "bad chunked body: " + msg
    Decompress(msg) => "decompress failed: " + msg
    Variable(msg) => "variable error: " + msg
    UnsupportedBody(mode) => "unsupported body mode: " + mode
    InvalidGraphQLVariables(text) =>
      "graphql variables is not a valid JSON object: " + clip_text(text, 60)
    InvalidMethod(verb) => "invalid method: " + clip_text(verb, 60)
  }
}

///|
/// 报错文本里的长片段截断（一整段 JSON 塞进状态行看不出重点）。
fn clip_text(text : String, limit : Int32) -> String {
  let one_line = text.split("\n").map(fn(l) { l.trim() }).join(" ")
  if one_line.length() <= limit {
    return one_line
  }
  one_line[:limit].to_owned() + "…"
}

///|
pub extend HttpError with Show::{to_string}

///|
fn endpoint_text(url : HttpUrl) -> String {
  let host = if url.host.contains(":") {
    "[" + url.host + "]"
  } else {
    url.host
  }
  host + ":" + url.port.to_int().to_string()
}

///|
/// `OsError` 的 `Show` 会带上内部调用上下文（如 `@socket.Tcp::connect(): ...`），
/// 对用户没意义；只保留操作系统那句话。
fn strip_context_prefix(text : String) -> String {
  match text.find(": ") {
    Some(i) if i > 0 && text.has_prefix("@") => text[i + 2:].to_owned()
    _ => text
  }
}

///|
fn os_error_text(err : Error, kind : @os_error.Kind) -> String {
  match kind {
    @os_error.Kind::ConnectionRefused => "connection refused"
    @os_error.Kind::AccessDenied => "permission denied"
    @os_error.Kind::NotFound => "not found"
    @os_error.Kind::OperationNotSupported => "operation not supported"
    _ => strip_context_prefix(Show::to_string(err))
  }
}

///|
/// 把任意 `Error` 压成一行给人看的话。
///
/// `ReaderError` / `WriterError` 没有 `Show`，直接用 `Show::to_string` 会打出内部
/// 类型名（`moonbitlang/core/async/io.ReaderError.UnexpectedEof`），所以先拆掉
/// `TransportError` 包装再递归；`HttpError`、`TlsError`、`ResolveHostnameError`
/// 都有自己的 `Show`，直接使用。
pub fn error_text(err : Error) -> String {
  match err {
    @io.ReaderError::UnexpectedEof => "unexpected end of stream"
    @io.ReaderError::LengthLimitExceeded => "data length limit exceeded"
    @io.ReaderError::MalformedText => "malformed text encoding"
    @io.ReaderError::TransportError(inner, ..) => error_text(inner)
    @io.WriterError::TransportError(inner, ..) => error_text(inner)
    @os_error.OsError(kind, ..) => os_error_text(err, kind)
    other => Show::to_string(other)
  }
}

///|
/// `ResolveHostnameError` 的构造器没有导出，只能从 `Debug` 表示认出 DNS 失败。
fn is_dns_failure(err : Error) -> Bool {
  @debug.to_string(err).has_prefix("ResolveHostnameError(")
}

///|
/// 连接失败细节：DNS 失败点明域名，其它失败带上 `host:port`。
fn connect_failure_text(url : HttpUrl, err : Error) -> String {
  let detail = error_text(err)
  if is_dns_failure(err) {
    "cannot resolve host \"" +
    url.host +
    "\" (DNS lookup failed: " +
    detail +
    ")"
  } else {
    endpoint_text(url) + ": " + detail
  }
}

///|
fn looks_like_certificate_error(detail : String) -> Bool {
  let lower = detail.to_lower()
  lower.contains("certificate") ||
  lower.contains("cert verify") ||
  detail.contains("证书")
}

///|
/// TLS 握手失败细节：证书校验失败单独说明，其它情况带上 `host:port`。
fn tls_failure_text(url : HttpUrl, err : Error) -> String {
  let detail = error_text(err)
  if looks_like_certificate_error(detail) {
    "certificate verification failed for " + endpoint_text(url) + ": " + detail
  } else {
    endpoint_text(url) + ": " + detail
  }
}

///|
/// 把 `collection.VarError` 转成文本。`Show` 实现没在本包暴露成 `Show`，
/// 这里直接按 variant 分支拼。
pub fn var_error_text(err : @collection.VarError) -> String {
  match err {
    @collection.Circular(chain) =>
      "circular variable reference: " + chain.join(" -> ")
    @collection.Undefined(names) => "undefined variable: " + names.join(", ")
  }
}
