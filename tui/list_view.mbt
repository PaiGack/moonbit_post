// Derived from PaiGack/moonbit_dive tui/tree_view.mbt
// https://github.com/PaiGack/moonbit_dive/blob/main/tui/tree_view.mbt
// Apache-2.0 (见仓库根 LICENSE / NOTICE)
// 改写：数据源由 layer_tree 换成 collection（请求树）

///|
/// 交互式请求树：把 collection 的嵌套 item 拍平成一列可上下走的行，
/// 再叠上展开/折叠与光标。
///
/// 与 `tree_view.mbt`（来自 PaiGack/moonbit_dive tui）同构，只把数据源
/// 从 `layer_tree.FileTree` 换成 `collection.Collection`：
/// 「哪些行现在可见」一次性算出来，键盘只在数组上移光标，画面按游标重画。
#derive(Eq, Debug)
pub(all) struct Row {
  /// 层级路径（`auth/login`）；顶层项 depth 为 1
  path : String
  /// 显示名
  name : String
  /// 缩进层级（顶层为 1）
  depth : Int32
  /// 文件夹才有折叠概念
  is_folder : Bool
  /// 请求行的 HTTP 方法（大写）；文件夹给空串
  http_method : String
  /// 工作区请求 id（仅请求叶子；文件夹 / 非工作区项为 `None`）
  item_id : String?
  /// 稳定节点 id（工作区文件夹为 `dir-…`，请求为请求 id；非工作区为 `None`）
  node_id : String?
  /// 父文件夹节点键（顶层为 `None`；与 `stable_key()` 同一口径）
  parent_key : String?
  /// 所在文件夹的真实名称路径（文件夹行含自身，请求行是父目录；仅展示/过滤）
  folder : Array[String]
  /// 是否属于当前工作区树（一次性文件入口的 collection 为 false；工作区树里
  /// 原生与导入节点都带标记，新建请求可以继承其目录）
  is_native : Bool
}

///|
/// 请求树的视图状态。
///
/// `collapsed` 存「被收起的文件夹路径」而不是「展开过的」：新出现的文件夹
/// 默认展开，看 collection 时先看到全貌更符合直觉。
#derive(Debug)
pub(all) struct ListView {
  /// 全量行（不含折叠过滤）
  all_rows : Array[Row]
  /// 收起的文件夹路径
  mut collapsed : Map[String, Unit]
  /// 过滤后的可见行
  mut visible : Array[Row]
  /// 光标在 `visible` 里的下标
  mut cursor : Int32
  /// 垂直滚动偏移（可视区第一行对应 `visible` 的第几项）
  mut offset : Int32
  /// 可视区行数；由画帧时按布局回填，键盘翻页要用
  mut page_height : Int32
  /// 过滤串（`/` 输入的文本）；空串表示不过滤
  mut query : String
  /// 由 URL 派生为 WebSocket 的请求路径集合（列表树渲染青色 `WS` 徽标）
  ws_paths : Map[String, Unit]
}

///|
/// 从 collection 建请求树。顶层项的 depth 为 1，文件夹按 item 嵌套递归。
pub fn ListView::from_collection(
  collection : @collection.Collection,
) -> ListView {
  let rows : Array[Row] = []
  let ws_paths : Map[String, Unit] = Map([])
  walk_items(collection.items, "", 1, [], None, rows, ws_paths)
  let view = {
    all_rows: rows,
    collapsed: {},
    visible: [],
    cursor: 0,
    offset: 0,
    page_height: 0,
    query: "",
    ws_paths,
  }
  view.refresh()
  view
}

///|
/// 递归拍平 item：文件夹一行 + 子项各一行，保持 collection 里的原顺序。
fn walk_items(
  items : Array[@collection.Item],
  parent : String,
  depth : Int32,
  folder : Array[String],
  parent_key : String?,
  rows : Array[Row],
  ws_paths : Map[String, Unit],
) -> Unit {
  for item in items {
    let path = unique_path(rows, join_path(parent, item.name))
    let is_native = item.extra.contains(@collection.native_item_marker)
    let node_id = item.id
    let stable_key = match node_id {
      Some(id) => id
      None => path
    }
    match item.request {
      Some(request) => {
        if is_websocket_url(request.url.to_string()) {
          ws_paths[stable_key] = ()
        }
        rows.push({
          path,
          name: item.name,
          depth,
          is_folder: false,
          http_method: request.http_method,
          item_id: node_id,
          node_id,
          parent_key,
          folder: folder.copy(),
          is_native,
        })
      }
      None => {
        let child_folder = folder.copy()
        child_folder.push(item.name)
        rows.push({
          path,
          name: item.name,
          depth,
          is_folder: true,
          http_method: "",
          item_id: None,
          node_id,
          parent_key,
          folder: child_folder,
          is_native,
        })
        walk_items(
          item.items,
          path,
          depth + 1,
          child_folder,
          Some(stable_key),
          rows,
          ws_paths,
        )
      }
    }
  }
}

///|
/// 同一层里重名（collection 里允许）时追加 `#2` / `#3`，保证 path 唯一。
fn unique_path(rows : Array[Row], path : String) -> String {
  let mut candidate = path
  let mut suffix = 2
  while has_row_path(rows, candidate) {
    candidate = "\{path}#\{suffix}"
    suffix = suffix + 1
  }
  candidate
}

///|
fn has_row_path(rows : Array[Row], path : String) -> Bool {
  for row in rows {
    if row.path == path {
      return true
    }
  }
  false
}

///|
fn join_path(parent : String, name : String) -> String {
  if parent == "" {
    name
  } else {
    "\{parent}/\{name}"
  }
}

///|
/// 行的稳定键：工作区节点用节点 id，非工作区（一次性文件入口）退回显示路径。
pub fn Row::stable_key(self : Row) -> String {
  match self.node_id {
    Some(id) => id
    None => self.path
  }
}

///|
/// 重建可见行：按 `collapsed` 过滤掉被收起文件夹的后代（按节点键找祖先，
/// 不依赖名字里的 `/`）。光标尽量留在原行上，留不住退到最近合法下标。
pub fn ListView::refresh(self : ListView) -> Unit {
  let cursor_key = self.cursor_key()
  let matched = self.matched_keys()
  let parent_map : Map[String, String?] = Map([])
  for row in self.all_rows {
    parent_map.set(row.stable_key(), row.parent_key)
  }
  let visible : Array[Row] = []
  for row in self.all_rows {
    if !self.is_hidden_key(row.stable_key(), parent_map) &&
      keeps_key(matched, row.stable_key()) {
      visible.push(row)
    }
  }
  self.visible = visible
  let target : Int32? = match cursor_key {
    Some(key) => self.index_of_key(key)
    None => Some(0)
  }
  let index = match target {
    Some(index) => index
    None => self.cursor
  }
  self.cursor = clamp(index, 0, self.visible.length() - 1)
  self.clamp_offset()
}

///|
/// 当前光标行的路径（外部只读入口）。
pub fn ListView::cursor_path_from_visible(self : ListView) -> String? {
  self.cursor_path()
}

///|
/// 当前光标那一行；拿不到给 `None`。
pub fn ListView::cursor_row(self : ListView) -> Row? {
  if self.cursor < 0 || self.cursor >= self.visible.length() {
    return None
  }
  Some(self.visible[self.cursor])
}

///|
fn ListView::cursor_path(self : ListView) -> String? {
  if self.cursor < 0 || self.cursor >= self.visible.length() {
    return None
  }
  Some(self.visible[self.cursor].path)
}

///|
fn ListView::cursor_key(self : ListView) -> String? {
  if self.cursor < 0 || self.cursor >= self.visible.length() {
    return None
  }
  Some(self.visible[self.cursor].stable_key())
}

///|
/// 按节点 id 找可见行的下标（文件夹 / 请求都适用）。
pub fn ListView::index_of_node(self : ListView, id : String) -> Int32? {
  for index, row in self.visible {
    if row.node_id is Some(found) && found == id {
      return Some(index)
    }
  }
  None
}

///|
/// 按原生请求 id 找可见行的下标（换数据源后把光标留在原来那条请求上）。
pub fn ListView::index_of_id(self : ListView, id : String) -> Int32? {
  for index, row in self.visible {
    if row.item_id is Some(found) && found == id {
      return Some(index)
    }
  }
  None
}

///|
/// 找某路径在可见行里的下标；路径不可见（或不存在）时给 `None`。
pub fn ListView::index_of_path(self : ListView, path : String) -> Int32? {
  for index, row in self.visible {
    if row.path == path {
      return Some(index)
    }
  }
  None
}

///|
fn ListView::index_of_key(self : ListView, key : String) -> Int32? {
  for index, row in self.visible {
    if row.stable_key() == key {
      return Some(index)
    }
  }
  None
}

///|
/// 节点键是否被某个祖先文件夹收起。
fn ListView::is_hidden_key(
  self : ListView,
  key : String,
  parent_map : Map[String, String?],
) -> Bool {
  let mut current : String? = Some(key)
  while current is Some(cur) {
    match parent_map.get(cur) {
      Some(Some(parent)) =>
        if self.collapsed.contains(parent) {
          return true
        } else {
          current = Some(parent)
        }
      _ => return false
    }
  }
  false
}

///|
/// 把光标移到第 `index` 行，并保证它在可视区内。
pub fn ListView::move_to(self : ListView, index : Int32) -> Unit {
  self.cursor = clamp(index, 0, self.visible.length() - 1)
  self.clamp_offset()
}

///|
pub fn ListView::move_down(self : ListView) -> Unit {
  self.move_to(self.cursor + 1)
}

///|
pub fn ListView::move_up(self : ListView) -> Unit {
  self.move_to(self.cursor - 1)
}

///|
pub fn ListView::move_to_end(self : ListView) -> Unit {
  self.move_to(self.visible.length() - 1)
}

///|
pub fn ListView::move_to_home(self : ListView) -> Unit {
  self.move_to(0)
}

///|
pub fn ListView::page_down(self : ListView, page : Int32) -> Unit {
  self.move_to(self.cursor + max(page, 1))
}

///|
pub fn ListView::page_up(self : ListView, page : Int32) -> Unit {
  self.move_to(self.cursor - max(page, 1))
}

///|
/// 切换光标所在文件夹的展开状态；请求行不动。
pub fn ListView::toggle(self : ListView) -> Unit {
  match self.cursor_row() {
    Some(row) => {
      if !row.is_folder {
        return
      }
      let key = row.stable_key()
      if self.collapsed.contains(key) {
        self.collapsed.remove(key)
      } else {
        self.collapsed.set(key, ())
      }
      self.refresh()
    }
    None => ()
  }
}

///|
/// 收起光标所在文件夹（`←`）；已经收起就跳到父文件夹那一行。
pub fn ListView::collapse(self : ListView) -> Unit {
  match self.cursor_row() {
    Some(row) => {
      let key = row.stable_key()
      if row.is_folder && !self.collapsed.contains(key) {
        self.collapsed.set(key, ())
        self.refresh()
        return
      }
      self.go_parent()
    }
    None => ()
  }
}

///|
/// 展开光标所在文件夹（`→`）；已经展开就下到下一行。
pub fn ListView::expand(self : ListView) -> Unit {
  match self.cursor_row() {
    Some(row) => {
      let key = row.stable_key()
      if row.is_folder && self.collapsed.contains(key) {
        self.collapsed.remove(key)
        self.refresh()
        return
      }
      self.move_down()
    }
    None => ()
  }
}

///|
/// 全折叠 / 全展开（`Ctrl+Space`）。按「效果」判定当前算不算全折叠，
/// 因此同名动作幂等：再按一次就是另一个方向。
pub fn ListView::toggle_collapse_all(self : ListView) -> Unit {
  if self.any_expanded_folder() {
    for row in self.all_rows {
      if row.is_folder {
        self.collapsed.set(row.stable_key(), ())
      }
    }
  } else {
    self.collapsed = Map([])
  }
  self.refresh()
}

///|
fn ListView::any_expanded_folder(self : ListView) -> Bool {
  for row in self.all_rows {
    if row.is_folder && !self.collapsed.contains(row.stable_key()) {
      return true
    }
  }
  false
}

///|
/// 跳到上一层文件夹那一行；已在顶层就不动。
fn ListView::go_parent(self : ListView) -> Unit {
  match self.cursor_row() {
    Some(row) => {
      if row.depth <= 1 {
        return
      }
      let mut index = self.cursor - 1
      while index >= 0 {
        if self.visible[index].depth < row.depth {
          self.move_to(index)
          return
        }
        index = index - 1
      }
    }
    None => ()
  }
}

///|
/// 保证光标在 `[offset, offset + page)` 内；`page <= 0` 时不做夹取。
pub fn ListView::clamp_offset(self : ListView) -> Unit {
  let page = self.page_height
  if page <= 0 {
    return
  }
  if self.cursor < self.offset {
    self.offset = self.cursor
  }
  let bottom = self.offset + page - 1
  if self.cursor > bottom {
    self.offset = self.cursor - page + 1
  }
  let max_offset = max(self.visible.length() - page, 0)
  self.offset = clamp(self.offset, 0, max_offset)
}

///|
/// 可视行数；由画帧时回填（布局决定），未设时按 0 处理。
pub fn ListView::page_size(self : ListView) -> Int32 {
  self.page_height
}

///|
/// 坐标反查：面板内容区内的相对行 → 可见行下标；落在空白处给 `None`。
pub fn ListView::index_at_screen_row(
  self : ListView,
  screen_row : Int32,
) -> Int32? {
  if screen_row < 0 {
    return None
  }
  let page = self.page_height
  if page <= 0 || screen_row >= page {
    return None
  }
  let index = self.offset + screen_row
  if index < 0 || index >= self.visible.length() {
    return None
  }
  Some(index)
}

///|
/// 坐标反查 + 落光标：点击/滚轮共用的落点。点在空白处不动光标并返回 `false`。
pub fn ListView::select_at_screen_row(
  self : ListView,
  screen_row : Int32,
) -> Bool {
  match self.index_at_screen_row(screen_row) {
    Some(index) => {
      self.move_to(index)
      true
    }
    None => false
  }
}

///|
/// 坐标反查 + 切展开态：点击文件夹行、右键共用。
pub fn ListView::toggle_fold_at_screen_row(
  self : ListView,
  screen_row : Int32,
) -> Bool {
  if !self.select_at_screen_row(screen_row) {
    return false
  }
  self.toggle()
  true
}

///|
/// 过滤命中集合：命中行本身 + 它的所有祖先文件夹（否则子行会悬空）。
/// `query` 为空时返回 `None`，表示不过滤。
fn ListView::matched_keys(self : ListView) -> Map[String, Unit]? {
  let query : String = self.query.trim().to_lower().to_owned()
  if query == "" {
    return None
  }
  let parent_map : Map[String, String?] = Map([])
  for row in self.all_rows {
    parent_map.set(row.stable_key(), row.parent_key)
  }
  let matched : Map[String, Unit] = Map([])
  for row in self.all_rows {
    if row_matches(row, query) {
      let mut current : String? = Some(row.stable_key())
      while current is Some(key) {
        matched.set(key, ())
        match parent_map.get(key) {
          Some(Some(parent)) => current = Some(parent)
          _ => current = None
        }
      }
    }
  }
  Some(matched)
}

///|
fn keeps_key(matched : Map[String, Unit]?, key : String) -> Bool {
  match matched {
    None => true
    Some(matched) => matched.contains(key)
  }
}

///|
/// 一行是否命中过滤串：名称 / 路径 / 方法任一包含（大小写不敏感）。
fn row_matches(row : Row, query : String) -> Bool {
  let name = row.name.to_lower()
  if name.contains(query) {
    return true
  }
  if row.path.to_lower().contains(query) {
    return true
  }
  if row.http_method != "" && row.http_method.to_lower().contains(query) {
    return true
  }
  false
}

///|
/// 设过滤串并重建可见行（光标尽量留在原处，留不住退到首行）。
pub fn ListView::set_query(self : ListView, query : String) -> Unit {
  self.query = query
  self.refresh()
  self.move_to_home_if_missing()
}

///|
/// 过滤串末尾追加一段文本。
pub fn ListView::append_query(self : ListView, text : String) -> Unit {
  self.set_query(self.query + text)
}

///|
/// 过滤串退格一格。
pub fn ListView::backspace_query(self : ListView) -> Unit {
  let query = self.query
  if query == "" {
    return
  }
  self.set_query(query[:query.length() - 1].to_owned())
}

///|
/// 光标行的键在过滤后不可见了就回到首行（`refresh` 里已尽量保留）。
fn ListView::move_to_home_if_missing(self : ListView) -> Unit {
  match self.cursor_key() {
    Some(_) => ()
    None => self.move_to(0)
  }
}

///|
/// 当前是否处在过滤态（有过滤串）。
pub fn ListView::has_query(self : ListView) -> Bool {
  self.query.trim() != ""
}

///|
/// 过滤命中的请求数：只统计请求行，文件夹行（含为保留层级而显示的祖先
/// 文件夹）不计；`query` 为空时统计全部请求。
pub fn ListView::matched_request_count(self : ListView) -> Int32 {
  let query : String = self.query.trim().to_lower().to_owned()
  let mut count = 0
  for row in self.all_rows {
    if row.is_folder {
      continue
    }
    if query == "" || row_matches(row, query) {
      count += 1
    }
  }
  count
}

///|
pub extend Row with Eq::{equal, not_equal}

///|
pub extend Row with @debug.Debug::{to_repr}

///|
pub extend ListView with @debug.Debug::{to_repr}
