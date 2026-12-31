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

///|
/// 未知字段（`extra`）字典的相等：键集合一致，值按 JSON 文本逐个比。
fn assert_json_map_eq(
  a : Map[String, Json],
  b : Map[String, Json],
) -> Unit raise {
  assert_eq(a.keys().to_array()..sort(), b.keys().to_array()..sort())
  for key, value in a {
    match b.get(key) {
      Some(other) => assert_eq(value.stringify(), other.stringify())
      None => fail("missing extra field `" + key + "`")
    }
  }
}

///|
fn assert_item_eq(a : @collection.Item, b : @collection.Item) -> Unit raise {
  assert_eq(a.id, b.id)
  assert_eq(a.name, b.name)
  assert_eq(a.description, b.description)
  assert_eq(a.items.length(), b.items.length())
  for i in 0..<a.items.length() {
    assert_item_eq(a.items[i], b.items[i])
  }
  assert_json_map_eq(a.extra, b.extra)
  match (a.request, b.request) {
    (Some(ra), Some(rb)) =>
      assert_eq(ra.to_json().stringify(), rb.to_json().stringify())
    (None, None) => ()
    _ => fail("item `" + a.name + "` request presence differs")
  }
}

///|
test "emit: collection 写→读往返，逐字段相等（含 extra）" {
  let json : Json = {
    "info": {
      "name": "rw",
      "_postman_id": "id-1",
      "schema": "https://schema.getpostman.com/json/collection/v2.1.0/collection.json",
      "description": "demo",
      "x_info": { "n": 1 },
    },
    "item": [
      {
        "name": "folder",
        "description": "a folder",
        "x_item": true,
        "item": [
          {
            "name": "leaf",
            "request": {
              "method": "PATCH",
              "url": { "raw": "{{baseUrl}}/u", "x_url": 1 },
              "x_req": [1, 2],
            },
          },
        ],
      },
      { "id": "i-2", "name": "top", "request": "http://x/y" },
    ],
    "variable": [{ "key": "baseUrl", "value": "http://x", "x_v": "keep" }],
    "x_root": "root-extra",
  }
  let c = @collection.parse_collection(json)
  let out = c.to_json()
  let back = @collection.parse_collection(out)
  assert_eq(back.info_name, c.info_name)
  assert_eq(back.info_id, c.info_id)
  assert_eq(back.schema, c.schema)
  assert_eq(back.info_description, c.info_description)
  assert_json_map_eq(back.extra, c.extra)
  assert_json_map_eq(back.info_extra, c.info_extra)
  assert_eq(back.items.length(), c.items.length())
  for i in 0..<c.items.length() {
    assert_item_eq(back.items[i], c.items[i])
  }
  assert_eq(back.variables.length(), c.variables.length())
  for i in 0..<c.variables.length() {
    assert_json_map_eq(back.variables[i].extra, c.variables[i].extra)
  }
  // 二次写出与第一次完全一致（输出稳定）
  assert_eq(back.to_json().stringify(), out.stringify())
  // 未知字段真的写出来了
  let text = out.stringify()
  assert_true(text.contains("\"x_root\""))
  assert_true(text.contains("\"x_info\""))
  assert_true(text.contains("\"x_item\""))
  assert_true(text.contains("\"x_req\""))
  assert_true(text.contains("\"x_v\""))
}

///|
test "emit: graphql body 写→读往返，query/variables 原样保留" {
  let json : Json = {
    "info": { "name": "c" },
    "item": [
      {
        "name": "gql",
        "request": {
          "method": "POST",
          "url": "http://h/graphql",
          "body": {
            "mode": "graphql",
            "graphql": {
              "query": "query { viewer { login } }",
              "variables": "{\"id\":1}",
            },
          },
        },
      },
    ],
  }
  let c = @collection.parse_collection(json)
  let body = c.request_items()[0].request.unwrap().body.unwrap()
  assert_eq(body.mode, "graphql")
  assert_eq(body.graphql_query, Some("query { viewer { login } }"))
  assert_eq(body.graphql_variables, Some("{\"id\":1}"))
  // `graphql` 不再重复进 extra
  assert_false(body.extra.contains("graphql"))
  let out = c.request_items()[0].request.unwrap().to_json().stringify()
  assert_true(out.contains("\"graphql\""))
  let back = @collection.request_from_json(
    c.request_items()[0].request.unwrap().to_json(),
  ).unwrap()
  let back_body = back.body.unwrap()
  assert_eq(back_body.graphql_query, Some("query { viewer { login } }"))
  assert_eq(back_body.graphql_variables, Some("{\"id\":1}"))
  // 二次写出稳定
  assert_eq(back.to_json().stringify(), out)
}

///|
test "emit: graphql variables 为空时不写该键，对象形态的 variables 读成文本" {
  let json : Json = {
    "info": { "name": "c" },
    "item": [
      {
        "name": "gql",
        "request": {
          "method": "POST",
          "url": "http://h/graphql",
          "body": { "mode": "graphql", "graphql": { "query": "{ a }" } },
        },
      },
      {
        "name": "gql2",
        "request": {
          "method": "POST",
          "url": "http://h/graphql",
          "body": {
            "mode": "graphql",
            "graphql": { "query": "{ a }", "variables": { "id": 1 } },
          },
        },
      },
    ],
  }
  let c = @collection.parse_collection(json)
  let first = c.request_items()[0].request.unwrap()
  assert_false(first.to_json().stringify().contains("variables"))
  let second = c.request_items()[1].request.unwrap().body.unwrap()
  assert_eq(second.graphql_variables, Some("{\"id\":1}"))
}

///|
test "emit: url.variable、对象形 description、url.host 数组、body.options 同级键往返保留" {
  let json : Json = {
    "info": {
      "name": "rt",
      "description": {
        "content": "collection desc",
        "type": "text/markdown",
        "version": "1.0",
      },
    },
    "item": [
      {
        "name": "folder",
        "description": { "content": "folder desc", "type": "text/plain" },
        "item": [
          {
            "name": "req",
            "request": {
              "method": "POST",
              "description": { "content": "req desc", "type": "text/markdown" },
              "url": {
                "raw": "https://api.example.com/:id",
                "protocol": "https",
                "host": ["api", "example", "com"],
                "path": [":id"],
                "query": [
                  {
                    "key": "q",
                    "value": "1",
                    "description": { "content": "q desc", "type": "text/plain" },
                  },
                ],
                "variable": [{ "key": "id", "value": "42" }],
              },
              "header": [
                {
                  "key": "X-A",
                  "value": "1",
                  "description": { "content": "h desc", "type": "text/plain" },
                },
              ],
              "body": {
                "mode": "raw",
                "raw": "{}",
                "options": {
                  "raw": { "language": "json", "headerFamily": "json" },
                  "extra_opt": true,
                },
              },
            },
          },
        ],
      },
    ],
  }
  let c = @collection.parse_collection(json)
  let out = c.to_json()
  let out_text = out.stringify()
  assert_true(
    out_text.contains("\"variable\":[{\"key\":\"id\",\"value\":\"42\"}]"),
  )
  assert_true(out_text.contains("\"host\":[\"api\",\"example\",\"com\"]"))
  assert_true(out_text.contains("\"version\":\"1.0\""))
  assert_true(out_text.contains("\"headerFamily\":\"json\""))
  assert_true(out_text.contains("\"extra_opt\":true"))
  let back = @collection.parse_collection(out)
  assert_eq(back.to_json().stringify(), out_text)
  assert_eq(back.info_description, Some("collection desc"))
  let req = back.request_items()[0].request.unwrap()
  assert_eq(req.description, Some("req desc"))
  assert_eq(req.url.host, "api.example.com")
  assert_eq(req.headers[0].description, Some("h desc"))
  assert_eq(req.url.query[0].description, Some("q desc"))
  assert_eq(req.body.unwrap().raw_language, Some("json"))
  // 修改 description 后应写回新字符串而不是旧对象
  let updated_req = req.with_description("updated desc")
  assert_eq(
    updated_req
    .to_json()
    .stringify()
    .contains("\"description\":\"updated desc\""),
    true,
  )
  assert_false(
    updated_req.to_json().stringify().contains("\"type\":\"text/markdown\""),
  )
  let updated_col = back.with_info_description("updated col desc")
  assert_true(
    updated_col
    .to_json()
    .stringify()
    .contains("\"description\":\"updated col desc\""),
  )
}
