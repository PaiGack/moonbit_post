///|
/// 历史后端 effect 白盒测试：RecordHistory / LoadHistory / 删除请求联动清理。

///|
async fn hist_backend_root(prefix : String) -> String {
  let root = @async_fs.tmpdir(prefix~)
  ignore(
    @workspace.ensure_workspace(root) catch {
      err => fail(@workspace.error_text(err))
    },
  )
  root
}

///|
async fn hist_backend_cleanup(root : String) -> Unit {
  @async_fs.rmdir(root, recursive=true, allow_missing=true) catch {
    _ => ()
  }
}

///|
fn hist_backend_entry(ts : Int64, body : String) -> @history.HistoryEntry {
  let entry = @history.HistoryEntry::new(
    ts, "one", "GET", "http://127.0.0.1:1/one", 12,
  )
  { ..entry, status: Some(200), reason: Some("OK"), body_preview: Some(body), }
}

///|
async fn hist_backend_add_request(root : String, id : String) -> Unit {
  let request = @collection.Request::new(
    "GET",
    @collection.Url::make("http://127.0.0.1:1/one"),
  )
  let native = @workspace.NativeRequest::new(id, "one", request)
  @workspace.save_request(root, native) catch {
    err => fail(@workspace.error_text(err))
  }
  let ws = @workspace.ensure_workspace(root) catch {
    err => fail(@workspace.error_text(err))
  }
  let next = ws.insert_request(id, None)
  @workspace.save_workspace(root, next) catch {
    err => fail(@workspace.error_text(err))
  }
}

///|
async fn hist_backend_run(
  root : String,
  effect : @tui.Effect,
) -> @tui.EffectOutcome {
  handle_effect(root, effect) catch {
    err => fail(err.to_string())
  }
}

///|
async test "history backend: RecordHistory then LoadHistory roundtrip" {
  let root = hist_backend_root("mposthistb")
  defer @async.protect_from_cancel(() => hist_backend_cleanup(root))
  hist_backend_add_request(root, "req-hist1")
  let recorded = hist_backend_run(
    root,
    RecordHistory("req-hist1", hist_backend_entry(10L, "hello")),
  )
  assert_true(recorded.error is None)
  guard recorded.history is Some(result) else {
    fail("expected history outcome")
  }
  assert_eq(result.op, RecordOp)
  assert_eq(result.request_id, "req-hist1")
  assert_true(result.ok)
  let loaded = hist_backend_run(root, LoadHistory("req-hist1"))
  assert_true(loaded.error is None)
  guard loaded.history is Some(result2) else {
    fail("expected load history outcome")
  }
  assert_eq(result2.op, LoadOp)
  assert_true(result2.ok)
  assert_eq(result2.warning, None)
  assert_eq(result2.entries.length(), 1)
  assert_eq(result2.entries[0].body_preview, Some("hello"))
}

///|
async test "history backend: corrupt file returns empty entries plus warning" {
  let root = hist_backend_root("mposthistb2")
  defer @async.protect_from_cancel(() => hist_backend_cleanup(root))
  let path = @workspace.history_path(root, "req-bad") catch {
    err => fail(@workspace.error_text(err))
  }
  @async_fs.mkdir(
    @workspace.history_dir(root),
    recursive=true,
    allow_exist=true,
  ) catch {
    err => fail(err.to_string())
  }
  @async_fs.write_file(path, "{ bad json") catch {
    err => fail(err.to_string())
  }
  let outcome = hist_backend_run(root, LoadHistory("req-bad"))
  assert_true(outcome.error is None)
  guard outcome.history is Some(result) else {
    fail("expected history outcome")
  }
  assert_true(result.ok)
  assert_true(result.entries.is_empty())
  assert_true(result.warning is Some(_))
}

///|
async test "history backend: write failure becomes history_failed with ok=false" {
  let root = hist_backend_root("mposthistb3")
  defer @async.protect_from_cancel(() => hist_backend_cleanup(root))
  hist_backend_add_request(root, "req-hist3")
  let path = @workspace.history_path(root, "req-hist3") catch {
    err => fail(@workspace.error_text(err))
  }
  // 目录占位：写入必须拒绝覆盖并折成失败回执
  @async_fs.mkdir(path, recursive=true, allow_exist=true) catch {
    err => fail(err.to_string())
  }
  let outcome = hist_backend_run(
    root,
    RecordHistory("req-hist3", hist_backend_entry(20L, "x")),
  )
  assert_true(outcome.error is Some(_))
  guard outcome.history is Some(result) else {
    fail("expected history outcome on failure")
  }
  assert_eq(result.op, RecordOp)
  assert_eq(result.request_id, "req-hist3")
  assert_false(result.ok)
  // 目录保留
  assert_true((@async_fs.kind(path) catch { _ => Unknown }) is Directory)
}

///|
async test "history backend: DeleteRequest also removes its history file" {
  let root = hist_backend_root("mposthistb4")
  defer @async.protect_from_cancel(() => hist_backend_cleanup(root))
  hist_backend_add_request(root, "req-hist4")
  ignore(
    hist_backend_run(
      root,
      RecordHistory("req-hist4", hist_backend_entry(30L, "bye")),
    ),
  )
  let path = @workspace.history_path(root, "req-hist4") catch {
    err => fail(@workspace.error_text(err))
  }
  assert_true((@async_fs.kind(path) catch { _ => Unknown }) is Regular)
  let deleted = hist_backend_run(root, DeleteRequest("req-hist4"))
  assert_true(deleted.error is None)
  assert_true((@async_fs.kind(path) catch { _ => Unknown }) is Unknown)
}

///|
async test "history backend: LoadAllHistory merges entries from all requests desc" {
  let root = hist_backend_root("mposthistall")
  defer @async.protect_from_cancel(() => hist_backend_cleanup(root))
  hist_backend_add_request(root, "req-all1")
  hist_backend_add_request(root, "req-all2")
  ignore(
    hist_backend_run(
      root,
      RecordHistory("req-all1", hist_backend_entry(10L, "first")),
    ),
  )
  ignore(
    hist_backend_run(
      root,
      RecordHistory("req-all2", hist_backend_entry(20L, "second")),
    ),
  )
  let loaded = hist_backend_run(root, LoadAllHistory)
  assert_true(loaded.error is None)
  guard loaded.history is Some(result) else {
    fail("expected all history outcome")
  }
  assert_eq(result.op, LoadAllOp)
  assert_eq(result.request_id, "")
  assert_true(result.ok)
  assert_eq(result.entries.length(), 2)
  assert_eq(result.entries[0].timestamp_ms, 20L)
  assert_eq(result.entries[1].timestamp_ms, 10L)
}
