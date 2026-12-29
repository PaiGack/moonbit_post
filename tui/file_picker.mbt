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
    prefer_selected: false,
    files: [],
    cursor: 0,
    offset: 0,
    error: None,
  }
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
/// 确认时实际采用的路径：若用 `↑↓` 挑过列表则取选中项，否则优先取输入框文本，
/// 输入框为空再退回高亮候选。
pub fn FilePickerState::resolved_path(self : FilePickerState) -> String {
  if self.prefer_selected {
    let picked = self.selected()
    if picked != "" {
      return picked
    }
  }
  let typed = self.query.text().trim()
  if typed != "" {
    typed.to_owned()
  } else {
    self.selected()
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
