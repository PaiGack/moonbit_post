///|
/// 批量执行：按 collection 的嵌套顺序把每条请求跑一遍，收集结果。
///
/// 一条请求的流程：
///
/// 1. `collection.Request` + 变量作用域 → `HttpRequest`（插值；未定义变量直接算失败）
/// 2. `@http_client.send` 发出去（超时 / 截断由 `RunOptions` 控）
/// 3. 响应 → `ResponseFacts` → 跑 `test` 脚本里的断言
///
/// 任何一步失败都不中断后面的请求，失败原因原样记在 `CaseResult` 里。

///|

///|
/// 一次批量跑的选项。
pub struct RunOptions {
  /// 变量作用域（collection 变量 + 环境变量）
  scope : @collection.VarScope
  /// 单条请求的总超时（毫秒）
  timeout_ms : Int32
  /// 建立连接（TCP + TLS）单独的超时（毫秒）
  connect_timeout_ms : Int32
  /// 响应体最多读多少字节
  max_body_bytes : Int32
  /// 响应头最多多少字节
  max_head_bytes : Int32
  /// 验证 TLS 证书
  verify_tls : Bool
  /// 是否自动跟随 3xx 重定向
  follow_redirects : Bool
  /// 可选共享 Cookie Jar（默认 None；批量跑时跨请求共享）
  cookie_jar : @cookie.CookieJar?
  /// 是否把响应体文本收进报告（`mpost run --show-body`）
  capture_body : Bool
}

///|
pub fn RunOptions::new(scope : @collection.VarScope) -> RunOptions {
  {
    scope,
    timeout_ms: 30_000,
    connect_timeout_ms: 10_000,
    max_body_bytes: 4 * 1024 * 1024,
    max_head_bytes: 64 * 1024,
    verify_tls: true,
    follow_redirects: true,
    cookie_jar: None,
    capture_body: false,
  }
}

///|
pub fn RunOptions::with_timeout(self : RunOptions, ms : Int32) -> RunOptions {
  { ..self, timeout_ms: ms, }
}

///|
pub fn RunOptions::with_connect_timeout(
  self : RunOptions,
  ms : Int32,
) -> RunOptions {
  { ..self, connect_timeout_ms: ms, }
}

///|
pub fn RunOptions::with_max_body_bytes(
  self : RunOptions,
  n : Int32,
) -> RunOptions {
  { ..self, max_body_bytes: n, }
}

///|
pub fn RunOptions::with_verify_tls(
  self : RunOptions,
  verify : Bool,
) -> RunOptions {
  { ..self, verify_tls: verify, }
}

///|
pub fn RunOptions::with_follow_redirects(
  self : RunOptions,
  follow : Bool,
) -> RunOptions {
  { ..self, follow_redirects: follow, }
}

///|
/// 挂上跨请求共享的 Cookie Jar。
pub fn RunOptions::with_cookie_jar(
  self : RunOptions,
  jar : @cookie.CookieJar,
) -> RunOptions {
  { ..self, cookie_jar: Some(jar), }
}

///|
/// 把响应体文本收进 `CaseResult`（文本 / JSON 报告默认不带 body）。
pub fn RunOptions::with_capture_body(
  self : RunOptions,
  capture : Bool,
) -> RunOptions {
  { ..self, capture_body: capture, }
}

///|
/// 一条请求的结局。
#derive(Eq, Debug)
pub(all) enum CaseOutcome {
  /// 请求发出去、断言全过（没有断言也算过）
  Passed
  /// 响应拿到了，但断言失败
  AssertFailed(Int32)
  /// 请求本身没成（连不上、超时、变量未定义、URL 不合法）
  Errored(String)
}

///|
/// 一条请求跑完的结果。
pub struct CaseResult {
  /// `父目录/名字` 形式的层级名
  name : String
  http_method : String
  url : String
  outcome : CaseOutcome
  /// 实际拿到的状态码（没发出去是 `None`）
  status : Int32?
  elapsed_ms : Int64
  /// 逐条断言的判定
  asserts : CaseAssert
  /// 请求失败时的错误文本
  error : String?
  /// 响应体文本（仅 `RunOptions.capture_body` 打开时有值）
  body : String?
  /// 响应体是否因 `max_body_bytes` 被截断
  body_truncated : Bool
}

///|
/// 一次批量跑的完整报告。
pub struct RunReport {
  collection_name : String
  cases : Array[CaseResult]
  /// 脚本里认不出的行（`(请求名, 原始行)`），同时会转成失败断言参与判定
  warnings : Array[(String, String)]
}

///|
pub fn CaseResult::new(
  name : String,
  http_method : String,
  url : String,
  outcome : CaseOutcome,
  status : Int32?,
  elapsed_ms : Int64,
  asserts : CaseAssert,
  error : String?,
) -> CaseResult {
  {
    name,
    http_method,
    url,
    outcome,
    status,
    elapsed_ms,
    asserts,
    error,
    body: None,
    body_truncated: false,
  }
}

///|
pub fn CaseResult::with_body(
  self : CaseResult,
  body : String,
  truncated : Bool,
) -> CaseResult {
  { ..self, body: Some(body), body_truncated: truncated, }
}

///|
/// 无条件标记响应体被 `max_body_bytes` 截断（即使未捕获 body 文本）。
pub fn CaseResult::with_truncated(
  self : CaseResult,
  truncated : Bool,
) -> CaseResult {
  { ..self, body_truncated: truncated, }
}

///|
pub fn RunReport::new(
  collection_name : String,
  cases : Array[CaseResult],
  warnings : Array[(String, String)],
) -> RunReport {
  { collection_name, cases, warnings, }
}

///|
pub fn RunReport::passed(self : RunReport) -> Bool {
  for c in self.cases {
    if c.outcome is Passed {
      continue
    }
    return false
  }
  true
}

///|
pub fn RunReport::passed_count(self : RunReport) -> Int32 {
  let mut n = 0
  for c in self.cases {
    if c.outcome is Passed {
      n = n + 1
    }
  }
  n
}

///|
pub fn RunReport::failed_count(self : RunReport) -> Int32 {
  let mut n = 0
  for c in self.cases {
    if c.outcome is AssertFailed(_) {
      n = n + 1
    }
  }
  n
}

///|
pub fn RunReport::errored_count(self : RunReport) -> Int32 {
  let mut n = 0
  for c in self.cases {
    if c.outcome is Errored(_) {
      n = n + 1
    }
  }
  n
}

///|
/// 按 collection 顺序批量跑。给 `cmd/mpost run` 用。
pub async fn run_collection(
  collection : @collection.Collection,
  options? : RunOptions,
) -> RunReport {
  let opts = options.unwrap_or(
    RunOptions::new(@collection.VarScope::from_collection(collection)),
  )
  let http_opts = @http_client.RequestOptions::default()
    .with_timeout(opts.timeout_ms)
    .with_connect_timeout(opts.connect_timeout_ms)
    .with_max_body_bytes(opts.max_body_bytes)
    .with_max_head_bytes(opts.max_head_bytes)
    .with_verify_tls(opts.verify_tls)
    .with_follow_redirects(opts.follow_redirects)
    .with_cookie_jar(opts.cookie_jar)
  let cases : Array[CaseResult] = []
  let warnings : Array[(String, String)] = []
  let entries : Array[(String, @collection.Item)] = []
  collect_entries(collection.items, "", entries)
  for entry in entries {
    let (path, item) = entry
    let result = run_one(item, path, opts.scope, http_opts, opts.capture_body)
    for w in result.asserts.warnings {
      warnings.push((path, w))
    }
    cases.push(result)
  }
  { collection_name: collection.info_name, cases, warnings, }
}

///|
/// 拍平出 `(层级名, item)`，保持 collection 里的嵌套顺序。
fn collect_entries(
  items : Array[@collection.Item],
  prefix : String,
  out : Array[(String, @collection.Item)],
) -> Unit {
  for item in items {
    let path = if prefix == "" { item.name } else { prefix + "/" + item.name }
    match item.request {
      Some(_) => out.push((path, item))
      None => ()
    }
    collect_entries(item.items, path, out)
  }
}

///|
async fn run_one(
  item : @collection.Item,
  path : String,
  scope : @collection.VarScope,
  http_opts : @http_client.RequestOptions,
  capture_body : Bool,
) -> CaseResult {
  let request = item.request.unwrap()
  let http_method = request.http_method
  let url = request.url.to_string()
  // 单请求设置（x-mpost-settings）盖在批量跑的 RunOptions 之上。
  let overrides = request.request_settings()
  let http_opts = match overrides.timeout_ms {
    Some(ms) => http_opts.with_timeout(ms)
    None => http_opts
  }
  let http_opts = match overrides.connect_timeout_ms {
    Some(ms) => http_opts.with_connect_timeout(ms)
    None => http_opts
  }
  let http_opts = match overrides.max_body_bytes {
    Some(n) => http_opts.with_max_body_bytes(n)
    None => http_opts
  }
  let http_opts = match overrides.verify_tls {
    Some(v) => http_opts.with_verify_tls(v)
    None => http_opts
  }
  let http_opts = match overrides.follow_redirects {
    Some(v) => http_opts.with_follow_redirects(v)
    None => http_opts
  }
  let empty_assert : CaseAssert = { results: [], warnings: [], }
  let built : Result[@http_client.HttpRequest, @http_client.HttpError] = Ok(
    @http_client.HttpRequest::from_collection_async(request, scope),
  ) catch {
    err => Err(err)
  }
  let req = match built {
    Err(err) => {
      let reason = http_error_text(err)
      return {
        name: path,
        http_method,
        url,
        outcome: Errored(reason),
        status: None,
        elapsed_ms: 0L,
        asserts: empty_assert,
        error: Some(reason),
        body: None,
        body_truncated: false,
      }
    }
    Ok(req) => req
  }
  let final_url = req.url.to_string()
  let sent : Result[@http_client.HttpResponse, @http_client.HttpError] = Ok(
    @http_client.send(req, options=http_opts),
  ) catch {
    err => Err(err)
  }
  let resp = match sent {
    Err(err) => {
      let reason = http_error_text(err)
      return {
        name: path,
        http_method,
        url: final_url,
        outcome: Errored(reason),
        status: None,
        elapsed_ms: 0L,
        asserts: empty_assert,
        error: Some(reason),
        body: None,
        body_truncated: false,
      }
    }
    Ok(resp) => resp
  }
  let facts = facts_of_response(resp)
  let asserts = evaluate_item(item, facts)
  let outcome = if asserts.passed() {
    Passed
  } else {
    AssertFailed(asserts.failed_count())
  }
  let result : CaseResult = {
    name: path,
    http_method,
    url: final_url,
    outcome,
    status: Some(resp.status),
    elapsed_ms: resp.elapsed_ms,
    asserts,
    error: None,
    body: None,
    body_truncated: resp.truncated,
  }
  if capture_body {
    result.with_body(resp.text(), resp.truncated)
  } else {
    result
  }
}

///|
/// `HttpError` 给人看的一句话（`Show` 实现），报告里直接显示。
fn http_error_text(err : @http_client.HttpError) -> String {
  err.to_string()
}
