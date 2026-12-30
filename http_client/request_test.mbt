///|
fn req_of(verb : String, url : String) -> @http_client.HttpRequest raise {
  @http_client.HttpRequest::new(verb, @http_client.HttpUrl::parse(url))
}

///|
test "request: GET 请求行 + 默认头 + Host 带端口" {
  let r = req_of("get", "http://example.com:8080/a?x=1")
  let head = r.head_text()
  assert_true(head.has_prefix("GET /a?x=1 HTTP/1.1\r\n"))
  assert_true(head.contains("Host: example.com:8080\r\n"))
  assert_true(head.contains("Accept-Encoding: gzip, deflate\r\n"))
  assert_true(head.contains("Connection: close\r\n"))
  assert_true(head.has_suffix("\r\n\r\n"))
  // 没 body 的 GET 不该有 Content-Length
  assert_false(head.contains("Content-Length"))
}

///|
test "request: 默认端口不带端口号" {
  let r = req_of("GET", "https://example.com/x")
  assert_true(r.head_text().contains("Host: example.com\r\n"))
}

///|
test "request: POST 带 body 自动加 Content-Length" {
  let r = req_of("POST", "http://example.com/x")
  let r = r.with_body(@utf8.encode("{\"a\":1}"))
  let head = r.head_text()
  assert_true(head.contains("Content-Length: 7\r\n"))
  assert_eq(
    @utf8.decode_lossy(r.to_bytes()),
    "POST /x HTTP/1.1\r\nHost: example.com\r\nConnection: close\r\nAccept: */*\r\nAccept-Encoding: gzip, deflate\r\nUser-Agent: mpost\r\nContent-Length: 7\r\n\r\n{\"a\":1}",
  )
}

///|
test "request: 调用方显式给了 Content-Length 就不覆盖" {
  let r = req_of("POST", "http://example.com/x").with_body(@utf8.encode("abc"))
  r.set_header("Content-Length", "3")
  let head = r.head_text()
  assert_eq(head.split("Content-Length: ").count(), 2)
  assert_true(head.contains("Content-Length: 3\r\n"))
}

///|
test "request: chunked 模式下用 Transfer-Encoding 且 body 分块" {
  let r = req_of("POST", "http://example.com/x")
    .with_body(@utf8.encode("hello world"))
    .with_chunked(true)
  let head = r.head_text()
  assert_true(head.contains("Transfer-Encoding: chunked\r\n"))
  assert_false(head.contains("Content-Length"))
  let full = @utf8.decode_lossy(r.to_bytes())
  assert_true(full.has_suffix("b\r\nhello world\r\n0\r\n\r\n"))
}

///|
test "request: set_header 大小写不敏感替换" {
  let r = req_of("GET", "http://example.com/x")
  r.set_header("accept", "application/json")
  r.set_header("Accept", "text/plain")
  let arr = @http_client.headers_named(r.headers, "ACCEPT")
  assert_eq(arr.length(), 1)
  assert_eq(arr[0], "text/plain")
}

///|
test "request: encode_chunked 多块输出格式" {
  let bytes = @http_client.encode_chunked(@utf8.encode("abcdefgh"), 3)
  assert_eq(
    @utf8.decode_lossy(bytes),
    "3\r\nabc\r\n3\r\ndef\r\n2\r\ngh\r\n0\r\n\r\n",
  )
}

///|
test "request: collection 的 raw body + 变量插值" {
  let json : Json = {
    "info": { "name": "c" },
    "variable": [{ "key": "host", "value": "http://api.example.com" }],
    "item": [
      {
        "name": "login",
        "request": {
          "method": "POST",
          "url": "{{host}}/auth/login",
          "header": [
            { "key": "Content-Type", "value": "application/json" },
            { "key": "X-Off", "value": "1", "disabled": true },
          ],
          "body": {
            "mode": "raw",
            "raw": "{\"u\":\"a\"}",
            "options": { "raw": { "language": "json" } },
          },
        },
      },
    ],
  }
  let c = @collection.parse_collection(json)
  let scope = @collection.VarScope::from_collection(c)
  let req = c.request_items()[0].request.unwrap()
  let r = @http_client.HttpRequest::from_collection(req, scope)
  assert_eq(r.verb, "POST")
  assert_eq(r.url.host, "api.example.com")
  assert_eq(r.url.path, "/auth/login")
  let head = r.head_text()
  assert_true(head.has_prefix("POST /auth/login HTTP/1.1\r\n"))
  assert_true(head.contains("Content-Type: application/json\r\n"))
  assert_true(head.contains("Content-Length: 9\r\n"))
  assert_false(head.contains("X-Off"))
  // raw_language=json 但 raw 里没写 Content-Type 时补一个
  assert_true(head.contains("Content-Length: 9\r\n"))
}

///|
test "request: collection 的 urlencoded body 与 basic auth" {
  let json : Json = {
    "info": { "name": "c" },
    "variable": [
      { "key": "user", "value": "alice" },
      { "key": "pass", "value": "secret" },
    ],
    "item": [
      {
        "name": "form",
        "request": {
          "method": "POST",
          "url": "http://api.example.com/form",
          "auth": {
            "type": "basic",
            "basic": { "username": "{{user}}", "password": "{{pass}}" },
          },
          "body": {
            "mode": "urlencoded",
            "urlencoded": [
              { "key": "a", "value": "1 2" },
              { "key": "skip", "value": "x", "disabled": true },
            ],
          },
        },
      },
    ],
  }
  let c = @collection.parse_collection(json)
  let scope = @collection.VarScope::from_collection(c)
  let req = c.request_items()[0].request.unwrap()
  let r = @http_client.HttpRequest::from_collection(req, scope)
  let head = r.head_text()
  assert_true(head.contains("Authorization: Basic YWxpY2U6c2VjcmV0\r\n"))
  assert_true(
    head.contains("Content-Type: application/x-www-form-urlencoded\r\n"),
  )
  assert_eq(@utf8.decode_lossy(r.body.unwrap()), "a=1%202")
}

///|
test "request: 未定义变量报错而不是静默成空串" {
  let json : Json = {
    "info": { "name": "c" },
    "item": [{ "name": "r", "request": { "url": "http://h/{{missing}}" } }],
  }
  let c = @collection.parse_collection(json)
  let req = c.request_items()[0].request.unwrap()
  let msg = try {
    ignore(
      @http_client.HttpRequest::from_collection(
        req,
        @collection.VarScope::new(),
      ),
    )
    "no-error"
  } catch {
    @http_client.Variable(m) => m
    _ => "other"
  }
  assert_true(msg.contains("missing"))
}

///|
test "request: noauth 不报错也不追加 Authorization 头" {
  let json : Json = {
    "info": { "name": "c" },
    "item": [
      {
        "name": "r",
        "request": {
          "method": "GET",
          "url": "http://example.com/ping",
          "auth": { "type": "noauth" },
        },
      },
    ],
  }
  let c = @collection.parse_collection(json)
  let req = c.request_items()[0].request.unwrap()
  let r = @http_client.HttpRequest::from_collection(
    req,
    @collection.VarScope::new(),
  )
  assert_true(r.header("Authorization") is None)
}

///|
test "request: 未知 body mode 仍报 UnsupportedBody" {
  let json : Json = {
    "info": { "name": "c" },
    "item": [
      {
        "name": "r",
        "request": {
          "url": "http://h/",
          "body": { "mode": "protobuf2", "protobuf2": {} },
        },
      },
    ],
  }
  let c = @collection.parse_collection(json)
  let req = c.request_items()[0].request.unwrap()
  let mode = try {
    ignore(
      @http_client.HttpRequest::from_collection(
        req,
        @collection.VarScope::new(),
      ),
    )
    "no-error"
  } catch {
    @http_client.UnsupportedBody(m) => m
    _ => "other"
  }
  assert_eq(mode, "protobuf2")
}

///|
test "request: graphql body 组装成 {query,variables} 并带 JSON Content-Type" {
  let json : Json = {
    "info": { "name": "c" },
    "item": [
      {
        "name": "r",
        "request": {
          "method": "POST",
          "url": "http://h/graphql",
          "body": {
            "mode": "graphql",
            "graphql": {
              "query": "query Q($id: ID!) { user(id: $id) { name } }",
              "variables": "{\"id\": 7}",
            },
          },
        },
      },
    ],
  }
  let c = @collection.parse_collection(json)
  let req = c.request_items()[0].request.unwrap()
  let r = @http_client.HttpRequest::from_collection(
    req,
    @collection.VarScope::new(),
  )
  assert_eq(r.header("Content-Type"), Some("application/json"))
  assert_eq(
    @utf8.decode_lossy(r.body.unwrap()),
    "{\"query\":\"query Q($id: ID!) { user(id: $id) { name } }\",\"variables\":{\"id\":7}}",
  )
}

///|
test "request: graphql query 与 variables 里的 {{var}} 都展开，空 variables 省略键" {
  let json : Json = {
    "info": { "name": "c" },
    "item": [
      {
        "name": "r",
        "request": {
          "method": "POST",
          "url": "http://h/graphql",
          "body": {
            "mode": "graphql",
            "graphql": { "query": "query { user(id: {{userId}}) { name } }" },
          },
        },
      },
    ],
  }
  let c = @collection.parse_collection(json)
  let req = c.request_items()[0].request.unwrap()
  let scope = @collection.VarScope::from_collection(c).with_env(
    Map([("userId", "42")]),
  )
  let r = @http_client.HttpRequest::from_collection(req, scope)
  assert_eq(
    @utf8.decode_lossy(r.body.unwrap()),
    "{\"query\":\"query { user(id: 42) { name } }\"}",
  )
  assert_false(@utf8.decode_lossy(r.body.unwrap()).contains("variables"))
}

///|
test "request: graphql variables 不是合法 JSON 时报错拦下" {
  let json : Json = {
    "info": { "name": "c" },
    "item": [
      {
        "name": "r",
        "request": {
          "method": "POST",
          "url": "http://h/graphql",
          "body": {
            "mode": "graphql",
            "graphql": { "query": "{ __typename }", "variables": "{id: 7" },
          },
        },
      },
    ],
  }
  let c = @collection.parse_collection(json)
  let req = c.request_items()[0].request.unwrap()
  let text = try {
    ignore(
      @http_client.HttpRequest::from_collection(
        req,
        @collection.VarScope::new(),
      ),
    )
    "no-error"
  } catch {
    e => @http_client.error_text(e)
  }
  assert_true(text.has_prefix("graphql variables is not a valid JSON object: "))
}

///|
async test "request: 真实 fixture 的每条请求都能组装出来（变量全展开）" {
  let text = @fs.read_text("collection/fixtures/postman_collection.json")
  let c = @collection.parse_collection_json(text[:])
  let scope = @collection.VarScope::from_collection(c)
  let scope = scope.with_env(
    Map([
      ("username", "alice"),
      ("password", "secret"),
      ("token", "t-123"),
      ("page", "2"),
      ("userId", "42"),
      ("refreshToken", "rt-1"),
      ("hard", "1"),
    ]),
  )
  for item in c.request_items() {
    let req = @http_client.HttpRequest::from_collection(
      item.request.unwrap(),
      scope,
    )
    assert_eq(req.url.host, "api.example.com")
    assert_eq(req.url.scheme, "https")
    assert_eq(req.url.port, 443)
    let head = req.head_text()
    assert_false(head.contains("{{"))
  }
}

///|
async test "request: file body 与 query 参数同发并按扩展名推断 Content-Type" {
  let tmp = "_build/http_test_payload.json"
  @async_fs.write_file(tmp, "{\"ok\":true}")
  defer (@async_fs.remove(tmp, allow_missing=true) catch { _ => () })
  let json : Json = {
    "info": { "name": "c" },
    "variable": [{ "key": "payload", "value": tmp }],
    "item": [
      {
        "name": "upload",
        "request": {
          "method": "POST",
          "url": {
            "raw": "http://api.example.com/upload?overwrite=true",
            "query": [
              { "key": "overwrite", "value": "true" },
              { "key": "tag", "value": "v1" },
            ],
          },
          "body": { "mode": "file", "file": { "src": "{{payload}}" } },
        },
      },
    ],
  }
  let c = @collection.parse_collection(json)
  let scope = @collection.VarScope::from_collection(c)
  let req = c.request_items()[0].request.unwrap()
  let r = @http_client.HttpRequest::from_collection_async(req, scope)
  let head = r.head_text()
  assert_true(
    head.has_prefix("POST /upload?overwrite=true&tag=v1 HTTP/1.1\r\n"),
  )
  assert_true(head.contains("Content-Type: application/json\r\n"))
  assert_true(head.contains("Content-Length: 11\r\n"))
  assert_eq(@utf8.decode_lossy(r.body.unwrap()), "{\"ok\":true}")
}

///|
async test "request: formdata 混合文本与文件字段组装 multipart/form-data" {
  let tmp = "_build/http_test_upload.txt"
  @async_fs.write_file(tmp, "hello-file")
  defer (@async_fs.remove(tmp, allow_missing=true) catch { _ => () })
  let req = @collection.Request::new(
    "POST",
    @collection.Url::make("http://api.example.com/form?mode=fast"),
  ).with_body(
    @collection.Body::make("formdata", formdata=[
      @collection.Param::make("title", "demo"),
      @collection.Param::make_file("doc", tmp),
    ]),
  )
  let r = @http_client.HttpRequest::from_collection_async(
    req,
    @collection.VarScope::new(),
  )
  let head = r.head_text()
  assert_true(head.has_prefix("POST /form?mode=fast HTTP/1.1\r\n"))
  assert_true(head.contains("Content-Type: multipart/form-data; boundary="))
  let body_text = @utf8.decode_lossy(r.body.unwrap())
  assert_true(body_text.contains("name=\"title\"\r\n\r\ndemo\r\n"))
  assert_true(
    body_text.contains(
      "name=\"doc\"; filename=\"http_test_upload.txt\"\r\nContent-Type: text/plain\r\n\r\nhello-file\r\n",
    ),
  )
}

///|
async test "request: suppress_header 禁止追加对应的默认或 body Content-Type 头" {
  let r = req_of("POST", "http://example.com/x")
  r.suppress_header("User-Agent")
  r.suppress_header("Content-Type")
  let r = r.with_collection_body_async(
    @collection.Body::make("raw", raw="{\"a\":1}"),
  )
  let head = r.head_text()
  assert_false(head.contains("User-Agent:"))
  assert_false(head.contains("Content-Type:"))
  assert_true(head.contains("Accept: */*\r\n"))
}

///|
/// 请求体文件上限：超过 `max_request_body_bytes_default`（8MB）在读取前就报错，
/// 不带进内存。这里用一个 9MB 的稀疏文件（不真写 9MB 内容）。
async test "request: file body 超过 8MB 上限报错，不读进内存" {
  let path = "_build/req_body_big.bin"
  @async_fs.write_file(path, "x".repeat(9 * 1024 * 1024)) catch {
    err => fail(err.to_string())
  }
  defer (@async_fs.remove(path, allow_missing=true) catch { _ => () })
  let body = @collection.Body::make("file", file_src=path)
  let req = @collection.Request::new(
    "POST",
    @collection.Url::make("http://127.0.0.1:1/upload"),
  ).with_body(body)
  let scope = @collection.VarScope::new()
  let outcome = try {
    ignore(@http_client.HttpRequest::from_collection_async(req, scope))
    "no-error"
  } catch {
    @http_client.Io(msg) => msg
    _ => "other"
  }
  assert_true(outcome.contains("request body too large"))
  assert_true(outcome.contains("max_request_body_bytes=8388608"))
}

///|
/// 小文件照常读出来（上限不该误伤正常文件）。
async test "request: file body 小文件正常读出来" {
  let path = "_build/req_body_small.json"
  @async_fs.write_file(path, "{\"a\":1}") catch {
    err => fail(err.to_string())
  }
  defer (@async_fs.remove(path, allow_missing=true) catch { _ => () })
  let body = @collection.Body::make("file", file_src=path)
  let req = @collection.Request::new(
    "POST",
    @collection.Url::make("http://127.0.0.1:1/upload"),
  ).with_body(body)
  let scope = @collection.VarScope::new()
  let built = @http_client.HttpRequest::from_collection_async(req, scope) catch {
    err => fail(Show::to_string(err))
  }
  assert_true(built.body is Some(_))
  assert_eq(built.header("Content-Type"), Some("application/json"))
}

///|
/// 异步路径（TUI 的发送器走这条）：graphql 也组装得出来。
async test "request: graphql body 走异步组装路径也成立" {
  let body = @collection.Body::make(
    "graphql",
    graphql_query="{ viewer { login } }",
    graphql_variables="{\"id\": 1}",
  )
  let r = req_of("POST", "http://example.com/graphql").with_collection_body_async(
    body,
  )
  assert_eq(r.header("Content-Type"), Some("application/json"))
  assert_eq(
    @utf8.decode_lossy(r.body.unwrap()),
    "{\"query\":\"{ viewer { login } }\",\"variables\":{\"id\":1}}",
  )
}

///|
/// variables 是 JSON 但不是对象/数组（比如一个裸字符串）：同样拦下。
async test "request: graphql variables 不是对象/数组也拦下" {
  let body = @collection.Body::make(
    "graphql",
    graphql_query="{ a }",
    graphql_variables="\"just a string\"",
  )
  let text = try {
    ignore(
      @http_client.HttpRequest::from_collection(
        @collection.Request::new(
          "POST",
          @collection.Url::make("http://h/graphql"),
        ).with_body(body),
        @collection.VarScope::new(),
      ),
    )
    "no-error"
  } catch {
    e => @http_client.error_text(e)
  }
  assert_true(text.has_prefix("graphql variables is not a valid JSON object: "))
}

///|
test "request: x-mpost-disabled-headers 在组装时自动禁用对应内置头" {
  let req = @collection.Request::new(
    "GET",
    @collection.Url::make("http://example.com/ping"),
  ).with_disabled_builtins(["User-Agent", "Accept-Encoding"])
  let built = @http_client.HttpRequest::from_collection(
    req,
    @collection.VarScope::new(),
  )
  let head = built.head_text()
  assert_false(head.contains("User-Agent:"))
  assert_false(head.contains("Accept-Encoding:"))
  assert_true(head.contains("Accept: */*\r\n"))
}

///|
async test "request: formdata 字段名里的 CR/LF/引号被清洗，多文件累计超 8MB 拦截" {
  let req_bad_name = @collection.Request::new(
    "POST",
    @collection.Url::make("http://api.example.com/form"),
  ).with_body(
    @collection.Body::make("formdata", formdata=[
      @collection.Param::make("bad\"\r\nEvil: 1", "ok"),
    ]),
  )
  let built = @http_client.HttpRequest::from_collection_async(
    req_bad_name,
    @collection.VarScope::new(),
  )
  let body_text = @utf8.decode_lossy(built.body.unwrap())
  assert_false(body_text.contains("\r\nEvil: 1"))
  assert_true(body_text.contains("name=\"bad___Evil: 1\""))
  // 两个 5MB 文件累计超过 8MB 上限
  let p1 = "_build/form_big_1.bin"
  let p2 = "_build/form_big_2.bin"
  @async_fs.write_file(p1, "a".repeat(5 * 1024 * 1024))
  @async_fs.write_file(p2, "b".repeat(5 * 1024 * 1024))
  defer (@async_fs.remove(p1, allow_missing=true) catch { _ => () })
  defer (@async_fs.remove(p2, allow_missing=true) catch { _ => () })
  let req_big = @collection.Request::new(
    "POST",
    @collection.Url::make("http://api.example.com/upload"),
  ).with_body(
    @collection.Body::make("formdata", formdata=[
      @collection.Param::make_file("f1", p1),
      @collection.Param::make_file("f2", p2),
    ]),
  )
  let outcome = try {
    ignore(
      @http_client.HttpRequest::from_collection_async(
        req_big,
        @collection.VarScope::new(),
      ),
    )
    "no-error"
  } catch {
    @http_client.Io(msg) => msg
    _ => "other"
  }
  assert_true(outcome.contains("request body too large"))
}

///|
test "request: 自定义方法请求行原样大写，无 body 不补 Content-Length: 0" {
  let r = req_of("propfind", "http://example.com/x")
  let full = @utf8.decode_lossy(r.to_bytes())
  assert_true(full.has_prefix("PROPFIND /x HTTP/1.1\r\n"))
  assert_false(full.contains("Content-Length"))
  // 带 body 时按实际长度补
  let with_body = r.with_body(@utf8.encode("abc"))
  let full2 = @utf8.decode_lossy(with_body.to_bytes())
  assert_true(full2.has_prefix("PROPFIND /x HTTP/1.1\r\n"))
  assert_true(full2.contains("Content-Length: 3\r\n"))
}
