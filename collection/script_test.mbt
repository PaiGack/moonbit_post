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
  assert_eq(parsed.assertions[0].target, @collection.Status)
  assert_eq(parsed.assertions[0].op, @collection.Equal)
  assert_eq(parsed.assertions[0].value, Some("200"))
  assert_eq(parsed.assertions[1].target, @collection.Header("Content-Type"))
  assert_eq(parsed.assertions[1].op, @collection.Exists)
  assert_eq(parsed.assertions[3].target, @collection.Header("X-Trace-Id"))
  assert_eq(parsed.assertions[4].target, @collection.JsonPath("$.token"))
  assert_eq(parsed.assertions[7].target, @collection.ResponseTime)
  assert_eq(parsed.assertions[7].op, @collection.LessThan)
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
    assert_eq(a.evaluate(facts), @collection.Pass)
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
      @collection.Pass => "PASS"
      @collection.Fail(msg) => msg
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
    @collection.Pass => fail("should fail")
    @collection.Fail(msg) => assert_true(msg.contains("not JSON"))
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
  assert_eq(parsed.assertions[0].target, @collection.Status)
  assert_eq(parsed.assertions[0].value, Some("200"))
  assert_eq(parsed.assertions[1].target, @collection.Header("X-Trace-Id"))
  assert_eq(parsed.assertions[2].target, @collection.ResponseTime)
  assert_eq(parsed.assertions[3].target, @collection.JsonPath("$.user.id"))
  let facts = facts_of("{\"user\":{\"id\":42}}")
  for a in parsed.assertions {
    assert_eq(a.evaluate(facts), @collection.Pass)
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
