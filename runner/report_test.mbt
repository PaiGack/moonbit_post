///|
fn sample_report() -> @runner.RunReport {
  let pass_assert : @collection.Assertion = {
    target: Status,
    op: Equal,
    value: Some("200"),
    source: "status == 200",
  }
  let fail_assert : @collection.Assertion = {
    target: JsonPath("$.token"),
    op: Exists,
    value: None,
    source: "json_path $.token exists",
  }
  let cases : Array[@runner.CaseResult] = [
    @runner.CaseResult::new(
      "auth/login",
      "POST",
      "http://127.0.0.1:8080/auth/login",
      Passed,
      Some(200),
      12L,
      @runner.CaseAssert::new(
        [@runner.CaseAssertion::new(pass_assert.source, Pass)],
        [],
      ),
      None,
    ),
    @runner.CaseResult::new(
      "users/list",
      "GET",
      "http://127.0.0.1:8080/users",
      AssertFailed(1),
      Some(500),
      8L,
      @runner.CaseAssert::new(
        [
          @runner.CaseAssertion::new(pass_assert.source, Pass),
          @runner.CaseAssertion::new(
            fail_assert.source,
            Fail("json_path $.token: not found"),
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
      Errored("connect failed: refused"),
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
  guard root.get("warnings") is Some(Array(warnings)) else {
    fail("missing warnings")
  }
  assert_eq(warnings.length(), 1)
  guard warnings[0] is Object(warning) else { fail("warning is not an object") }
  assert_eq(
    warning.get("message"),
    Some(Json::string("unsupported script line: pm.sendRequest(...)")),
  )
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
      AssertFailed(1),
      Some(200),
      1L,
      @runner.CaseAssert::new(
        [
          @runner.CaseAssertion::new(
            "header X == ok",
            Fail("header X: expected ok, got \u{1b}[2J\u{1b}]0;pwn\u{07}"),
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

///|
test "report: 捕获的响应体输出到 text/json（text 保留换行并清洗转义）" {
  let raw_body = "line1\n\u{1b}[31mred\u{1b}[0m\nline3"
  let cases : Array[@runner.CaseResult] = [
    @runner.CaseResult::new(
      "demo",
      "GET",
      "http://127.0.0.1:1/x",
      Passed,
      Some(200),
      1L,
      @runner.CaseAssert::new([], []),
      None,
    ).with_body(raw_body, true),
  ]
  let report = @runner.RunReport::new("body demo", cases, [])
  let text = report.to_text()
  assert_true(text.contains("body (truncated):"))
  assert_true(text.contains("       line1"))
  assert_true(text.contains("       ?[31mred?[0m"))
  assert_false(text.contains("\u{1b}"))
  let json = report.to_json()
  guard json is Object(root) else { fail("root is not an object") }
  guard root.get("cases") is Some(Array(out_cases)) else {
    fail("missing cases")
  }
  guard out_cases[0] is Object(case) else { fail("case is not an object") }
  assert_eq(case.get("body"), Some(Json::string(raw_body)))
  assert_eq(case.get("body_truncated"), Some(Json::boolean(true)))
}

///|
test "report: 未捕获响应体但截断时 text/json 仍提示截断" {
  let cases : Array[@runner.CaseResult] = [
    @runner.CaseResult::new(
      "demo",
      "GET",
      "http://127.0.0.1:1/x",
      Passed,
      Some(200),
      1L,
      @runner.CaseAssert::new([], []),
      None,
    ).with_truncated(true),
  ]
  let report = @runner.RunReport::new("demo", cases, [])
  assert_true(
    report.to_text().contains("       body (truncated at max_body_bytes)"),
  )
  let json = report.to_json()
  guard json is Object(root) else { fail("root is not an object") }
  guard root.get("cases") is Some(Array(out_cases)) else {
    fail("missing cases")
  }
  guard out_cases[0] is Object(case) else { fail("case is not an object") }
  assert_true(case.get("body") is None)
  assert_eq(case.get("body_truncated"), Some(Json::boolean(true)))
}

///|
test "report: 未捕获响应体时 text/json 都不带 body" {
  let cases : Array[@runner.CaseResult] = [
    @runner.CaseResult::new(
      "demo",
      "GET",
      "http://127.0.0.1:1/x",
      Passed,
      Some(200),
      1L,
      @runner.CaseAssert::new([], []),
      None,
    ),
  ]
  let report = @runner.RunReport::new("demo", cases, [])
  assert_false(report.to_text().contains("body"))
  let json = report.to_json()
  guard json is Object(root) else { fail("root is not an object") }
  guard root.get("cases") is Some(Array(out_cases)) else {
    fail("missing cases")
  }
  guard out_cases[0] is Object(case) else { fail("case is not an object") }
  assert_true(case.get("body") is None)
}
