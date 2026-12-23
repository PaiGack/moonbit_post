///|
/// 选中请求行：详情数据源给出插值后的请求（URL / header / body）。
async test "detail source interpolates the selected request" {
  let collection = test_collection()
  let view = ListView::from_collection(collection)
  view.move_to(1)
  let vars = @collection.VarScope::from_collection(collection)
  let details = detail_source_of(collection, view.cursor_row(), vars).unwrap()
  assert_eq(details.name, "login")
  let request = details.request.unwrap()
  assert_eq(request.http_method, "POST")
  assert_eq(request.url, "http://127.0.0.1:8080/auth/login")
  // disabled 的 header 不进来
  assert_eq(request.headers.length(), 1)
  assert_eq(request.headers[0].0, "Content-Type")
  assert_eq(request.body, Some("{ \"user\": \"a\" }"))
  assert_true(details.undefined_vars.is_empty())
}

///|
/// 未定义变量原样保留并报出来（不静默成空串）。
async test "detail source reports undefined variables" {
  let collection = test_collection()
  let view = ListView::from_collection(collection)
  view.move_to(3)
  let vars = @collection.VarScope::from_collection(collection)
  let details = detail_source_of(collection, view.cursor_row(), vars).unwrap()
  let request = details.request.unwrap()
  assert_eq(request.url, "http://127.0.0.1:8080/users?page=1")
  assert_eq(request.headers[1].1, "{{missing}}")
  assert_eq(details.undefined_vars, ["missing"])
}

///|
/// 选中文件夹：没有请求，给一句提示。
async test "detail source on a folder has no request" {
  let collection = test_collection()
  let view = ListView::from_collection(collection)
  view.move_to(0)
  let vars = @collection.VarScope::from_collection(collection)
  let details = detail_source_of(collection, view.cursor_row(), vars).unwrap()
  assert_true(details.request is None)
  assert_true(details.message is Some(_))
  assert_eq(details.name, "auth")
}

///|
/// 没有选中行时详情为空。
async test "detail source without a selection is none" {
  let collection = test_collection()
  let vars = @collection.VarScope::from_collection(collection)
  assert_true(detail_source_of(collection, None, vars) is None)
}

///|
/// 插值后的请求能翻成发送器要的 `SendRequest`。
async test "prepared request converts to send request" {
  let collection = test_collection()
  let view = ListView::from_collection(collection)
  view.move_to(1)
  let vars = @collection.VarScope::from_collection(collection)
  let details = detail_source_of(collection, view.cursor_row(), vars).unwrap()
  let send = details.request.unwrap().to_send_request()
  assert_eq(send.http_method, "POST")
  assert_eq(send.url, "http://127.0.0.1:8080/auth/login")
  assert_eq(send.headers.length(), 1)
  assert_eq(send.body, Some("{ \"user\": \"a\" }"))
}
