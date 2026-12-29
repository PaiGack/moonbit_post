///|
/// 导入文件的选择器（`o` 打开）：一个路径输入框 + 候选文件 / 目录列表。
///
/// 候选由后端列（`Effect::ListFiles(dir)`），TUI 只负责展示与挑选：
/// 输入框非空就用输入（手敲相对 / 绝对路径），空着就用 `↑↓` 高亮的那一条。
/// 目录条目回车进入目录；文件条目回车 → `Effect::ImportFile`，Esc 关掉选择器。

///|
#derive(Eq, Debug)
pub(all) struct ImportState {
  query : TextBuffer
  /// 当前所在目录：相对工作区根的 `/` 路径，`""` 表示根；
  /// 也可为 `C:/` 这类绝对盘符路径（Windows 切换磁盘）
  mut dir : String
  /// 当前目录的绝对路径（显示在浮层标题里；由后端回执提供）
  mut abs_dir : String
  mut files : Array[String]
  mut cursor : Int32
  mut offset : Int32
  mut error : String?
}

///|
pub fn ImportState::new() -> ImportState {
  {
    query: TextBuffer::from_string(""),
    dir: "",
    abs_dir: "",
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
/// 当前高亮条目对应的相对路径；目录条目返回 `""`（只用于导航，不能直接导入）。
pub fn ImportState::selected_path(self : ImportState) -> String {
  let entry = self.selected()
  if entry == "" || picker_is_dir_entry(entry) {
    ""
  } else {
    picker_join_path(self.dir, entry)
  }
}

///|
/// 进入一个目录：清空输入与旧列表，等待后端新的候选回执。
pub fn ImportState::enter_dir(self : ImportState, dir : String) -> Unit {
  self.dir = dir
  self.query.set_text("")
  self.files = []
  self.cursor = 0
  self.offset = 0
  self.error = None
}

///|
pub fn ImportState::set_error(self : ImportState, message : String) -> Unit {
  self.error = Some(message)
}

///|
/// 输入框里是不是一段 curl 命令（粘贴进来的多行命令也算）。
pub fn ImportState::is_curl_input(self : ImportState) -> Bool {
  @curl.looks_like_curl(self.query.text()[:])
}

///|
/// 输入框的单行预览：多行粘贴的 curl 命令把换行折成 `⏎`，行数写在尾巴上。
pub fn ImportState::query_preview(self : ImportState) -> String {
  let text = self.query.text()
  let lines : Array[String] = []
  for line in text.split("\n") {
    lines.push(line.to_owned())
  }
  if lines.length() <= 1 {
    return text
  }
  let head = lines[0].trim_end().to_owned()
  "\{head} ⏎ (\{lines.length()} lines)"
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
