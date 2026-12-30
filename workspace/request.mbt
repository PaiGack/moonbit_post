///|
/// 原生请求文件：`<ws>/.mpost/requests/<id>.json`，一条请求一个 json 文件。
///
/// ```json
/// {
///   "id": "req-3f2a9c1b7d40a1b2",
///   "name": "login",
///   "request": { "method": "POST", "url": { "raw": "{{baseUrl}}/login" } },
///   "assertions": ["status == 200"],
///   "source": "api/postman_collection.json",
///   "folder": ["auth", "admin"]
/// }
/// ```
/// `folder` 是原生请求在侧栏里的嵌套文件夹路径（空 / 缺省 = 顶层），
/// 新请求保存时写入；编辑请求时保留原位。
///
/// `request` 就是 `collection.Request` 的那套 JSON 形态（写出见 `collection/emit.mbt`），
/// 未知字段原样留在 `extra` 里；`assertions` 是 `collection.parse_script` 认的原始脚本行。
/// 文件里有、本层不认识的顶层字段同样进 `extra`，写回时原样带回去。

///|

///|
/// 一条原生请求。`source` 指向导入源（`workspace.json` 的 `sources[].source`），
/// 原生新建的请求为 `None`；`folder` 是原生请求在侧栏里的文件夹路径。
pub struct NativeRequest {
  id : String
  name : String
  request : @collection.Request
  assertions : Array[String]
  source : String?
  folder : Array[String]
  extra : Map[String, Json]
}

///|
pub fn NativeRequest::new(
  id : String,
  name : String,
  request : @collection.Request,
) -> NativeRequest {
  {
    id,
    name,
    request,
    assertions: [],
    source: None,
    folder: [],
    extra: Map([]),
  }
}

///|
pub fn NativeRequest::to_json(self : NativeRequest) -> Json {
  let m : Map[String, Json] = Map([])
  m.set("id", Json::string(self.id))
  m.set("name", Json::string(self.name))
  m.set("request", self.request.to_json())
  if self.assertions.length() > 0 {
    m.set("assertions", Json::array(self.assertions.map(Json::string)))
  }
  match self.source {
    Some(source) => m.set("source", Json::string(source))
    None => ()
  }
  if !self.folder.is_empty() {
    m.set("folder", Json::array(self.folder.map(Json::string)))
  }
  put_extra(m, self.extra)
  Json::object(m)
}

///|
/// JSON → `NativeRequest`。结构不对（不是对象、缺 `request`）返回 `None`，
/// 让调用方报 `InvalidJson`；字段类型不对退回默认值，未知字段进 `extra`。
pub fn NativeRequest::from_json(json : Json) -> NativeRequest? {
  let m = match json {
    Object(m) => m
    _ => return None
  }
  let request = match m.get("request") {
    Some(req_json) =>
      match @collection.request_from_json(req_json) {
        Some(req) => req
        None => return None
      }
    None => return None
  }
  Some({
    id: text_or(m, "id", ""),
    name: text_or(m, "name", ""),
    request,
    assertions: strings_of(m, "assertions"),
    source: field_text(m, "source"),
    folder: strings_of(m, "folder"),
    extra: unknown_of(m, [
      "id", "name", "request", "assertions", "source", "folder",
    ]),
  })
}

///|
/// 请求文件路径：`<ws>/.mpost/requests/<id>.json`。id 不合法直接抛 `InvalidId`。
pub fn request_path(root : String, id : String) -> String raise WorkspaceError {
  check_id(id)
  join_path(requests_dir(root), id + ".json")
}

///|
/// 写一条请求：`requests/<id>.json`。id 不合法、写不了都抛 `WorkspaceError`。
pub async fn save_request(
  root : String,
  req : NativeRequest,
) -> Unit raise WorkspaceError {
  let path = request_path(root, req.id)
  ensure_dir(requests_dir(root))
  write_json_file(path, req.to_json())
}

///|
/// 读一条请求。文件不存在 / 坏 json / 结构不对都是 `WorkspaceError`，不 panic。
pub async fn load_request(
  root : String,
  id : String,
) -> NativeRequest raise WorkspaceError {
  let path = request_path(root, id)
  let json = read_json_file(path)
  match NativeRequest::from_json(json) {
    Some(req) => { ..req, id, } // 文件名是权威 id，文件里的 `id` 以它为准
    None => raise InvalidJson(path~, message="not a request file")
  }
}

///|
/// 列 `requests/` 下的 id（去掉 `.json` 后缀，按名字排序）。目录不存在返回空数组。
pub async fn list_request_ids(
  root : String,
) -> Array[String] raise WorkspaceError {
  let dir = requests_dir(root)
  let exists = try (@fs.kind(dir) is Directory) catch {
    _ => false
  } noraise {
    ok => ok
  }
  if !exists {
    return []
  }
  let names = @fs.readdir(dir, sort=true) catch {
    err => raise ReadFailed(path=dir, message=err.to_string())
  }
  names.filter_map(fn(name) {
    match name.strip_suffix(".json") {
      Some(stem) => {
        let id = stem.to_owned()
        if is_valid_id(id) {
          Some(id)
        } else {
          None
        }
      }
      None => None
    }
  })
}

///|
/// 删一条请求。文件本来就不在也算成功（幂等）。
pub async fn remove_request(
  root : String,
  id : String,
) -> Unit raise WorkspaceError {
  let path = request_path(root, id)
  @fs.remove(path, allow_missing=true) catch {
    err => raise WriteFailed(path~, message=err.to_string())
  }
}
