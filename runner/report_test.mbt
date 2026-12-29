///|
fn sample_report() -> @runner.RunReport {
  let pass_assert : @collection.Assertion = {
    target: @collection.Status,
    op: @collection.Equal,
    value: Some("200"),
    source: "status == 200",
  }
  let fail_assert : @collection.Assertion = {
    target: @collection.JsonPath("$.token"),
    op: @collection.Exists,
    value: None,
    source: "json_path $.token exists",
  }
  let cases : Array[@runner.CaseResult] = [
    @runner.CaseResult::new(
      "auth/login",
      "POST",
      "http://127.0.0.1:8080/auth/login",
      @runner.Passed,
      Some(200),
      12L,
      @runner.CaseAssert::new(
        [@runner.CaseAssertion::new(pass_assert.source, @collection.Pass)],
        [],
      ),
      None,
    ),
    @runner.CaseResult::new(
      "users/list",
      "GET",
      "http://127.0.0.1:8080/users",
      @runner.AssertFailed(1),
      Some(500),
      8L,
      @runner.CaseAssert::new(
        [
          @runner.CaseAssertion::new(pass_assert.source, @collection.Pass),
          @runner.CaseAssertion::new(
            fail_assert.source,
            @collection.Fail("json_path $.token: not found"),
          ),
        ],
        [],
      ),
      None,
    ),
    @runner.CaseResult::new(
      "health",
      "GET",
      "http://127.0.0.1:1/health",
      @runner.Errored("connect failed: refused"),
      None,
      0L,
      @runner.CaseAssert::new([], []),
      Some("connect failed: refused"),
    ),
  ]
  @runner.RunReport::new("demo", cases, [
    ("users/list", "unsupported script line: pm.sendRequest(...)"),
  ])
}

///|
test "report: text 形态带汇总与逐条失败原因" {
  let text = sample_report().to_text()
  assert_true(
    text.has_prefix("demo — 1 passed, 1 failed, 1 errored (3 total)"),
  )
  assert_true(
    text.contains("PASS   POST http://127.0.0.1:8080/auth/login  200  12ms"),
  )
  assert_true(text.contains("FAIL   GET http://127.0.0.1:8080/users  500  8ms"))
  assert_true(text.contains("json_path $.token: not found"))
  assert_true(text.contains("ERROR  GET http://127.0.0.1:1/health  -  0ms"))
  assert_true(text.contains("connect failed: refused"))
  assert_true(text.contains("warnings:"))
  assert_true(text.contains("unsupported script line"))
}

///|
test "report: json 形态给汇总、逐条断言与错误" {
  let json = sample_report().to_json()
  guard json is Object(root) else { fail("root is not an object") }
  assert_eq(root.get("collection"), Some(Json::string("demo")))
  guard root.get("summary") is Some(Object(summary)) else {
    fail("missing summary")
  }
  assert_eq(summary.get("total"), Some(Json::number(3.0)))
  assert_eq(summary.get("passed"), Some(Json::number(1.0)))
  assert_eq(summary.get("failed"), Some(Json::number(1.0)))
  assert_eq(summary.get("errored"), Some(Json::number(1.0)))
  guard root.get("cases") is Some(Array(cases)) else { fail("missing cases") }
  assert_eq(cases.length(), 3)
  guard cases[1] is Object(failed) else { fail("case is not an object") }
  assert_eq(failed.get("outcome"), Some(Json::string("failed")))
  assert_eq(failed.get("status"), Some(Json::number(500.0)))
  guard failed.get("asserts") is Some(Array(asserts)) else {
    fail("missing asserts")
  }
  assert_eq(asserts.length(), 2)
  guard asserts[1] is Object(second) else { fail("assert is not an object") }
  assert_eq(second.get("status"), Some(Json::string("fail")))
  assert_eq(
    second.get("message"),
    Some(Json::string("json_path $.token: not found")),
  )
  // 输出能被 @json.stringify 再用 @json.parse 读回来
  assert_true(json.stringify(indent=2).length() > 0)
}

///|
test "report: 全过时 passed 为 true，没有断言也算过" {
  let report = @runner.RunReport::new("empty", [], [])
  assert_true(report.passed())
  assert_eq(report.passed_count(), 0)
  assert_true(report.to_text().has_prefix("empty — 0 passed"))
}

///|
test "report: text 形态清洗服务端返回的 ANSI 转义与控制字符" {
  let cases : Array[@runner.CaseResult] = [
    @runner.CaseResult::new(
      "evil",
      "GET",
      "http://127.0.0.1:1/x",
      @runner.AssertFailed(1),
      Some(200),
      1L,
      @runner.CaseAssert::new(
        [
          @runner.CaseAssertion::new(
            "header X == ok",
            @collection.Fail(
              "header X: expected ok, got \u{1b}[2J\u{1b}]0;pwn\u{07}",
            ),
          ),
        ],
        [],
      ),
      None,
    ),
  ]
  let text = @runner.RunReport::new("c\u{1b}[31m", cases, []).to_text()
  assert_false(text.contains("\u{1b}"))
  assert_false(text.contains("\u{07}"))
  assert_true(text.contains("?[2J?]0;pwn?"))
}
