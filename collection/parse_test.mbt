///|
test "parse collection from json value" {
  let json : Json = {
    "info": { "name": "tiny", "schema": "v2.1.0" },
    "item": [
      {
        "name": "one",
        "request": {
          "method": "get",
          "url": {
            "host": ["example", "com"],
            "path": ["a", "b"],
            "query": [{ "key": "q", "value": 3 }],
          },
        },
      },
    ],
    "variable": [
      { "key": "k", "value": 1 },
      { "key": "off", "value": "x", "disabled": true },
    ],
  }
  let c = @collection.parse_collection(json)
  assert_eq(c.info_name, "tiny")
  let req = c.request_items()[0].request.unwrap()
  assert_eq(req.http_method, "GET")
  assert_eq(req.url.host, "example.com")
  assert_eq(req.url.path, ["a", "b"])
  assert_eq(req.url.query[0].value, "3")
  assert_eq(c.variables[0].value, "1")
  assert_true(c.variables[1].disabled)
}

///|
test "parse url string and header string forms" {
  let json : Json = {
    "info": { "name": "s" },
    "item": [
      {
        "name": "r",
        "request": {
          "method": "PUT",
          "url": "http://x/y",
          "header": "Content-Type: application/json\nX-A:1\n",
          "body": { "mode": "raw", "raw": "{}" },
        },
      },
    ],
  }
  let req = @collection.parse_collection(json).request_items()[0].request.unwrap()
  assert_eq(req.http_method, "PUT")
  assert_eq(req.url.raw, "http://x/y")
  assert_eq(req.headers.length(), 2)
  assert_eq(req.headers[0].key, "Content-Type")
  assert_eq(req.headers[0].value, "application/json")
  assert_eq(req.headers[1].key, "X-A")
  assert_eq(req.headers[1].value, "1")
}

///|
test "parse: missing info raises NotCollection" {
  let json = @json.parse("{\"item\": []}") catch { _ => abort("bad json") }
  let ok = try {
    ignore(@collection.parse_collection(json))
    false
  } catch {
    NotCollection(_) => true
    _ => false
  }
  assert_true(ok)
}

///|
test "parse: invalid json raises InvalidJson" {
  let ok = try {
    ignore(@collection.parse_collection_json("not json"))
    false
  } catch {
    InvalidJson(_) => true
    _ => false
  }
  assert_true(ok)
}

///|
test "url to_string reassembles a parsed url" {
  let json : Json = {
    "info": { "name": "u" },
    "item": [
      {
        "name": "r",
        "request": {
          "url": {
            "protocol": "https",
            "host": ["api", "example", "com"],
            "port": "8443",
            "path": ["v1", "users"],
            "query": [
              { "key": "q", "value": "1" },
              { "key": "off", "value": "x", "disabled": true },
            ],
          },
        },
      },
    ],
  }
  let url = @collection.parse_collection(json).request_items()[0].request.unwrap().url
  assert_eq(url.host, "api.example.com")
  assert_eq(
    @collection.Url::to_string(url),
    "https://api.example.com:8443/v1/users?q=1&off=x",
  )
}

///|
test "parse: item 嵌套超过最大深度报 NotCollection" {
  let mut node : Json = { "name": "leaf", "request": { "url": "http://a/b" } }
  for i = 0; i < 70; i = i + 1 {
    node = { "name": Json::string("f" + i.to_string()), "item": [node] }
  }
  let doc : Json = { "info": { "name": "deep" }, "item": [node] }
  let outcome = try {
    ignore(@collection.parse_collection(doc))
    "no-error"
  } catch {
    NotCollection(msg) => msg
    _ => "other"
  }
  assert_true(outcome.contains("nested too deep"))
}

///|
test "custom method: parse / emit 往返 PROPFIND" {
  let json : Json = {
    "info": { "name": "c" },
    "item": [
      {
        "name": "r",
        "request": {
          "method": "propfind",
          "header": [],
          "url": { "raw": "https://api.example.com/x" },
        },
      },
    ],
  }
  let c = @collection.parse_collection(json)
  let req = c.request_items()[0].request.unwrap()
  assert_eq(req.http_method, "PROPFIND")
  let emitted = Json::object({
    "info": { "name": "c" },
    "item": [c.request_items()[0].to_json()],
  })
  let back = @collection.parse_collection(emitted)
  assert_eq(back.request_items()[0].request.unwrap().http_method, "PROPFIND")
}
