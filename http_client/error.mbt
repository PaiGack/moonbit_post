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
  /// collection 里 body 的 mode 还不支持（file / graphql）
  UnsupportedBody(String)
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
  }
}

///|
pub extend HttpError with Show::{to_string}

///|
/// 把任意 `Error` 压成一行文本，用于把底层库的报错塞进 `HttpError::Io` 之类的字符串。
pub fn error_text(err : Error) -> String {
  @debug.to_string(err)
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
