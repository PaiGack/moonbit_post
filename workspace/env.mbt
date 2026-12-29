///|
/// 环境变量文件：`<ws>/.mpost/env/<name>.json`。
///
/// ```json
/// { "name": "dev", "values": [{ "key": "baseUrl", "value": "http://localhost:3000" }] }
/// ```
///
/// `workspace.json` 里只记 `active_env`（缺省=没有激活环境，旧文件照读）。
/// 作用域优先级：激活环境 > workspace 变量 > 导入源 collection 变量。
/// 文件名过 `check_id`，与请求 id 同一套字符集，天然堵住路径穿越。

///|

///|
/// 一份环境文件。`values` 就是 `collection.Variable`（`type_` / `disabled` /
/// `extra` 都跟着走），写回时不丢字段。
pub struct EnvFile {
  name : String
  values : Array[@collection.Variable]
  extra : Map[String, Json]
}

///|
pub fn EnvFile::new(
  name : String,
  values : Array[@collection.Variable],
) -> EnvFile {
  { name, values, extra: Map([]), }
}

///|
pub fn EnvFile::to_json(self : EnvFile) -> Json {
  let m : Map[String, Json] = Map([])
  m.set("name", Json::string(self.name))
  m.set("values", Json::array(self.values.map(fn(v) { v.to_json() })))
  put_extra(m, self.extra)
  Json::object(m)
}

///|
pub fn EnvFile::from_json(json : Json, name : String) -> EnvFile? {
  let m = match json {
    Object(m) => m
    _ => return None
  }
  let values : Array[@collection.Variable] = array_or(m, "values").map(fn(v) {
    match @collection.variable_from_json(v) {
      Some(variable) => variable
      None => @collection.Variable::new("", "")
    }
  })
  Some({
    name: match field_text(m, "name") {
      Some(n) if n != "" => n
      _ => name
    },
    values,
    extra: unknown_of(m, ["name", "values"]),
  })
}

///|
/// 写一份环境文件（目录按需建）。`name` 不合法抛 `InvalidId`。
pub async fn save_env(
  root : String,
  env_file : EnvFile,
) -> Unit raise WorkspaceError {
  check_id(env_file.name)
  ensure_dir(env_dir(root))
  write_json_file(env_file_path(root, env_file.name), env_file.to_json())
}

///|
/// 读一份环境文件。文件不在 / 坏 json / 结构不对都是 `WorkspaceError`。
pub async fn load_env(
  root : String,
  name : String,
) -> EnvFile raise WorkspaceError {
  check_id(name)
  let path = env_file_path(root, name)
  let json = read_json_file(path)
  match EnvFile::from_json(json, name) {
    Some(env_file) => { ..env_file, name, } // 文件名是权威名字
    None => raise InvalidJson(path~, message="not an env file")
  }
}

///|
/// 读环境文件，读不了返回 `None`（激活环境文件被删了不该把工作区打死）。
pub async fn load_env_opt(root : String, name : String) -> EnvFile? noraise {
  if !is_valid_id(name) {
    return None
  }
  try Some(load_env(root, name)) catch {
    _ => None
  } noraise {
    env_file => env_file
  }
}

///|
/// 列 `env/` 下的环境名（去掉 `.json`，按名字排序）。目录不存在 / 读不了返回空数组。
pub async fn list_env_names(root : String) -> Array[String] {
  let names = @fs.readdir(env_dir(root), sort=true) catch { _ => [] }
  let out : Array[String] = []
  for name in names {
    if name.has_suffix(".json") {
      let stem = name[:name.length() - 5].to_owned()
      if is_valid_id(stem) {
        out.push(stem)
      }
    }
  }
  out
}

///|
/// 删一份环境文件（不在也不算错）。`name` 不合法抛 `InvalidId`。
pub async fn remove_env(
  root : String,
  name : String,
) -> Unit raise WorkspaceError {
  check_id(name)
  let path = env_file_path(root, name)
  let exists = try @fs.exists(path) catch {
    _ => false
  } noraise {
    ok => ok
  }
  if !exists {
    return
  }
  @fs.remove(path) catch {
    err => raise WriteFailed(path~, message=err.to_string())
  }
}
