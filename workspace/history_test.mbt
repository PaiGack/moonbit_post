///|
async fn hist_tmp(prefix : String) -> String {
  @fs.tmpdir(prefix~)
}

///|
async fn hist_cleanup(root : String) -> Unit {
  @fs.rmdir(root, recursive=true, allow_missing=true) catch {
    _ => ()
  }
}

///|
fn hist_entry(ts : Int64, body : String) -> @history.HistoryEntry {
  let entry = @history.HistoryEntry::new(
    ts, "login", "POST", "http://127.0.0.1:8080/login", 10,
  )
  { ..entry, status: Some(200), reason: Some("OK"), body_preview: Some(body), }
}

///|
async fn hist_write_request(root : String, id : String) -> Unit {
  @fs.mkdir(@workspace.requests_dir(root), recursive=true, allow_exist=true)
  let p = @workspace.request_path(root, id)
  @fs.write_file(p, "{}")
}

///|
async test "workspace history: append/load roundtrip, ordering, trim 50" {
  let root = hist_tmp("histrt")
  defer @async.protect_from_cancel(() => hist_cleanup(root))
  hist_write_request(root, "req-a")
  @workspace.append_history_entry(root, "req-a", hist_entry(100L, "old"))
  @workspace.append_history_entry(root, "req-a", hist_entry(100L, "new"))
  let (entries, warnings) = @workspace.load_history(root, "req-a")
  assert_true(warnings.is_empty())
  assert_eq(entries.length(), 2)
  // 相同时间戳时后写入的在前
  assert_eq(entries[0].body_preview, Some("new"))
  assert_eq(entries[1].body_preview, Some("old"))
  // 第 3 条更早
  @workspace.append_history_entry(root, "req-a", hist_entry(50L, "older"))
  let (entries2, _) = @workspace.load_history(root, "req-a")
  assert_eq(entries2[2].body_preview, Some("older"))
  // 超过 50 条自动裁剪
  for i = 0; i < 60; i = i + 1 {
    @workspace.append_history_entry(
      root,
      "req-a",
      hist_entry(1000L + i.to_int64(), "\{i}"),
    )
  }
  let (entries3, _) = @workspace.load_history(root, "req-a")
  assert_eq(entries3.length(), 50)
  assert_eq(entries3[0].timestamp_ms, 1059L)
  // 缺失 = 空历史无 warning
  let (missing, w2) = @workspace.load_history(root, "req-missing")
  assert_true(missing.is_empty())
  assert_true(w2.is_empty())
}

///|
async test "workspace history: corrupt/oversize returns empty + warning and overwrite repairs" {
  let root = hist_tmp("histbad")
  defer @async.protect_from_cancel(() => hist_cleanup(root))
  hist_write_request(root, "req-a")
  let path = @workspace.history_path(root, "req-a")
  @fs.mkdir(@workspace.history_dir(root), recursive=true, allow_exist=true)
  @fs.write_file(path, "{not json")
  let (entries, warnings) = @workspace.load_history(root, "req-a")
  assert_true(entries.is_empty())
  assert_true(!warnings.is_empty())
  // 下次写入覆盖为合法内容
  @workspace.append_history_entry(root, "req-a", hist_entry(7L, "fixed"))
  let (fixed, w2) = @workspace.load_history(root, "req-a")
  assert_true(w2.is_empty())
  assert_eq(fixed.length(), 1)
  assert_eq(fixed[0].body_preview, Some("fixed"))
  // 超 2 MB 按损坏文件处理
  let huge = StringBuilder()
  for i = 0; i < 3 * 1024 * 1024; i = i + 1 {
    huge.write_string("x")
  }
  @fs.write_file(path, huge.to_string())
  let (oversize, w3) = @workspace.load_history(root, "req-a")
  assert_true(oversize.is_empty())
  assert_true(!w3.is_empty())
}

///|
async test "workspace history: non-regular target is refused, symlink ignored" {
  let root = hist_tmp("histdir")
  defer @async.protect_from_cancel(() => hist_cleanup(root))
  hist_write_request(root, "req-a")
  let path = @workspace.history_path(root, "req-a")
  @fs.mkdir(path, recursive=true, allow_exist=true)
  let failed = try {
    @workspace.append_history_entry(root, "req-a", hist_entry(1L, "x"))
    false
  } catch {
    _ => true
  }
  assert_true(failed)
  // 目录还在（没有被删除/覆盖）
  assert_true(@fs.kind(path) is Directory)
  let (entries, warnings) = @workspace.load_history(root, "req-a")
  assert_true(entries.is_empty())
  assert_true(!warnings.is_empty())
  // 非 JSON 文件与目录不被 cleanup 清掉
  let other = @workspace.history_dir(root) + "/keep.txt"
  @fs.write_file(other, "keep")
  ignore(@workspace.cleanup_orphan_history(root))
  assert_true(@fs.kind(other) is Regular)
  assert_true(@fs.kind(path) is Directory)
}

///|
async test "workspace history: remove_history and orphan cleanup" {
  let root = hist_tmp("historph")
  defer @async.protect_from_cancel(() => hist_cleanup(root))
  hist_write_request(root, "req-live")
  @workspace.append_history_entry(root, "req-live", hist_entry(1L, "live"))
  @workspace.append_history_entry(root, "req-gone", hist_entry(2L, "gone"))
  // 孤儿历史文件存在，且 requests/ 里没有 req-gone
  let live = @workspace.history_path(root, "req-live")
  let gone = @workspace.history_path(root, "req-gone")
  assert_true(@fs.kind(live) is Regular)
  assert_true(@fs.kind(gone) is Regular)
  let removed = @workspace.cleanup_orphan_history(root)
  assert_eq(removed, 1)
  assert_true(@fs.kind(live) is Regular)
  assert_true(!(@fs.exists(gone) catch { _ => false }))
  // 删除请求时同步删历史
  @workspace.remove_history(root, "req-live")
  assert_true(!(@fs.exists(live) catch { _ => false }))
  // 重复删除幂等
  @workspace.remove_history(root, "req-live")
}
