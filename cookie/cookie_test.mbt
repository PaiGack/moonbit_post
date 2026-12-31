///|
fn test_url(
  scheme~ : String = "https",
  host~ : String = "example.com",
  path~ : String = "/app/page",
) -> @cookie.CookieUrl {
  @cookie.CookieUrl::new(scheme, host, path)
}

///|
test "cookie: 基本 Set-Cookie 解析与属性" {
  let now = 1_000_000_000L
  let cookie = @cookie.parse_set_cookie(
    "sid=abc123; Path=/app; Max-Age=60; Secure; HttpOnly; SameSite=Lax",
    test_url(),
    now,
  ).unwrap()
  assert_eq(cookie.name, "sid")
  assert_eq(cookie.value, "abc123")
  assert_eq(cookie.domain, "example.com")
  assert_true(cookie.host_only)
  assert_eq(cookie.path, "/app")
  assert_eq(cookie.expires_at, Some(now + 60_000L))
  assert_true(cookie.secure)
  assert_true(cookie.http_only)
  assert_eq(cookie.same_site, Some("Lax"))
  assert_eq(cookie.created_at, now)
}

///|
test "cookie: 默认 Path 与引号值、未知属性忽略" {
  let now = 1000L
  let cookie = @cookie.parse_set_cookie(
    "token=\"quoted value\"; Unknown=1",
    test_url(path="/a/b/c"),
    now,
  ).unwrap()
  assert_eq(cookie.value, "quoted value")
  assert_eq(cookie.path, "/a/b")
  assert_eq(cookie.expires_at, None)
  let root = @cookie.parse_set_cookie("x=1", test_url(path="/only"), now).unwrap()
  assert_eq(root.path, "/")
}

///|
test "cookie: Domain 匹配（标签边界、host-only、IP 精确）" {
  let now = 1000L
  let sub = @cookie.parse_set_cookie(
    "a=1; Domain=.example.com; Path=/",
    test_url(host="api.example.com", path="/x"),
    now,
  ).unwrap()
  assert_eq(sub.domain, "example.com")
  assert_false(sub.host_only)
  assert_eq(
    @cookie.parse_set_cookie(
      "a=1; Domain=example.com",
      test_url(host="evil-example.com", path="/"),
      now,
    ),
    None,
  )
  assert_eq(
    @cookie.parse_set_cookie(
      "a=1; Domain=com",
      test_url(host="example.com", path="/"),
      now,
    ),
    None,
  )
  assert_eq(
    @cookie.parse_set_cookie(
      "a=1; Domain=0.0.1",
      test_url(host="127.0.0.1", path="/"),
      now,
    ),
    None,
  )
  let ip = @cookie.parse_set_cookie(
    "a=1; Domain=127.0.0.1",
    test_url(host="127.0.0.1", path="/"),
    now,
  ).unwrap()
  assert_eq(ip.domain, "127.0.0.1")
  let jar = @cookie.CookieJar::new()
  let host_only = @cookie.parse_set_cookie(
    "h=1; Path=/",
    test_url(host="example.com", path="/"),
    now,
  ).unwrap()
  assert_true(jar.store(host_only, now))
  assert_true(
    jar.header_value(test_url(host="sub.example.com", path="/"), now) is None,
  )
  assert_eq(
    jar.header_value(test_url(host="example.com", path="/"), now),
    Some("h=1"),
  )
}

///|
test "cookie: Path 匹配与长路径优先、创建时间排序" {
  let now = 100L
  let jar = @cookie.CookieJar::new()
  let a = @cookie.Cookie::new("a", "1", "example.com", "/", created_at=20L)
  let b = @cookie.Cookie::new("b", "2", "example.com", "/api", created_at=10L)
  assert_true(jar.store(a, now))
  assert_true(jar.store(b, now))
  assert_eq(
    jar.header_value(test_url(path="/api/users"), now),
    Some("b=2; a=1"),
  )
  assert_eq(jar.header_value(test_url(path="/apix"), now), Some("a=1"))
  let c = @cookie.Cookie::new("c", "3", "example.com", "/", created_at=10L)
  assert_true(jar.store(c, now))
  assert_eq(
    jar.header_value(test_url(path="/api/users"), now),
    Some("b=2; c=3; a=1"),
  )
}

///|
test "cookie: Secure 仅 https/wss；Max-Age 优先 Expires；删除与非法 Max-Age 回退" {
  let now = 10_000L
  let jar = @cookie.CookieJar::new()
  let s = @cookie.parse_set_cookie(
    "s=1; Secure; Path=/",
    test_url(scheme="https", path="/"),
    now,
  ).unwrap()
  assert_true(jar.store(s, now))
  assert_eq(jar.header_value(test_url(scheme="http", path="/"), now), None)
  assert_eq(
    jar.header_value(test_url(scheme="https", path="/"), now),
    Some("s=1"),
  )
  assert_eq(
    jar.header_value(test_url(scheme="wss", path="/"), now),
    Some("s=1"),
  )
  let both = @cookie.parse_set_cookie(
    "m=1; Max-Age=10; Expires=Wed, 21 Oct 2015 07:28:00 GMT",
    test_url(),
    now,
  ).unwrap()
  assert_eq(both.expires_at, Some(now + 10_000L))
  assert_eq(
    @cookie.parse_expires_ms("Wed, 21 Oct 2015 07:28:00 GMT"),
    Some(1445412480000L),
  )
  let fallback = @cookie.parse_set_cookie(
    "f=1; Max-Age=bogus; Expires=Wed, 21 Oct 2015 07:28:00 GMT",
    test_url(),
    now,
  ).unwrap()
  assert_eq(fallback.expires_at, Some(1445412480000L))
  assert_true(jar.store(both, now))
  let del = @cookie.parse_set_cookie("m=0; Max-Age=0", test_url(), now).unwrap()
  assert_false(jar.store(del, now))
  assert_false(jar.cookies().any(fn(c) { c.name == "m" }))
}

///|
test "cookie: 非法名字/值/引号/控制字符被拒绝" {
  let now = 1000L
  let url = test_url()
  assert_eq(@cookie.parse_set_cookie("bad name=1", url, now), None)
  assert_eq(@cookie.parse_set_cookie("a=x\u{0}y", url, now), None)
  assert_eq(@cookie.parse_set_cookie("a=\"unterminated", url, now), None)
  let cookie = @cookie.parse_set_cookie("k=v; w", url, now).unwrap()
  assert_eq(cookie.value, "v")
  let no_eq = @cookie.parse_set_cookie("noequal", url, now)
  assert_eq(no_eq, None)
}

///|
test "cookie: 限额（单域 50 条淘汰最旧、单条 4KB、请求头 8KB）" {
  let now = 1000L
  let jar = @cookie.CookieJar::new()
  for i = 0; i < 55; i = i + 1 {
    let cookie = @cookie.Cookie::new(
      "c\{i}",
      "v",
      "example.com",
      "/",
      created_at=now + i.to_int64(),
    )
    assert_true(jar.store(cookie, now))
  }
  assert_eq(jar.length(), 50)
  assert_false(jar.cookies().any(fn(c) { c.name == "c0" }))
  assert_true(jar.cookies().any(fn(c) { c.name == "c54" }))
  let big = @cookie.Cookie::new(
    "big",
    "x".repeat(5000),
    "example.com",
    "/",
    created_at=now,
  )
  assert_false(jar.store(big, now))
  let jar2 = @cookie.CookieJar::new()
  for i = 0; i < 4; i = i + 1 {
    let cookie = @cookie.Cookie::new(
      "k\{i}",
      "x".repeat(3000),
      "example.com",
      "/",
      created_at=now + i.to_int64(),
    )
    assert_true(jar2.store(cookie, now))
  }
  let header = jar2.header_value(test_url(path="/"), now).unwrap()
  assert_true(header.length() <= @cookie.max_cookie_header_bytes)
  assert_true(header.contains("k0="))
}

///|
test "cookie: existing 替换继承 created_at 与过期清理" {
  let now = 1000L
  let jar = @cookie.CookieJar::new()
  let first = @cookie.Cookie::new("k", "1", "example.com", "/", created_at=100L)
  assert_true(jar.store(first, now))
  let second = @cookie.Cookie::new(
    "k",
    "2",
    "example.com",
    "/",
    created_at=900L,
  )
  assert_true(jar.store(second, now))
  let kept = jar.cookies()
  assert_eq(kept.length(), 1)
  assert_eq(kept[0].value, "2")
  assert_eq(kept[0].created_at, 100L)
  let expiring = @cookie.Cookie::new(
    "old",
    "1",
    "example.com",
    "/",
    expires_at=Some(2000L),
    created_at=now,
  )
  assert_true(jar.store(expiring, now))
  assert_eq(jar.prune_expired(3000L), 1)
  assert_eq(jar.length(), 1)
}

///|
test "cookie: JSON 往返与容错" {
  let now = 1234567890000L
  let jar = @cookie.CookieJar::new()
  let c1 = @cookie.Cookie::new(
    "sid",
    "abc",
    "example.com",
    "/",
    expires_at=Some(now + 1000L),
    secure=true,
    http_only=true,
    same_site=Some("Lax"),
    host_only=false,
    created_at=now,
  )
  let c2 = @cookie.Cookie::new(
    "sess",
    "xyz",
    "127.0.0.1",
    "/api",
    host_only=true,
    created_at=now + 1L,
  )
  assert_true(jar.store(c1, now))
  assert_true(jar.store(c2, now))
  jar.set_extra_header(Some("seed=1"))
  let json = @cookie.cookie_jar_to_json(jar)
  let (loaded, warnings) = @cookie.cookie_jar_from_json(json)
  assert_eq(warnings.length(), 0)
  assert_eq(loaded.length(), 2)
  let entries = loaded.cookies()
  let sid = entries[1]
  assert_eq(sid.name, "sid")
  assert_eq(sid.same_site, Some("Lax"))
  assert_eq(sid.host_only, false)
  assert_eq(entries[0].name, "sess")
  assert_eq(entries[0].expires_at, None)
  assert_eq(loaded.get_extra_header(), None)
  let (partial, partial_warnings) = @cookie.cookie_jar_from_json({
    "cookies": [
      { "name": "ok", "value": "1", "domain": "example.com", "path": "/" },
      { "name": "", "value": "bad", "domain": "example.com" },
      {
        "name": "x",
        "value": "1",
        "domain": "example.com",
        "expires_at": "bad",
      },
    ],
  })
  assert_eq(partial.length(), 1)
  assert_true(partial_warnings.length() >= 2)
}

///|
test "cookie: Netscape cookies.txt 往返与 HttpOnly" {
  let now = 5000L
  let text = "# Netscape HTTP Cookie File\n# comment\n.example.com\tTRUE\t/\tTRUE\t2000000000\tsid\tabc\n#HttpOnly_127.0.0.1\tFALSE\t/api\tFALSE\t0\tsess\txyz\nmalformed line\n"
  let (cookies, warnings) = @cookie.cookies_from_netscape(text, now)
  assert_eq(cookies.length(), 2)
  assert_eq(warnings.length(), 1)
  assert_eq(cookies[0].domain, "example.com")
  assert_false(cookies[0].host_only)
  assert_true(cookies[0].secure)
  assert_eq(cookies[0].expires_at, Some(2000000000000L))
  assert_eq(cookies[1].name, "sess")
  assert_true(cookies[1].http_only)
  assert_true(cookies[1].host_only)
  assert_eq(cookies[1].expires_at, None)
  let emitted = @cookie.cookies_to_netscape(cookies)
  let (back, back_warnings) = @cookie.cookies_from_netscape(emitted, now)
  assert_eq(back_warnings.length(), 0)
  assert_eq(back.length(), 2)
  assert_true(emitted.contains("#HttpOnly_127.0.0.1"))
  assert_eq(back[0].name, "sid")
  assert_eq(back[0].value, "abc")
}

///|
test "cookie: CLI extra header 与请求头合并" {
  let now = 1000L
  let jar = @cookie.CookieJar::new()
  jar.set_extra_header(Some("seed=one"))
  let cookie = @cookie.Cookie::new("a", "1", "example.com", "/", created_at=now)
  assert_true(jar.store(cookie, now))
  assert_eq(jar.header_value(test_url(path="/"), now), Some("seed=one; a=1"))
  jar.clear()
  assert_eq(jar.header_value(test_url(path="/"), now), None)
}

///|
test "cookie: 单值与多值 Cookie 头、同名不同 path 与含等号值" {
  let now = 1000L
  let empty = @cookie.CookieJar::new()
  assert_eq(empty.header_value(test_url(path="/"), now), None)
  // 单条 Cookie -> 单值 Cookie 头
  let single = @cookie.CookieJar::new()
  assert_true(
    single.store(
      @cookie.Cookie::new("sid", "abc", "example.com", "/", created_at=1L),
      now,
    ),
  )
  assert_eq(single.header_value(test_url(path="/"), now), Some("sid=abc"))
  // 多条 Cookie -> `; ` 连接的多值头；同名不同 path 两条都发，长 path 优先
  let jar = @cookie.CookieJar::new()
  assert_true(
    jar.store(
      @cookie.Cookie::new("id", "root", "example.com", "/", created_at=1L),
      now,
    ),
  )
  assert_true(
    jar.store(
      @cookie.Cookie::new("id", "api", "example.com", "/api", created_at=2L),
      now,
    ),
  )
  assert_true(
    jar.store(
      @cookie.Cookie::new("b", "2", "example.com", "/", created_at=3L),
      now,
    ),
  )
  assert_eq(
    jar.header_value(test_url(path="/api/users"), now),
    Some("id=api; id=root; b=2"),
  )
  assert_eq(
    jar.header_value(test_url(path="/other"), now),
    Some("id=root; b=2"),
  )
  // 值里含 = 保留完整；单条 Set-Cookie 的 Expires 逗号不拆分
  let parsed = @cookie.parse_set_cookie(
    "token=a=b; Expires=Wed, 21 Oct 2015 07:28:00 GMT; Path=/",
    test_url(path="/"),
    now,
  ).unwrap()
  assert_eq(parsed.name, "token")
  assert_eq(parsed.value, "a=b")
  assert_eq(parsed.expires_at, Some(1445412480000L))
  assert_true(jar.store(parsed, now))
  assert_eq(
    jar.header_value(test_url(path="/"), now),
    Some("id=root; b=2; token=a=b"),
  )
  // extra header 也支持单条/多对值
  let extra = @cookie.CookieJar::new()
  extra.set_extra_header(Some("seed=1; seed2=2"))
  assert_true(
    extra.store(
      @cookie.Cookie::new("a", "1", "example.com", "/", created_at=1L),
      now,
    ),
  )
  assert_eq(
    extra.header_value(test_url(path="/"), now),
    Some("seed=1; seed2=2; a=1"),
  )
}

///|
test "cookie: SameSite 白名单校验、计入 4KB 上限且 header_value 跳过超长条目继续拼接" {
  let now = 1000L
  let url = test_url()
  let bad_ss = @cookie.parse_set_cookie(
    "sid=1; SameSite=" + "x".repeat(5000),
    url,
    now,
  ).unwrap()
  assert_eq(bad_ss.same_site, None)
  let unknown_ss = @cookie.parse_set_cookie(
    "sid=1; SameSite=Bogus",
    url,
    now,
  ).unwrap()
  assert_eq(unknown_ss.same_site, None)
  let lax_ss = @cookie.parse_set_cookie("sid=1; SameSite=lax", url, now).unwrap()
  assert_eq(lax_ss.same_site, Some("Lax"))
  // JSON 入口同样白名单过滤
  let (loaded, _) = @cookie.cookie_jar_from_json({
    "cookies": [
      {
        "name": "a",
        "value": "1",
        "domain": "example.com",
        "path": "/",
        "same_site": "strict",
      },
      {
        "name": "b",
        "value": "2",
        "domain": "example.com",
        "path": "/",
        "same_site": "x".repeat(5000),
      },
    ],
  })
  let entries = loaded.cookies()
  assert_eq(entries[0].same_site, Some("Strict"))
  assert_eq(entries[1].same_site, None)
  // 直接构造超长 same_site 也会被 CookieJar::store 拒绝
  let jar = @cookie.CookieJar::new()
  let huge_ss = @cookie.Cookie::new(
    "h",
    "1",
    "example.com",
    "/",
    same_site=Some("x".repeat(5000)),
    created_at=now,
  )
  assert_false(jar.store(huge_ss, now))
  // header_value 跳过放不下的高优先级条目，继续拼接后面较小的 Cookie
  let jar2 = @cookie.CookieJar::new()
  assert_true(
    jar2.store(
      @cookie.Cookie::new(
        "c1",
        "a".repeat(3000),
        "example.com",
        "/api/v1",
        created_at=1L,
      ),
      now,
    ),
  )
  assert_true(
    jar2.store(
      @cookie.Cookie::new(
        "c2",
        "b".repeat(3000),
        "example.com",
        "/api/v1",
        created_at=2L,
      ),
      now,
    ),
  )
  assert_true(
    jar2.store(
      @cookie.Cookie::new(
        "c3",
        "c".repeat(3000),
        "example.com",
        "/api",
        created_at=3L,
      ),
      now,
    ),
  )
  assert_true(
    jar2.store(
      @cookie.Cookie::new("tiny", "ok", "example.com", "/", created_at=4L),
      now,
    ),
  )
  let header = jar2.header_value(test_url(path="/api/v1/x"), now).unwrap()
  assert_true(header.contains("c1="))
  assert_true(header.contains("c2="))
  assert_false(header.contains("c3="))
  assert_true(header.contains("tiny=ok"))
  assert_true(header.length() <= @cookie.max_cookie_header_bytes)
}
