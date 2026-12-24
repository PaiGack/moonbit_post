///|
/// `$ref` / 指针：链式解引用、转义、环与外部引用都当缺省。
test "ref：链式引用、~1 / ~0 转义、环、外部引用" {
  let doc : Json = {
    "components": {
      "schemas": {
        "A": { "$ref": "#/components/schemas/B" },
        "B": { "type": "object", "properties": { "x": { "type": "integer" } } },
        "Self": { "$ref": "#/components/schemas/Self" },
        "Slash/Name": { "type": "string" },
        "Tilde~Name": { "type": "boolean" },
      },
    },
    "openapi": "3.0.3",
    "info": { "title": "refs" },
    "paths": {},
  }
  // 链式：A → B
  assert_eq(resolve_ref(doc, { "$ref": "#/components/schemas/A" }, 0), {
    "type": "object",
    "properties": { "x": { "type": "integer" } },
  })
  // `~1` = `/`、`~0` = `~`
  assert_eq(
    resolve_ref(doc, { "$ref": "#/components/schemas/Slash~1Name" }, 0),
    { "type": "string" },
  )
  assert_eq(
    resolve_ref(doc, { "$ref": "#/components/schemas/Tilde~0Name" }, 0),
    { "type": "boolean" },
  )
  // 环：深度上限兜住，不栈溢出
  assert_eq(
    resolve_ref(doc, { "$ref": "#/components/schemas/Self" }, 0),
    Json::null(),
  )
  // 外部文件引用：不跟进
  assert_eq(
    resolve_ref(doc, { "$ref": "./other.yaml#/components/schemas/X" }, 0),
    Json::null(),
  )
  // 指针不存在
  assert_eq(
    resolve_ref(doc, { "$ref": "#/components/schemas/Nope" }, 0),
    Json::null(),
  )
}

///|
test "ref：{petId} → {{petId}}，已经是 {{x}} 的不动" {
  let (text, names) = double_braces("/pets/{petId}/toys/{toyId}")
  assert_eq(text, "/pets/{{petId}}/toys/{{toyId}}")
  assert_eq(names, ["petId", "toyId"])
  let (same, none) = double_braces("/pets/{{petId}}/x")
  assert_eq(same, "/pets/{{petId}}/x")
  assert_eq(none, [])
  // 不成对的 `{` 原样留下
  let (lone, lone_names) = double_braces("/a{b")
  assert_eq(lone, "/a{b")
  assert_eq(lone_names, [])
}
