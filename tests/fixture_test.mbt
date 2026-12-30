///|
async fn fixture_text() -> String {
  @fs.read_file("collection/fixtures/postman_collection.json").text()
}

///|
async test "parse fixture postman_collection.json" {
  let text = fixture_text()
  let c = @collection.parse_collection_json(text[:])
  assert_eq(c.info_name, "moonbit_post demo")
  assert_eq(c.info_id, Some("8f6ad9f0-1cb9-4a17-9c4e-2f7d0e6b1aa1"))
  assert_eq(
    c.schema,
    Some("https://schema.getpostman.com/json/collection/v2.1.0/collection.json"),
  )
  assert_eq(c.variables.length(), 5)
  assert_eq(c.items.length(), 3)
  assert_eq(c.items[0].name, "auth")
  assert_true(c.items[0].is_folder())
  assert_eq(c.items[2].name, "health")
  assert_false(c.items[2].is_folder())
  let reqs = c.request_items()
  assert_eq(reqs.map(fn(i) { i.name }), [
    "login", "refresh token", "list users", "get user", "delete user", "health",
  ])
  assert_eq(reqs.map(fn(i) { i.request.unwrap().http_method }), [
    "POST", "POST", "GET", "GET", "DELETE", "GET",
  ])
}

///|
async test "parse fixture: request details" {
  let text = fixture_text()
  let c = @collection.parse_collection_json(text[:])
  let login = c.request_items()[0].request.unwrap()
  assert_eq(login.http_method, "POST")
  assert_eq(login.url.raw, "{{baseUrl}}/auth/login")
  assert_eq(login.url.path, ["auth", "login"])
  assert_eq(login.headers.length(), 3)
  assert_eq(login.headers[0].key, "Content-Type")
  assert_eq(login.headers[0].value, "{{contentType}}")
  assert_eq(login.headers[1].key, "X-Trace-Id")
  assert_eq(login.headers[1].value, "{{$guid}}")
  assert_true(login.headers[2].disabled)
  let body = login.body.unwrap()
  assert_eq(body.mode, "raw")
  assert_eq(body.raw_language, Some("json"))
  assert_eq(
    body.raw,
    Some("{ \"user\": \"{{username}}\", \"ts\": {{$timestamp}} }"),
  )
  let auth = login.auth.unwrap()
  assert_eq(auth.type_, "basic")
  assert_eq(auth.params.get("username"), Some("{{username}}"))
  assert_eq(auth.params.get("password"), Some("{{password}}"))
  let list = c.request_items()[2].request.unwrap()
  assert_eq(list.url.query.length(), 3)
  assert_true(list.url.query[2].disabled)
  let refresh = c.request_items()[1].request.unwrap()
  let refresh_body = refresh.body.unwrap()
  assert_eq(refresh_body.mode, "urlencoded")
  assert_eq(refresh_body.urlencoded.length(), 2)
  assert_eq(refresh_body.urlencoded[1].key, "refresh_token")
  let health = c.request_items()[5].request.unwrap()
  assert_eq(health.http_method, "GET")
  assert_eq(health.url.raw, "{{baseUrl}}/health")
}

///|
async test "parse fixture: unknown fields are kept" {
  let text = fixture_text()
  let c = @collection.parse_collection_json(text[:])
  assert_true(c.extra.contains("protocolProfileBehavior"))
  assert_true(c.items[0].items[0].extra.contains("event"))
  let body = c.request_items()[0].request.unwrap().body.unwrap()
  assert_true(body.extra.contains("options"))
  assert_true(c.raw.stringify().length() > 0)
}

///|
async test "parse fixture: variables and interpolation" {
  let text = fixture_text()
  let c = @collection.parse_collection_json(text[:])
  let scope = @collection.VarScope::from_collection(c)
  // collection 变量：baseUrl -> {{scheme}}://... 递归展开
  let r = @collection.interpolate("{{baseUrl}}/auth/login", scope)
  assert_eq(r.text, "https://api.example.com/v2/auth/login")
  assert_false(r.has_undefined())
  // disabled 变量不生效，未定义变量原样保留
  let r2 = @collection.interpolate("Bearer {{legacyToken}} {{missing}}", scope)
  assert_eq(r2.text, "Bearer {{legacyToken}} {{missing}}")
  assert_eq(r2.undefined, ["legacyToken", "missing"])
}

///|
fn assert_public_nested_sample(c : @collection.Collection) -> Unit raise {
  assert_eq(c.info_name, "multi-level-folders-v2")
  assert_eq(c.items.map(fn(i) { i.name }), ["F1", "F2", "R1"])
  let f1 = c.items[0]
  assert_true(f1.is_folder())
  assert_eq(f1.items.map(fn(i) { i.name }), ["F1.R1", "F1.R2", "F1.R3"])
  for item in f1.items {
    assert_false(item.is_folder())
  }
  let f2 = c.items[1]
  assert_true(f2.is_folder())
  assert_eq(f2.items.map(fn(i) { i.name }), ["F2.F3", "F4", "F2.R1"])
  let f2f3 = f2.items[0]
  assert_true(f2f3.is_folder())
  assert_eq(f2f3.items.map(fn(i) { i.name }), ["F2.F3.R1"])
  let f4 = f2.items[1]
  assert_true(f4.is_folder())
  assert_true(f4.items.is_empty())
  assert_false(f2.items[2].is_folder())
  assert_eq(c.request_items().map(fn(i) { i.name }), [
    "F1.R1", "F1.R2", "F1.R3", "F2.F3.R1", "F2.R1", "R1",
  ])
}

///|
/// 公共样例：postmanlabs/postman-collection
/// `examples/nested-v2-collection.json`（Apache-2.0，develop@42072b6）。
async test "parse public postman-collection nested sample" {
  let text = @fs.read_file("collection/fixtures/nested-v2-collection.json").text()
  let c = @collection.parse_collection_json(text[:])
  assert_public_nested_sample(c)
}

///|
/// 公共样例：postmanlabs/newman
/// `test/integration/multi-level-folders-v2.postman_collection.json`
/// （Apache-2.0，develop@8fbb2eb）。
async test "parse public newman multi-level-folders sample" {
  let text = @fs.read_file(
    "collection/fixtures/multi-level-folders-v2.postman_collection.json",
  ).text()
  let c = @collection.parse_collection_json(text[:])
  assert_public_nested_sample(c)
}
