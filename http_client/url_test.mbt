///|
test "url: plain http with port and path" {
  let u = @http_client.HttpUrl::parse("http://example.com:8080/a/b?x=1&y=2")
  assert_eq(u.scheme, "http")
  assert_eq(u.host, "example.com")
  assert_eq(u.port, 8080)
  assert_true(u.port_explicit)
  assert_eq(u.path, "/a/b")
  assert_eq(u.query.length(), 2)
  assert_eq(u.query[0].key, "x")
  assert_eq(u.query[0].value, "1")
  assert_eq(u.request_target(), "/a/b?x=1&y=2")
  assert_eq(u.host_header(), "example.com:8080")
}

///|
test "url: default ports are omitted from Host" {
  let a = @http_client.HttpUrl::parse("http://example.com/")
  assert_eq(a.port, 80)
  assert_eq(a.host_header(), "example.com")
  let b = @http_client.HttpUrl::parse("https://example.com/")
  assert_eq(b.port, 443)
  assert_eq(b.host_header(), "example.com")
  assert_true(b.is_tls())
}

///|
test "url: missing scheme defaults to http, empty path becomes /" {
  let u = @http_client.HttpUrl::parse("example.com/get")
  assert_eq(u.scheme, "http")
  assert_eq(u.host, "example.com")
  assert_eq(u.path, "/get")
  let v = @http_client.HttpUrl::parse("http://example.com")
  assert_eq(v.path, "/")
}

///|
test "url: IPv6 host keeps brackets in Host header" {
  let u = @http_client.HttpUrl::parse("http://[::1]:8080/x")
  assert_eq(u.host, "::1")
  assert_eq(u.port, 8080)
  assert_eq(u.host_header(), "[::1]:8080")
}

///|
test "url: percent encoding of path and query round-trips" {
  let u = @http_client.HttpUrl::parse("https://h/p/a b?q=a+b&r=%E4%B8%AD")
  assert_eq(u.path, "/p/a%20b")
  assert_eq(u.query[0].value, "a b")
  assert_eq(u.query[1].value, "中")
  // 拼回 target 时重新编码，空格要变成 %20 而不是 +
  assert_eq(u.request_target(), "/p/a%20b?q=a%20b&r=%E4%B8%AD")
}

///|
test "url: userinfo is decoded and not leaked by to_string" {
  let u = @http_client.HttpUrl::parse("http://us%40er:p%3Ass@example.com/x")
  assert_eq(u.username, Some("us@er"))
  assert_eq(u.password, Some("p:ss"))
  assert_eq(u.to_string(), "http://example.com/x")
}

///|
test "url: errors" {
  assert_eq(url_err_of("http://example.com:99999/"), "invalid-url")
  assert_eq(url_err_of("ftp://example.com/"), "scheme")
  assert_eq(url_err_of("http:///path"), "invalid-url")
  assert_eq(url_err_of(""), "invalid-url")
}

///|
fn url_err_of(text : String) -> String {
  let _ = ignore(@http_client.HttpUrl::parse(text)) catch {
    @http_client.InvalidUrl(_) => return "invalid-url"
    @http_client.UnsupportedScheme(_) => return "scheme"
    _ => return "other"
  }
  "no-error"
}

///|
test "url: from_collection uses raw when present" {
  let json : Json = {
    "info": { "name": "u" },
    "item": [
      { "name": "r", "request": { "url": "http://api.example.com/v1/users" } },
    ],
  }
  let u = @collection.parse_collection(json).request_items()[0].request.unwrap().url
  let h = @http_client.HttpUrl::from_collection(u)
  assert_eq(h.host, "api.example.com")
  assert_eq(h.path, "/v1/users")
}

///|
test "url: from_collection rebuilds an url that has no raw" {
  let json : Json = {
    "info": { "name": "u" },
    "item": [
      {
        "name": "r",
        "request": {
          "url": {
            "protocol": "http",
            "host": ["api", "example", "com"],
            "port": "8080",
            "path": ["v1", "users"],
            "query": [{ "key": "q", "value": "1" }],
          },
        },
      },
    ],
  }
  let u = @collection.parse_collection(json).request_items()[0].request.unwrap().url
  let h = @http_client.HttpUrl::from_collection(u)
  assert_eq(h.host, "api.example.com")
  assert_eq(h.port, 8080)
  assert_eq(h.request_target(), "/v1/users?q=1")
}

///|
test "url: 端口边界（0 / 65536 / 负数 / 非数字 / 超长）" {
  assert_eq(url_err_of("http://example.com:0/"), "invalid-url")
  assert_eq(url_err_of("http://example.com:65536/"), "invalid-url")
  assert_eq(url_err_of("http://example.com:-1/"), "invalid-url")
  assert_eq(url_err_of("http://example.com:abc/"), "invalid-url")
  assert_eq(url_err_of("http://example.com:99999999999999/"), "invalid-url")
  // 边界值本身合法
  let top = @http_client.HttpUrl::parse("http://example.com:65535/")
  assert_eq(top.port, 65535)
  assert_eq(top.host_header(), "example.com:65535")
  let one = @http_client.HttpUrl::parse("http://example.com:1/")
  assert_eq(one.port, 1)
}

///|
test "url: IPv6 未闭合 / 多余字符报 InvalidUrl" {
  assert_eq(url_err_of("http://[::1:8080/"), "invalid-url")
  assert_eq(url_err_of("http://[::1]x:8080/"), "invalid-url")
  // 正常的 IPv6 带端口
  let ok = @http_client.HttpUrl::parse("http://[::1]:8080/p")
  assert_eq(ok.host, "::1")
  assert_eq(ok.port, 8080)
  assert_eq(ok.host_header(), "[::1]:8080")
}

///|
test "url: 超长 host 不 panic，照常解析出来" {
  let host = "a".repeat(300) + ".example.com"
  let u = @http_client.HttpUrl::parse("http://" + host + "/p")
  assert_eq(u.host, host)
  assert_eq(u.path, "/p")
}

///|
test "url: 没有 host（只有 scheme / 只有端口 / 空 authority）报 InvalidUrl" {
  assert_eq(url_err_of("http://:8080/p"), "invalid-url")
  assert_eq(url_err_of("http://"), "invalid-url")
  assert_eq(url_err_of("http:///p"), "invalid-url")
}

///|
test "url: 非 http(s) scheme 报 UnsupportedScheme" {
  assert_eq(url_err_of("file:///etc/passwd"), "scheme")
  assert_eq(url_err_of("FTP://x/"), "scheme")
}

///|
test "url: ws / wss 也算合法 scheme（默认端口 80 / 443，is_ws 判定）" {
  let ws = @http_client.HttpUrl::parse("ws://example.com/socket")
  assert_eq(ws.scheme, "ws")
  assert_eq(ws.port, 80)
  assert_true(ws.is_ws())
  assert_false(ws.is_tls())
  let wss = @http_client.HttpUrl::parse("wss://example.com:8443/socket")
  assert_eq(wss.scheme, "wss")
  assert_eq(wss.port, 8443)
  assert_true(wss.is_ws())
  assert_true(wss.is_tls())
  assert_eq(wss.to_string(), "wss://example.com:8443/socket")
}

///|
test "url: resolve 非 http scheme 的 Location 报 UnsupportedScheme" {
  let base = @http_client.HttpUrl::parse("http://a.com/x")
  let code = try {
    ignore(base.resolve("file:///etc/passwd"))
    "no-error"
  } catch {
    @http_client.UnsupportedScheme(_) => "scheme"
    _ => "other"
  }
  assert_eq(code, "scheme")
}

///|
async test "url: ws 地址不能走普通 send / open_stream（报 UnsupportedScheme）" {
  let ws = @http_client.HttpUrl::parse("ws://127.0.0.1:1/x")
  let sent = try {
    ignore(@http_client.send(@http_client.HttpRequest::new("GET", ws)))
    "no-error"
  } catch {
    @http_client.UnsupportedScheme(scheme) => scheme
    _ => "other"
  }
  assert_eq(sent, "ws")
  let opened = try {
    ignore(@http_client.open_stream(@http_client.HttpRequest::new("GET", ws)))
    "no-error"
  } catch {
    @http_client.UnsupportedScheme(scheme) => scheme
    _ => "other"
  }
  assert_eq(opened, "ws")
}

///|
test "url: host 含空格或控制字符、URL 含换行、端口带正号报 InvalidUrl" {
  assert_eq(url_err_of("http://example.com\r\nEvil: 1/x"), "invalid-url")
  assert_eq(url_err_of("http://bad host.com/x"), "invalid-url")
  assert_eq(url_err_of("http://example.com/x\nEvil: 1"), "invalid-url")
  assert_eq(url_err_of("http://example.com:+80/x"), "invalid-url")
}

///|
/// 模糊测试发现：`to_string` 后再 parse 会把路径里的 `%XX` 二次编码（`%20`→`%2520`）。
/// 合法 `%XX` 原样保留，落单 `%` 仍按 `%25` 编码，保证 round-trip 幂等。
test "url: 路径里的合法 %XX 不二次编码，to_string/parse 幂等" {
  let u = @http_client.HttpUrl::parse("https://h/p/a b/%20/%E4%B8%AD/%zz")
  assert_eq(u.path, "/p/a%20b/%20/%E4%B8%AD/%25zz")
  assert_eq(u.request_target(), "/p/a%20b/%20/%E4%B8%AD/%25zz")
  let again = @http_client.HttpUrl::parse(u.to_string())
  assert_eq(again.to_string(), u.to_string())
  assert_eq(again.request_target(), u.request_target())
}
