///|
/// v1 → v2 内存迁移：仅由 `load_workspace` 调用，不写盘；首次 `save_workspace`
/// 才会落成 v2（覆盖前备份原文件）。

///|
fn fresh_folder_id(used : Map[String, Unit]) -> String {
  let mut id = new_dir_id()
  while used.contains(id) {
    id = new_dir_id()
  }
  used.set(id, ())
  id
}

///|
fn ensure_migrated_folder(
  children : Array[WorkspaceNode],
  name : String,
  used_ids : Map[String, Unit],
) -> (String, Array[WorkspaceNode]) {
  for node in children {
    if node.is_folder() && node.name == name {
      return (node.id, node.children)
    }
  }
  let id = fresh_folder_id(used_ids)
  let folder_children : Array[WorkspaceNode] = []
  children.push(WorkspaceNode::folder(id, name, folder_children))
  (id, folder_children)
}

///|
fn ensure_folder_path(
  children : Array[WorkspaceNode],
  path : Array[String],
  index : Int32,
  used_ids : Map[String, Unit],
) -> Array[WorkspaceNode] {
  if index >= path.length() {
    return children
  }
  let (_, next) = ensure_migrated_folder(children, path[index], used_ids)
  ensure_folder_path(next, path, index + 1, used_ids)
}

///|
fn v1_tree_has_live_request(
  nodes : Array[SourceTreeNode],
  natives : Map[String, NativeRequest],
  seen : Map[String, Unit],
) -> Bool {
  for node in nodes {
    match node.request_id {
      Some(id) => if natives.contains(id) && !seen.contains(id) { return true }
      None =>
        if v1_tree_has_live_request(node.items, natives, seen) {
          return true
        }
    }
  }
  false
}

///|
fn merge_v1_source_nodes(
  nodes : Array[SourceTreeNode],
  index_prefix : String,
  target : Array[WorkspaceNode],
  used_ids : Map[String, Unit],
  natives : Map[String, NativeRequest],
  seen : Map[String, Unit],
  node_at : Map[String, String],
) -> Unit {
  for i, node in nodes {
    let index = index_prefix + "/" + (i + 1).to_string()
    match node.request_id {
      Some(id) =>
        if natives.contains(id) && !seen.contains(id) {
          seen.set(id, ())
          target.push(WorkspaceNode::request(id))
          node_at.set(index, id)
        }
      None => {
        let (folder_id, children) = ensure_migrated_folder(
          target,
          node.name,
          used_ids,
        )
        node_at.set(index, folder_id)
        merge_v1_source_nodes(
          node.items,
          index,
          children,
          used_ids,
          natives,
          seen,
          node_at,
        )
      }
    }
  }
}

///|
async fn load_v1_reference_items(
  root : String,
  legacy_ref : SourceRefV1,
) -> Array[@collection.Item]? noraise {
  if !is_valid_id(legacy_ref.hash) {
    return None
  }
  let snap : ImportSnapshot? = try
    Some(load_snapshot(root, legacy_ref.hash))
  catch {
    _ => None
  } noraise {
    s => s
  }
  match snap {
    None => None
    Some(snapshot) => {
      let parsed : @collection.Collection? = try
        Some(@collection.parse_collection(snapshot.collection))
      catch {
        _ => None
      } noraise {
        c => c
      }
      match parsed {
        Some(collection) => Some(collection.items)
        None => None
      }
    }
  }
}

///|
fn collect_request_keys_in_order(
  items : Array[@collection.Item],
  index_prefix : String,
  key_map : Map[String, String],
  out : Array[String],
) -> Unit {
  for i, item in items {
    let index = index_prefix + "/" + (i + 1).to_string()
    if item.is_folder() {
      collect_request_keys_in_order(item.items, index, key_map, out)
    } else {
      match key_map.get(index) {
        Some(key) => out.push(key)
        None => ()
      }
    }
  }
}

///|
fn keys_to_map(ordered : Array[(String, String)]) -> Map[String, String] {
  let map : Map[String, String] = Map([])
  for entry in ordered {
    map.set(entry.0, entry.1)
  }
  map
}

///|
async fn migrate_v1_workspace(
  root : String,
  json : Json,
  path : String,
) -> Workspace raise WorkspaceError {
  let v1 = decode_v1_workspace(json, path)
  let request_ids = list_request_ids(root)
  let natives : Map[String, NativeRequest] = Map([])
  let folders : Map[String, Array[String]] = Map([])
  for id in request_ids {
    let p = request_path(root, id)
    let text : String? = try
      Some(read_text_file_limited(p, max_request_bytes))
    catch {
      _ => None
    } noraise {
      t => t
    }
    match text {
      None => ()
      Some(text) => {
        let raw : Json? = try Some(@json.parse(text[:])) catch {
          _ => None
        } noraise {
          j => j
        }
        match raw {
          None => ()
          Some(raw) => {
            let folder = match legacy_request_folder(raw) {
              Some(folder) => folder
              None => []
            }
            let decoded : NativeRequest? = try
              Some(decode_request(raw, p))
            catch {
              _ => None
            } noraise {
              r => r
            }
            match decoded {
              Some(req) => {
                natives.set(id, { ..req, id, })
                folders.set(id, folder)
              }
              None => ()
            }
          }
        }
      }
    }
  }
  let tree : Array[WorkspaceNode] = []
  let used_ids : Map[String, Unit] = Map([])
  let seen : Map[String, Unit] = Map([])
  // 原生请求（source == None）按 folder 名字路径插节点，顺序与 v1 一致。
  for id in request_ids {
    match natives.get(id) {
      Some(native) if native.source is None => {
        let folder = match folders.get(id) {
          Some(f) => f
          None => []
        }
        let target = ensure_folder_path(tree, folder, 0, used_ids)
        target.push(WorkspaceNode::request(id))
        seen.set(id, ())
      }
      _ => ()
    }
  }
  let refs : Map[String, SourceRefV1] = Map([])
  let source_order : Array[String] = []
  for source in v1.sources {
    if !refs.contains(source.source) {
      refs.set(source.source, source)
      source_order.push(source.source)
    }
  }
  for id in request_ids {
    match natives.get(id) {
      Some(native) =>
        match native.source {
          Some(source) if !source_order.contains(source) =>
            source_order.push(source)
          _ => ()
        }
      None => ()
    }
  }
  let new_sources : Array[SourceRef] = []
  for source_name in source_order {
    match refs.get(source_name) {
      Some(legacy_ref) => {
        let items_opt = load_v1_reference_items(root, legacy_ref)
        let key_ordered = match items_opt {
          Some(items) => compute_collection_keys(items)
          None => compute_legacy_node_keys(legacy_ref.tree)
        }
        let key_map = keys_to_map(key_ordered)
        let bindings : Array[SourceBinding] = []
        let fallback_ids : Array[String] = []
        if !legacy_ref.tree.is_empty() {
          let has_live = v1_tree_has_live_request(
              legacy_ref.tree,
              natives,
              seen,
            ) ||
            legacy_ref.ids.any(fn(id) {
              natives.get(id) is Some(n) &&
              n.source == Some(source_name) &&
              !seen.contains(id)
            }) ||
            request_ids.any(fn(id) {
              natives.get(id) is Some(n) &&
              n.source == Some(source_name) &&
              !seen.contains(id)
            })
          if has_live {
            let node_at : Map[String, String] = Map([])
            merge_v1_source_nodes(
              legacy_ref.tree,
              "",
              tree,
              used_ids,
              natives,
              seen,
              node_at,
            )
            // 老工作区里 tree 没记到但 ids / source 还挂着的请求：v1 会追加到源 top-level
            for id in legacy_ref.ids {
              match natives.get(id) {
                Some(n) if n.source == Some(source_name) && !seen.contains(id) => {
                  seen.set(id, ())
                  tree.push(WorkspaceNode::request(id))
                  fallback_ids.push(id)
                }
                _ => ()
              }
            }
            for id in request_ids {
              match natives.get(id) {
                Some(n) if n.source == Some(source_name) && !seen.contains(id) => {
                  seen.set(id, ())
                  tree.push(WorkspaceNode::request(id))
                  fallback_ids.push(id)
                }
                _ => ()
              }
            }
            for entry in key_ordered {
              match node_at.get(entry.0) {
                Some(node_id) =>
                  bindings.push(SourceBinding::new(entry.1, node_id))
                None => ()
              }
            }
            // fallback 顶层请求没有 tree index：按 collection 请求键顺序配对
            if !fallback_ids.is_empty() {
              match items_opt {
                Some(items) => {
                  let request_keys : Array[String] = []
                  collect_request_keys_in_order(
                    items, "", key_map, request_keys,
                  )
                  let base = request_keys.length() - fallback_ids.length()
                  for i, id in fallback_ids {
                    let idx = base + i
                    if idx >= 0 && idx < request_keys.length() {
                      bindings.push(SourceBinding::new(request_keys[idx], id))
                    }
                  }
                }
                None => ()
              }
            }
          }
        } else {
          // 老工作区无 tree：按 ids 顺序 + 孤儿兜底平铺到源 top-level
          for id in legacy_ref.ids {
            match natives.get(id) {
              Some(n) if n.source == Some(source_name) && !seen.contains(id) => {
                seen.set(id, ())
                tree.push(WorkspaceNode::request(id))
                fallback_ids.push(id)
              }
              _ => ()
            }
          }
          for id in request_ids {
            match natives.get(id) {
              Some(n) if n.source == Some(source_name) && !seen.contains(id) => {
                seen.set(id, ())
                tree.push(WorkspaceNode::request(id))
                fallback_ids.push(id)
              }
              _ => ()
            }
          }
          if !fallback_ids.is_empty() {
            match items_opt {
              Some(items) => {
                let request_keys : Array[String] = []
                collect_request_keys_in_order(items, "", key_map, request_keys)
                for i, id in fallback_ids {
                  if i < request_keys.length() {
                    bindings.push(SourceBinding::new(request_keys[i], id))
                  }
                }
              }
              None => ()
            }
          }
        }
        let safe_hash = if is_valid_id(legacy_ref.hash) {
          legacy_ref.hash
        } else {
          sha256_hex(@utf8.encode(""))
        }
        new_sources.push({
          source: legacy_ref.source,
          hash: safe_hash,
          imported_at: legacy_ref.imported_at,
          bindings,
          removed: [],
          extra: legacy_ref.extra,
        })
      }
      None =>
        for id in request_ids {
          match natives.get(id) {
            Some(n) if n.source == Some(source_name) && !seen.contains(id) => {
              seen.set(id, ())
              tree.push(WorkspaceNode::request(id))
            }
            _ => ()
          }
        }
    }
  }
  {
    version: version_current,
    name: v1.name,
    variables: v1.variables,
    sources: new_sources,
    active_env: v1.active_env,
    settings: v1.settings,
    tree,
    extra: v1.extra,
    sync_state: Map([]),
  }
}
