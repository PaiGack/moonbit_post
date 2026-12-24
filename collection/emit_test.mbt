///|
/// `emit.mbt` 的往返单测：`parse` 读进来的模型写出去，再读回来应当逐字段相等。

///|
test "emit: request 写→读往返，未知字段保留" {
  let json : Json = {
    "info": { "name": "c" },
    "item": [
      {
        "name": "r",
        "request": {
          "method": "post",
          "url": {
            "raw": "https://a.com/x?p=1",
            "protocol": "https",
            "host": ["a", "com"],
            "port": "8443",
            "path": ["x"],
            "query": [{ "key": "p", "value": "1", "x_q": true }],
            "hash": "h",
            "x_url": 9,
          },
          "header": [
            { "key": "K", "value": "V", "disabled": true, "x_h": "keep" },
          ],
          "body": {
            "mode": "raw",
            "raw": "{\"a\":1}",
            "options": { "raw": { "language": "json" } },
          },
          "auth": {
            "type": "bearer",
            "bearer": [{ "key": "token", "value": "t" }],
          },
          "description": "desc",
          "x_req": "keep",
        },
      },
    ],
  }
  let c = @collection.parse_collection(json)
  let req = c.request_items()[0].request.unwrap()
  let out = req.to_json()
  let text = out.stringify()
  assert_true(text.contains("\"x_req\""))
  assert_true(text.contains("\"x_url\""))
  assert_true(text.contains("\"x_h\""))
  assert_true(text.contains("\"language\""))
  let back = @collection.request_from_json(out).unwrap()
  assert_eq(back.http_method, "POST")
  assert_eq(back.url.raw, "https://a.com/x?p=1")
  assert_eq(back.url.port, Some("8443"))
  assert_eq(back.url.hash, Some("h"))
  assert_eq(back.url.query[0].value, "1")
  assert_eq(back.headers[0].key, "K")
  assert_true(back.headers[0].disabled)
  assert_eq(back.body.unwrap().raw_language, Some("json"))
  assert_eq(back.auth.unwrap().type_, "bearer")
  assert_eq(back.description, Some("desc"))
  // 二次写出与第一次完全一致（输出稳定）
  assert_eq(back.to_json().stringify(), out.stringify())
}

///|
test "emit: variable 写→读往返" {
  let json : Json = {
    "info": { "name": "c" },
    "item": [],
    "variable": [
      { "key": "baseUrl", "value": "http://x", "type": "string", "x_v": 1 },
      { "key": "off", "value": "1", "disabled": true },
    ],
  }
  let c = @collection.parse_collection(json)
  let v = c.variables[0]
  let out = v.to_json()
  assert_true(out.stringify().contains("\"x_v\""))
  let back = @collection.variable_from_json(out).unwrap()
  assert_eq(back.key, "baseUrl")
  assert_eq(back.value, "http://x")
  assert_eq(back.type_, Some("string"))
  assert_false(back.disabled)
  let off = @collection.variable_from_json(c.variables[1].to_json()).unwrap()
  assert_true(off.disabled)
}
