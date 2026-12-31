///|
/// 断言求值：把一条请求的 `test` 脚本 + 实际响应，翻成一份 «Pass/Fail» 报告。
///
/// 单条断言的解析与求值在 `collection/script.mbt`；这一层做的是「一条请求跑完
/// 之后，它的断言到底过没过」，并把响应压成 `ResponseFacts` 快照。
/// 纯函数，不碰 IO，单测直接喂 `ResponseFacts`。

///|

///|
/// 一条断言的判定结果（带原始行文本，报告里直接显示）。
pub struct CaseAssertion {
  source : String
  verdict : @collection.Verdict
}

///|
/// 一条请求的断言报告。
pub struct CaseAssert {
  /// 认出来的断言逐条判定
  results : Array[CaseAssertion]
  /// 脚本里认不出的行（不参与判定，只提示）
  warnings : Array[String]
}

///|
pub fn CaseAssertion::new(
  source : String,
  verdict : @collection.Verdict,
) -> CaseAssertion {
  { source, verdict, }
}

///|
pub fn CaseAssert::new(
  results : Array[CaseAssertion],
  warnings : Array[String],
) -> CaseAssert {
  { results, warnings, }
}

///|
/// 没有断言失败就算过（脚本里一条断言都没写也算过）。
pub fn CaseAssert::passed(self : CaseAssert) -> Bool {
  for r in self.results {
    if r.verdict is Fail(_) {
      return false
    }
  }
  true
}

///|
pub fn CaseAssert::failed_count(self : CaseAssert) -> Int32 {
  let mut n = 0
  for r in self.results {
    if r.verdict is Fail(_) {
      n = n + 1
    }
  }
  n
}

///|
/// 响应 → 断言快照。
pub fn facts_of_response(
  resp : @http_client.HttpResponse,
) -> @collection.ResponseFacts {
  let headers : Array[(String, String)] = []
  for h in resp.headers {
    headers.push((h.name, h.value))
  }
  @collection.ResponseFacts::new(
    resp.status,
    headers,
    resp.text(),
    resp.elapsed_ms,
    body_truncated=resp.truncated,
  )
}

///|
/// 跑一条请求的全部断言。
pub fn evaluate_item(
  item : @collection.Item,
  facts : @collection.ResponseFacts,
) -> CaseAssert {
  let lines = @collection.test_script_lines(item.extra)
  let parsed = @collection.parse_script(lines)
  let results : Array[CaseAssertion] = []
  for assertion in parsed.assertions {
    results.push({
      source: assertion.source,
      verdict: assertion.evaluate(facts),
    })
  }
  // 认不出的脚本行不能静默跳过：否则脚本压根没执行的请求会显示 PASS。
  for warning in parsed.warnings {
    results.push({ source: warning, verdict: Fail(warning), })
  }
  { results, warnings: parsed.warnings, }
}
