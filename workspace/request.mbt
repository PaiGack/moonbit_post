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
///   "source_key": "id:item-1"
/// }
/// ```
///
/// `request` 就是 `collection.Request` 的那套 JSON 形态（写出见 `collection/emit.mbt`），
/// 未知字段原样留在 `extra` 里；`assertions` 是 `collection.parse_script` 认的原始脚本行。
/// 文件里有、本层不认识的顶层字段同样进 `extra`，写回时原样带回去。

///|

///|
/// 一条原生请求。`source`/`source_key` 指向导入源与来源项稳定键（原生新建为
/// `None`）；层级位置由工作区权威树决定，请求文件不保存 `folder`。
pub struct NativeRequest {
  id : String
  name : String
  request : @collection.Request
  assertions : Array[String]
  source : String?
  source_key : String?
  extra : Map[String, Json]
  /// 与磁盘文件同步的临时状态（不序列化）：加载时文件 hash，保存后更新
  sync_state : Map[String, String]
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
    source_key: None,
    extra: Map([]),
    sync_state: Map([]),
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
  match self.source_key {
    Some(key) => m.set("source_key", Json::string(key))
    None => ()
  }
  put_extra(m, self.extra)
  Json::object(m)
}

///|
/// 严格解码请求文件；结构 / 字段类型不对抛 `InvalidJson`。
fn decode_request(
  json : Json,
  path : String,
) -> NativeRequest raise WorkspaceError {
  let m = strict_object(json, path)
  let request = match m.get("request") {
    Some(req_json) =>
      match @collection.request_from_json(req_json) {
        Some(req) => req
        None => raise InvalidJson(path~, message="field `request` is invalid")
      }
    None => raise InvalidJson(path~, message="missing `request`")
  }
  let id = match strict_text_field(m, "id", path) {
    Some(id) => id
    None => ""
  }
  let name = match strict_text_field(m, "name", path) {
    Some(name) => name
    None => ""
  }
  check_name_limit(name, path, "request name")
  let assertions : Array[String] = []
  match strict_array_field(m, "assertions", path) {
    Some(items) =>
      for item in items {
        match item {
          String(line) => assertions.push(line)
          _ =>
            raise InvalidJson(
              path~,
              message="field `assertions` must contain strings",
            )
        }
      }
    None => ()
  }
  let source = strict_text_field(m, "source", path)
  let source_key = strict_text_field(m, "source_key", path)
  match source_key {
    Some(key) => check_source_key_limit(key, path)
    None => ()
  }
  {
    id,
    name,
    request,
    assertions,
    source,
    source_key,
    extra: unknown_of(m, [
      "id", "name", "request", "assertions", "source", "source_key",
    ]),
    sync_state: Map([]),
  }
}

///|
/// 宽容版 JSON → `NativeRequest`（测试 / 兼容调用）；结构不对返回 `None`。
pub fn NativeRequest::from_json(json : Json) -> NativeRequest? {
  try Some(decode_request(json, "<request>")) catch {
    _ => None
  } noraise {
    parsed => parsed
  }
}

///|
/// 请求文件路径：`<ws>/.mpost/requests/<id>.json`。id 不合法直接抛 `InvalidId`。
pub fn request_path(root : String, id : String) -> String raise WorkspaceError {
  check_id(id)
  join_path(requests_dir(root), id + ".json")
}

///|
/// 写一条请求：`requests/<id>.json`。id 不合法、写不了或加载后磁盘文件被外部
/// 改动（sha256 不匹配）都抛 `WorkspaceError`。
pub async fn save_request(
  root : String,
  req : NativeRequest,
) -> Unit raise WorkspaceError {
  let path = request_path(root, req.id)
  check_name_limit(req.name, path, "request name")
  match req.source_key {
    Some(key) => check_source_key_limit(key, path)
    None => ()
  }
  ensure_dir(requests_dir(root))
  check_file_conflict(path, req.sync_state, max_request_bytes, "request file")
  let text = req.to_json().stringify(indent=2) + "\n"
  write_text_file_atomic(root, path, text)
  req.sync_state.set("hash", sha256_hex(@utf8.encode(text)))
}

///|
/// 读一条请求。文件不存在 / 坏 json / 结构不对都是 `WorkspaceError`，不 panic。
pub async fn load_request(
  root : String,
  id : String,
) -> NativeRequest raise WorkspaceError {
  let path = request_path(root, id)
  let text = read_text_file_limited(path, max_request_bytes)
  if json_nesting_exceeded(text, max_json_depth) {
    raise InvalidJson(
      path~,
      message="json nesting depth exceeds " + max_json_depth.to_string(),
    )
  }
  let json = @json.parse(text[:]) catch {
    err => raise InvalidJson(path~, message=err.to_string())
  }
  let req = decode_request(json, path)
  req.sync_state.set("hash", sha256_hex(@utf8.encode(text)))
  { ..req, id, } // 文件名是权威 id，文件里的 `id` 以它为准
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
