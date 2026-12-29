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
    @workspace.InvalidId(_) => "invalid-id"
    _ => "other"
  }
  assert_eq(code, "invalid-id")
  let read_code = try {
    ignore(@workspace.load_env(root, "../evil"))
    "no-error"
  } catch {
    @workspace.InvalidId(_) => "invalid-id"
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
  // 没有 active_env 的旧文件照读（version 还是 1）
  @fs.write_file(
    @workspace.workspace_json_path(root),
    "{ \"version\": 1, \"name\": \"old\", \"variables\": [], \"sources\": [] }",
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
    "{ \"version\": 1, \"name\": \"bad\", \"active_env\": \"../evil\" }",
  ) catch {
    err => fail(err.to_string())
  }
  let bad = @workspace.load_workspace(root) catch {
    err => fail(@workspace.error_text(err))
  }
  assert_eq(bad.active_env, None)
}
