///|
fn facts_of(body : String) -> @collection.ResponseFacts {
  @collection.ResponseFacts::new(
    200,
    [("Content-Type", "application/json"), ("X-Trace-Id", "t-1")],
    body,
    42L,
  )
}

///|
test "script: 声明式断言解析" {
  let parsed = @collection.parse_script([
    "status == 200", "header Content-Type exists", "header Content-Type contains application/json",
    "header X-Trace-Id == t-1", "json_path $.token exists", "json_path $.user.id == 42",
    "json_path $.tags contains vip", "response_time < 500",
  ])
  assert_eq(parsed.warnings, [])
  assert_eq(parsed.assertions.length(), 8)
  assert_eq(parsed.assertions[0].target, Status)
  assert_eq(parsed.assertions[0].op, Equal)
  assert_eq(parsed.assertions[0].value, Some("200"))
  assert_eq(parsed.assertions[1].target, Header("Content-Type"))
  assert_eq(parsed.assertions[1].op, Exists)
  assert_eq(parsed.assertions[3].target, Header("X-Trace-Id"))
  assert_eq(parsed.assertions[4].target, JsonPath("$.token"))
  assert_eq(parsed.assertions[7].target, ResponseTime)
  assert_eq(parsed.assertions[7].op, LessThan)
}

///|
test "script: 求值通过" {
  let facts = facts_of(
    "{\"token\":\"abc\",\"user\":{\"id\":42},\"tags\":[\"vip\",\"new\"]}",
  )
  let parsed = @collection.parse_script([
    "status == 200", "header Content-Type contains application/json", "header content-type == application/json",
    "json_path $.token == \"abc\"", "json_path $.user.id == 42", "json_path $.tags contains vip",
    "response_time < 500",
  ])
  for a in parsed.assertions {
    assert_eq(a.evaluate(facts), Pass)
  }
}

///|
test "script: 求值失败并给出原因" {
  let facts = facts_of("{\"token\":\"abc\"}")
  let parsed = @collection.parse_script([
    "status == 201", "header X-Missing exists", "json_path $.token == \"zzz\"", "json_path $.nope exists",
    "response_time < 1",
  ])
  let reasons = parsed.assertions.map(fn(a) {
    match a.evaluate(facts) {
      Pass => "PASS"
      Fail(msg) => msg
    }
  })
  assert_true(reasons[0].contains("expected 201, got 200"))
  assert_true(reasons[1].contains("missing"))
  assert_true(reasons[2].contains("expected \"zzz\""))
  assert_true(reasons[3].contains("not found"))
  assert_true(reasons[4].contains("response_time"))
}

///|
test "script: body 不是 JSON 时 json_path 断言失败而不是崩" {
  let facts = facts_of("not json")
  let parsed = @collection.parse_script(["json_path $.token exists"])
  match parsed.assertions[0].evaluate(facts) {
    Pass => fail("should fail")
    Fail(msg) => {
      assert_true(msg.contains("not JSON"))
      assert_false(msg.contains("truncated"))
    }
  }
}

///|
test "script: 响应体截断时 json_path 失败文案点明 max_body_bytes" {
  let facts = @collection.ResponseFacts::new(
    200,
    [],
    "{\"token\":\"abc",
    42L,
    body_truncated=true,
  )
  let parsed = @collection.parse_script(["json_path $.token exists"])
  match parsed.assertions[0].evaluate(facts) {
    Pass => fail("should fail")
    Fail(msg) =>
      assert_eq(
        msg, "json_path $.token: response body is not JSON (truncated at max_body_bytes)",
      )
  }
}

///|
test "script: pm.* 糖翻成断言" {
  let parsed = @collection.parse_script([
    "pm.test('status 200', function () { pm.response.to.have.status(200); });", "pm.response.to.have.header(\"X-Trace-Id\");",
    "pm.expect(pm.response.responseTime).to.be.below(500);", "pm.expect(pm.response.json().user.id).to.eql(42);",
    "pm.collectionVariables.set('token', pm.response.json().token);", "console.log('hi');",
  ])
  assert_eq(parsed.warnings, [])
  assert_eq(parsed.assertions.length(), 4)
  assert_eq(parsed.assertions[0].target, Status)
  assert_eq(parsed.assertions[0].value, Some("200"))
  assert_eq(parsed.assertions[1].target, Header("X-Trace-Id"))
  assert_eq(parsed.assertions[2].target, ResponseTime)
  assert_eq(parsed.assertions[3].target, JsonPath("$.user.id"))
  let facts = facts_of("{\"user\":{\"id\":42}}")
  for a in parsed.assertions {
    assert_eq(a.evaluate(facts), Pass)
  }
}

///|
test "script: 认不出的行给 warning 不崩" {
  let parsed = @collection.parse_script([
    "pm.sendRequest('http://x', function () {});", "status <= 404", "", "// 注释",
  ])
  assert_eq(parsed.assertions.length(), 0)
  assert_eq(parsed.warnings.length(), 2)
  assert_true(parsed.warnings[0].contains("unsupported"))
}

///|
test "script: json_path 支持数组下标与引号键" {
  let root = @json.parse("{\"items\":[{\"id\":1},{\"id\":2}],\"a b\":\"sp\"}") catch {
    _ => abort("bad json")
  }
  assert_eq(
    @collection.json_path(root, "$.items[1].id").map(fn(j) { j.stringify() }),
    Some("2"),
  )
  assert_eq(
    @collection.json_path(root, "$['a b']").map(fn(j) { j.stringify() }),
    Some("\"sp\""),
  )
  assert_eq(
    @collection.json_path(root, "$.items[9]").map(fn(j) { j.stringify() }),
    None,
  )
}

///|
test "script: 从 item.extra 取 test 脚本行" {
  let json = @json.parse(
    "{\n  \"info\": { \"name\": \"s\" },\n  \"item\": [\n    { \"name\": \"r\", \"event\": [\n      { \"listen\": \"test\", \"script\": { \"exec\": [\"status == 200\"] } },\n      { \"listen\": \"prerequest\", \"script\": { \"exec\": [\"status == 999\"] } }\n    ], \"request\": \"http://x/\" }\n  ]\n}",
  ) catch {
    _ => abort("bad json")
  }
  let c = @collection.parse_collection(json) catch { _ => abort("bad") }
  let lines = @collection.test_script_lines(c.request_items()[0].extra)
  assert_eq(lines, ["status == 200"])
}

///|
/// `Item::with_test_script`：工作区原生请求的 `assertions`（纯行列表）还原成
/// `listen: test` 的脚本，`test_script_lines` 取得到；空行列表不加 `event`。
test "script: with_test_script 还原成 event[listen=test]" {
  let request = @collection.Request::new(
    "GET",
    @collection.Url::make("http://x/"),
  )
  let item = @collection.Item::new("r", Some(request)).with_test_script([
    "status == 200", "json_path $.token exists",
  ])
  assert_eq(@collection.test_script_lines(item.extra), [
    "status == 200", "json_path $.token exists",
  ])
  let bare = @collection.Item::new("r", Some(request)).with_test_script([])
  assert_true(bare.extra.get("event") is None)
}

///|
test "script: 多行 pm.test 与 pm.response.code/text 断言" {
  let parsed = @collection.parse_script([
    "pm.test(\"status 200\", function () {", "  pm.expect(pm.response.code).to.equal(200);",
    "});", "pm.test(\"body\", function () {", "  pm.expect(pm.response.text()).to.include(\"token\");",
    "});",
  ])
  assert_eq(parsed.warnings, [])
  assert_eq(parsed.assertions.length(), 2)
  assert_eq(parsed.assertions[0].target, Status)
  assert_eq(parsed.assertions[0].op, Equal)
  assert_eq(parsed.assertions[0].value, Some("200"))
  assert_eq(parsed.assertions[1].target, BodyText)
  assert_eq(parsed.assertions[1].op, Contains)
  assert_eq(parsed.assertions[1].value, Some("token"))
  let facts = facts_of("{\"token\":\"abc\"}")
  for a in parsed.assertions {
    assert_eq(a.evaluate(facts), Pass)
  }
  let failed = @collection.ResponseFacts::new(401, [], "unauthorized", 12L)
  assert_true(parsed.assertions[0].evaluate(failed) is Fail(_))
  assert_true(parsed.assertions[1].evaluate(failed) is Fail(_))
}

///|
test "script: body 声明式与 pm.response.text/body/headers.get" {
  let parsed = @collection.parse_script([
    "body contains \"abc\"", "body == \"abc\"", "pm.expect(pm.response.text()).to.eql(\"abc\")",
    "pm.response.to.have.body(\"abc\")", "pm.expect(pm.response.headers.get(\"X-Test\")).to.include(\"json\")",
  ])
  assert_eq(parsed.warnings, [])
  assert_eq(parsed.assertions.length(), 5)
  let facts = @collection.ResponseFacts::new(
    200,
    [("X-Test", "application/json")],
    "abc",
    1L,
  )
  for a in parsed.assertions {
    assert_eq(a.evaluate(facts), Pass)
  }
}

///|
test "script: > 比较支持 json_path" {
  let facts = facts_of("{\"raw_size\":3}")
  let parsed = @collection.parse_script([
    "json_path $.raw_size > 0", "json_path $.raw_size > 5",
  ])
  assert_eq(parsed.warnings, [])
  assert_eq(parsed.assertions.length(), 2)
  assert_eq(parsed.assertions[0].evaluate(facts), Pass)
  assert_true(parsed.assertions[1].evaluate(facts) is Fail(_))
}
