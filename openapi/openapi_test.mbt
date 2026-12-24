///|
async fn read_fixture(name : String) -> String {
  @fs.read_file("openapi/fixtures/" + name).text()
}

///|
/// 按名字找请求（`request_items()` 里按顺序，方便断言）。
fn named_request(
  c : @collection.Collection,
  name : String,
) -> @collection.Item raise {
  for item in c.request_items() {
    if item.name == name {
      return item
    }
  }
  raise Failure("no request named " + name)
}

///|
fn named_variable(c : @collection.Collection, key : String) -> String? {
  for v in c.variables {
    if v.key == key {
      return Some(v.value)
    }
  }
  None
}

///|
async test "swagger 2.0：地址 / 分组 / 路径参数 / query / header" {
  let c = @openapi.import_document(read_fixture("swagger2.yaml")[:])
  assert_eq(c.info_name, "Petstore (Swagger 2.0)")
  assert_eq(
    named_variable(c, "baseUrl"),
    Some("https://petstore.example.com/v2"),
  )
  assert_eq(named_variable(c, "petId"), Some("1"))
  // tags → 文件夹（按出现顺序）
  assert_eq(c.items.map(fn(i) { i.name }), ["pets", "photos"])
  assert_true(c.items[0].is_folder())
  assert_eq(c.items[0].items.length(), 4)
  let list = named_request(c, "List pets").request.unwrap()
  assert_eq(list.http_method, "GET")
  assert_eq(list.url.raw, "{{baseUrl}}/pets")
  assert_eq(list.url.query.length(), 1)
  assert_eq(list.url.query[0].key, "limit")
  assert_eq(list.url.query[0].value, "20")
  assert_true(list.url.query[0].disabled)
  assert_eq(list.headers.length(), 1)
  assert_eq(list.headers[0].key, "X-Request-Id")
  assert_eq(list.headers[0].value, "string")
  assert_true(list.headers[0].disabled)
}

///|
async test "swagger 2.0：body 参数 / 表单 / security 覆盖" {
  let c = @openapi.import_document(read_fixture("swagger2.yaml")[:])
  let create = named_request(c, "Create a pet").request.unwrap()
  assert_eq(create.http_method, "POST")
  assert_eq(create.headers[0].key, "Content-Type")
  assert_eq(create.headers[0].value, "application/json")
  let body = create.body.unwrap()
  assert_eq(body.mode, "raw")
  assert_eq(body.raw_language, Some("json"))
  // 示例按 schema 生成：写明的 example 优先，enum 取第一个，数组给一个元素
  let raw = body.raw.unwrap()
  assert_true(raw.contains("\"id\": 7"))
  assert_true(raw.contains("\"name\": \"Doudou\""))
  assert_true(raw.contains("\"status\": \"available\""))
  assert_true(raw.contains("\"tags\": [\n    \"string\"\n  ]"))
  // operation 级 security（oauth2 → bearer）
  let get_one = named_request(c, "Get a pet").request.unwrap()
  let auth = get_one.auth.unwrap()
  assert_eq(auth.type_, "bearer")
  assert_eq(auth.params.get("token"), Some("{{token}}"))
  // `security: []` 表示不带认证
  let delete = named_request(c, "deletePet").request.unwrap()
  assert_true(delete.auth is None)
  // formData → multipart
  let upload = named_request(c, "Upload a photo").request.unwrap()
  assert_eq(upload.headers[0].key, "Content-Type")
  assert_eq(upload.headers[0].value, "multipart/form-data")
  let form = upload.body.unwrap()
  assert_eq(form.mode, "formdata")
  assert_eq(form.formdata.map(fn(p) { p.key }), ["file", "caption"])
}

///|
async test "openapi 3.0：servers 变量替换 / requestBody / 表单 / components" {
  let c = @openapi.import_document(read_fixture("openapi30.yaml")[:])
  assert_eq(
    named_variable(c, "baseUrl"),
    Some("https://api.petstore.example.com/v3"),
  )
  assert_eq(named_variable(c, "petId"), Some("42"))
  let list = named_request(c, "List pets").request.unwrap()
  assert_eq(list.url.raw, "{{baseUrl}}/pets")
  assert_eq(list.headers[0].key, "Accept")
  assert_eq(list.headers[0].value, "application/json")
  // 全局 security 打底
  assert_eq(list.auth.unwrap().type_, "bearer")
  // `accept_of` 里 2xx 响应的 content 决定 Accept
  assert_eq(list.url.query[1].key, "status")
  assert_eq(list.url.query[1].value, "available")
  assert_false(list.url.query[1].disabled)
  // requestBody json
  let create = named_request(c, "Create a pet").request.unwrap()
  assert_eq(create.headers[0].value, "application/json")
  assert_true(create.body.unwrap().raw.unwrap().contains("\"Doudou\""))
  // urlencoded 表单
  let patch = named_request(c, "Update a pet").request.unwrap()
  assert_eq(patch.http_method, "PATCH")
  assert_eq(patch.headers[0].value, "application/x-www-form-urlencoded")
  let form = patch.body.unwrap()
  assert_eq(form.mode, "urlencoded")
  assert_eq(form.urlencoded.map(fn(p) { p.key }), ["name", "status"])
  assert_eq(form.urlencoded[0].value, "Doudou")
  assert_true(patch.auth is None)
}

///|
async test "openapi 3.1：type 数组 / examples / content 参数 / apiKey" {
  let c = @openapi.import_document(read_fixture("openapi31.yaml")[:])
  assert_eq(
    named_variable(c, "baseUrl"),
    Some("https://petstore.example.com/v31"),
  )
  let get_one = named_request(c, "Get a pet").request.unwrap()
  // type: ["string", "null"] + default → on
  assert_eq(get_one.url.query[0].key, "trace")
  assert_eq(get_one.url.query[0].value, "on")
  // apiKey in header → apikey auth
  let auth = get_one.auth.unwrap()
  assert_eq(auth.type_, "apikey")
  assert_eq(auth.params.get("key"), Some("X-API-Key"))
  assert_eq(auth.params.get("value"), Some("{{apiKey}}"))
  // 3.1 的 examples（对象形式取第一个 value）
  let create = named_request(c, "Create a pet").request.unwrap()
  let raw = create.body.unwrap().raw.unwrap()
  assert_true(raw.contains("\"name\": \"FromExamples\""))
  assert_true(raw.contains("\"id\": 1"))
  // 3.1 的参数可以用 `content` 代替 `schema`
  let list = named_request(c, "List pets").request.unwrap()
  assert_eq(list.url.query[0].key, "q")
  assert_eq(list.url.query[0].value, "string")
  assert_true(list.url.query[0].disabled)
}

///|
async test "三份 fixture 都能转出非空的 collection" {
  for
    (name, kind) in [
      ("swagger2.yaml", @openapi.DocKind::Swagger2),
      ("openapi30.yaml", @openapi.DocKind::OpenApi30),
      ("openapi31.yaml", @openapi.DocKind::OpenApi31),
    ] {
    let text = read_fixture(name)
    let json = @openapi.parse_document(text[:])
    assert_eq(@openapi.kind_of(json), Some(kind))
    let c = @openapi.import_document(text[:])
    assert_true(c.request_items().length() > 0)
    assert_true(named_variable(c, "baseUrl") is Some(_))
  }
}

///|
test "kind_of：版本识别与不认识的版本" {
  assert_eq(
    @openapi.kind_of({ "swagger": "2.0", "paths": {} }),
    Some(@openapi.DocKind::Swagger2),
  )
  assert_eq(
    @openapi.kind_of({ "openapi": "3.0.3" }),
    Some(@openapi.DocKind::OpenApi30),
  )
  assert_eq(
    @openapi.kind_of({ "openapi": "3.1.0" }),
    Some(@openapi.DocKind::OpenApi31),
  )
  // Postman collection：不是 OpenAPI 文档
  assert_eq(@openapi.kind_of({ "info": { "name": "x" } }), None)
  let err = try @openapi.kind_of({ "openapi": "4.0.0" }) catch {
    e => e
  } noraise {
    _ => fail("expected a DocumentError")
  }
  assert_true(err is UnsupportedDocument(_))
}

///|
test "parse_document：JSON 与 YAML 都认，坏文本报 InvalidDocument" {
  let from_json = @openapi.parse_document("{\"openapi\":\"3.0.3\"}")
  let from_yaml = @openapi.parse_document("openapi: 3.0.3\n")
  assert_eq(from_json.stringify(), from_yaml.stringify())
  let err = try @openapi.parse_document("\tbad: [1,\n  x") catch {
    e => e
  } noraise {
    _ => fail("expected a DocumentError")
  }
  assert_true(err is InvalidDocument(_))
  // 空文档
  let empty = try @openapi.parse_document("") catch {
    e => e
  } noraise {
    _ => fail("expected a DocumentError")
  }
  assert_true(empty is InvalidDocument(_))
}
