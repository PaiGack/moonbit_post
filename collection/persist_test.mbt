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

///|
test "persist: with_editor_fields 保留 urlencoded / formdata 禁用项、元数据与不支持的 auth" {
  let json : Json = {
    "info": { "name": "p" },
    "item": [
      {
        "name": "r",
        "request": {
          "method": "POST",
          "url": { "raw": "http://a/b" },
          "body": {
            "mode": "urlencoded",
            "urlencoded": [
              { "key": "a", "value": "1", "description": "a-desc", "x_p": 1 },
              { "key": "secret", "value": "s", "disabled": true },
            ],
          },
          "auth": {
            "type": "oauth2",
            "oauth2": [{ "key": "accessToken", "value": "tok" }],
          },
        },
      },
    ],
  }
  let c = rt_collection(json)
  let req = c.request_items()[0].request.unwrap()
  let updated = req.with_editor_fields(
    http_method="POST",
    url_raw="http://a/b",
    headers=[],
    query=[],
    body=Some(
      @collection.Body::make("urlencoded", urlencoded=[
        @collection.Param::make("a", "2"),
      ]),
    ),
    auth=None,
  )
  let body = updated.body.unwrap()
  assert_eq(body.urlencoded.length(), 2)
  assert_eq(body.urlencoded[0].value, "2")
  assert_eq(body.urlencoded[0].description, Some("a-desc"))
  assert_eq(body.urlencoded[0].extra.get("x_p"), Some(Json::number(1.0)))
  assert_eq(body.urlencoded[1].key, "secret")
  assert_true(body.urlencoded[1].disabled)
  assert_eq(updated.auth.unwrap().type_, "oauth2")
}

///|
test "persist: Postman 数组格式 auth 解析后可读且未改时保留原结构、改过后写新值" {
  let json : Json = {
    "info": { "name": "p" },
    "item": [
      {
        "name": "r",
        "request": {
          "method": "GET",
          "url": { "raw": "http://a/b" },
          "auth": {
            "type": "bearer",
            "bearer": [{ "key": "token", "value": "t1", "type": "string" }],
          },
        },
      },
    ],
  }
  let c = rt_collection(json)
  let req = c.request_items()[0].request.unwrap()
  assert_eq(req.auth.unwrap().params.get("token"), Some("t1"))
  // 未改 auth 参数：保留原数组结构
  let kept = req.with_editor_fields(
    http_method="GET",
    url_raw="http://a/c",
    headers=[],
    query=[],
    body=None,
    auth=Some(@collection.Auth::make("bearer", Map([("token", "t1")]))),
  )
  assert_true(kept.auth.unwrap().extra.get("bearer") is Some(_))
  // 改过 token：新值写入 JSON
  let changed = req.with_editor_fields(
    http_method="GET",
    url_raw="http://a/c",
    headers=[],
    query=[],
    body=None,
    auth=Some(@collection.Auth::make("bearer", Map([("token", "t2")]))),
  )
  let text = changed.to_json().stringify()
  assert_true(text.contains("\"token\":\"t2\""))
  assert_false(text.contains("\"t1\""))
}

///|
test "persist: with_editor_fields 保留未知 body mode" {
  let json : Json = {
    "info": { "name": "p" },
    "item": [
      {
        "name": "r",
        "request": {
          "method": "POST",
          "url": { "raw": "http://a/b" },
          "body": { "mode": "protobuf2", "protobuf2": { "msg": "hi" } },
        },
      },
    ],
  }
  let c = rt_collection(json)
  let req = c.request_items()[0].request.unwrap()
  let updated = req.with_editor_fields(
    http_method="POST",
    url_raw="http://a/b",
    headers=[],
    query=[],
    body=None,
    auth=None,
  )
  assert_eq(updated.body.unwrap().mode, "protobuf2")
}

///|
test "persist: merge_variables baseline 删除、disabled 重新启用、磁盘新增保留" {
  let json : Json = {
    "info": { "name": "p" },
    "item": [],
    "variable": [
      { "key": "a", "value": "1", "type": "default" },
      { "key": "b", "value": "2" },
      { "key": "off", "value": "o", "disabled": true, "x_note": "keep" },
      { "key": "disk", "value": "d" },
    ],
  }
  let c = rt_collection(json)
  let merged = @collection.merge_variables(
    c.variables,
    [("a", "10"), ("off", "on"), ("new", "n"), ("new", "n2")],
    baseline=["a", "b"],
  )
  // b 在 baseline 里但没提交 → 删除；disk 不在 baseline → 保留
  assert_eq(merged.length(), 4)
  assert_eq(merged[0].key, "a")
  assert_eq(merged[0].value, "10")
  assert_eq(merged[0].type_, Some("default"))
  assert_eq(merged[1].key, "off")
  assert_eq(merged[1].value, "on")
  assert_false(merged[1].disabled)
  assert_true(merged[1].extra.get("x_note") is Some(_))
  assert_eq(merged[2].key, "disk")
  assert_eq(merged[2].value, "d")
  // 新 key 只追加一次，同 key 后者胜
  assert_eq(merged[3].key, "new")
  assert_eq(merged[3].value, "n2")
}

///|
test "persist: merge_variables disabled 未提交保留、不传 baseline 不删除" {
  let json : Json = {
    "info": { "name": "p" },
    "item": [],
    "variable": [
      { "key": "keep", "value": "1" },
      { "key": "off", "value": "o", "disabled": true },
    ],
  }
  let c = rt_collection(json)
  let merged = @collection.merge_variables(c.variables, [("keep", "2")])
  assert_eq(merged.length(), 2)
  assert_eq(merged[0].value, "2")
  assert_eq(merged[1].key, "off")
  assert_true(merged[1].disabled)
  // 显式 baseline 只传 keep 时 disabled 的 off 仍保留
  let with_baseline = @collection.merge_variables(
    c.variables,
    [("keep", "3")],
    baseline=["keep"],
  )
  assert_eq(with_baseline.length(), 2)
  assert_eq(with_baseline[1].key, "off")
  assert_true(with_baseline[1].disabled)
}

///|
test "persist: 禁用 header/param 保留元数据且 header_baseline 删除不复活" {
  let json : Json = {
    "info": { "name": "p" },
    "item": [
      {
        "name": "r",
        "request": {
          "method": "POST",
          "url": {
            "raw": "http://a/b?q=1",
            "query": [
              {
                "key": "q",
                "value": "1",
                "disabled": true,
                "description": "q-off-desc",
                "x_q": 1,
              },
            ],
          },
          "header": [
            {
              "key": "X-Off",
              "value": "2",
              "disabled": true,
              "description": "h-off-desc",
              "x_h": "keep",
            },
            {
              "key": "X-Dup",
              "value": "on",
              "description": "on-desc",
            },
            {
              "key": "X-Dup",
              "value": "off",
              "disabled": true,
              "description": "off-desc",
            },
          ],
        },
      },
    ],
  }
  let c = rt_collection(json)
  let req = c.request_items()[0].request.unwrap()
  // 1) 禁用项仍出现在新列表中（保持禁用或重新启用），metadata 不丢失
  let kept = req.with_editor_fields(
    http_method="POST",
    url_raw="http://a/b?q=2",
    headers=[
      @collection.Header::make("X-Off", "3", disabled=true),
      @collection.Header::make("X-Dup", "on2"),
      @collection.Header::make("X-Dup", "off2", disabled=true),
    ],
    query=[@collection.Param::make("q", "2")],
    body=None,
    auth=None,
    header_baseline=["X-Off", "X-Dup"],
  )
  assert_eq(kept.headers.length(), 3)
  assert_eq(kept.headers[0].key, "X-Off")
  assert_eq(kept.headers[0].value, "3")
  assert_true(kept.headers[0].disabled)
  assert_eq(kept.headers[0].description, Some("h-off-desc"))
  assert_eq(kept.headers[0].extra.get("x_h"), Some(Json::string("keep")))
  assert_eq(kept.headers[1].description, Some("on-desc"))
  assert_eq(kept.headers[2].description, Some("off-desc"))
  assert_eq(kept.url.query.length(), 1)
  assert_eq(kept.url.query[0].value, "2")
  assert_false(kept.url.query[0].disabled)
  assert_eq(kept.url.query[0].description, Some("q-off-desc"))
  assert_eq(kept.url.query[0].extra.get("x_q"), Some(Json::number(1.0)))
  // 2) 带 header_baseline 删除 X-Off 和禁用的 X-Dup：不得复活
  let deleted = req.with_editor_fields(
    http_method="POST",
    url_raw="http://a/b",
    headers=[@collection.Header::make("X-Dup", "on")],
    query=[],
    body=None,
    auth=None,
    header_baseline=["X-Off", "X-Dup"],
  )
  assert_eq(deleted.headers.length(), 1)
  assert_eq(deleted.headers[0].key, "X-Dup")
  assert_false(deleted.headers[0].disabled)
  assert_eq(deleted.headers[0].description, Some("on-desc"))
  // 3) 不传 header_baseline 时兼容旧调用：缺失禁用头仍补回
  let legacy = req.with_editor_fields(
    http_method="POST",
    url_raw="http://a/b",
    headers=[@collection.Header::make("X-Dup", "on")],
    query=[],
    body=None,
    auth=None,
  )
  assert_eq(legacy.headers.length(), 3)
  assert_true(legacy.headers.any(fn(h) { h.key == "X-Off" && h.disabled }))
  assert_true(
    legacy.headers.any(fn(h) {
      h.key == "X-Dup" && h.disabled && h.description == Some("off-desc")
    }),
  )
}
