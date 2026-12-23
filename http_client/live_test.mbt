///|
/// 真实公网端到端：连 httpbin 打通 GET / POST / 带 header / 带 body / gzip。
///
/// 这个测试依赖外网（CI 可能无网）—— 先探一下，连不上就整段跳过，
/// 不让外网状况把 `moon test` 弄红。有网时是真发请求、真验响应。
/// 想强制跳过可设环境变量 `MOONBIT_POST_SKIP_LIVE=1`。
async fn httpbin_available() -> Bool {
  match @env.get_env_var("MOONBIT_POST_SKIP_LIVE") {
    Some(v) => if v == "1" { return false }
    None => ()
  }
  let ok = try {
    let url = @http_client.HttpUrl::parse("https://httpbin.org/get")
    let req = @http_client.HttpRequest::new("GET", url)
    let opts = @http_client.RequestOptions::default().with_timeout(6000)
    @http_client.send(req, options=opts).status == 200
  } catch {
    _ => false
  }
  ok
}

///|
fn json_str(obj : Map[String, @json.Json], key : String) -> String? {
  match obj.get(key) {
    Some(String(s)) => Some(s)
    _ => None
  }
}

///|
fn json_obj(
  obj : Map[String, @json.Json],
  key : String,
) -> Map[String, @json.Json]? {
  match obj.get(key) {
    Some(Object(o)) => Some(o)
    _ => None
  }
}

///|
async test "live: httpbin GET / POST / gzip 全打通（TLS + 状态码 + header + body）" {
  guard httpbin_available() else {
    println(
      "[skip] httpbin.org 不可达（或已禁用），跳过 live 测试",
    )
    return
  }
  let opts = @http_client.RequestOptions::default().with_timeout(15000)
  // 1. GET：状态码 / header / body / 计时
  let get_url = @http_client.HttpUrl::parse("https://httpbin.org/get?foo=bar")
  let get_req = @http_client.HttpRequest::new("GET", get_url)
  get_req.set_header("X-Demo", "moonbit")
  let resp = @http_client.send(get_req, options=opts)
  assert_eq(resp.status, 200)
  assert_eq(resp.http_version, "HTTP/1.1")
  assert_true(resp.header("Content-Type") is Some(_))
  assert_true(resp.elapsed_ms >= 0L)
  guard @json.parse(resp.text()) is Object(obj) else {
    fail("body is not a JSON object")
  }
  assert_eq(json_str(obj, "url"), Some("https://httpbin.org/get?foo=bar"))
  // 自定义 header 确实到了对端（httpbin 把 headers 回显在 body 里）
  guard json_obj(obj, "headers") is Some(h) else {
    fail("missing headers echo")
  }
  assert_eq(json_str(h, "X-Demo"), Some("moonbit"))
  // 2. POST 带 body（JSON）
  let post_url = @http_client.HttpUrl::parse("https://httpbin.org/post")
  let post_req = @http_client.HttpRequest::new("POST", post_url).with_body(
    @utf8.encode("{\"hello\":\"moonbit\"}"),
  )
  post_req.set_header("Content-Type", "application/json")
  post_req.set_header("X-Demo", "moonbit")
  let presp = @http_client.send(post_req, options=opts)
  assert_eq(presp.status, 200)
  guard @json.parse(presp.text()) is Object(pobj) else {
    fail("POST body is not a JSON object")
  }
  assert_eq(json_str(pobj, "data"), Some("{\"hello\":\"moonbit\"}"))
  guard json_obj(pobj, "json") is Some(pjson) else { fail("missing json echo") }
  assert_eq(json_str(pjson, "hello"), Some("moonbit"))
  guard json_obj(pobj, "headers") is Some(ph) else {
    fail("missing POST headers echo")
  }
  assert_eq(json_str(ph, "X-Demo"), Some("moonbit"))
  // 3. gzip 压缩体自动解压
  let gz_url = @http_client.HttpUrl::parse("https://httpbin.org/gzip")
  let gz_resp = @http_client.send(
    @http_client.HttpRequest::new("GET", gz_url),
    options=opts,
  )
  assert_eq(gz_resp.status, 200)
  assert_eq(gz_resp.header("Content-Encoding"), Some("gzip"))
  assert_true(@json.parse(gz_resp.text()) is Object(_))
}
