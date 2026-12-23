///|
/// HTTP 头。请求与响应共用：名字保持调用方给的原始大小写，
/// 查找时按大小写不敏感比较。

///|

///|
pub struct Header {
  name : String
  value : String
}

///|
pub fn Header::new(name : String, value : String) -> Header {
  { name, value, }
}

///|
/// 大小写不敏感地比较两个头名。
pub fn header_name_eq(a : String, b : String) -> Bool {
  a.to_lower() == b.to_lower()
}

///|
/// 取同名头的所有值（保持出现顺序）。
pub fn headers_named(headers : Array[Header], name : String) -> Array[String] {
  let out : Array[String] = []
  for h in headers {
    if header_name_eq(h.name, name) {
      out.push(h.value)
    }
  }
  out
}

///|
/// 取同名头并合并成一个值：多值用 `", "` 连接（RFC 7230 允许的合并方式）。
pub fn header_merged(headers : Array[Header], name : String) -> String? {
  let values = headers_named(headers, name)
  if values.is_empty() {
    None
  } else {
    Some(values.join(", "))
  }
}
