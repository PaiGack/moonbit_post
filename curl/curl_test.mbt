///|
/// curl 导入 / 导出单测：引号与续行、常见 flag、Chrome Copy as cURL、
/// `-G` / `-F` / `-u` / `-b`，以及 `import(curl_of(req))` 往返。

///|
fn first_request(text : String) -> @collection.Request raise CurlError {
  let c = import_curl(text[:])
  c.request_items()[0].request.unwrap()
}

///|
test "simple GET with url only" {
  let req = first_request("curl 'https://api.example.com/users?a=1&b=2'")
  assert_eq(req.http_method, "GET")
  assert_eq(req.url.raw, "https://api.example.com/users")
  assert_eq(req.url.query.length(), 2)
  assert_eq(req.url.query[0].key, "a")
  assert_eq(req.url.query[0].value, "1")
  assert_eq(req.url.host, "api.example.com")
  assert_eq(req.url.protocol, Some("https"))
}

///|
test "url without scheme defaults to http" {
  let req = first_request("curl example.com/health")
  assert_eq(req.url.raw, "http://example.com/health")
  assert_eq(req.url.protocol, Some("http"))
}

///|
test "POST with json body and headers" {
  let text =
    #|curl -X POST 'https://api.example.com/login' \
    #|  -H 'Content-Type: application/json' \
    #|  -H 'X-Trace-Id: abc' \
    #|  -d '{"user":"a","pass":"b"}'
  let req = first_request(text)
  assert_eq(req.http_method, "POST")
  assert_eq(req.headers.length(), 2)
  assert_eq(req.headers[1].key, "X-Trace-Id")
  assert_eq(req.headers[1].value, "abc")
  let body = req.body.unwrap()
  assert_eq(body.mode, "raw")
  assert_eq(body.raw_language, Some("json"))
  assert_eq(body.raw, Some("{\"user\":\"a\",\"pass\":\"b\"}"))
}

///|
test "method inferred POST when data present" {
  let req = first_request("curl https://api.example.com/x -d 'a=1'")
  assert_eq(req.http_method, "POST")
}

///|
test "HEAD inferred from -I" {
  let req = first_request("curl -I https://api.example.com/x")
  assert_eq(req.http_method, "HEAD")
}

///|
test "explicit -X wins over -I and data" {
  let req = first_request("curl -I -X DELETE https://api.example.com/x -d 1")
  assert_eq(req.http_method, "DELETE")
}

///|
test "quotes: single, double, ansi-c" {
  // 单引号内不解释转义
  let req = first_request("curl 'https://api.example.com/x' -d 'a\\nb'")
  assert_eq(req.body.unwrap().raw, Some("a\\nb"))
  // 双引号解释 \" 与 \\
  let req2 = first_request("curl \"https://api.example.com/x\" -d \"q\\\"v\"")
  assert_eq(req2.body.unwrap().raw, Some("q\"v"))
  // $'...' 解释 \n \t
  let req3 = first_request("curl https://api.example.com/x -d $'a\\nb\\tc'")
  assert_eq(req3.body.unwrap().raw, Some("a\nb\tc"))
}

///|
test "quoted single quote inside single quotes" {
  let req = first_request("curl https://api.example.com/x -d 'it'\\''s'")
  assert_eq(req.body.unwrap().raw, Some("it's"))
}

///|
test "basic auth with -u" {
  let req = first_request("curl -u 'alice:secret' https://api.example.com/x")
  let auth = req.auth.unwrap()
  assert_eq(auth.type_, "basic")
  assert_eq(auth.params.get("username"), Some("alice"))
  assert_eq(auth.params.get("password"), Some("secret"))
}

///|
test "cookie headers merge with -b" {
  let req = first_request(
    "curl -b 'a=1' -b 'b=2' -H 'Cookie: c=3' https://api.example.com/x",
  )
  let mut cookie = ""
  for h in req.headers {
    if h.key == "Cookie" {
      cookie = h.value
    }
  }
  assert_eq(cookie, "a=1; b=2; c=3")
  let req2 = first_request("curl -b 'a=1' -b 'b=2' https://api.example.com/x")
  assert_eq(req2.headers[0].value, "a=1; b=2")
}

///|
test "--data-urlencode builds urlencoded body" {
  let req = first_request(
    "curl https://api.example.com/x --data-urlencode 'a=1' --data-urlencode 'b=2'",
  )
  let body = req.body.unwrap()
  assert_eq(body.mode, "urlencoded")
  assert_eq(body.urlencoded.length(), 2)
  assert_eq(body.urlencoded[1].key, "b")
  assert_eq(body.urlencoded[1].value, "2")
}

///|
test "-F builds formdata, file field recognised" {
  let req = first_request(
    "curl https://api.example.com/upload -F 'name=book' -F 'file=@/tmp/a.png'",
  )
  let body = req.body.unwrap()
  assert_eq(body.mode, "formdata")
  assert_eq(body.formdata.length(), 2)
  assert_false(body.formdata[0].is_file())
  assert_true(body.formdata[1].is_file())
  assert_eq(body.formdata[1].file_src(), "/tmp/a.png")
}

///|
test "-G moves data into query and keeps GET" {
  let req = first_request(
    "curl -G https://api.example.com/x -d 'a=1' -d 'b=2' -d 'b=3'",
  )
  assert_eq(req.http_method, "GET")
  assert_true(req.body is None)
  assert_eq(req.url.query.length(), 3)
  assert_eq(req.url.query.map(fn(q) { q.key + "=" + q.value }), [
    "a=1", "b=2", "b=3",
  ])
  assert_eq(req.url.raw, "https://api.example.com/x")
}

///|
test "harmless flags ignored, flags with arguments consume them" {
  let req = first_request(
    "curl -sS -k -L --compressed -o /tmp/out.txt --max-time 5 https://api.example.com/x",
  )
  assert_eq(req.url.raw, "https://api.example.com/x")
  assert_eq(req.http_method, "GET")
}

///|
test "--url flag and concatenated short flag" {
  let req = first_request(
    "curl --url https://api.example.com/x -XPOST -H'a: b'",
  )
  assert_eq(req.http_method, "POST")
  assert_eq(req.headers[0].key, "a")
  assert_eq(req.headers[0].value, "b")
}

///|
test "chrome copy as curl fixture" {
  let text =
    #|curl 'https://api.example.com/v1/items?page=2&q=hello%20world' \
    #|  -H 'accept: application/json, text/plain, */*' \
    #|  -H 'accept-language: zh-CN,zh;q=0.9' \
    #|  -H 'content-type: application/json;charset=UTF-8' \
    #|  -H 'origin: https://app.example.com' \
    #|  --data-raw $'{"name":"测试","tags":["a","b"]}' \
    #|  --compressed
  let req = first_request(text)
  assert_eq(req.http_method, "POST")
  assert_eq(req.headers.length(), 4)
  assert_eq(req.url.raw, "https://api.example.com/v1/items")
  assert_eq(req.url.query[1].value, "hello%20world")
  let body = req.body.unwrap()
  assert_eq(body.mode, "raw")
  assert_eq(body.raw_language, Some("json"))
  assert_eq(body.raw, Some("{\"name\":\"测试\",\"tags\":[\"a\",\"b\"]}"))
}

///|
test "no scheme-free position after flags receives url" {
  let req = first_request("curl -X PUT -H 'a: b' https://api.example.com/x")
  assert_eq(req.http_method, "PUT")
  assert_eq(req.headers[0].value, "b")
}

///|
test "multiple commands produce multiple items" {
  let text =
    #|curl https://a.example.com/one
    #|# a comment line
    #|curl -X POST https://a.example.com/two -d 'x=1' ; curl https://a.example.com/three
  let c = import_curl(text[:])
  let items = c.request_items()
  assert_eq(items.length(), 3)
  assert_eq(items[0].request.unwrap().http_method, "GET")
  assert_eq(items[1].request.unwrap().http_method, "POST")
  assert_eq(items[2].request.unwrap().url.raw, "https://a.example.com/three")
}

///|
test "non-curl shell lines are skipped" {
  let text =
    #|set -e
    #|echo hello
    #|curl https://api.example.com/one -s
  let c = import_curl(text[:])
  assert_eq(c.request_items().length(), 1)
}

///|
test "empty text and missing url raise" {
  let ok = try import_curl(""[:]) catch {
    Empty(_) => true
    _ => false
  } noraise {
    _ => false
  }
  assert_true(ok)
  let missing = try import_curl("curl -X POST"[:]) catch {
    MissingUrl => true
    _ => false
  } noraise {
    _ => false
  }
  assert_true(missing)
  let unclosed = try import_curl("curl 'https://a.example.com"[:]) catch {
    Syntax(_) => true
    _ => false
  } noraise {
    _ => false
  }
  assert_true(unclosed)
}

///|
test "{{var}} in url and body stays intact" {
  let req = first_request(
    "curl -X POST '{{baseUrl}}/login' -H 'Authorization: Bearer {{token}}' -d '{\"u\":\"{{user}}\"}'",
  )
  assert_eq(req.url.raw, "{{baseUrl}}/login")
  assert_eq(req.headers[0].value, "Bearer {{token}}")
  assert_eq(req.body.unwrap().raw, Some("{\"u\":\"{{user}}\"}"))
}

///|
/// 往返：`import(curl_of(req))` 大致还原（方法 / URL / 头 / body 一致）。
test "round trip: curl_of → import_curl" {
  let requests : Array[@collection.Request] = [
    @collection.Request::new(
      "POST",
      @collection.Url::make("https://api.example.com/login", query=[
        @collection.Param::make("k", "v"),
      ]),
    )
    .with_headers([
      @collection.Header::make("Content-Type", "application/json"),
      @collection.Header::make("X-It's", "va'lue"),
    ])
    .with_body(
      @collection.Body::make("raw", raw="{ \"a\": 1 }", raw_language="json"),
    ),
    @collection.Request::new(
      "GET",
      @collection.Url::make("https://api.example.com/items"),
    ).with_auth(
      @collection.Auth::make(
        "basic",
        Map([("username", "u"), ("password", "p")]),
      ),
    ),
    @collection.Request::new(
      "POST",
      @collection.Url::make("https://api.example.com/form"),
    ).with_body(
      @collection.Body::make("urlencoded", urlencoded=[
        @collection.Param::make("a", "1"),
        @collection.Param::make("b", "2"),
      ]),
    ),
    @collection.Request::new(
      "POST",
      @collection.Url::make("https://api.example.com/upload"),
    ).with_body(
      @collection.Body::make("formdata", formdata=[
        @collection.Param::make("name", "book"),
        @collection.Param::make_file("file", "/tmp/a.png"),
      ]),
    ),
  ]
  for req in requests {
    let curl = curl_of(req)
    let parsed = first_request(curl)
    assert_eq(parsed.http_method, req.http_method)
    assert_eq(parsed.url.raw, req.url.raw)
    assert_eq(parsed.url.query.length(), req.url.query.length())
    match req.body {
      Some(body) => assert_eq(parsed.body.unwrap().mode, body.mode)
      None => assert_true(parsed.body is None)
    }
    match req.auth {
      Some(auth) => assert_eq(parsed.auth.unwrap().type_, auth.type_)
      None => ()
    }
  }
}

///|
test "curl_of drops builtin headers and GET -X" {
  let req = @collection.Request::new(
    "GET",
    @collection.Url::make("https://api.example.com/x"),
  ).with_headers([
    @collection.Header::make("Host", "api.example.com"),
    @collection.Header::make("Accept-Encoding", "gzip"),
    @collection.Header::make("User-Agent", "mpost"),
    @collection.Header::make("X-Keep", "1"),
  ])
  let curl = curl_of(req)
  assert_false(curl.contains("-X GET"))
  assert_false(curl.contains("Host:"))
  assert_false(curl.contains("User-Agent:"))
  assert_true(curl.contains("-H 'X-Keep: 1'"))
}

///|
test "curl_of json raw body adds content-type" {
  let req = @collection.Request::new(
    "POST",
    @collection.Url::make("https://api.example.com/x"),
  ).with_body(
    @collection.Body::make("raw", raw="{\"a\":1}", raw_language="json"),
  )
  let curl = curl_of(req)
  assert_true(curl.contains("-H 'Content-Type: application/json'"))
  assert_true(curl.contains("-d '{\"a\":1}'"))
  assert_true(curl.contains("curl -X POST 'https://api.example.com/x'"))
}

///|
test "curl_of file body and bearer auth" {
  let req = @collection.Request::new(
      "PUT",
      @collection.Url::make("https://api.example.com/upload"),
    )
    .with_auth(@collection.Auth::make("bearer", Map([("token", "{{token}}")])))
    .with_body(@collection.Body::make("file", file_src="/tmp/data.bin"))
  let curl = curl_of(req)
  assert_true(curl.contains("-H 'Authorization: Bearer {{token}}'"))
  assert_true(curl.contains("--data-binary '@/tmp/data.bin'"))
}

///|
test "curl_of apikey in query appends to url" {
  let req = @collection.Request::new(
    "GET",
    @collection.Url::make("https://api.example.com/x"),
  ).with_auth(
    @collection.Auth::make(
      "apikey",
      Map([("key", "api_key"), ("value", "abc"), ("in", "query")]),
    ),
  )
  let curl = curl_of(req)
  assert_true(curl.contains("https://api.example.com/x?api_key=abc"))
}

///|
test "missing argument for a flag that needs a value" {
  let ok = try import_curl("curl https://a.example.com/x -H"[:]) catch {
    MissingArgument(flag) => flag == "-H"
    _ => false
  } noraise {
    _ => false
  }
  assert_true(ok)
}

///|
test "malformed --form field raises syntax error" {
  let ok = try
    import_curl("curl https://a.example.com/x -F 'nofield'"[:])
  catch {
    Syntax(_) => true
    _ => false
  } noraise {
    _ => false
  }
  assert_true(ok)
}

///|
test "-G folds --data-urlencode into query too" {
  let req = first_request(
    "curl -G https://api.example.com/search --data-urlencode 'q=a b'",
  )
  assert_eq(req.http_method, "GET")
  assert_true(req.body is None)
  assert_eq(req.url.query[0].key, "q")
  assert_eq(req.url.query[0].value, "a b")
}

///|
test "looks_like_curl skips blanks and comments; rejects json / other commands" {
  assert_true(looks_like_curl("\n  # note\n  curl 'http://a/x'"[:]))
  assert_true(looks_like_curl("curl http://a/x"[:]))
  assert_false(looks_like_curl("{\"info\": {}}"[:]))
  assert_false(looks_like_curl("echo curl"[:]))
  assert_false(looks_like_curl("curly http://a/x"[:]))
  assert_false(looks_like_curl("   "[:]))
}

///|
test "curl_of graphql body 输出 JSON 外壳并补 Content-Type" {
  let req = @collection.Request::new(
    "POST",
    @collection.Url::make("https://api.example.com/graphql"),
  ).with_body(
    @collection.Body::make(
      "graphql",
      graphql_query="query { user(id: {{id}}) { name } }",
      graphql_variables="{\"page\": {{page}}}",
    ),
  )
  let curl = curl_of(req)
  assert_true(curl.contains("-H 'Content-Type: application/json'"))
  // `{{var}}` 原样留在命令里，不改写
  assert_true(curl.contains("query { user(id: {{id}}) { name } }"))
  assert_true(curl.contains("{\"page\": {{page}}}"))
  assert_true(curl.contains("-d '"))
}

///|
test "custom method: -X PROPFIND 导入导出往返" {
  let req = first_request("curl -X propfind https://api.example.com/x")
  assert_eq(req.http_method, "PROPFIND")
  let back = curl_of(req)
  assert_true(back.contains("-X PROPFIND"))
}
