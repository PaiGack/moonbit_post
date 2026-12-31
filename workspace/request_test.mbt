///|
/// 原生请求文件（`requests/<id>.json`）与 id 规则的单测。

///|
fn sample_request(id : String) -> @workspace.NativeRequest {
  let url = @collection.Url::make(
    "{{baseUrl}}/users",
    protocol="https",
    host="api.example.com",
    port="8443",
    path=["users"],
    query=[@collection.Param::make("page", "1")],
  )
  let req = @collection.Request::new("POST", url)
    .with_headers([@collection.Header::make("Content-Type", "application/json")])
    .with_body(
      @collection.Body::make("raw", raw="{\"a\":1}", raw_language="json"),
    )
    .with_auth(@collection.Auth::make("bearer", Map([("token", "{{token}}")])))
    .with_description("demo request")
  @workspace.NativeRequest::new(id, "create user", req)
  .with_assertions(["status == 201", "json_path $.id exists"])
  .with_source("api/openapi.yaml")
}

///|
async test "request: 写→读往返（含未知字段与来源）" {
  let root = temp_dir("wreq")
  defer @async.protect_from_cancel(() => cleanup(root))
  let id = @workspace.new_id()
  let req = sample_request(id).with_field("note", Json::string("keep me"))
  @workspace.save_request(root, req) catch {
    err => fail(@workspace.error_text(err))
  }
  let loaded = @workspace.load_request(root, id) catch {
    err => fail(@workspace.error_text(err))
  }
  assert_eq(loaded.id, id)
  assert_eq(loaded.name, "create user")
  assert_eq(loaded.assertions, ["status == 201", "json_path $.id exists"])
  assert_eq(loaded.source, Some("api/openapi.yaml"))
  assert_eq(loaded.request.http_method, "POST")
  assert_eq(loaded.request.url.raw, "{{baseUrl}}/users")
  assert_eq(loaded.request.url.host, "api.example.com")
  assert_eq(loaded.request.url.port, Some("8443"))
  assert_eq(loaded.request.url.path, ["users"])
  assert_eq(loaded.request.url.query.length(), 1)
  assert_eq(loaded.request.url.query[0].key, "page")
  assert_eq(loaded.request.headers.length(), 1)
  assert_eq(loaded.request.headers[0].key, "Content-Type")
  let body = loaded.request.body.unwrap()
  assert_eq(body.mode, "raw")
  assert_eq(body.raw, Some("{\"a\":1}"))
  assert_eq(body.raw_language, Some("json"))
  assert_eq(loaded.request.auth.unwrap().type_, "bearer")
  assert_eq(loaded.request.auth.unwrap().params.get("token"), Some("{{token}}"))
  assert_eq(loaded.request.description, Some("demo request"))
  match loaded.extra.get("note") {
    Some(String(s)) => assert_eq(s, "keep me")
    _ => fail("unknown field `note` was dropped")
  }
}

///|
async test "request: 启动前未知字段在 request 里也保留" {
  let root = temp_dir("wreqk")
  defer @async.protect_from_cancel(() => cleanup(root))
  let id = "req-keepunknown"
  let path = @workspace.request_path(root, id) catch {
    err => fail(@workspace.error_text(err))
  }
  touch_dir(@workspace.requests_dir(root))
  let text = "{\n" +
    "  \"id\": \"req-keepunknown\",\n" +
    "  \"name\": \"raw\",\n" +
    "  \"x_top\": {\"keep\": true},\n" +
    "  \"request\": {\n" +
    "    \"method\": \"GET\",\n" +
    "    \"url\": {\"raw\": \"https://example.com/a\", \"x_url\": 7},\n" +
    "    \"x_req\": \"yes\"\n" +
    "  }\n" +
    "}\n"
  @fs.write_file(path, text) catch {
    err => fail(err.to_string())
  }
  let loaded = @workspace.load_request(root, id) catch {
    err => fail(@workspace.error_text(err))
  }
  assert_eq(loaded.request.url.raw, "https://example.com/a")
  match loaded.request.url.extra.get("x_url") {
    Some(n) => assert_eq(n, Json::number(7.0))
    _ => fail("url unknown field dropped")
  }
  match loaded.request.extra.get("x_req") {
    Some(String(s)) => assert_eq(s, "yes")
    _ => fail("request unknown field dropped")
  }
  match loaded.extra.get("x_top") {
    Some(Object(_)) => ()
    _ => fail("top-level unknown field dropped")
  }
  // 再写回去，未知字段仍在
  @workspace.save_request(root, loaded) catch {
    err => fail(@workspace.error_text(err))
  }
  let written = @fs.read_file(path).text() catch {
    err => fail(err.to_string())
  }
  assert_true(written.contains("\"x_top\""))
  assert_true(written.contains("\"x_url\""))
  assert_true(written.contains("\"x_req\""))
}

///|
async test "request: 坏 json 与结构不对都报错不 panic" {
  let root = temp_dir("wreqbad")
  defer @async.protect_from_cancel(() => cleanup(root))
  touch_dir(@workspace.requests_dir(root))
  let bad = @workspace.request_path(root, "req-bad") catch {
    err => fail(@workspace.error_text(err))
  }
  @fs.write_file(bad, "{oops")
  let got = try {
    ignore(@workspace.load_request(root, "req-bad"))
    "no error"
  } catch {
    InvalidJson(..) => "InvalidJson"
    err => @workspace.error_text(err)
  }
  assert_eq(got, "InvalidJson")
  let wrong = @workspace.request_path(root, "req-wrong") catch {
    err => fail(@workspace.error_text(err))
  }
  let json : Json = { "id": "req-wrong", "name": "no request" }
  @fs.write_file(wrong, json.stringify())
  let got2 = try {
    ignore(@workspace.load_request(root, "req-wrong"))
    "no error"
  } catch {
    InvalidJson(..) => "InvalidJson"
    err => @workspace.error_text(err)
  }
  assert_eq(got2, "InvalidJson")
}

///|
async test "request: 读不存在的请求报 ReadFailed" {
  let root = temp_dir("wreqmiss")
  defer @async.protect_from_cancel(() => cleanup(root))
  let got = try {
    ignore(@workspace.load_request(root, "req-nope"))
    "no error"
  } catch {
    ReadFailed(..) => "ReadFailed"
    err => @workspace.error_text(err)
  }
  assert_eq(got, "ReadFailed")
}

///|
async test "request: 列 id / 删除（幂等）" {
  let root = temp_dir("wreqlist")
  defer @async.protect_from_cancel(() => cleanup(root))
  assert_eq(@workspace.list_request_ids(root), [])
  @workspace.save_request(root, sample_request("req-b")) catch {
    err => fail(@workspace.error_text(err))
  }
  @workspace.save_request(root, sample_request("req-a")) catch {
    err => fail(@workspace.error_text(err))
  }
  assert_eq(@workspace.list_request_ids(root), ["req-a", "req-b"])
  @workspace.remove_request(root, "req-a") catch {
    err => fail(@workspace.error_text(err))
  }
  assert_eq(@workspace.list_request_ids(root), ["req-b"])
  // 再删一次不报错
  @workspace.remove_request(root, "req-a") catch {
    err => fail(@workspace.error_text(err))
  }
}

///|
test "id: 新 id 合法且不重复" {
  let a = @workspace.new_id()
  let b = @workspace.new_id()
  assert_true(@workspace.is_valid_id(a))
  assert_true(@workspace.is_valid_id(b))
  assert_true(a != b)
  assert_true(a.has_prefix("req-"))
}

///|
test "id: 非法 id 一律拒绝（禁路径穿越）" {
  for
    bad in [
      "",
      "..",
      ".",
      "a/b",
      "../etc/passwd",
      "a\\b",
      "a b",
      "a.b",
      "x\u0000y",
      "req-1\n",
      "/abs",
      "a".repeat(65),
    ] {
    assert_false(@workspace.is_valid_id(bad))
    let got = try {
      ignore(@workspace.request_path("/tmp/ws", bad))
      "no error"
    } catch {
      InvalidId(..) => "InvalidId"
      err => @workspace.error_text(err)
    }
    assert_eq(got, "InvalidId")
  }
  assert_true(@workspace.is_valid_id("req-0123456789ab"))
  assert_true(@workspace.is_valid_id("A_b-9"))
  assert_true(@workspace.is_valid_id("a".repeat(64)))
}

///|
async test "request: 读 → 改编辑器字段 → 写 → 读，description / extra / 禁用项都在" {
  let root = temp_dir("wreqed")
  defer @async.protect_from_cancel(() => cleanup(root))
  let id = "req-editor1"
  // 直接落一份带「编辑器看不见的字段」的请求文件
  @fs.mkdir(@workspace.requests_dir(root), recursive=true, allow_exist=true) catch {
    err => fail(err.to_string())
  }
  @fs.write_file(
    @workspace.request_path(root, id),
    "{\n  \"id\": \"req-editor1\",\n  \"name\": \"r\",\n  \"note\": \"top-extra\",\n  \"request\": {\n" +
    "    \"method\": \"POST\",\n    \"description\": \"keep me\",\n    \"header\": [\n" +
    "      { \"key\": \"X-On\", \"value\": \"1\", \"description\": \"h-desc\" },\n" +
    "      { \"key\": \"X-Off\", \"value\": \"2\", \"disabled\": true }\n    ],\n" +
    "    \"url\": { \"raw\": \"http://a/b?q=1\", \"query\": [\n" +
    "      { \"key\": \"q\", \"value\": \"1\", \"description\": \"q-desc\" },\n" +
    "      { \"key\": \"q2\", \"value\": \"2\", \"disabled\": true }\n    ], \"x_url\": 7 },\n" +
    "    \"body\": { \"mode\": \"raw\", \"raw\": \"old\", \"options\": { \"raw\": { \"language\": \"json\" } } },\n" +
    "    \"x_req\": [1, 2]\n  }\n}\n",
  ) catch {
    err => fail(err.to_string())
  }
  let loaded = @workspace.load_request(root, id) catch {
    err => fail(@workspace.error_text(err))
  }
  let updated_req = loaded.request.with_editor_fields(
    http_method="PUT",
    url_raw="http://a/b?q=9",
    headers=[@collection.Header::make("X-On", "9")],
    query=[@collection.Param::make("q", "9")],
    body=Some(@collection.Body::make("raw", raw="new", raw_language="json")),
    auth=None,
  )
  @workspace.save_request(root, loaded.updated("renamed", updated_req)) catch {
    err => fail(@workspace.error_text(err))
  }
  let again = @workspace.load_request(root, id) catch {
    err => fail(@workspace.error_text(err))
  }
  assert_eq(again.name, "renamed")
  assert_eq(again.request.http_method, "PUT")
  assert_eq(again.request.description, Some("keep me"))
  assert_true(again.extra.get("note") is Some(_))
  assert_true(again.request.extra.get("x_req") is Some(_))
  assert_eq(again.request.headers.length(), 2)
  assert_eq(again.request.headers[0].value, "9")
  assert_true(again.request.headers[0].description == Some("h-desc"))
  assert_true(again.request.headers[1].disabled)
  assert_eq(again.request.url.query.length(), 2)
  assert_true(again.request.url.query[0].description == Some("q-desc"))
  assert_true(again.request.url.query[1].disabled)
  assert_true(again.request.url.extra.get("x_url") is Some(_))
  assert_true(again.request.body.unwrap().extra.get("options") is Some(_))
  assert_true(again.request.body.unwrap().raw == Some("new"))
}

///|
/// 原生请求的 `source_key` 写回 / 读回。
async test "request: source_key 写回与读回" {
  let root = temp_dir("wreqfold")
  defer @async.protect_from_cancel(() => cleanup(root))
  let req = sample_request("req-fold00000000001")
    .with_source("api.json")
    .with_source_key("id:item-1")
  @workspace.save_request(root, req) catch {
    err => fail(@workspace.error_text(err))
  }
  let path = @workspace.request_path(root, req.id) catch {
    err => fail(@workspace.error_text(err))
  }
  let raw = @fs.read_file(path).text()
  assert_true(raw.contains("\"source_key\""))
  let loaded = @workspace.load_request(root, req.id) catch {
    err => fail(@workspace.error_text(err))
  }
  assert_eq(loaded.source_key, Some("id:item-1"))
  assert_eq(loaded.source, Some("api.json"))
  // 顶层原生请求不写 source_key 字段
  let top = @workspace.NativeRequest::new(
    "req-top000000000001",
    "top",
    req.request,
  )
  @workspace.save_request(root, top) catch {
    err => fail(@workspace.error_text(err))
  }
  let top_path = @workspace.request_path(root, top.id) catch {
    err => fail(@workspace.error_text(err))
  }
  assert_false(@fs.read_file(top_path).text().contains("source_key"))
  let top_loaded = @workspace.load_request(root, top.id) catch {
    err => fail(@workspace.error_text(err))
  }
  assert_eq(top_loaded.source_key, None)
}

///|
async test "request: save_request 基于 sha256 检测外部修改与删除冲突" {
  let root = temp_dir("wreqconflict")
  defer @async.protect_from_cancel(() => cleanup(root))
  let id = "req-conflict00001"
  let req = sample_request(id)
  @workspace.save_request(root, req) catch {
    err => fail(@workspace.error_text(err))
  }
  let loaded = @workspace.load_request(root, id) catch {
    err => fail(@workspace.error_text(err))
  }
  // 连续保存会更新 sync_state hash，不误报冲突
  @workspace.save_request(root, loaded.updated("v2", loaded.request)) catch {
    err => fail(@workspace.error_text(err))
  }
  // 外部改写磁盘文件后保存应报 Conflict
  let path = @workspace.request_path(root, id) catch {
    err => fail(@workspace.error_text(err))
  }
  let raw = @fs.read_file(path).text()
  @fs.write_file(path, raw.replace(old="v2", new="external"))
  let mod_outcome = try {
    @workspace.save_request(root, loaded.updated("v3", loaded.request))
    "ok"
  } catch {
    Conflict(_) => "conflict"
    other => @workspace.error_text(other)
  }
  assert_eq(mod_outcome, "conflict")
  // 外部删除磁盘文件后保存同样报 Conflict
  @fs.remove(path)
  let del_outcome = try {
    @workspace.save_request(root, loaded.updated("v4", loaded.request))
    "ok"
  } catch {
    Conflict(_) => "conflict"
    other => @workspace.error_text(other)
  }
  assert_eq(del_outcome, "conflict")
}
