///|
/// `$ref` / JSON 指针。只解文档**内部**的引用（`#/components/schemas/Pet`、
/// `#/definitions/Pet`、`#/parameters/PetId`）；`./other.yaml#/...` 这类外部引用
/// 一律当解不出来（返回 `Null`），由上层按「字段缺省」处理，不中断整份导入。

///|
/// JSON 指针取值。支持 `~1` → `/`、`~0` → `~` 反转义与百分号解码。
fn pointer_get(root : Json, pointer : String) -> Json? {
  let mut cur = root
  let trimmed = if pointer.has_prefix("#") { pointer[1:] } else { pointer }
  if trimmed == "" || trimmed == "/" {
    return Some(root)
  }
  for raw_seg in trimmed.split("/") {
    if raw_seg == "" {
      continue
    }
    let seg = unescape_pointer_segment(
      percent_decode_segment(raw_seg.to_owned()),
    )
    match cur {
      Object(m) =>
        match m.get(seg) {
          Some(next) => cur = next
          None => return None
        }
      Array(items) => {
        let parsed : Int32? = try @string.parse_int(seg, radix=10) catch {
          _ => None
        } noraise {
          n => Some(n)
        }
        match parsed {
          Some(n) if n >= 0 && n < items.length() => cur = items[n]
          _ => return None
        }
      }
      _ => return None
    }
  }
  Some(cur)
}

///|
fn unescape_pointer_segment(seg : String) -> String {
  let buf = StringBuilder()
  let mut i = 0
  while i < seg.length() {
    match seg.at(i).to_char() {
      Some('~') =>
        match seg.at(i + 1).to_char() {
          Some('1') => {
            buf.write_char('/')
            i = i + 2
          }
          Some('0') => {
            buf.write_char('~')
            i = i + 2
          }
          _ => {
            buf.write_char('~')
            i = i + 1
          }
        }
      Some(c) => {
        buf.write_char(c)
        i = i + 1
      }
      None => break
    }
  }
  buf.to_string()
}

///|
/// 指针里的 `%20` 这类转义：只处理 `%XX`，其余原样。
fn percent_decode_segment(seg : String) -> String {
  let buf = StringBuilder()
  let mut i = 0
  while i < seg.length() {
    if seg.at(i).to_char() is Some('%') && i + 2 < seg.length() {
      match (hex_val(seg, i + 1), hex_val(seg, i + 2)) {
        (Some(hi), Some(lo)) => {
          buf.write_char((hi * 16 + lo).to_int().unsafe_to_char())
          i = i + 3
          continue
        }
        _ => ()
      }
    }
    match seg.at(i).to_char() {
      Some(c) => buf.write_char(c)
      None => ()
    }
    i = i + 1
  }
  buf.to_string()
}

///|
fn hex_val(text : String, index : Int32) -> Int32? {
  match text.at(index).to_char() {
    Some(c) =>
      if c >= '0' && c <= '9' {
        Some(c.to_int() - '0'.to_int())
      } else if c >= 'a' && c <= 'f' {
        Some(c.to_int() - 'a'.to_int() + 10)
      } else if c >= 'A' && c <= 'F' {
        Some(c.to_int() - 'A'.to_int() + 10)
      } else {
        None
      }
    None => None
  }
}

///|
/// 解 `$ref`：一路跟到没有 `$ref` 为止（`$ref` 链 + 深度上限防环）。
/// 解不出来（外部引用 / 指针不存在）返回 `Null`。
fn resolve_ref(root : Json, json : Json, depth : Int32) -> Json {
  if depth > 32 {
    return Json::null()
  }
  match json {
    Object(m) =>
      match m.get("$ref") {
        Some(String(pointer)) =>
          if pointer.has_prefix("#") {
            match pointer_get(root, pointer) {
              Some(target) => resolve_ref(root, target, depth + 1)
              None => Json::null()
            }
          } else {
            // 外部文件引用：不支持，当缺省
            Json::null()
          }
        _ => json
      }
    _ => json
  }
}

///|
/// 把 `{var}` 换成 `{{var}}`（OpenAPI 的路径模板 / 服务器 URL 用的是单花括号），
/// 并把用到变量名报出来。已经是 `{{var}}` 的地方不动。
fn double_braces(text : String) -> (String, Array[String]) {
  let buf = StringBuilder()
  let names : Array[String] = []
  let mut i = 0
  while i < text.length() {
    match text.at(i).to_char() {
      Some('{') if i + 1 < text.length() &&
        text.at(i + 1).to_char() is Some('{') => {
        buf.write_string("{{")
        i = i + 2
      }
      Some('{') => {
        let mut j = i + 1
        let mut closed = -1
        while j < text.length() {
          match text.at(j).to_char() {
            Some('}') => {
              closed = j
              break
            }
            Some('{') => break
            _ => j = j + 1
          }
        }
        if closed > i + 1 {
          let name = text[i + 1:closed].to_owned()
          buf.write_string("{{")
          buf.write_string(name)
          buf.write_string("}}")
          if !names.contains(name) {
            names.push(name)
          }
          i = closed + 1
        } else {
          buf.write_char('{')
          i = i + 1
        }
      }
      Some(c) => {
        buf.write_char(c)
        i = i + 1
      }
      None => break
    }
  }
  (buf.to_string(), names)
}
