///|
/// 工作区文件夹操作的单行输入提示（新建 / 重命名 / 移动），复用状态行显示输入
/// 内容，不新增独立浮层。

///|
#derive(Eq, Debug)
pub(all) enum FolderPromptKind {
  CreateFolderPrompt(String?)
  RenameFolderPrompt(String)
  MoveNodePrompt(String)
}

///|
#derive(Debug)
pub(all) struct FolderPrompt {
  kind : FolderPromptKind
  text : TextBuffer
}

///|
pub fn FolderPrompt::new(
  kind : FolderPromptKind,
  initial : String,
) -> FolderPrompt {
  { kind, text: TextBuffer::from_string(initial), }
}

///|
fn FolderPrompt::label(self : FolderPrompt) -> String {
  match self.kind {
    CreateFolderPrompt(_) => "new folder name: "
    RenameFolderPrompt(_) => "rename folder to: "
    MoveNodePrompt(_) => "move to folder path (empty = top level): "
  }
}

///|
fn FolderPrompt::status_line(self : FolderPrompt) -> String {
  self.label() + self.text.text() + "  (Enter save · Esc cancel)"
}

///|
pub fn AppState::open_create_folder_prompt(self : AppState) -> Unit {
  if self.read_only || !self.has_workspace() {
    self.refuse_no_workspace("new folder")
    return
  }
  let parent_id = match self.view.cursor_row() {
    Some(row) if row.is_folder && row.is_native => row.node_id
    Some(row) if row.is_native => row.parent_key
    _ => None
  }
  let prompt = FolderPrompt::new(CreateFolderPrompt(parent_id), "")
  self.folder_prompt = Some(prompt)
  self.set_status_now(prompt.status_line())
}

///|
pub fn AppState::open_rename_folder_prompt(self : AppState) -> Unit {
  if self.read_only || !self.has_workspace() {
    self.refuse_no_workspace("rename folder")
    return
  }
  match self.view.cursor_row() {
    Some(row) if row.is_folder && row.is_native =>
      match row.node_id {
        Some(id) => {
          let prompt = FolderPrompt::new(RenameFolderPrompt(id), row.name)
          self.folder_prompt = Some(prompt)
          self.set_status_now(prompt.status_line())
        }
        None => self.set_status("rename: folder has no node id", error=true)
      }
    _ => self.set_status("rename: select a workspace folder", error=true)
  }
}

///|
pub fn AppState::open_move_node_prompt(self : AppState) -> Unit {
  if self.read_only || !self.has_workspace() {
    self.refuse_no_workspace("move")
    return
  }
  match self.view.cursor_row() {
    Some(row) if row.is_native =>
      match row.node_id {
        Some(id) => {
          let prompt = FolderPrompt::new(MoveNodePrompt(id), "")
          self.folder_prompt = Some(prompt)
          self.set_status_now(prompt.status_line())
        }
        None => self.set_status("move: node has no node id", error=true)
      }
    _ => self.set_status("move: select a workspace node", error=true)
  }
}

///|
pub fn AppState::cancel_folder_prompt(self : AppState) -> Unit {
  self.folder_prompt = None
  self.set_status_now("cancelled")
}

///|
pub fn AppState::submit_folder_prompt(self : AppState) -> Unit {
  guard self.folder_prompt is Some(prompt) else { return }
  let text = prompt.text.text().trim().to_owned()
  match prompt.kind {
    CreateFolderPrompt(parent_id) =>
      if text == "" {
        self.set_status("folder name cannot be empty", error=true)
      } else {
        self.folder_prompt = None
        self.pending_effect = Some(CreateFolder(parent_id, text))
        self.set_status_now("creating folder...")
      }
    RenameFolderPrompt(id) =>
      if text == "" {
        self.set_status("folder name cannot be empty", error=true)
      } else {
        self.folder_prompt = None
        self.pending_effect = Some(RenameFolder(id, text))
        self.set_status_now("renaming folder...")
      }
    MoveNodePrompt(id) => {
      let target : String? = if text == "" || text == "-" {
        None
      } else {
        let mut found : String? = None
        for row in self.view.all_rows {
          if row.is_folder &&
            row.is_native &&
            (row.path == text || row.node_id == Some(text)) {
            found = row.node_id
            break
          }
        }
        match found {
          Some(node_id) => Some(node_id)
          None => {
            self.set_status("move: target folder not found", error=true)
            return
          }
        }
      }
      self.folder_prompt = None
      self.pending_effect = Some(MoveNode(id, target))
      self.set_status_now("moving node...")
    }
  }
}
