///|
/// schema → 示例值。请求体要一份「能直接发出去」的示例 JSON，
/// 取值优先级：文档里写明的示例 > 类型占位值。
///
/// 规则（三代版本文档共用；3.1 的 `type: ["string","null"]` 在 `type_name_of`
/// 里抹平）：
///
/// 1. `example` → `examples`（取第一个）→ `default` → `enum[0]`
/// 2. `allOf`：合并各分支的 `properties` 与 `required`（相当于 `oneOf` 都满足）
/// 3. `oneOf` / `anyOf`：取第一个分支
/// 4. `array`：给一个元素
/// 5. `object`：按 `properties` 生成，`additionalProperties` 是 schema 时塞一个 `"key"`
/// 6. 环检测（同一份 schema 再次进入就返回 `{}`），深度上限 8 层

///|
let max_depth : Int32 = 8

///|
fn example_of(root : Json, node : Json) -> Json {
  example_of_depth(root, node, [], 0)
}

///|
/// `seen` 是当前递归链上的指针（`$ref` 字符串），用来断环。
fn example_of_depth(
  root : Json,
  node : Json,
  seen : Array[String],
  depth : Int32,
) -> Json {
  if depth > max_depth {
    return Json::null()
  }
  let resolved = match node {
    Object(m) =>
      match m.get("$ref") {
        Some(String(pointer)) => {
          if seen.contains(pointer) {
            return Json::object(Map([]))
          }
          let target = pointer_get(root, pointer).unwrap_or(Json::null())
          let next_seen : Array[String] = []
          for s in seen {
            next_seen.push(s)
          }
          next_seen.push(pointer)
          return example_of_depth(root, target, next_seen, depth + 1)
        }
        _ => node
      }
    _ => node
  }
  let m = members_of(Some(resolved))
  // 1. 写明的示例优先
  match m.get("example") {
    Some(Null) | None => ()
    Some(v) => return v
  }
  match m.get("examples") {
    Some(Array(items)) => if items.length() > 0 { return items[0] }
    _ => ()
  }
  match m.get("default") {
    Some(Null) | None => ()
    Some(v) => return v
  }
  match m.get("enum") {
    Some(Array(items)) => if items.length() > 0 { return items[0] }
    _ => ()
  }
  // 3.1 `const`：固定值（包括 null）
  match m.get("const") {
    Some(v) => return v
    None => ()
  }
  // 2. allOf：合并成一个对象
  match m.get("allOf") {
    Some(Array(branches)) =>
      if branches.length() > 0 {
        let merged : Map[String, Json] = Map([])
        for branch in branches {
          match example_of_depth(root, branch, seen, depth + 1) {
            Object(sub) =>
              for k, v in sub {
                merged.set(k, v)
              }
            _ => ()
          }
        }
        return Json::object(merged)
      }
    _ => ()
  }
  // 3. oneOf / anyOf：取第一个分支
  for key in ["oneOf", "anyOf"] {
    match m.get(key) {
      Some(Array(branches)) =>
        if branches.length() > 0 {
          return example_of_depth(root, branches[0], seen, depth + 1)
        }
      _ => ()
    }
  }
  // 4/5. 按类型生成
  match m.get("properties") {
    Some(Object(props)) => return object_example(root, props, seen, depth)
    _ => ()
  }
  let type_name = type_name_of(m)
  match type_name {
    "array" =>
      match m.get("items") {
        Some(items) =>
          Json::array([example_of_depth(root, items, seen, depth + 1)])
        None => Json::array([])
      }
    "object" =>
      match m.get("additionalProperties") {
        Some(obj) if obj is Object(_) =>
          Json::object(
            Map([("key", example_of_depth(root, obj, seen, depth + 1))]),
          )
        _ => Json::object(Map([]))
      }
    "integer" => Json::number(0.0)
    "number" => Json::number(0.0)
    "boolean" => Json::boolean(true)
    "string" => Json::string(string_example(m))
    _ =>
      // 没有任何线索：对象里有 properties 也处理过了，这里给个 null
      Json::null()
  }
}

///|
/// 对象示例：`properties` 里每个字段都给一份，有 `example` 用 example，
/// 否则按类型占位（比留空方便用户改）。
fn object_example(
  root : Json,
  props : Map[String, Json],
  seen : Array[String],
  depth : Int32,
) -> Json {
  let out : Map[String, Json] = Map([])
  for key, prop in props {
    if read_only_prop(root, prop) {
      continue
    }
    out.set(key, example_of_depth(root, prop, seen, depth + 1))
  }
  Json::object(out)
}

///|
/// 请求方向的示例跳过 `readOnly: true` 字段（只有响应里才会带上）。
fn read_only_prop(root : Json, prop : Json) -> Bool {
  match resolve_ref(root, prop, 0) {
    Object(m) => bool_or(m.get("readOnly"), false)
    _ => false
  }
}

///|
/// 取类型名：`type` 可能是字符串，也可能是 3.1 的数组（`["string", "null"]`）。
fn type_name_of(m : Map[String, Json]) -> String {
  match m.get("type") {
    Some(String(t)) => t
    Some(Array(items)) => {
      for item in items {
        match item {
          String(t) if t != "null" => return t
          _ => ()
        }
      }
      ""
    }
    _ =>
      // 没写 type：靠 properties / items 猜
      match (m.get("properties"), m.get("items")) {
        (Some(_), _) => "object"
        (_, Some(_)) => "array"
        _ => ""
      }
  }
}

///|
/// 字符串示例：`format` 认识几个常见的，其余给 `"string"`。
fn string_example(m : Map[String, Json]) -> String {
  match m.get("format") {
    Some(String("date-time")) => "2024-01-01T00:00:00Z"
    Some(String("date")) => "2024-01-01"
    Some(String("uuid")) => "00000000-0000-0000-0000-000000000000"
    Some(String("email")) => "user@example.com"
    Some(String("uri")) | Some(String("url")) => "https://example.com"
    Some(String("byte")) => "c3RyaW5n"
    Some(String("binary")) => "string"
    Some(String("password")) => "string"
    _ => "string"
  }
}
