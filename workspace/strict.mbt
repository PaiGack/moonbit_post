///|
/// 严格读取 JSON 已知字段的薄层：字段缺失返回 `None`，类型不对直接
/// `InvalidJson`（带字段名与文件路径），不做静默默认化。

///|
fn strict_object(
  json : Json,
  path : String,
) -> Map[String, Json] raise WorkspaceError {
  match json {
    Object(m) => m
    _ => raise InvalidJson(path~, message="root must be an object")
  }
}

///|
fn strict_text_field(
  m : Map[String, Json],
  key : String,
  path : String,
) -> String? raise WorkspaceError {
  match m.get(key) {
    None => None
    Some(String(s)) => Some(s)
    Some(_) =>
      raise InvalidJson(path~, message="field `\{key}` must be a string")
  }
}

///|
fn strict_bool_field(
  m : Map[String, Json],
  key : String,
  path : String,
) -> Bool? raise WorkspaceError {
  match m.get(key) {
    None => None
    Some(True) => Some(true)
    Some(False) => Some(false)
    Some(_) =>
      raise InvalidJson(path~, message="field `\{key}` must be a boolean")
  }
}

///|
fn strict_array_field(
  m : Map[String, Json],
  key : String,
  path : String,
) -> Array[Json]? raise WorkspaceError {
  match m.get(key) {
    None => None
    Some(Array(items)) => Some(items)
    Some(_) =>
      raise InvalidJson(path~, message="field `\{key}` must be an array")
  }
}

///|
fn strict_int64_field(
  m : Map[String, Json],
  key : String,
  path : String,
) -> Int64? raise WorkspaceError {
  match m.get(key) {
    None => None
    Some(Number(d, ..)) =>
      if d.is_nan() || d.is_inf() || d != d.floor() {
        raise InvalidJson(path~, message="field `\{key}` must be an integer")
      } else {
        Some(d.to_int64())
      }
    Some(_) =>
      raise InvalidJson(path~, message="field `\{key}` must be a number")
  }
}
