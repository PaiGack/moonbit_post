///|
/// 环境与全局变量管理器（`v`）的纯状态：环境列表、行模型、光标与输入模式。
///
/// 列表数据由后端 `Effect::ListEnvs` 回执带来（`EnvInfo`），TUI 这里只保存缓存、
/// 行模型与光标；`EnvEntry` 存的是展示/编辑用的启用变量键值对，不直接持有
/// `collection.Variable`（后者没有 `Debug` 实现，而 `Frame` 需要派生 `Debug`）。

///|
/// 管理器里的一行。`NoEnv` 固定第 0 行；`MissingEnv` 只在 `active_env` 指向
/// 不存在的文件时插入。
#derive(Eq, Debug)
pub(all) enum EnvRow {
  NoEnv
  Env(String)
  MissingEnv(String)
}

///|
/// 一个环境文件的展示信息。
#derive(Eq, Debug)
pub(all) struct EnvEntry {
  name : String
  /// 可展示的启用变量（key, value），按文件顺序
  values : Array[(String, String)]
  /// 标记为 secret 的变量键名列表
  secrets : Array[String]
  load_error : String?
}

///|
pub fn EnvEntry::new(
  name : String,
  values : Array[(String, String)],
  load_error~ : String? = None,
  secrets~ : Array[String] = [],
) -> EnvEntry {
  { name, values, secrets, load_error, }
}

///|
pub fn EnvEntry::is_secret(self : EnvEntry, key : String) -> Bool {
  self.secrets.contains(key)
}

///|
/// 后端 `ListEnvs` 带来的环境快照。
#derive(Eq, Debug)
pub(all) struct EnvInfo {
  active : String?
  /// 当前激活环境文件的路径（命令带展示用；无 active / 后端未提供为 None）
  active_file : String?
  entries : Array[EnvEntry]
  /// 是否已经成功拿到过后端列表；`false` 时管理器显示 loading 且不接受激活/编辑
  loaded : Bool
}

///|
pub fn EnvInfo::empty() -> EnvInfo {
  { active: None, active_file: None, entries: [], loaded: false, }
}

///|
pub fn EnvInfo::new(
  active : String?,
  entries : Array[EnvEntry],
  loaded~ : Bool = true,
  active_file~ : String? = None,
) -> EnvInfo {
  { active, active_file, entries, loaded, }
}

///|
/// 查一个已有环境文件条目。
pub fn EnvInfo::entry_for(self : EnvInfo, name : String) -> EnvEntry? {
  for entry in self.entries {
    if entry.name == name {
      return Some(entry)
    }
  }
  None
}

///|
#derive(Eq, Debug)
pub(all) enum EnvManagerMode {
  Browse
  NewName(TextBuffer)
  ConfirmDelete(String)
}

///|
#derive(Eq, Debug)
pub(all) struct EnvManagerState {
  mut envs : EnvInfo
  mut cursor : Int32
  mut mode : EnvManagerMode
  mut error : String?
  /// `tab` 在左侧环境列表（false）与右侧 Workspace Globals（true）间切换焦点
  mut focus_globals : Bool
  /// 右侧 Workspace Globals 光标行
  mut globals_cursor : Int32
  /// `[show secrets]` / `m` 明文切换（关闭浮层自动重置为 false）
  mut show_secrets : Bool
  /// Workspace Globals 快照（右栏实时计算覆盖关系）
  mut globals : Array[(String, String)]
}

///|
pub fn EnvManagerState::from_info(info : EnvInfo) -> EnvManagerState {
  let state : EnvManagerState = {
    envs: info,
    cursor: 0,
    mode: Browse,
    error: None,
    focus_globals: false,
    globals_cursor: 0,
    show_secrets: false,
    globals: [],
  }
  if info.loaded {
    let target = match info.active {
      Some(name) =>
        if info.entries.any(fn(entry) { entry.name == name }) {
          Env(name)
        } else {
          MissingEnv(name)
        }
      None => NoEnv
    }
    state.cursor = match env_row_index(state.rows(), target) {
      Some(index) => index
      None => 0
    }
  }
  state
}

///|
pub fn EnvManagerState::toggle_secrets(self : EnvManagerState) -> Unit {
  self.show_secrets = !self.show_secrets
}

///|
pub fn EnvManagerState::toggle_focus_pane(self : EnvManagerState) -> Unit {
  self.focus_globals = !self.focus_globals
}

///|
/// 左侧当前光标正在预览的环境条目（用于在右侧实时计算覆盖预览）。
pub fn EnvManagerState::preview_entry(self : EnvManagerState) -> EnvEntry? {
  match self.selected_row() {
    Env(name) => self.envs.entry_for(name)
    _ => None
  }
}

///|
pub fn EnvManagerState::rows(self : EnvManagerState) -> Array[EnvRow] {
  let rows : Array[EnvRow] = [NoEnv]
  match self.envs.active {
    Some(active) =>
      if !self.envs.entries.any(fn(entry) { entry.name == active }) {
        rows.push(MissingEnv(active))
      }
    None => ()
  }
  for entry in self.envs.entries {
    rows.push(Env(entry.name))
  }
  rows
}

///|
pub fn EnvManagerState::selected_row(self : EnvManagerState) -> EnvRow {
  let rows = self.rows()
  if self.cursor < 0 || self.cursor >= rows.length() {
    return NoEnv
  }
  rows[self.cursor]
}

///|
/// 在 `0 ..= rows.length() - 1` 间移动光标（`(none)` 占第 0 行）。
pub fn EnvManagerState::move_by(self : EnvManagerState, delta : Int32) -> Unit {
  let rows = self.rows()
  if rows.is_empty() {
    self.cursor = 0
    return
  }
  self.cursor = clamp(self.cursor + delta, 0, rows.length() - 1)
}

///|
fn env_row_index(rows : Array[EnvRow], wanted : EnvRow) -> Int32? {
  for i, row in rows {
    if row == wanted {
      return Some(i)
    }
  }
  None
}

///|
/// 列表刷新：首次加载把光标落到 active 行（含 `[missing]`）；之后的刷新按
/// 当前行的身份找回，找不到再夹紧。模式只由按键改变，这里不动 `mode`。
pub fn EnvManagerState::apply_info(
  self : EnvManagerState,
  info : EnvInfo,
) -> Unit {
  let first_load = !self.envs.loaded && info.loaded
  let previous = self.selected_row()
  self.envs = info
  let rows = self.rows()
  if rows.is_empty() {
    self.cursor = 0
    return
  }
  if first_load {
    let target = match self.envs.active {
      Some(name) =>
        if self.envs.entries.any(fn(entry) { entry.name == name }) {
          Env(name)
        } else {
          MissingEnv(name)
        }
      None => NoEnv
    }
    self.cursor = match env_row_index(rows, target) {
      Some(index) => index
      None => 0
    }
  } else {
    match env_row_index(rows, previous) {
      Some(index) => self.cursor = index
      None => self.cursor = clamp(self.cursor, 0, rows.length() - 1)
    }
  }
}

///|
/// 长列表的可见窗口起点：让光标留在 `height` 行内。渲染直接用这个纯函数算偏移。
pub fn EnvManagerState::visible_start(
  self : EnvManagerState,
  height : Int32,
) -> Int32 {
  let total = self.rows().length()
  let h = max(height, 1)
  if total <= h {
    return 0
  }
  let start = if self.cursor >= h { self.cursor - h + 1 } else { 0 }
  clamp(start, 0, total - h)
}

///|
pub fn EnvManagerState::begin_new(self : EnvManagerState) -> Unit {
  self.mode = NewName(TextBuffer::from_string(""))
  self.error = None
}

///|
pub fn EnvManagerState::begin_delete(
  self : EnvManagerState,
  name : String,
) -> Unit {
  self.mode = ConfirmDelete(name)
  self.error = None
}

///|
pub fn EnvManagerState::cancel_mode(self : EnvManagerState) -> Unit {
  self.mode = Browse
  self.error = None
}

///|
/// 新建环境名校验：空 / 超长 / 非小写字符集 / 与已有环境重名（大小写不敏感）。
/// 返回 `Some(错误文案)` 表示不合法。
pub fn EnvManagerState::env_name_error(
  self : EnvManagerState,
  name : String,
) -> String? {
  if name == "" {
    return Some("name cannot be empty")
  }
  if name.length() > 64 {
    return Some("name too long (max 64)")
  }
  if !valid_env_name(name) {
    return Some("name must match [a-z0-9_-]")
  }
  let lower = name.to_lower()
  for entry in self.envs.entries {
    if entry.name.to_lower() == lower {
      return Some("env already exists: \{entry.name}")
    }
  }
  None
}
