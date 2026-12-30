///|
/// 构造器：结构体字段对外只读，`workspace` 内部各文件直接建；
/// 外部要用就一律走这里的构造器（与 `collection/build.mbt` 同款路子）。

///|
pub fn Workspace::with_name(self : Workspace, name : String) -> Workspace {
  { ..self, name, }
}

///|
pub fn Workspace::with_variables(
  self : Workspace,
  variables : Array[@collection.Variable],
) -> Workspace {
  { ..self, variables, }
}

///|
pub fn Workspace::with_sources(
  self : Workspace,
  sources : Array[SourceRef],
) -> Workspace {
  { ..self, sources, }
}

///|
/// 切激活环境（`None` = 不激活任何环境）。
pub fn Workspace::with_active_env(
  self : Workspace,
  active_env : String?,
) -> Workspace {
  { ..self, active_env, }
}

///|
/// 换 `settings` 段（请求默认限制）。
pub fn Workspace::with_settings(
  self : Workspace,
  settings : WorkspaceSettings,
) -> Workspace {
  { ..self, settings, }
}

///|
/// 追加一个未知字段（写回时原样带回去）。
pub fn Workspace::with_field(
  self : Workspace,
  key : String,
  value : Json,
) -> Workspace {
  let extra : Map[String, Json] = Map([])
  for k, v in self.extra {
    extra.set(k, v)
  }
  extra.set(key, value)
  { ..self, extra, }
}

///|
pub fn SourceRef::with_extra(
  self : SourceRef,
  key : String,
  value : Json,
) -> SourceRef {
  let extra : Map[String, Json] = Map([])
  for k, v in self.extra {
    extra.set(k, v)
  }
  extra.set(key, value)
  { ..self, extra, }
}

///|
pub fn NativeRequest::with_assertions(
  self : NativeRequest,
  assertions : Array[String],
) -> NativeRequest {
  { ..self, assertions, }
}

///|
pub fn NativeRequest::with_source(
  self : NativeRequest,
  source : String,
) -> NativeRequest {
  { ..self, source: Some(source), }
}

///|
/// 设定原生请求在侧栏里的文件夹路径（空数组 = 顶层）。
pub fn NativeRequest::with_folder(
  self : NativeRequest,
  folder : Array[String],
) -> NativeRequest {
  { ..self, folder, }
}

///|
/// 追加一个未知字段（写回时原样带回去）。
pub fn NativeRequest::with_field(
  self : NativeRequest,
  key : String,
  value : Json,
) -> NativeRequest {
  let extra : Map[String, Json] = Map([])
  for k, v in self.extra {
    extra.set(k, v)
  }
  extra.set(key, value)
  { ..self, extra, }
}

///|
/// 用新的名字 / 请求内容替换（`assertions` / `source` / `extra` 保留）。
pub fn NativeRequest::updated(
  self : NativeRequest,
  name : String,
  request : @collection.Request,
) -> NativeRequest {
  { ..self, name, request, }
}

///|
/// 从导入源引用里摘掉一个 id（删请求后用，别留悬空引用）；目录树里的
/// 对应叶子也摘掉，被删空的文件夹节点保留。
pub fn SourceRef::without_id(self : SourceRef, id : String) -> SourceRef {
  let tree : Array[SourceTreeNode] = []
  for node in self.tree {
    match node.without_request_id(id) {
      Some(kept) => tree.push(kept)
      None => ()
    }
  }
  { ..self, ids: self.ids.filter(fn(x) { x != id }), tree, }
}

///|
/// 换掉导入源保存的目录树。
pub fn SourceRef::with_tree(
  self : SourceRef,
  tree : Array[SourceTreeNode],
) -> SourceRef {
  { ..self, tree, }
}

///|
/// 从目录树里摘掉一条请求叶子；被删空的文件夹节点保留。
pub fn SourceTreeNode::without_request_id(
  self : SourceTreeNode,
  id : String,
) -> SourceTreeNode? {
  match self.request_id {
    Some(request_id) if request_id == id => None
    Some(_) => Some(self)
    None => {
      let items : Array[SourceTreeNode] = []
      for child in self.items {
        match child.without_request_id(id) {
          Some(kept) => items.push(kept)
          None => ()
        }
      }
      Some({ ..self, items, })
    }
  }
}

///|
/// 从每一处导入源引用里摘掉这个 id。
pub fn Workspace::without_request_id(
  self : Workspace,
  id : String,
) -> Workspace {
  { ..self, sources: self.sources.map(fn(s) { s.without_id(id) }), }
}
