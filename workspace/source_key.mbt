///|
/// 导入源条目的稳定键（`source_key`）：文档自带 id 优先（`id:...`），否则按
/// 原路径名 + 同层序号（`path:<段>@<序号>/...`），重复键追加 `@2`/`@3`，超长
/// 时用 sha256 缩短，保证同一源内唯一且不用于文件名。

///|
fn encode_key_segment(segment : String) -> String {
  let data = @utf8.encode(segment)
  let out = StringBuilder()
  let hex = "0123456789abcdef"
  for i = 0; i < data.length(); i = i + 1 {
    let code = data[i].to_int()
    let is_lower = code >= 97 && code <= 122
    let is_upper = code >= 65 && code <= 90
    let is_digit = code >= 48 && code <= 57
    let keep = is_lower ||
      is_upper ||
      is_digit ||
      code == 95 ||
      code == 45 ||
      code == 46
    if keep {
      out.write_char(code.to_char().unwrap_or('?'))
    } else {
      out.write_string("%")
      out.write_char(hex.get_char(code / 16).unwrap_or('0'))
      out.write_char(hex.get_char(code % 16).unwrap_or('0'))
    }
  }
  out.to_string()
}

///|
fn shorten_source_key(key : String, prefix_len : Int32) -> String {
  if @utf8.encode(key).length() <= max_source_key_bytes {
    return key
  }
  let digest = sha256_hex(@utf8.encode(key))
  let short = digest[:40].to_owned()
  if prefix_len == 3 {
    "idh:" + short
  } else {
    "ph:" + short
  }
}

///|
fn unique_source_key(base : String, used : Map[String, Int32]) -> String {
  let count = match used.get(base) {
    Some(n) => n
    None => 0
  }
  used.set(base, count + 1)
  let raw = if count == 0 { base } else { base + "@" + (count + 1).to_string() }
  shorten_source_key(raw, if raw.has_prefix("id:") { 3 } else { 3 })
}

///|
fn path_source_key(
  name : String,
  path_prefix : String,
  ordinal : Int32,
) -> String {
  let seg = encode_key_segment(name) + "@" + ordinal.to_string()
  let raw = if path_prefix == "" { seg } else { path_prefix + "/" + seg }
  shorten_source_key("path:" + raw, 5)
}

///|
fn item_base_key(
  item : @collection.Item,
  path_prefix : String,
  ordinal : Int32,
) -> String {
  let path_key = path_source_key(item.name, path_prefix, ordinal)
  match item.id {
    Some(id) if id.trim() != "" => {
      let key = shorten_source_key("id:" + id, 3)
      key
    }
    _ => path_key
  }
}

///|
fn walk_collection_keys(
  items : Array[@collection.Item],
  index_prefix : String,
  path_prefix : String,
  out : Array[(String, String)],
  used : Map[String, Int32],
) -> Unit {
  for i, item in items {
    let ordinal = i + 1
    let index = index_prefix + "/" + ordinal.to_string()
    let path_root = path_source_key(item.name, path_prefix, ordinal)
    // 目录/请求基路径去掉 `path:` 前缀供子级拼接
    let child_path_prefix = match path_root.strip_prefix("path:") {
      Some(rest) => rest.to_owned()
      None => encode_key_segment(item.name) + "@" + ordinal.to_string()
    }
    let base = item_base_key(item, path_prefix, ordinal)
    let key = unique_source_key(base, used)
    out.push((index, key))
    if item.is_folder() {
      walk_collection_keys(item.items, index, child_path_prefix, out, used)
    }
  }
}

///|
/// 为整份 collection 计算有序的 `(index_path, source_key)`；
/// `index_path` 用 `/1/2` 形式标出每层序号。
fn compute_collection_keys(
  items : Array[@collection.Item],
) -> Array[(String, String)] {
  let out : Array[(String, String)] = []
  let used : Map[String, Int32] = Map([])
  walk_collection_keys(items, "", "", out, used)
  out
}

///|
fn walk_legacy_node_keys(
  nodes : Array[SourceTreeNode],
  index_prefix : String,
  path_prefix : String,
  out : Array[(String, String)],
  used : Map[String, Int32],
) -> Unit {
  for i, node in nodes {
    let ordinal = i + 1
    let index = index_prefix + "/" + ordinal.to_string()
    let path_root = path_source_key(node.name, path_prefix, ordinal)
    let child_path_prefix = match path_root.strip_prefix("path:") {
      Some(rest) => rest.to_owned()
      None => encode_key_segment(node.name) + "@" + ordinal.to_string()
    }
    let base = path_source_key(node.name, path_prefix, ordinal)
    let key = unique_source_key(base, used)
    out.push((index, key))
    if node.request_id is None {
      walk_legacy_node_keys(node.items, index, child_path_prefix, out, used)
    }
  }
}

///|
/// 快照不可用时，按 v1 保存的 `SourceTreeNode` 名字路径计算兜底键。
fn compute_legacy_node_keys(
  nodes : Array[SourceTreeNode],
) -> Array[(String, String)] {
  let out : Array[(String, String)] = []
  let used : Map[String, Int32] = Map([])
  walk_legacy_node_keys(nodes, "", "", out, used)
  out
}
