///|
/// `file` / `formdata` 文件路径选择器浮层：一个路径输入框 + 候选文件列表。
///
/// 支持直接输入文本路径、`{{var}}` 变量模板与相对路径，也支持用 `↑↓` 从工作区
/// 候选文件列表中挑选；确认后回填到对应的 `body_file` 或 `formdata` 行。

///|
#derive(Eq, Debug)
pub(all) enum FilePickerTarget {
  BodyFile
  FormRow(Int32)
}

///|
#derive(Eq, Debug)
pub(all) struct FilePickerState {
  target : FilePickerTarget
  query : TextBuffer
  /// 当前所在目录：相对初始目录的 `/` 路径，`""` 表示初始目录；
  /// 也可为 `C:/` 这类绝对盘符路径（Windows 切换磁盘）
  mut dir : String
  /// 当前目录的绝对路径（显示在浮层标题里；由后端回执提供）
  mut abs_dir : String
  mut prefer_selected : Bool
  mut files : Array[String]
  mut cursor : Int32
  mut offset : Int32
  mut error : String?
}

///|
pub fn FilePickerState::new(
  target : FilePickerTarget,
  initial~ : String = "",
) -> FilePickerState {
  {
    target,
    query: TextBuffer::from_string(initial),
    dir: "",
    abs_dir: "",
    prefer_selected: false,
    files: [],
    cursor: 0,
    offset: 0,
    error: None,
  }
}

///|
/// 条目是不是目录（含上一级入口 `../`）：目录行用末尾 `/` 或 `\` 标识。
fn picker_is_dir_entry(entry : String) -> Bool {
  entry == ".." || entry.has_suffix("/") || entry.has_suffix("\\")
}

///|
/// 是不是 `C:` 这类 Windows 盘符前缀。
fn picker_has_drive_prefix(path : String) -> Bool {
  match path.to_array() {
    [c, ':', ..] =>
      (c >= 'A' && c <= 'Z') || (c >= 'a' && c <= 'z')
    _ => false
  }
}

///|
/// 目录路径是不是绝对路径（Unix `/...`、UNC `\\...` 或 Windows 盘符 `C:...`）。
fn picker_is_absolute_dir(path : String) -> Bool {
  path.has_prefix("/") ||
  path.has_prefix("\\\\") ||
  picker_has_drive_prefix(path)
}

///|
/// 把路径和条目拼起来；`dir` 为空时直接用条目名。
fn picker_join_path(dir : String, name : String) -> String {
  if dir == "" {
    name
  } else if name == "" {
    dir
  } else if dir.has_suffix("/") || dir.has_suffix("\\") {
    dir + name
  } else {
    dir + "/" + name
  }
}

///|
/// 当前目录的上一级：初始目录的上一级是 `..`，之后按 `/` 逐段退；
/// 绝对路径无法再退时停在根（Windows 盘符根 `C:/` 或 Unix `/`）。
fn picker_parent_dir(dir : String) -> String {
  if dir == "" {
    return ".."
  }
  if dir == ".." {
    return "../.."
  }
  if dir == "/" {
    return "/"
  }
  if dir.has_prefix("/") {
    match dir.rev_split_once("/") {
      Some((head, _)) => if head == "" { "/" } else { head.to_owned() }
      None => "/"
    }
  } else if picker_has_drive_prefix(dir) {
    let chars = dir.to_array()
    if chars.length() <= 2 {
      return dir + "/"
    }
    if chars.length() == 3 && (chars[2] == '/' || chars[2] == '\\') {
      return dir
    }
    match dir.rev_split_once("/") {
      Some((head, _)) =>
        if head.length() == 2 && picker_has_drive_prefix(head.to_owned()) {
          head.to_owned() + "/"
        } else {
          head.to_owned()
        }
      None =>
        match dir.rev_split_once("\\") {
          Some((head, _)) =>
            if head.length() == 2 && picker_has_drive_prefix(head.to_owned()) {
              head.to_owned() + "/"
            } else {
              head.to_owned()
            }
          None => dir
        }
    }
  } else {
    match dir.rev_split_once("/") {
      Some((head, last)) =>
        if last == ".." {
          dir + "/.."
        } else {
          head.to_owned()
        }
      None => ""
    }
  }
}

///|
/// 让选择器选中一个目录条目后的新目录：`../` 回上级，绝对目录（如盘符根）
/// 直接切换，其余目录名拼到当前目录后。
fn picker_navigate_dir(dir : String, entry : String) -> String {
  if entry == ".." || entry == "../" || entry == "..\\" {
    return picker_parent_dir(dir)
  }
  if picker_is_absolute_dir(entry) {
    return entry
  }
  let name = if (entry.has_suffix("/") || entry.has_suffix("\\")) &&
    entry.length() > 0 {
    entry[:entry.length() - 1].to_owned()
  } else {
    entry
  }
  picker_join_path(dir, name)
}

///|
/// 目录条目本身不能作为最终路径；文件条目拼上当前目录前缀。
pub fn FilePickerState::selected_path(self : FilePickerState) -> String {
  let entry = self.selected()
  if entry == "" || picker_is_dir_entry(entry) {
    ""
  } else {
    picker_join_path(self.dir, entry)
  }
}

///|
/// 进入一个目录：清空输入与旧列表，等待后端新的候选回执。
pub fn FilePickerState::enter_dir(self : FilePickerState, dir : String) -> Unit {
  self.dir = dir
  self.query.set_text("")
  self.prefer_selected = true
  self.files = []
  self.cursor = 0
  self.offset = 0
  self.error = None
}

///|
/// 候选文件到位后塞进选择器（光标留在原地，越界就夹回去）。
pub fn FilePickerState::set_files(
  self : FilePickerState,
  files : Array[String],
) -> Unit {
  self.files = files
  self.cursor = clamp(self.cursor, 0, max(files.length() - 1, 0))
  self.offset = clamp(self.offset, 0, self.cursor)
}

///|
pub fn FilePickerState::selected(self : FilePickerState) -> String {
  if self.cursor < 0 || self.cursor >= self.files.length() {
    return ""
  }
  self.files[self.cursor]
}

///|
pub fn FilePickerState::set_error(
  self : FilePickerState,
  message : String,
) -> Unit {
  self.error = Some(message)
}

///|
pub fn FilePickerState::move_by(self : FilePickerState, delta : Int32) -> Unit {
  if self.files.is_empty() {
    return
  }
  self.cursor = clamp(self.cursor + delta, 0, max(self.files.length() - 1, 0))
  if self.cursor < self.offset {
    self.offset = self.cursor
  }
  self.prefer_selected = true
  self.error = None
}

///|
pub fn FilePickerState::insert(self : FilePickerState, ch : Char) -> Unit {
  self.query.insert(ch)
  self.prefer_selected = false
  self.error = None
}

///|
pub fn FilePickerState::insert_text(
  self : FilePickerState,
  text : String,
) -> Unit {
  self.query.insert_text(text)
  self.prefer_selected = false
  self.error = None
}

///|
pub fn FilePickerState::backspace(self : FilePickerState) -> Unit {
  self.query.backspace()
  self.prefer_selected = false
  self.error = None
}

///|
pub fn FilePickerState::delete(self : FilePickerState) -> Unit {
  self.query.delete()
  self.prefer_selected = false
  self.error = None
}

///|
/// 确认时实际采用的路径：若用 `↑↓` 挑过列表则取选中项（目录条目不可确认），
/// 否则优先取输入框文本，输入框为空再退回高亮候选。
pub fn FilePickerState::resolved_path(self : FilePickerState) -> String {
  if self.prefer_selected {
    let picked = self.selected_path()
    if picked != "" {
      return picked
    }
  }
  let typed = self.query.text().trim()
  if typed != "" {
    typed.to_owned()
  } else {
    self.selected_path()
  }
}

///|
/// 可视区有 `height` 行时，保证光标在视口内。
pub fn FilePickerState::ensure_visible(
  self : FilePickerState,
  height : Int32,
) -> Unit {
  let height = max(height, 1)
  if self.cursor < self.offset {
    self.offset = self.cursor
  }
  let bottom = self.offset + height - 1
  if self.cursor > bottom {
    self.offset = self.cursor - height + 1
  }
  self.offset = clamp(self.offset, 0, max(self.files.length() - height, 0))
}
