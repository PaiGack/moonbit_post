///|
/// 读 `Json` 的一薄层访问器。`collection/parse.mbt` 里也有一份私有的同款，
/// 量太小不值得为此单开一个包，就各留一份。
///
/// 约定与 Postman 那边一致：**尽力而为**，字段类型不对就当缺省，不抛错。

///|
/// 取对象成员（不是对象就 `None`）。
fn field_of(json : Json?, key : String) -> Json? {
  match json {
    Some(Object(m)) => m.get(key)
    _ => None
  }
}

///|
/// 取对象的全部成员（不是对象就空表）。
fn members_of(json : Json?) -> Map[String, Json] {
  match json {
    Some(Object(m)) => m
    _ => Map([])
  }
}

///|
/// 取值当字符串：标量按字面量，对象 / 数组给 `None`。
fn text_of(json : Json?) -> String? {
  match json {
    Some(String(s)) => Some(s)
    Some(Number(d, ..)) => Some(double_text(d))
    Some(True) => Some("true")
    Some(False) => Some("false")
    _ => None
  }
}

///|
/// 整数值的 double 不输出 `.0`。
fn double_text(d : Double) -> String {
  if d == d.floor() && d.abs() < 1.0e15 && !d.is_nan() {
    d.to_int64().to_string()
  } else {
    d.to_string()
  }
}

///|
fn text_or(json : Json?, default : String) -> String {
  match text_of(json) {
    Some(s) => s
    None => default
  }
}

///|
fn bool_or(json : Json?, default : Bool) -> Bool {
  match json {
    Some(True) => true
    Some(False) => false
    _ => default
  }
}

///|
fn array_of(json : Json?) -> Array[Json] {
  match json {
    Some(Array(items)) => items
    _ => []
  }
}
