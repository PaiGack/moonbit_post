///|
test "schema：示例生成（allOf 合并 / oneOf 取第一支 / 环检测）" {
  let doc : Json = {
    "openapi": "3.0.3",
    "image": { "type": "string", "format": "uri", "example": "https://x/y.png" },
    "all": {
      "allOf": [
        { "type": "object", "properties": { "a": { "type": "integer" } } },
        { "type": "object", "properties": { "b": { "type": "boolean" } } },
      ],
    },
    "one": {
      "oneOf": [{ "type": "string", "example": "first" }, { "type": "integer" }],
    },
    "arr": { "type": "array", "items": { "type": "integer", "example": 3 } },
    "node": {
      "type": "object",
      "properties": {
        "id": { "type": "integer" },
        "child": { "$ref": "#/node" },
      },
    },
  }
  // allOf 把两个分支的 properties 合起来
  assert_eq(
    example_of(doc, field_of(Some(doc), "all").unwrap()).stringify(),
    "{\"a\":0,\"b\":true}",
  )
  // oneOf 取第一支
  assert_eq(
    example_of(doc, field_of(Some(doc), "one").unwrap()).stringify(),
    "\"first\"",
  )
  // 数组给一个元素
  assert_eq(
    example_of(doc, field_of(Some(doc), "arr").unwrap()).stringify(),
    "[3]",
  )
  // 环检测：child 指回自己。同一指针第二次遇到就退化成 `{}`，
  // 所以节点展开两层即止（外层不是 `$ref`，内层才是），不会无限递归
  assert_eq(
    example_of(doc, field_of(Some(doc), "node").unwrap()).stringify(),
    "{\"id\":0,\"child\":{\"id\":0,\"child\":{}}}",
  )
}
