///|
/// 持久化完整性：合并变量、编辑器字段套回已有请求，都要「读 → 改 → 写 → 读」全等。

///|
fn rt_collection(json : Json) -> @collection.Collection raise {
  let c = @collection.parse_collection(json)
  @collection.parse_collection(c.to_json())
}

///|
test "persist: merge_variables 保留 type / disabled / extra，只换 value" {
  let json : Json = {
    "info": { "name": "p" },
    "item": [],
    "variable": [
      { "key": "baseUrl", "value": "http://old", "type": "default", "x_k": 1 },
      { "key": "secret", "value": "s", "type": "secret", "disabled": true },
    ],
  }
  let c = rt_collection(json)
  let merged = @collection.merge_variables(c.variables, [
    ("baseUrl", "http://new"),
    ("added", "1"),
  ])
  assert_eq(merged.length(), 3)
  assert_eq(merged[0].key, "baseUrl")
  assert_eq(merged[0].value, "http://new")
  assert_eq(merged[0].type_, Some("default"))
  assert_true(merged[0].extra.get("x_k") is Some(_))
  // 编辑器没展示的旧变量（disabled 的那条）不删
  assert_eq(merged[1].key, "secret")
  assert_true(merged[1].disabled)
  assert_eq(merged[1].type_, Some("secret"))
  // 新 key 追加在末尾
  assert_eq(merged[2].key, "added")
  assert_eq(merged[2].value, "1")
  // 再合并一次（同 key 再改）不重复、元数据还在
  let again = @collection.merge_variables(merged, [("baseUrl", "http://third")])
  assert_eq(again.length(), 3)
  assert_eq(again[0].value, "http://third")
  assert_eq(again[0].type_, Some("default"))
}

///|
test "persist: with_editor_fields 保留 description / extra / 禁用项 / url 其它字段" {
  let json : Json = {
    "info": { "name": "p" },
    "item": [
      {
        "name": "r",
        "request": {
          "method": "POST",
          "description": "keep me",
          "header": [
            { "key": "X-Keep", "value": "1", "description": "h-desc" },
            { "key": "X-Off", "value": "2", "disabled": true },
          ],
          "url": {
            "raw": "http://a/b?q=1",
            "host": "a",
            "path": ["b"],
            "query": [
              { "key": "q", "value": "1", "description": "q-desc" },
              { "key": "q2", "value": "2", "disabled": true },
            ],
            "x_url": "u",
          },
          "body": {
            "mode": "raw",
            "raw": "hi",
            "options": { "raw": { "language": "json" } },
          },
          "auth": {
            "type": "bearer",
            "bearer": [{ "key": "token", "value": "t" }],
          },
          "x_req": { "event": [] },
        },
      },
    ],
  }
  let c = rt_collection(json)
  let req = c.request_items()[0].request.unwrap()
  // 编辑器改了 method / url / headers / query / body，auth 没动
  let updated = req.with_editor_fields(
    http_method="GET",
    url_raw="http://a/b?q=9",
    headers=[@collection.Header::make("X-Keep", "9")],
    query=[@collection.Param::make("q", "9")],
    body=Some(@collection.Body::make("raw", raw="bye", raw_language="json")),
    auth=req.auth,
  )
  assert_eq(updated.http_method, "GET")
  // description / 请求级 extra 原样
  assert_eq(updated.description, Some("keep me"))
  assert_true(updated.extra.get("x_req") is Some(_))
  // header：改了值的保留 description；禁用项补回末尾
  assert_eq(updated.headers.length(), 2)
  assert_eq(updated.headers[0].key, "X-Keep")
  assert_eq(updated.headers[0].value, "9")
  assert_eq(updated.headers[0].description, Some("h-desc"))
  assert_eq(updated.headers[1].key, "X-Off")
  assert_true(updated.headers[1].disabled)
  // query：启用的保留 description；禁用的补回
  assert_eq(updated.url.query.length(), 2)
  assert_eq(updated.url.query[0].value, "9")
  assert_eq(updated.url.query[0].description, Some("q-desc"))
  assert_true(updated.url.query[1].disabled)
  // url 的其它字段与 extra 原样（raw 换掉）
  assert_eq(updated.url.raw, "http://a/b?q=9")
  assert_eq(updated.url.host, "a")
  assert_eq(updated.url.extra.get("x_url"), Some(Json::string("u")))
  // 同 mode 的 body 保留老的 extra（v2.1 的 options）；auth 原样
  assert_true(updated.body.unwrap().extra.get("options") is Some(_))
  assert_eq(updated.body.unwrap().raw, Some("bye"))
  assert_eq(updated.auth.unwrap().type_, "bearer")
}

///|
test "persist: 保存一次后写回 JSON 再读，未知字段一个不少" {
  let json : Json = {
    "info": { "name": "p" },
    "item": [
      {
        "name": "r",
        "request": {
          "method": "GET",
          "description": "d",
          "header": [{ "key": "A", "value": "1", "x_h": true }],
          "url": { "raw": "http://a/b", "x_u": 1 },
          "body": {
            "mode": "raw",
            "raw": "{}",
            "options": { "raw": { "language": "json" } },
          },
          "x_req": "keep",
        },
      },
    ],
  }
  let c = rt_collection(json)
  let req = c.request_items()[0].request.unwrap()
  let updated = req.with_editor_fields(
    http_method="GET",
    url_raw="http://a/b",
    headers=[@collection.Header::make("A", "1")],
    query=[],
    body=Some(@collection.Body::make("raw", raw="{}", raw_language="json")),
    auth=None,
  )
  let text = updated.to_json().stringify()
  assert_true(text.contains("\"x_req\""))
  assert_true(text.contains("\"x_u\""))
  assert_true(text.contains("\"description\":\"d\""))
  // 读回来还是同一个模型
  let again = @collection.request_from_json(updated.to_json()).unwrap()
  assert_eq(again.description, Some("d"))
  let text2 = again.to_json().stringify()
  assert_eq(text2, text)
}

///|
test "persist: 激活环境变量优先于 collection 变量" {
  let json : Json = {
    "info": { "name": "p" },
    "item": [],
    "variable": [{ "key": "baseUrl", "value": "http://collection" }],
  }
  let c = rt_collection(json)
  let with_env = c.with_env_variables([
    @collection.Variable::new("baseUrl", "http://env"),
    @collection.Variable::new("onlyEnv", "e"),
  ])
  let scope = @collection.VarScope::from_collection(with_env)
  let r = @collection.interpolate("{{baseUrl}}/{{onlyEnv}}", scope)
  assert_eq(r.text, "http://env/e")
  // 没挂环境时还是 collection 那份
  let plain = @collection.VarScope::from_collection(c)
  assert_eq(
    @collection.interpolate("{{baseUrl}}", plain).text,
    "http://collection",
  )
  // 环境变量不进 to_json（不是文档的一部分）
  assert_false(with_env.to_json().stringify().contains("onlyEnv"))
}
