///|
/// 目录列举基础：`../` 在最前，子目录带 `/`，文件按过滤条件与名称排序。
async test "list_entries_in lists parent, directories and filtered files" {
  let root = @async_fs.tmpdir(prefix="mpostlist")
  defer @async.protect_from_cancel(() => {
    @async_fs.rmdir(root, recursive=true, allow_missing=true) catch {
      _ => ()
    }
  })
  @async_fs.mkdir("\{root}/docs", recursive=true, allow_exist=true)
  @async_fs.write_file("\{root}/a.json", "{}")
  @async_fs.write_file("\{root}/b.txt", "x")
  @async_fs.write_file("\{root}/.hidden.json", "{}")
  @async_fs.write_file("\{root}/noext", "x")
  let entries = list_entries_in(root, fn(name) { name.has_suffix(".json") })
  assert_eq(entries, ["../", "docs/", "a.json"])
  let body_entries = list_entries_in(root, fn(_name) { true })
  // readdir(sort=true) 是 SHORTLEX 序：长度优先，再按码点
  assert_eq(body_entries, ["../", "docs/", "b.txt", "noext", "a.json"])
}

///|
/// 导入候选按 `dir` 相对工作区根列目录，子目录仍按后缀过滤且不追加根来源。
async test "list_import_candidates lists subdirectories and files" {
  let root = @async_fs.tmpdir(prefix="mpostimp")
  defer @async.protect_from_cancel(() => {
    @async_fs.rmdir(root, recursive=true, allow_missing=true) catch {
      _ => ()
    }
  })
  @async_fs.mkdir("\{root}/docs/nested", recursive=true, allow_exist=true)
  @async_fs.write_file("\{root}/a.json", "{}")
  @async_fs.write_file("\{root}/b.yaml", "a: 1")
  @async_fs.write_file("\{root}/skip.bin", "x")
  @async_fs.write_file("\{root}/docs/api.yaml", "a: 1")
  @async_fs.write_file("\{root}/docs/readme.md", "hi")
  let at_root = list_import_candidates(root, "") catch {
    err => fail("root listing failed: \{@workspace.error_text(err)}")
  }
  assert_eq(at_root.files, ["../", "docs/", "a.json", "b.yaml"])
  assert_eq(at_root.directory, resolve_picker_dir(root, "").to_string())
  let in_docs = list_import_candidates(root, "docs") catch {
    err => fail("docs listing failed: \{@workspace.error_text(err)}")
  }
  assert_eq(in_docs.files, ["../", "nested/", "api.yaml"])
  assert_eq(in_docs.directory, resolve_picker_dir(root, "docs").to_string())
  let missing = list_import_candidates(root, "missing") catch {
    err => fail("missing listing failed: \{@workspace.error_text(err)}")
  }
  assert_eq(missing.files, ["../"])
}

///|
#cfg(platform="windows")
async test "list_entries_in exposes Windows drive roots" {
  let roots = platform_root_entries()
  assert_true(roots.contains("C:/"))
  let entries = list_entries_in("C:\\", fn(_name) { false })
  assert_true(entries.contains("C:/"))
  assert_eq(resolve_picker_dir("D:\\proj", "C:/").to_string(), "C:\\")
  assert_eq(
    resolve_picker_dir("D:\\proj", "docs").to_string(),
    "D:\\proj\\docs",
  )
}

///|
test "parse_positive_int rejects sign, underscore, zero and overflow" {
  assert_eq(parse_positive_int("1500"), Some(1500))
  assert_eq(parse_positive_int("2147483647"), Some(2147483647))
  assert_eq(parse_positive_int("0"), None)
  assert_eq(parse_positive_int("-10"), None)
  assert_eq(parse_positive_int("+10"), None)
  assert_eq(parse_positive_int("1_000"), None)
  assert_eq(parse_positive_int("2147483648"), None)
  assert_eq(parse_positive_int("abc"), None)
}

///|
async test "read_import_file reads valid files and reports missing files" {
  let root = @async_fs.tmpdir(prefix="mpostimpf")
  defer @async.protect_from_cancel(() => {
    @async_fs.rmdir(root, recursive=true, allow_missing=true) catch {
      _ => ()
    }
  })
  @async_fs.write_file("\{root}/ok.json", "{}")
  match read_import_file("\{root}/ok.json") {
    Ok(text) => assert_eq(text, "{}")
    Err(msg) => fail("unexpected err: \{msg}")
  }
  match read_import_file("\{root}/missing.json") {
    Ok(_) => fail("expected missing file error")
    Err(msg) => assert_true(msg.contains("cannot read"))
  }
}
