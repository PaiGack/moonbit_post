///|
/// 导入文件的选择器（`i` 打开）：一个路径输入框 + 候选文件列表。
///
/// 候选文件由后端列（`Effect::ListFiles`），TUI 只负责展示与挑选：
/// 输入框非空就用输入（手敲相对 / 绝对路径），空着就用 `↑↓` 高亮的那一条。
/// 回车 → `Effect::ImportFile`，Esc 关掉选择器。

///|
#derive(Eq, Debug)
pub(all) struct ImportState {
  query : TextBuffer
  mut files : Array[String]
  mut cursor : Int32
  mut offset : Int32
  mut error : String?
}

///|
pub fn ImportState::new() -> ImportState {
  {
    query: TextBuffer::from_string(""),
    files: [],
    cursor: 0,
    offset: 0,
    error: None,
  }
}

///|
/// 候选文件到位后塞进选择器（光标留在原地，越界就夹回去）。
pub fn ImportState::set_files(
  self : ImportState,
  files : Array[String],
) -> Unit {
  self.files = files
  self.cursor = clamp(self.cursor, 0, max(files.length() - 1, 0))
  self.offset = clamp(self.offset, 0, self.cursor)
}

///|
pub fn ImportState::selected(self : ImportState) -> String {
  if self.cursor < 0 || self.cursor >= self.files.length() {
    return ""
  }
  self.files[self.cursor]
}

///|
pub fn ImportState::set_error(self : ImportState, message : String) -> Unit {
  self.error = Some(message)
}

///|
pub fn ImportState::move_by(self : ImportState, delta : Int32) -> Unit {
  self.cursor = clamp(self.cursor + delta, 0, max(self.files.length() - 1, 0))
  if self.cursor < self.offset {
    self.offset = self.cursor
  }
}

///|
/// 可视区有 `height` 行时，保证光标在视口内。
pub fn ImportState::ensure_visible(self : ImportState, height : Int32) -> Unit {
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
