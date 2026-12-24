///|
/// 导入文档的「底层数据」层：把一份**文本**变成统一的 `@json.Json`，
/// 并判断它是哪种接口描述文档。
///
/// 为什么只抽象这一层、不另造一个 `Value` 类型：
///
/// - YAML 与 JSON 在这里汇流（YAML 只是「另一种写法」），下游 `openapi/`
///   的所有逻辑只认 `Json`，与来源格式无关；
/// - Postman Collection 也是 `Json`，`collection` 包的入口同样是 `Json`；
/// - 再包一层自有 Value 只会多出双向转换，收益为零。
///
/// 于是「底层数据抽象」= `parse_document`（文本 → Json，认 JSON / YAML）
/// + `kind_of`（Json → 哪种文档）。两件事各只在一处做。

///|
/// 文档层错误。
pub suberror DocumentError {
  /// 文本既不是合法 JSON 也不是合法 YAML
  InvalidDocument(String)
  /// 是 OpenAPI / Swagger 文档，但版本不认识
  UnsupportedDocument(String)
  /// 结构不对（根不是对象、缺版本字段之类）
  BadDocument(String)
}

///|
impl Show for DocumentError with fn to_string(self) {
  match self {
    InvalidDocument(msg) => "invalid document: " + msg
    UnsupportedDocument(msg) => "unsupported document: " + msg
    BadDocument(msg) => "bad document: " + msg
  }
}

///|
/// 认识的三代接口描述文档。
#derive(Eq, Debug)
pub(all) enum DocKind {
  /// Swagger 2.0（`swagger: "2.0"`）
  Swagger2
  /// OpenAPI 3.0.x
  OpenApi30
  /// OpenAPI 3.1.x
  OpenApi31
}

///|
pub fn DocKind::label(self : DocKind) -> String {
  match self {
    Swagger2 => "swagger-2.0"
    OpenApi30 => "openapi-3.0"
    OpenApi31 => "openapi-3.1"
  }
}

///|
/// 文本 → `Json`。先按 JSON 解，不行再当 YAML 解（YAML 是 JSON 的超集，
/// 所以一份合法 JSON 一定不会走到 YAML 那一步）。
///
/// 空文档也当 `InvalidDocument`：`load_from_string` 对空输入返回空文档列表，
/// 这里必须自己判一下，不能拿 `docs[0]`。
pub fn parse_document(text : StringView) -> Json raise DocumentError {
  let as_json : Json? = try @json.parse(text) catch {
    _ => None
  } noraise {
    value => Some(value)
  }
  match as_json {
    Some(value) => value
    None =>
      try yaml_to_json(text) catch {
        err =>
          raise InvalidDocument(
            "neither JSON nor YAML: " + yaml_error_text(err),
          )
      } noraise {
        docs =>
          match docs {
            [] => raise InvalidDocument("empty document")
            [first, ..] => first
          }
      }
  }
}

///|
/// YAML 解析错误的可读文本（`YamlError` 没有 `Show`，只有 `Debug`）。
fn yaml_error_text(err : @yaml.YamlError) -> String {
  match err {
    @yaml.YamlError(info~, mark~) =>
      info +
      " at line " +
      (mark.line + 1).to_string() +
      ", col " +
      mark.col.to_string()
  }
}

///|
/// 认文档：是 OpenAPI / Swagger 就返回种类，不是（例如 Postman collection）
/// 返回 `None`；是但版本不认识就抛 `UnsupportedDocument`。
pub fn kind_of(json : Json) -> DocKind? raise DocumentError {
  guard json is Object(m) else { return None }
  match m.get("swagger") {
    Some(String(v)) =>
      if v.has_prefix("2") {
        return Some(Swagger2)
      } else {
        raise UnsupportedDocument("swagger " + v + " (only 2.0 is supported)")
      }
    _ => ()
  }
  match m.get("openapi") {
    Some(String(v)) => {
      if v.has_prefix("3.1") {
        return Some(OpenApi31)
      }
      if v.has_prefix("3.0") {
        return Some(OpenApi30)
      }
      raise UnsupportedDocument(
        "openapi " + v + " (only 3.0 / 3.1 are supported)",
      )
    }
    Some(Null) | None => None
    Some(other) => raise UnsupportedDocument("openapi: " + other.stringify())
  }
}

///|
/// 文档里的版本号原文（`swagger: "2.0"` / `openapi: "3.0.3"`）。
pub fn version_text(json : Json) -> String {
  guard json is Object(m) else { return "" }
  match m.get("swagger") {
    Some(String(v)) => v
    _ =>
      match m.get("openapi") {
        Some(String(v)) => v
        _ => ""
      }
  }
}
