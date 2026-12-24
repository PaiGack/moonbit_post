///|
/// 读 JSON 的一薄层访问器（工作区内部用）：尽力而为，类型不对当缺省，不抛错。

///|
fn field_text(m : Map[String, Json], key : String) -> String? {
  match m.get(key) {
    Some(String(s)) => Some(s)
    _ => None
  }
}

///|
fn text_or(m : Map[String, Json], key : String, default : String) -> String {
  match field_text(m, key) {
    Some(s) => s
    None => default
  }
}

///|
fn int_or(m : Map[String, Json], key : String, default : Int32) -> Int32 {
  match m.get(key) {
    Some(Number(d, ..)) => d.to_int()
    _ => default
  }
}

///|
fn array_or(m : Map[String, Json], key : String) -> Array[Json] {
  match m.get(key) {
    Some(Array(items)) => items
    _ => []
  }
}

///|
fn strings_of(m : Map[String, Json], key : String) -> Array[String] {
  array_or(m, key).map(fn(x) {
    match x {
      String(s) => s
      _ => ""
    }
  })
}

///|
/// 取 `m` 里不在 `known` 列表中的字段，原样保留。
fn unknown_of(
  m : Map[String, Json],
  known : Array[String],
) -> Map[String, Json] {
  let extra : Map[String, Json] = Map([])
  for key, value in m {
    if !known.contains(key) {
      extra.set(key, value)
    }
  }
  extra
}

///|
/// 未知字段补进对象：跳过已知字段占用的键，按键名排序保证输出稳定。
fn put_extra(m : Map[String, Json], extra : Map[String, Json]) -> Unit {
  let keys = extra.keys().to_array()
  keys.sort()
  for key in keys {
    if m.contains(key) {
      continue
    }
    match extra.get(key) {
      Some(value) => m.set(key, value)
      None => ()
    }
  }
}

///|
fn has_number(m : Map[String, Json], key : String) -> Bool {
  match m.get(key) {
    Some(Number(_, ..)) => true
    _ => false
  }
}
