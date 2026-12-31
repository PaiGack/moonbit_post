///|
/// 命令面板（`ctrl+p`）、cURL 预览浮层（`c`）、导入摘要浮层与未保存确认框状态模型。

///|
/// 未保存修改离开时的目标去向。
#derive(Eq, Debug)
pub(all) enum UnsavedTarget {
  ExitEditor
  SwitchToRow(Int32)
  OpenPalette
}

///|
/// 未保存确认框：`[Save]` (0) / `[Discard]` (1) / `[ Cancel ]` (2，默认焦点)。
#derive(Eq, Debug)
pub(all) struct UnsavedPrompt {
  target : UnsavedTarget
  mut focus : Int32
}

///|
pub fn UnsavedPrompt::new(target : UnsavedTarget) -> UnsavedPrompt {
  { target, focus: 2, }
}

///|
pub fn UnsavedPrompt::move_focus(self : UnsavedPrompt, delta : Int32) -> Unit {
  self.focus = ((self.focus + delta) % 3 + 3) % 3
}

///|
/// 居中只读 cURL 预览浮层（`c` 打开）：默认脱敏，`m` 切换 `[Show secrets]`，
/// `y` 按当前显示内容所见即所得复制。
#derive(Eq, Debug)
pub(all) struct CurlPreviewState {
  mut show_secrets : Bool
  mut scroll : Int32
}

///|
pub fn CurlPreviewState::new() -> CurlPreviewState {
  { show_secrets: false, scroll: 0, }
}

///|
/// 导入完成摘要浮层状态：`[View Details]` (true) / `[Close]` (false)。
#derive(Eq, Debug)
pub(all) struct ImportSummaryState {
  summary : ImportSummary
  mut focus_details : Bool
  mut show_details : Bool
  mut scroll : Int32
}

///|
pub fn ImportSummaryState::new(summary : ImportSummary) -> ImportSummaryState {
  { summary, focus_details: false, show_details: false, scroll: 0, }
}

///|
/// 命令面板条目动作类型。
#derive(Eq, Debug)
pub(all) enum PaletteAction {
  JumpRow(Int32)
  ActivateEnv(String?)
  RunAction(Action)
  ToggleHttpHttps
  CopyCurlIncludeSecrets
  DuplicateRequest
  RenameRequest
  FolderNew
  FolderRename
  FolderMove
  SetTheme(ThemeMode)
  ToggleAccessibleCursor
}

///|
#derive(Eq, Debug)
pub(all) struct PaletteEntry {
  category : String
  label : String
  shortcut : String
  action : PaletteAction
}

///|
#derive(Eq, Debug)
pub(all) struct CommandPaletteState {
  query : TextBuffer
  mut cursor : Int32
  mut offset : Int32
  mut env_names : Array[String]
}

///|
pub fn CommandPaletteState::new() -> CommandPaletteState {
  { query: TextBuffer::from_string(""), cursor: 0, offset: 0, env_names: [], }
}

///|
/// 按模糊子串匹配过滤命令面板条目（大小写不敏感）。
pub fn palette_entries_for(
  state : AppState,
  query : String,
) -> Array[PaletteEntry] {
  let env_names = state.env_info.entries.map(fn(entry) { entry.name })
  palette_entries(env_names, state.view.all_rows, query)
}

///|
/// 构造命令面板条目列表（渲染与执行共用同一数据源，避免显示与回车动作错位）。
fn palette_entries(
  env_names : Array[String],
  rows : Array[Row],
  query : String,
) -> Array[PaletteEntry] {
  let all : Array[PaletteEntry] = [
    {
      category: "Request",
      label: "Send Request",
      shortcut: keycap_label("enter"),
      action: RunAction(Send),
    },
    {
      category: "Request",
      label: "Edit Request",
      shortcut: "i",
      action: RunAction(Edit),
    },
    {
      category: "Request",
      label: "New Request",
      shortcut: "a",
      action: RunAction(NewRequest),
    },
    {
      category: "Request",
      label: "Rename Request",
      shortcut: "",
      action: RenameRequest,
    },
    {
      category: "Request",
      label: "Duplicate Request",
      shortcut: "",
      action: DuplicateRequest,
    },
    {
      category: "Request",
      label: "Delete Request",
      shortcut: "d",
      action: RunAction(DeleteRequest),
    },
    {
      category: "Request",
      label: "Request History",
      shortcut: "e",
      action: RunAction(OpenHistory),
    },
    {
      category: "Request",
      label: "Toggle http/https",
      shortcut: "",
      action: ToggleHttpHttps,
    },
    {
      category: "cURL",
      label: "Preview cURL",
      shortcut: "c",
      action: RunAction(OpenCurlPreview),
    },
    {
      category: "cURL",
      label: "Copy cURL (secrets redacted)",
      shortcut: "y",
      action: RunAction(CopyContext),
    },
    {
      category: "cURL",
      label: "Copy cURL (include secrets)",
      shortcut: "",
      action: CopyCurlIncludeSecrets,
    },
    {
      category: "Workspace",
      label: "Import File / cURL",
      shortcut: "o",
      action: RunAction(ImportFile),
    },
    {
      category: "Workspace",
      label: "Environments & Globals",
      shortcut: "v",
      action: RunAction(ManageEnvs),
    },
    {
      category: "Workspace",
      label: "Cookies",
      shortcut: "b",
      action: RunAction(ManageCookies),
    },
    {
      category: "Workspace",
      label: "Workspace Settings",
      shortcut: "s",
      action: RunAction(EditWorkspaceSettings),
    },
    {
      category: "Workspace",
      label: "New Folder",
      shortcut: "",
      action: FolderNew,
    },
    {
      category: "Workspace",
      label: "Rename Folder",
      shortcut: "",
      action: FolderRename,
    },
    {
      category: "Workspace",
      label: "Move Folder / Request",
      shortcut: "",
      action: FolderMove,
    },
    {
      category: "Workspace",
      label: "Toggle Workspace Pane",
      shortcut: "\\",
      action: RunAction(ToggleWorkspace),
    },
    {
      category: "Response",
      label: "Switch Response View",
      shortcut: "r",
      action: RunAction(SwitchView),
    },
    {
      category: "Response",
      label: "Response History",
      shortcut: "",
      action: RunAction(OpenResponseHistory),
    },
    {
      category: "Response",
      label: "Toggle Soft Wrap",
      shortcut: "w",
      action: RunAction(ToggleWrap),
    },
    {
      category: "Response",
      label: "Stop Stream / Disconnect WS",
      shortcut: "x",
      action: RunAction(StopStream),
    },
    {
      category: "Theme",
      label: "Theme: Dark",
      shortcut: "",
      action: SetTheme(Dark),
    },
    {
      category: "Theme",
      label: "Theme: Light",
      shortcut: "",
      action: SetTheme(Light),
    },
    {
      category: "Theme",
      label: "Theme: High-Contrast",
      shortcut: "",
      action: SetTheme(HighContrast),
    },
    {
      category: "Accessibility",
      label: "Toggle Accessible Cursor",
      shortcut: "",
      action: ToggleAccessibleCursor,
    },
    {
      category: "App",
      label: "Help",
      shortcut: "?",
      action: RunAction(ToggleHelp),
    },
    { category: "App", label: "Quit", shortcut: "q", action: RunAction(Quit), },
  ]
  for name in env_names {
    all.push({
      category: "Env",
      label: "Activate env: " + name,
      shortcut: "",
      action: ActivateEnv(Some(name)),
    })
  }
  all.push({
    category: "Env",
    label: "Activate env: (none)",
    shortcut: "",
    action: ActivateEnv(None),
  })
  for idx, row in rows {
    if !row.is_folder {
      all.push({
        category: row.http_method,
        label: "/" + row.path,
        shortcut: "",
        action: JumpRow(idx),
      })
    }
  }
  let q = query.trim().to_lower().to_owned()
  if q == "" {
    return all
  }
  all.filter(fn(item) {
    fuzzy_contains(item.label.to_lower(), q) ||
    fuzzy_contains(item.category.to_lower(), q)
  })
}

///|
fn fuzzy_contains(haystack : String, needle : String) -> Bool {
  if haystack.contains(needle) {
    return true
  }
  // 顺序子序列模糊匹配
  let h = haystack.to_array()
  let n = needle.to_array()
  let mut ni = 0
  for ch in h {
    if ni < n.length() && ch == n[ni] {
      ni = ni + 1
    }
  }
  ni == n.length()
}
