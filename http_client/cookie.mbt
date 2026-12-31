///|
/// HTTP 客户端里的 Cookie Jar 接入：每跳请求复制 + 注入、响应头吸收。
///
/// 关键约束：
/// - 复制请求时必须深拷 `headers`（`{ ..req }` 浅拷贝会共享数组，后面的
///   `set_header` / `apply_defaults` 会改到原请求）；
/// - 重定向时用未注入 jar Cookie 的链请求 `current_req` 调 `redirect_request`，
///   不能把注入了 Cookie 的 `hop_req` 传过去，避免旧 path Cookie 泄漏到新 path；
/// - 显式 `Cookie` 请求头优先：整条链不自动注入，但响应仍更新 jar。

///|
fn cookie_url_of(url : HttpUrl) -> @cookie.CookieUrl {
  @cookie.CookieUrl::new(url.scheme, url.host, url.path)
}

///|
fn clone_request(req : HttpRequest) -> HttpRequest {
  {
    verb: req.verb,
    url: req.url,
    headers: req.headers.map(fn(h) { Header::new(h.name, h.value) }),
    suppressed_headers: req.suppressed_headers.copy(),
    body: req.body,
    chunked: req.chunked,
  }
}

///|
/// 为当前跳生成要发送的请求：挂 jar 时返回一份可安全修改的副本并按 URL 注入
/// `Cookie` 头（显式头存在时不注入）；没有 jar 时沿用原对象以保持旧行为。
fn prepare_hop_request(
  req : HttpRequest,
  jar : @cookie.CookieJar?,
  explicit_cookie : Bool,
  now : Int64,
) -> HttpRequest {
  match jar {
    None => req
    Some(jar) => {
      let hop = clone_request(req)
      if !explicit_cookie {
        match jar.header_value(cookie_url_of(req.url), now) {
          Some(value) => hop.set_header("Cookie", value)
          None => ()
        }
      }
      hop
    }
  }
}

///|
/// 从响应头逐条吸收 `Set-Cookie`（不合并逗号），返回成功写入/更新的条数。
/// 解析失败忽略并在 timeline 记一条 warning。
fn absorb_set_cookie(
  head : ResponseHead,
  url : HttpUrl,
  jar : @cookie.CookieJar?,
  timeline : Array[TimelineEntry],
  now : Int64,
) -> Int32 {
  match jar {
    None => 0
    Some(jar) => {
      let values = headers_named(head.headers, "Set-Cookie")
      let cookie_url = cookie_url_of(url)
      let mut stored = 0
      for raw in values {
        match @cookie.parse_set_cookie(raw, cookie_url, now) {
          Some(cookie) => if jar.store(cookie, now) { stored = stored + 1 }
          None =>
            timeline.push({
              kind: Info,
              text: "Set-Cookie ignored: " + raw[:80].to_owned(),
            })
        }
      }
      stored
    }
  }
}
