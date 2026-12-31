///|
/// 造一条带 `test` 脚本的请求：直接走 `parse_collection`，不自己拼 `Item`。
fn item_with_script(lines : Array[String]) -> @collection.Item {
  let exec : Array[Json] = lines.map(fn(l) { Json::string(l) })
  let script : Map[String, Json] = Map([])
  script.set("exec", Json::array(exec))
  let event : Map[String, Json] = Map([])
  event.set("listen", Json::string("test"))
  event.set("script", Json::object(script))
  let request : Map[String, Json] = Map([])
  request.set("method", Json::string("GET"))
  request.set("url", Json::string("http://127.0.0.1/x"))
  let item : Map[String, Json] = Map([])
  item.set("name", Json::string("r"))
  item.set("request", Json::object(request))
  item.set("event", Json::array([Json::object(event)]))
  let info : Map[String, Json] = Map([])
  info.set("name", Json::string("s"))
  let root : Map[String, Json] = Map([])
  root.set("info", Json::object(info))
  root.set("item", Json::array([Json::object(item)]))
  let collection = @collection.parse_collection(Json::object(root)) catch {
    _ => abort("bad collection")
  }
  collection.request_items()[0]
}

///|
test "assert: 全过 / 部分失败 / 没断言" {
  let facts = @collection.ResponseFacts::new(
    200,
    [("Content-Type", "application/json")],
    "{\"token\":\"abc\"}",
    10L,
  )
  let all_pass = @runner.evaluate_item(
    item_with_script(["status == 200", "json_path $.token exists"]),
    facts,
  )
  assert_true(all_pass.passed())
  assert_eq(all_pass.failed_count(), 0)
  let some_fail = @runner.evaluate_item(
    item_with_script(["status == 404", "json_path $.nope exists"]),
    facts,
  )
  assert_false(some_fail.passed())
  assert_eq(some_fail.failed_count(), 2)
  let none = @runner.evaluate_item(item_with_script([]), facts)
  assert_true(none.passed())
}

///|
test "assert: 认不出的脚本行记 warning 并判失败，不静默 PASS" {
  let facts = @collection.ResponseFacts::new(200, [], "{}", 1L)
  let report = @runner.evaluate_item(
    item_with_script([
      "pm.sendRequest('http://x', function () {});", "status == 200",
    ]),
    facts,
  )
  assert_false(report.passed())
  assert_eq(report.failed_count(), 1)
  assert_eq(report.warnings.length(), 1)
  assert_eq(report.results.length(), 2)
  assert_true(report.results[0].verdict is Pass)
  assert_true(report.results[1].verdict is Fail(_))
}
