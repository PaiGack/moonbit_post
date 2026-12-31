///|
/// 环境变量文件：`<ws>/.mpost/env/<name>.json`。
///
/// ```json
/// { "name": "dev", "values": [{ "key": "baseUrl", "value": "http://localhost:3000" }] }
/// ```
///
/// `workspace.json` 里只记 `active_env`（缺省=没有激活环境）。
/// 作用域优先级：激活环境 > workspace 变量 > 导入源 collection 变量。
/// 文件名过 `check_env_name`（比请求 id 更严：只许小写 `[a-z0-9_-]`），
/// 天然堵住路径穿越，也避免大小写不敏感文件系统上的同名冲突。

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
/// 环境名规则：长度 1..64，只允许小写 `[a-z0-9_-]`。
/// 比请求 id 更严，避免 `dev` / `Dev` 在大小写不敏感文件系统上指向同一文件。
pub fn is_valid_env_name(name : String) -> Bool {
  let len = name.length()
  if len == 0 || len > 64 {
    return false
  }
  for ch in name {
    let lower = ch >= 'a' && ch <= 'z'
    let digit = ch >= '0' && ch <= '9'
    let symbol = ch == '_' || ch == '-'
    if !(lower || digit || symbol) {
      return false
    }
  }
  true
}

///|
/// 校验环境名，不合法抛 `InvalidId`。
pub fn check_env_name(name : String) -> Unit raise WorkspaceError {
  if !is_valid_env_name(name) {
    raise InvalidId(id=name)
  }
}

///|
/// 严格版环境文件解码（磁盘权威文件用）：坏结构 / 非对象变量项直接报 `InvalidJson`，
/// 不能静默丢弃或变出空变量，否则保存一次就把原文件写坏。
fn decode_env_file_strict(
  json : Json,
  name : String,
  path : String,
) -> EnvFile raise WorkspaceError {
  let m = strict_object(json, path)
  let values : Array[@collection.Variable] = []
  match strict_array_field(m, "values", path) {
    Some(items) =>
      for item in items {
        match @collection.variable_from_json(item) {
          Some(variable) => values.push(variable)
          None =>
            raise InvalidJson(
              path~,
              message="field `values` contains an invalid variable",
            )
        }
      }
    None => ()
  }
  let env_name = match strict_text_field(m, "name", path) {
    Some(n) if n != "" => n
    _ => name
  }
  { name: env_name, values, extra: unknown_of(m, ["name", "values"]), }
}

///|
/// 写一份环境文件（目录按需建）。`name` 不合法抛 `InvalidId`。
pub async fn save_env(
  root : String,
  env_file : EnvFile,
) -> Unit raise WorkspaceError {
  check_env_name(env_file.name)
  ensure_dir(env_dir(root))
  write_json_file(root, env_file_path(root, env_file.name), env_file.to_json())
}

///|
/// 读一份环境文件。文件不在 / 坏 json / 结构不对都是 `WorkspaceError`。
pub async fn load_env(
  root : String,
  name : String,
) -> EnvFile raise WorkspaceError {
  check_env_name(name)
  let path = env_file_path(root, name)
  let json = read_json_file_limited(path, max_env_bytes)
  let env_file = decode_env_file_strict(json, name, path)
  { ..env_file, name, } // 文件名是权威名字
}

///|
/// 读环境文件，读不了返回 `None`（激活环境文件被删了不该把工作区打死）。
pub async fn load_env_opt(root : String, name : String) -> EnvFile? noraise {
  if !is_valid_env_name(name) {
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
pub async fn list_env_names(root : String) -> Array[String] noraise {
  let names = @fs.readdir(env_dir(root), sort=true) catch { _ => [] }
  let out : Array[String] = []
  for name in names {
    if name.has_suffix(".json") {
      let stem = name[:name.length() - 5].to_owned()
      if is_valid_env_name(stem) {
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
  check_env_name(name)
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

///|
/// 保存一份环境文件的变量（编辑器高层入口）：
/// - 文件已存在就 `load_env` 当基底（坏文件直接把错误抛给上层，不覆盖）
/// - 用 `merge_variables(existing.values, pairs, baseline~)` 合并，保留元数据
/// - 保留环境文件顶层未知字段 `extra`
/// - `baseline` 是编辑器打开时展示的启用变量 key；空数组 = 不做删除
pub async fn save_env_variables(
  root : String,
  name : String,
  pairs : Array[(String, String)],
  baseline~ : Array[String] = [],
) -> EnvFile raise WorkspaceError {
  check_env_name(name)
  let path = env_file_path(root, name)
  let exists = try @fs.exists(path) catch {
    _ => false
  } noraise {
    ok => ok
  }
  let existing = if exists {
    load_env(root, name)
  } else {
    EnvFile::new(name, [])
  }
  let merged = @collection.merge_variables(existing.values, pairs, baseline~)
  let saved : EnvFile = { name, values: merged, extra: existing.extra, }
  save_env(root, saved)
  saved
}

///|
/// 保存一份环境文件的变量条目（支持 `type: "secret"` 标记）。
pub async fn save_env_variable_entries(
  root : String,
  name : String,
  entries : Array[(String, String, Bool)],
  baseline~ : Array[String] = [],
) -> EnvFile raise WorkspaceError {
  check_env_name(name)
  let path = env_file_path(root, name)
  let exists = try @fs.exists(path) catch {
    _ => false
  } noraise {
    ok => ok
  }
  let existing = if exists {
    load_env(root, name)
  } else {
    EnvFile::new(name, [])
  }
  let merged = @collection.merge_variable_entries(
    existing.values,
    entries,
    baseline~,
  )
  let saved : EnvFile = { name, values: merged, extra: existing.extra, }
  save_env(root, saved)
  saved
}
