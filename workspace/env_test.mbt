///|
/// 环境文件（`.mpost/env/<name>.json`）与 `active_env` 的读写、往返测试。

///|
async fn temp_root(prefix : String) -> String {
  @fs.tmpdir(prefix~)
}

///|
async fn drop_dir(root : String) -> Unit {
  @fs.rmdir(root, recursive=true, allow_missing=true) catch {
    _ => ()
  }
}

///|
async test "env: 写 → 读往返，变量字段全保留" {
  let root = temp_root("wenv")
  defer @async.protect_from_cancel(() => drop_dir(root))
  let values : Array[@collection.Variable] = [
    @collection.Variable::new("baseUrl", "http://localhost:3000"),
    @collection.Variable::new("token", "abc"),
  ]
  let env_file = @workspace.EnvFile::new("dev", values)
  @workspace.save_env(root, env_file) catch {
    err => fail(@workspace.error_text(err))
  }
  let loaded = @workspace.load_env(root, "dev") catch {
    err => fail(@workspace.error_text(err))
  }
  assert_eq(loaded.name, "dev")
  assert_eq(loaded.values.length(), 2)
  assert_eq(loaded.values[0].key, "baseUrl")
  assert_eq(loaded.values[0].value, "http://localhost:3000")
  assert_eq(loaded.values[1].value, "abc")
}

///|
async test "env: 变量的 type / disabled / 未知字段往返不丢" {
  let root = temp_root("wenvf")
  defer @async.protect_from_cancel(() => drop_dir(root))
  let json : Json = {
    "name": "prod",
    "values": [
      {
        "key": "token",
        "value": "x",
        "type": "secret",
        "disabled": true,
        "x-note": "keep me",
      },
      { "key": "host", "value": "api.example.com" },
    ],
    "x-env-extra": { "a": 1 },
  }
  @fs.mkdir(@workspace.env_dir(root), recursive=true, allow_exist=true) catch {
    err => fail(err.to_string())
  }
  @fs.write_file(
    @workspace.env_file_path(root, "prod"),
    json.stringify(indent=2),
  )
  let loaded = @workspace.load_env(root, "prod") catch {
    err => fail(@workspace.error_text(err))
  }
  assert_eq(loaded.values[0].type_, Some("secret"))
  assert_true(loaded.values[0].disabled)
  let note = loaded.values[0].extra.get("x-note").map(fn(j) { j.stringify() })
  assert_eq(note, Some("\"keep me\""))
  let extra = loaded.extra.get("x-env-extra").map(fn(j) { j.stringify() })
  assert_eq(extra, Some("{\"a\":1}"))
  let written = loaded.to_json()
  match written {
    Object(m) => {
      let written_extra = m.get("x-env-extra").map(fn(j) { j.stringify() })
      assert_eq(written_extra, Some("{\"a\":1}"))
      match m.get("values") {
        Some(Array(vs)) =>
          match vs[0] {
            Object(vm) => {
              assert_eq(vm.get("type"), Some(Json::string("secret")))
              assert_eq(vm.get("disabled"), Some(Json::boolean(true)))
              assert_eq(vm.get("x-note"), Some(Json::string("keep me")))
            }
            _ => fail("values[0] is not an object")
          }
        _ => fail("values missing")
      }
    }
    _ => fail("env json is not an object")
  }
}

///|
async test "env: 文件名走 id 校验，堵路径穿越" {
  let root = temp_root("wenvt")
  defer @async.protect_from_cancel(() => drop_dir(root))
  let bad = @workspace.EnvFile::new("../evil", [])
  let code = try {
    ignore(@workspace.save_env(root, bad))
    "no-error"
  } catch {
    InvalidId(_) => "invalid-id"
    _ => "other"
  }
  assert_eq(code, "invalid-id")
  let read_code = try {
    ignore(@workspace.load_env(root, "../evil"))
    "no-error"
  } catch {
    InvalidId(_) => "invalid-id"
    _ => "other"
  }
  assert_eq(read_code, "invalid-id")
}

///|
async test "env: list_env_names 只列合法 .json；remove_env 可删" {
  let root = temp_root("wenvl")
  defer @async.protect_from_cancel(() => drop_dir(root))
  @workspace.save_env(root, @workspace.EnvFile::new("dev", [])) catch {
    err => fail(@workspace.error_text(err))
  }
  @workspace.save_env(root, @workspace.EnvFile::new("prod", [])) catch {
    err => fail(@workspace.error_text(err))
  }
  @fs.write_file(@workspace.env_dir(root) + "/notes.txt", "x") catch {
    _ => ()
  }
  let names = @workspace.list_env_names(root)
  assert_eq(names, ["dev", "prod"])
  @workspace.remove_env(root, "dev") catch {
    err => fail(@workspace.error_text(err))
  }
  assert_eq(@workspace.list_env_names(root), ["prod"])
  // 删不存在的不算错
  @workspace.remove_env(root, "dev") catch {
    err => fail(@workspace.error_text(err))
  }
}

///|
async test "env: load_env_opt 读不到给 None，坏名字给 None" {
  let root = temp_root("wenvo")
  defer @async.protect_from_cancel(() => drop_dir(root))
  assert_true(@workspace.load_env_opt(root, "nope") is None)
  assert_true(@workspace.load_env_opt(root, "../x") is None)
}

///|
async test "workspace.json: active_env 往返，缺省不写该字段，非法名字丢掉" {
  let root = temp_root("wact")
  defer @async.protect_from_cancel(() => drop_dir(root))
  let ws = @workspace.Workspace::new("a").with_active_env(Some("dev"))
  @workspace.save_workspace(root, ws) catch {
    err => fail(@workspace.error_text(err))
  }
  let loaded = @workspace.load_workspace(root) catch {
    err => fail(@workspace.error_text(err))
  }
  assert_eq(loaded.active_env, Some("dev"))
  // 没有 active_env 的文件照读
  @fs.write_file(
    @workspace.workspace_json_path(root),
    "{ \"name\": \"old\", \"variables\": [], \"sources\": [], \"tree\": [] }",
  ) catch {
    err => fail(err.to_string())
  }
  let old = @workspace.load_workspace(root) catch {
    err => fail(@workspace.error_text(err))
  }
  assert_eq(old.active_env, None)
  assert_eq(old.name, "old")
  // active_env 写成路径穿越的串，读的时候丢掉（当没有）
  @fs.write_file(
    @workspace.workspace_json_path(root),
    "{ \"name\": \"bad\", \"active_env\": \"../evil\", \"tree\": [] }",
  ) catch {
    err => fail(err.to_string())
  }
  let bad = @workspace.load_workspace(root) catch {
    err => fail(@workspace.error_text(err))
  }
  assert_eq(bad.active_env, None)
}

///|
async test "env: save_env_variables baseline 删除、保留字段与磁盘新增" {
  let root = temp_root("wenvsv")
  defer @async.protect_from_cancel(() => drop_dir(root))
  @fs.mkdir(@workspace.env_dir(root), recursive=true, allow_exist=true) catch {
    err => fail(err.to_string())
  }
  let initial : Json = {
    "name": "dev",
    "values": [
      { "key": "baseUrl", "value": "http://old", "type": "default", "x_k": 1 },
      { "key": "old", "value": "gone" },
      { "key": "secret", "value": "s", "type": "secret", "disabled": true },
      { "key": "disk", "value": "d" },
    ],
    "x-env-extra": { "a": 1 },
  }
  @fs.write_file(
    @workspace.env_file_path(root, "dev"),
    initial.stringify(indent=2),
  ) catch {
    err => fail(err.to_string())
  }
  let saved = @workspace.save_env_variables(
    root,
    "dev",
    [("baseUrl", "http://new"), ("newKey", "v")],
    baseline=["baseUrl", "old"],
  ) catch {
    err => fail(@workspace.error_text(err))
  }
  let loaded = @workspace.load_env(root, "dev") catch {
    err => fail(@workspace.error_text(err))
  }
  // 保存返回值与磁盘内容一致：old 删除，secret/disk 保留，newKey 追加
  assert_eq(saved.values.length(), 4)
  assert_eq(loaded.values.length(), 4)
  assert_eq(loaded.values[0].key, "baseUrl")
  assert_eq(loaded.values[0].value, "http://new")
  assert_eq(loaded.values[0].type_, Some("default"))
  assert_true(loaded.values[0].extra.get("x_k") is Some(_))
  assert_eq(loaded.values[1].key, "secret")
  assert_true(loaded.values[1].disabled)
  assert_eq(loaded.values[1].type_, Some("secret"))
  assert_eq(loaded.values[2].key, "disk")
  assert_eq(loaded.values[3].key, "newKey")
  assert_eq(loaded.values[3].value, "v")
  assert_true(loaded.extra.get("x-env-extra") is Some(_))
  // disabled 同名写入：更新值并启用，元数据保留
  let enabled = @workspace.save_env_variables(
    root,
    "dev",
    [("baseUrl", "http://new"), ("secret", "s2"), ("newKey", "v")],
    baseline=["baseUrl", "secret"],
  ) catch {
    err => fail(@workspace.error_text(err))
  }
  assert_eq(enabled.values.length(), 4)
  assert_eq(enabled.values[1].key, "secret")
  assert_eq(enabled.values[1].value, "s2")
  assert_false(enabled.values[1].disabled)
  assert_eq(enabled.values[1].type_, Some("secret"))
  // 不传 baseline 时不删除
  let kept = @workspace.save_env_variables(root, "dev", [
    ("baseUrl", "http://third"),
  ]) catch {
    err => fail(@workspace.error_text(err))
  }
  assert_eq(kept.values.length(), 4)
}

///|
async test "env: save_env_variables 不覆盖坏文件" {
  let root = temp_root("wenvbad")
  defer @async.protect_from_cancel(() => drop_dir(root))
  @fs.mkdir(@workspace.env_dir(root), recursive=true, allow_exist=true) catch {
    err => fail(err.to_string())
  }
  @fs.write_file(@workspace.env_file_path(root, "dev"), "{ not json") catch {
    err => fail(err.to_string())
  }
  let code = try {
    ignore(
      @workspace.save_env_variables(root, "dev", [("a", "1")], baseline=[]),
    )
    "no-error"
  } catch {
    InvalidJson(..) => "invalid-json"
    _ => "other"
  }
  assert_eq(code, "invalid-json")
  let text = @fs.read_file(@workspace.env_file_path(root, "dev")).text() catch {
    _ => ""
  }
  assert_eq(text, "{ not json")
}

///|
async test "env: 坏结构（非数组 values / 非对象变量项）报 InvalidJson 不静默重写" {
  let root = temp_root("wenvmal")
  defer @async.protect_from_cancel(() => drop_dir(root))
  @fs.mkdir(@workspace.env_dir(root), recursive=true, allow_exist=true) catch {
    err => fail(err.to_string())
  }
  let path = @workspace.env_file_path(root, "dev")
  let cases = [
    "{\"name\":\"dev\",\"values\":123}", "{\"name\":\"dev\",\"values\":[1]}",
  ]
  for text in cases {
    @fs.write_file(path, text) catch {
      err => fail(err.to_string())
    }
    let got = try {
      ignore(@workspace.load_env(root, "dev"))
      "no error"
    } catch {
      InvalidJson(..) => "InvalidJson"
      err => @workspace.error_text(err)
    }
    assert_eq(got, "InvalidJson")
    let saved = try {
      ignore(@workspace.save_env_variables(root, "dev", [("a", "1")]))
      "no error"
    } catch {
      InvalidJson(..) => "InvalidJson"
      err => @workspace.error_text(err)
    }
    assert_eq(saved, "InvalidJson")
    let kept = @fs.read_file(path).text() catch { _ => "" }
    assert_eq(kept, text)
  }
}

///|
async test "env: 环境名只接受小写，list / active_env 同一规则" {
  let root = temp_root("wenvname")
  defer @async.protect_from_cancel(() => drop_dir(root))
  // 大写 / 路径穿越 / 空名 / 超长都拒绝
  for bad in ["Dev", "../evil", "", "a".repeat(65), "dev space"] {
    let code = try {
      ignore(@workspace.save_env_variables(root, bad, []))
      "no-error"
    } catch {
      InvalidId(..) => "invalid-id"
      _ => "other"
    }
    assert_eq(code, "invalid-id")
  }
  assert_true(@workspace.is_valid_env_name("dev_1-x"))
  assert_false(@workspace.is_valid_env_name("Dev"))
  // list_env_names 只列合法小写 .json
  @fs.mkdir(@workspace.env_dir(root), recursive=true, allow_exist=true) catch {
    err => fail(err.to_string())
  }
  @fs.write_file(@workspace.env_file_path(root, "dev"), "{}") catch {
    _ => ()
  }
  @fs.write_file(@workspace.env_dir(root) + "/Bad.json", "{}") catch {
    _ => ()
  }
  let names = @workspace.list_env_names(root)
  assert_eq(names, ["dev"])
  // workspace.json 的 active_env 拒绝大写
  @fs.write_file(
    @workspace.workspace_json_path(root),
    "{ \"name\": \"x\", \"active_env\": \"Dev\", \"tree\": [] }",
  ) catch {
    err => fail(err.to_string())
  }
  let ws = @workspace.load_workspace(root) catch {
    err => fail(@workspace.error_text(err))
  }
  assert_eq(ws.active_env, None)
}
