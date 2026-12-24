///|
test "yaml: 嵌套映射 / 序列 / 流式集合" {
  let src =
    #|openapi: 3.0.3
    #|info:
    #|  title: Tiny
    #|paths:
    #|  /pets/{id}:
    #|    get:
    #|      tags: [pets, read]
    #|      parameters: [{ name: id, in: path }]
    #|      responses:
    #|        "200": { description: ok }
  let json = parse_document(src)
  assert_eq(
    json.stringify(),
    "{\"openapi\":\"3.0.3\",\"info\":{\"title\":\"Tiny\"},\"paths\":{\"/pets/{id}\":{\"get\":{\"tags\":[\"pets\",\"read\"],\"parameters\":[{\"name\":\"id\",\"in\":\"path\"}],\"responses\":{\"200\":{\"description\":\"ok\"}}}}}}",
  )
}

///|
test "yaml: 未加引号的数字键也当字符串键（yaml.mbt 自己做不到）" {
  let src =
    #|responses:
    #|  200:
    #|    description: ok
    #|  404:
    #|    description: gone
  let json = parse_document(src)
  guard json is Object(root) else { fail("root is not an object") }
  guard root.get("responses") is Some(Object(responses)) else {
    fail("responses missing")
  }
  assert_true(responses.contains("200"))
  assert_true(responses.contains("404"))
}

///|
test "yaml: 标量类型推断（纯量才猜，引号 / 块标量一律字符串）" {
  let src =
    #|plain_int: 42
    #|plain_float: 3.14
    #|plain_true: true
    #|plain_null: null
    #|quoted_int: "42"
    #|quoted_bool: "true"
    #|block: |
    #|  line1
    #|  line2
    #|flow_seq: [1, two, false]
  let json = parse_document(src)
  guard json is Object(m) else { fail("root is not an object") }
  assert_eq(m.get("plain_int"), Some(Json::number(42.0)))
  assert_eq(m.get("plain_float"), Some(Json::number(3.14)))
  assert_eq(m.get("plain_true"), Some(Json::boolean(true)))
  assert_eq(m.get("plain_null"), Some(Json::null()))
  assert_eq(m.get("quoted_int"), Some(Json::string("42")))
  assert_eq(m.get("quoted_bool"), Some(Json::string("true")))
  assert_eq(m.get("block"), Some(Json::string("line1\nline2\n")))
  assert_eq(
    m.get("flow_seq"),
    Some(
      Json::array([Json::number(1.0), Json::string("two"), Json::boolean(false)]),
    ),
  )
}

///|
test "yaml: 注释、多文档、锚点别名" {
  let src =
    #|# 顶注释
    #|base: &base
    #|  timeout: 30
    #|  repeat: 2
    #|copy: *base
    #|---
    #|second: 1
  let docs = yaml_to_json(src)
  assert_eq(docs.length(), 2)
  guard docs[0] is Object(m) else { fail("first doc is not an object") }
  assert_eq(docs[0].stringify().contains("\"copy\":{\"timeout\":30"), true)
  assert_eq(m.get("base"), m.get("copy"))
  assert_eq(docs[1].stringify(), "{\"second\":1}")
}

///|
test "yaml: 语法错误报 InvalidDocument" {
  let text = "a: [1, 2\nb: c"
  let err = try parse_document(text) catch {
    e => e
  } noraise {
    _ => fail("expected a DocumentError")
  }
  assert_true(err is InvalidDocument(_))
}
