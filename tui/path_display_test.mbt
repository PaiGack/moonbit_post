///|
/// 路径显示三态：auto 最短优先（并列 cwd > home > abs）；cwd 相对不允许 `../..`，
/// 手动模式不可用时回退绝对路径；Windows 路径统一用 `/` 展示。
async test "display_path auto picks shortest form with cwd tie-break" {
  let cwd = Some("/home/dev/proj")
  let home = Some("/home/dev")
  // 工作区在 cwd 下：cwd 相对明显更短
  assert_eq(
    display_path("/home/dev/proj/demo/.mpost", cwd~, home~),
    "demo/.mpost",
  )
  // cwd 就是工作区根：`./` 省略，直接 `.mpost`
  assert_eq(display_path("/home/dev/proj/.mpost", cwd~, home~), ".mpost")
  // 不在 cwd 下（不允许 ../..），但在 home 下：用 `~/...`
  assert_eq(
    display_path("/home/dev/proj/demo/.mpost", cwd=Some("/tmp/work"), home~),
    "~/proj/demo/.mpost",
  )
  // 既不在 cwd 也不在 home：绝对路径
  assert_eq(display_path("/srv/app/.mpost", cwd~, home~), "/srv/app/.mpost")
  // home 前缀相近但不是同一层目录：不能误判成 `~/`
  assert_eq(
    display_path("/home/dev2/app/.mpost", cwd=Some("/tmp/work"), home~),
    "/home/dev2/app/.mpost",
  )
  // 没有 cwd/home 上下文时退回绝对路径
  assert_eq(display_path("/work/demo/.mpost"), "/work/demo/.mpost")
}

///|
/// 手动模式：cwd / home 不可用时回退绝对；abs 始终绝对。
async test "display_path manual modes fall back to absolute" {
  let path = "/home/dev/proj/demo/.mpost"
  assert_eq(
    display_path(
      path,
      cwd=Some("/tmp"),
      home=Some("/home/dev"),
      mode=PathDisplayMode::Cwd,
    ),
    path,
  )
  assert_eq(
    display_path(
      path,
      cwd=Some("/home/dev/proj"),
      home=Some("/home/dev"),
      mode=PathDisplayMode::Cwd,
    ),
    "demo/.mpost",
  )
  assert_eq(
    display_path(
      path,
      cwd=Some("/tmp"),
      home=Some("/home/dev"),
      mode=PathDisplayMode::Home,
    ),
    "~/proj/demo/.mpost",
  )
  assert_eq(
    display_path(
      path,
      cwd=Some("/home/dev/proj"),
      home=Some("/home/dev"),
      mode=PathDisplayMode::Home,
    ),
    "~/proj/demo/.mpost",
  )
  assert_eq(
    display_path(
      path,
      cwd=Some("/home/dev/proj"),
      home=Some("/home/dev"),
      mode=PathDisplayMode::Absolute,
    ),
    path,
  )
  // 不在 home 下的路径在 home 模式下也回退绝对
  assert_eq(
    display_path(
      "/srv/app/.mpost",
      home=Some("/home/dev"),
      mode=PathDisplayMode::Home,
    ),
    "/srv/app/.mpost",
  )
}

///|
/// Windows 路径：反斜杠展示成 `/`，盘符大小写不敏感，不同盘符回退绝对。
async test "display_path handles windows drive paths" {
  let cwd = Some("C:\\Users\\dev\\proj")
  let home = Some("C:\\Users\\dev")
  assert_eq(display_path("C:\\Users\\dev\\proj\\.mpost", cwd~, home~), ".mpost")
  assert_eq(
    display_path(
      "C:\\Users\\dev\\proj\\.mpost",
      cwd~,
      home~,
      mode=PathDisplayMode::Home,
    ),
    "~/proj/.mpost",
  )
  assert_eq(display_path("c:\\Users\\dev\\proj\\.mpost", cwd~, home~), ".mpost")
  assert_eq(display_path("D:\\ws\\.mpost", cwd~, home~), "D:/ws/.mpost")
}

///|
/// 命令带按 cwd/home/模式显示；env 只显示激活名；`P` 浮层展示完整绝对路径。
async test "header uses path display modes and env shows active name only" {
  let (screen, frame) = frame_fixture()
  let paths = WorkspacePaths::new(
    config=Some("/home/dev/proj/demo/.mpost"),
    env=Some("/home/dev/proj/demo/.mpost/env/dev.json"),
    cwd=Some("/home/dev/proj"),
    home=Some("/home/dev"),
  )
  draw(screen, { ..frame, workspace_paths: paths, })
  let row = screen.row_string(0)
  assert_true(row.contains("demo/.mpost"))
  assert_true(row.contains("env: dev"))
  assert_false(row.contains("/home/dev/proj/demo/.mpost"))
  assert_false(row.contains("dev.json"))
  // 手动切到 home / abs
  let (screen_home, frame_home) = frame_fixture()
  draw(screen_home, {
    ..frame_home,
    workspace_paths: WorkspacePaths::new(
      config=Some("/home/dev/proj/demo/.mpost"),
      cwd=Some("/home/dev/proj"),
      home=Some("/home/dev"),
      mode=PathDisplayMode::Home,
    ),
  })
  assert_true(
    screen_home.row_string(0).contains("~/proj/demo/.mpost"),
  )
  let (screen_abs, frame_abs) = frame_fixture()
  draw(screen_abs, {
    ..frame_abs,
    workspace_paths: WorkspacePaths::new(
      config=Some("/home/dev/proj/demo/.mpost"),
      cwd=Some("/home/dev/proj"),
      home=Some("/home/dev"),
      mode=PathDisplayMode::Absolute,
    ),
  })
  assert_true(
    screen_abs.row_string(0).contains("/home/dev/proj/demo/.mpost"),
  )
}

///|
/// `s` 打开设置浮层（含 Path Display 模式与完整 workspace 路径），
/// 切模式后会同步命令带路径显示。
async test "s settings popup includes path display modes and workspace path" {
  assert_eq(
    action_of_key(key(@input.KeyCode::Char('s'))),
    Action::EditWorkspaceSettings,
  )
  let state = AppState::new(
    workspace_collection(),
    start=StartConfig::new(),
    backend=Some(noop_backend),
    workspace_paths=WorkspacePaths::new(
      config=Some("/home/dev/proj/demo/.mpost"),
      env=Some("/home/dev/proj/demo/.mpost/env/dev.json"),
      cwd=Some("/home/dev/proj"),
      home=Some("/home/dev"),
    ),
  )
  state.last_layout = Some(Layout::compute(80, 24))
  ignore(apply_action(Action::EditWorkspaceSettings, state))
  let editor = state.settings_editor.unwrap()
  for _ in 0..<5 {
    editor.move_field(1)
  }
  assert_true(editor.active_is_path_mode())
  ignore(handle_text_mode(key(@input.KeyCode::Right), state))
  assert_eq(editor.path_mode, PathDisplayMode::Cwd)
  let text = draw_text_of(state)
  assert_true(text.contains("Workspace Settings"))
  assert_true(text.contains("[cwd]"))
  assert_true(text.contains("/home/dev/proj/demo/.mpost"))
  ignore(handle_text_mode(key(@input.KeyCode::Char('s'), ctrl=true), state))
  assert_eq(state.workspace_paths.mode, PathDisplayMode::Cwd)
}
