// Derived from PaiGack/moonbit_dive tui/app.mbt
// https://github.com/PaiGack/dive/blob/main/tui/app.mbt
// Apache-2.0 (见仓库根 LICENSE / NOTICE)
// 改写：数据源换成 collection；主循环改成 with_task_group 里 read_event 与请求任务共存；
//       进 alt screen 之前先探 /dev/tty，拿不到就退化成一行错误提示

///|
/// L4 主循环。
///
/// 这一层只做四件事：拿终端尺寸 → 组装 `Frame` → 等一次事件 → 把动作施加回状态。
/// 「事件怎么变成新的视图状态」在 `keys.mbt`，「画面怎么拼」在 `render.mbt`，
/// 「终端生命周期」在 `alt_screen.mbt`，都从数据源解耦，方便单测。
///
/// 主循环形态：`with_task_group` 里 `tty.read_event()` 与请求 task 共存，
/// 画帧路径上不做任何同步等待。请求在**独立的 task** 里跑，跑完把结果送进
/// 共享的 `EventQueue`，主循环下一轮用 `try_get` 取走。
///
/// 进 alternate screen 之前先探 `/dev/tty`：拿不到就退化成一行错误提示、不切屏
/// （见 `probe_terminal`）。
/// 响应区文本行缓存，避免每帧与每次光标移动都重复解码/解析/折行。
pub(all) struct ResponseLinesCache {
  response_version : Int32
  folds_version : Int32
  view : ResponseView?
  preview_bytes : Int32
  wrap : Bool
  wrap_width : Int32
  lines : Array[DetailLine]
}

///|
/// TUI 主状态：列表视图、左右面板滚动、编辑器状态与工作区后端。
pub(all) struct AppState {
  /// collection 名（标题行）
  title : String
  /// 顶部命令带展示的工作区配置文件 / env 配置文件路径
  mut workspace_paths : WorkspacePaths
  /// 请求树视图
  mut view : ListView
  /// 选中项的详情（每帧按光标现算）
  mut details : DetailSource?
  /// 当前选中请求的响应状态（由 `responses` 按路径同步）
  mut response : ResponseState
  /// 每条请求最近一次的响应（按层级路径绑定，切回时恢复）
  mut responses : Map[String, ResponseState]
  /// 当前焦点（List / Request / Response；Detail 兼容 Request）
  mut focus : Focus
  /// 请求区（右栏上段）的滚动位置
  request_scroll : Viewport
  /// 响应区（右栏下段）的滚动位置
  response_scroll : Viewport
  /// 兼容旧称：指向 `request_scroll`
  detail_scroll : Viewport
  /// 帮助浮层是否展开
  mut help_visible : Bool
  /// 上一帧的布局；鼠标事件要用它把屏幕坐标换成面板 + 行号
  mut last_layout : Layout?
  /// 是否有一个待起的发送任务（`apply_action` 置真、`run_app` 消费）
  mut pending_send : Bool
  /// 正在跑的流式任务（按 `x` 停止时取消它）；非流式 / 已结束为 `None`
  mut stream_task : @async.Task[Unit]?
  /// 当前流的请求路径（流结束时清掉）
  mut stream_path : String?
  /// 响应区是否跟随流的最新一条（手动上滚就解除）
  mut stream_follow : Bool
  /// WebSocket 发送队列：主循环 `Enter` 时把输入行内容塞进来，发送 task 取走。
  /// 每次发起新连接都换一个，免得上一条连接残留的消息串到新连接里。
  mut ws_outbox : WsOutbox
  /// 编辑态里按了 `Ctrl+Enter`：等落盘回执回来就立刻发一次（`commit_editor` 置真、
  /// `apply_effect_outcome` 消费）。落盘是异步的，直接发会发出改之前的旧请求。
  mut send_after_commit : Bool
  /// 响应视图（body / headers / raw）；`None` 表示全部折叠
  mut response_view : ResponseView?
  /// 请求内容标签（body / headers，`None` 表示同时折叠）
  mut request_tab : RequestTab?
  /// 是否展示内置请求头（默认隐藏）
  mut show_builtin_headers : Bool
  /// 是否显示 auth 敏感字段（默认隐藏；点 auth 类型行的 `[show secrets]` 切换）
  mut show_auth_secrets : Bool
  /// 每条请求被用户取消勾选的内置请求头名称（按路径存储，小写）
  disabled_builtins_by_path : Map[String, Array[String]]
  /// 浏览态上一次单击自定义请求头的行号（用于双击直接进入编辑态）
  mut last_header_click_index : Int32?
  /// 浏览态上一次单击查询参数的行号（用于双击直接进入编辑态）
  mut last_param_click_index : Int32?
  /// 浏览态上一次单击请求体内容行的行号（用于双击直接进入编辑态）
  mut last_body_click_index : Int32?
  /// 单栏下当前激活的视图（`1` 树 / `2` 请求 / `3` 全屏响应）
  mut single_view : SingleView
  /// P3：折叠的 JSON 节点路径
  folds : Map[String, Unit]
  /// 响应区版本号（响应变更时递增，用于行缓存失效）
  mut response_version : Int32
  /// 折叠版本号（folds 变更时递增，用于行缓存失效）
  mut folds_version : Int32
  /// 响应体预览字节上限（默认 64KB，按 n 递增加载）
  mut response_preview_bytes : Int32
  /// 响应区是否开启软折行
  mut response_wrap : Bool
  /// 响应区水平滚动列偏移（关闭折行或超宽行时使用）
  mut response_hscroll : Int32
  /// 请求区标签行水平滚动偏移（窄屏 / 标签多时滚动，见 `tab_strip.mbt`）
  mut request_tab_hscroll : Int32
  /// 响应区标签行水平滚动偏移
  mut response_tab_hscroll : Int32
  /// 上一次「跟随展开」过的请求标签下标（-2 = 还没算过）；变了才 reveal，否则只夹紧
  mut request_tab_revealed : Int32
  /// 上一次「跟随展开」过的响应视图下标
  mut response_tab_revealed : Int32
  /// 响应区行缓存
  mut response_cache : ResponseLinesCache?
  /// 请求区光标所在行（相对内容）
  mut request_cursor : Int32
  /// 响应区光标所在行（相对内容）
  mut response_cursor : Int32
  /// P3：详情面板光标所在行（兼容旧称，指向 `request_cursor`）
  mut detail_cursor : Int32
  /// P3：请求编辑（非空表示模态编辑器开着）
  mut editor : EditorState?
  /// P3：编辑草稿（按路径覆盖选中请求）
  mut draft : Draft?
  /// P3：过滤输入态（`/` 之后）
  mut filter_input : Bool
  /// 待办的工作区副作用（`apply_action` 置真、`run_app` 消费）
  mut pending_effect : Effect?
  /// 工作区后端（写盘 / 导入 / 列文件）；`None` 时只改内存、不落盘
  backend : Backend?
  /// 状态行的临时消息（保存成功 / 失败原因）
  mut status : String?
  /// 临时消息是不是错误（状态行标红）
  mut status_error : Bool
  /// 等待确认删除的请求 id（`d` 按一次挂上、再按 `y` 才删）
  mut confirm_delete : String?
  /// 等待确认退出（最外层按 `Esc` 挂上、再按 `y` 才退）
  mut confirm_quit : Bool
  /// 退出确认当前选中项：`false` 为取消，`true` 为确认退出
  mut confirm_quit_yes : Bool
  /// 导入文件的选择器（`i` 打开）
  mut importer : ImportState?
  /// `file` / `formdata` 文件路径选择器
  mut file_picker : FilePickerState?
  /// env 编辑器（`v` 打开工作区变量，`V` 管理器里 `e` 打开环境文件）
  mut env_editor : EnvEditorState?
  /// 环境管理器（`V` 打开）
  mut env_manager : EnvManagerState?
  /// 环境列表缓存（打开管理器时先用它展示）
  mut env_info : EnvInfo
  /// 环境类 effect 在途（同一时刻只允许一个）
  mut env_busy : Bool
  /// workspace 设置浮层（`S` / 点 workspace 面板底部 `[settings]` 打开）
  mut settings_editor : SettingsEditorState?
  /// 当前生效的 workspace 请求限制与安全选项（后端回执 / 浮层保存都会更新）
  mut limits : RequestLimits
  /// collection 与插值作用域：选中项变化时重建 `details`
  mut collection : @collection.Collection
  mut vars : @collection.VarScope
}

///|
/// 进界面时的初始态：光标落点与初始焦点。
#derive(Eq, Debug)
pub(all) struct StartConfig {
  /// 光标落点的路径；找不到就留在第 0 行
  path : String?
  /// 起始焦点
  focus : Focus
}

///|
/// 缺省初始态：首行、焦点在请求树。
pub fn StartConfig::new() -> StartConfig {
  { path: None, focus: Focus::List, }
}

///|
/// 从 collection 建状态。
pub fn AppState::new(
  collection : @collection.Collection,
  start~ : StartConfig,
  backend~ : Backend? = None,
  limits~ : RequestLimits = RequestLimits::default(),
  workspace_paths~ : WorkspacePaths = WorkspacePaths::empty(),
) -> AppState {
  let vars = @collection.VarScope::from_collection(collection)
  let view = ListView::from_collection(collection)
  let state = {
    title: collection.info_name,
    workspace_paths,
    view,
    details: None,
    response: ResponseState::Idle,
    responses: Map([]),
    focus: start.focus,
    request_scroll: Viewport::new(0, 1),
    response_scroll: Viewport::new(0, 1),
    detail_scroll: Viewport::new(0, 1),
    help_visible: false,
    last_layout: None,
    pending_send: false,
    stream_task: None,
    stream_path: None,
    stream_follow: true,
    ws_outbox: WsOutbox::new(),
    send_after_commit: false,
    response_view: Some(ResponseView::Body),
    request_tab: Some(RequestTab::Body),
    show_builtin_headers: false,
    show_auth_secrets: false,
    disabled_builtins_by_path: Map([]),
    last_header_click_index: None,
    last_param_click_index: None,
    last_body_click_index: None,
    single_view: Tree,
    folds: {},
    response_version: 0,
    folds_version: 0,
    response_preview_bytes: max_body_preview_bytes,
    response_wrap: true,
    response_hscroll: 0,
    request_tab_hscroll: 0,
    response_tab_hscroll: 0,
    request_tab_revealed: -2,
    response_tab_revealed: -2,
    response_cache: None,
    request_cursor: 0,
    response_cursor: 0,
    detail_cursor: 0,
    editor: None,
    draft: None,
    filter_input: false,
    pending_effect: None,
    backend,
    status: None,
    status_error: false,
    confirm_delete: None,
    confirm_quit: false,
    confirm_quit_yes: false,
    importer: None,
    file_picker: None,
    env_editor: None,
    env_manager: None,
    env_info: EnvInfo::empty(),
    env_busy: false,
    settings_editor: None,
    limits,
    collection,
    vars,
  }
  match start.path {
    Some(path) => state.focus_path(path)
    None => ()
  }
  state.focus = start.focus
  state.refresh_details()
  state
}

///|
/// 把光标落到 `path`：路径存在就挪过去，不存在退到最近的可定位行。
pub fn AppState::focus_path(self : AppState, path : String) -> Unit {
  let mut candidate = path
  while candidate != "" {
    match self.view.index_of_path(candidate) {
      Some(index) => {
        self.view.move_to(index)
        self.focus = Focus::List
        return
      }
      None => ()
    }
    let slash = candidate.rev_find("/")
    guard slash is Some(index) else { break }
    candidate = candidate[:index].to_owned()
  }
  self.view.move_to_home()
}

///|
/// `1`：焦点直达左栏（工作区请求树）。树上光标不动。
pub fn AppState::focus_list_pane(self : AppState) -> Unit {
  self.focus = Focus::List
  self.single_view = Tree
}

///|
/// `2`：焦点直达右栏请求区。树上光标不动，请求区光标保留原位。
///
/// 窄屏右栏退化时不静默：焦点不动，状态行红字说一句。还没画过一帧时按放得下算。
pub fn AppState::focus_detail_pane(self : AppState) -> Unit {
  self.focus_right_pane(Focus::Request)
}

///|
/// `3`：焦点直达右栏响应区。树上光标不动，响应区光标保留原位。
pub fn AppState::focus_response_pane(self : AppState) -> Unit {
  self.focus_right_pane(Focus::Response)
}

///|
/// 右栏聚焦的共用实现。
fn AppState::focus_right_pane(self : AppState, target : Focus) -> Unit {
  if self.focus.canonical() == target {
    return
  }
  let single = match self.last_layout {
    Some(layout) => layout.single_column
    None => false
  }
  if single {
    // 单栏：`1` / `2` / `3` 切「树 / 请求 / 全屏响应」三视图，
    // 状态行明确显示，不再只是「右栏被隐藏」红字。
    self.single_view = single_view_of_focus(target)
  }
  self.focus = target
  if self.last_layout is Some(layout) && layout.single_column {
    self.single_view = single_view_of_focus(target)
  }
  let pane = focus_pane_id(target)
  if pane == PaneId::Response {
    let len = self.cached_response_lines().length()
    self.response_scroll.set_content(max(len - 4, 0))
  } else {
    ignore(self.pane_content_length(pane))
  }
  self.ensure_pane_cursor_visible(pane)
}

///|
/// 按当前光标行重建右侧详情数据源，并同步到该请求的缓存响应。
pub fn AppState::refresh_details(self : AppState) -> Unit {
  let row = self.view.cursor_row()
  let next = detail_source_of(self.collection, row, self.vars)
  let next = apply_draft(next, self.draft, self.vars)
  self.details = self.apply_disabled_builtins(next)
  self.sync_response()
  self.request_tab = Some(RequestTab::Body)
  self.request_scroll.to_top()
  self.response_scroll.to_top()
  self.request_cursor = 0
  self.response_cursor = 0
  self.response_hscroll = 0
  self.response_preview_bytes = max_body_preview_bytes
  self.detail_scroll.to_top()
  self.detail_cursor = 0
}

///|
fn AppState::apply_disabled_builtins(
  self : AppState,
  details : DetailSource?,
) -> DetailSource? {
  match details {
    Some(d) =>
      match (d.request, self.disabled_builtins_by_path.get(d.path)) {
        (Some(req), Some(disabled)) =>
          Some({
            ..d,
            request: Some({ ..req, disabled_builtins: disabled.copy(), }),
          })
        _ => Some(d)
      }
    None => None
  }
}

///|
/// 把 `responses` 里当前选中请求的缓存响应同步到 `response`。
/// 没有响应过的请求显示 `Idle`，绝不把别的请求的响应错配过来。
pub fn AppState::sync_response(self : AppState) -> Unit {
  let path = self.view.cursor_path_from_visible()
  let cached = match path {
    Some(path) => self.responses.get(path)
    None => None
  }
  self.response = match cached {
    Some(response) => response
    None => ResponseState::Idle
  }
  self.response_version = self.response_version + 1
}

///|
/// 当前布局下响应区软折行的可用列宽（为选中行前缀 `"> "` 预留 2 列）。
pub fn AppState::response_wrap_width(self : AppState) -> Int32 {
  if !self.response_wrap {
    return 0
  }
  match self.last_layout {
    Some(layout) => {
      let pane = if layout.single_column {
        layout.pane(PaneId::List)
      } else {
        layout.pane(PaneId::Response)
      }
      match pane {
        Some(pane) => max(pane.inner_width() - 2, 1)
        None => 0
      }
    }
    None => 0
  }
}

///|
/// 获取（并在必要时重建）缓存的响应区渲染行。
pub fn AppState::cached_response_lines(
  self : AppState,
  wrap_width? : Int32,
) -> Array[DetailLine] {
  let effective_width = match wrap_width {
    Some(w) => if self.response_wrap { max(w, 0) } else { 0 }
    None => self.response_wrap_width()
  }
  match self.response_cache {
    Some(cache) =>
      if cache.response_version == self.response_version &&
        cache.folds_version == self.folds_version &&
        cache.view == self.response_view &&
        cache.preview_bytes == self.response_preview_bytes &&
        cache.wrap == self.response_wrap &&
        cache.wrap_width == effective_width {
        return cache.lines
      }
    None => ()
  }
  let lines = response_lines_for(
    self.details,
    self.response,
    { view: self.response_view, folds: self.folds, },
    leading_space=false,
    preview_bytes=self.response_preview_bytes,
    wrap_width=effective_width,
  )
  self.response_cache = Some({
    response_version: self.response_version,
    folds_version: self.folds_version,
    view: self.response_view,
    preview_bytes: self.response_preview_bytes,
    wrap: self.response_wrap,
    wrap_width: effective_width,
    lines,
  })
  lines
}

///|
/// 扩充响应体预览窗口（每次 +64KB），到达完整长度后返回 `false`。
pub fn AppState::load_more_response_bytes(self : AppState) -> Bool {
  match self.response {
    Received(outcome) => {
      if self.response_preview_bytes >= outcome.body.length() {
        return false
      }
      self.response_preview_bytes = min(
        self.response_preview_bytes + max_body_preview_bytes,
        outcome.body.length(),
      )
      true
    }
    Streaming(outcome) => {
      if self.response_preview_bytes >= outcome.bytes {
        return false
      }
      self.response_preview_bytes = min(
        self.response_preview_bytes + max_body_preview_bytes,
        outcome.bytes,
      )
      true
    }
    _ => false
  }
}

///|
/// 切换响应区软折行开关。
pub fn AppState::toggle_response_wrap(self : AppState) -> Unit {
  self.response_wrap = !self.response_wrap
  if self.response_wrap {
    self.response_hscroll = 0
  }
  self.response_cursor = 0
  self.response_scroll.to_top()
}

///|
/// 响应区水平滚动 `delta` 列（夹在 >= 0）。
pub fn AppState::scroll_response_horizontal(
  self : AppState,
  delta : Int32,
) -> Unit {
  self.response_hscroll = max(self.response_hscroll + delta, 0)
}

///|
/// 当前响应区光标所在行是否对应可折叠 JSON 节点。
pub fn AppState::response_cursor_has_fold(self : AppState) -> Bool {
  let lines = self.cached_response_lines()
  let header_rows = response_header_rows(self.response, view=self.response_view)
  let index = self.response_cursor + header_rows
  if index < 0 || index >= lines.length() {
    return false
  }
  lines[index].fold_path is Some(_)
}

///|
/// 请求区现在是「一条请求都没有」的占位模板（空工作区 / 过滤没命中）：
/// 这时画的是 `request_placeholder_lines` 的三行提示，不是某条请求的详情。
fn AppState::request_placeholder(self : AppState) -> Bool {
  self.editor is None && self.details is None
}

///|
fn AppState::desired_request_rows(self : AppState) -> Int32 {
  match self.editor {
    Some(editor) => editor_lines(editor).length()
    None =>
      match self.details {
        Some(details) =>
          request_lines_for(
            details,
            tab=self.request_tab,
            folds=self.folds,
            show_builtin=self.show_builtin_headers,
            show_secrets=self.show_auth_secrets,
          ).length()
        None => 3
      }
  }
}

///|
/// 请求区当前显示的全部行（编辑态取就地表单，浏览态按标签/折叠/内置头现算）。
pub fn AppState::request_view_lines(self : AppState) -> Array[DetailLine] {
  match self.editor {
    Some(editor) => editor_lines(editor)
    None =>
      match self.details {
        Some(details) =>
          request_lines_for(
            details,
            tab=self.request_tab,
            folds=self.folds,
            show_builtin=self.show_builtin_headers,
            show_secrets=self.show_auth_secrets,
          )
        None =>
          request_placeholder_lines(filtered=!self.view.all_rows.is_empty())
      }
  }
}

///|
/// 请求区当前固定头部行数（请求行 / URI 行 / 标签行 / 展开时的横线）。
/// 占位模板的三行全部固定，不参与滚动与光标。
pub fn AppState::request_header_row_count(self : AppState) -> Int32 {
  if self.request_placeholder() {
    return 3
  }
  request_header_rows(
    match self.editor {
      Some(editor) => editor.tab
      None => self.request_tab
    },
  )
}

///|
/// 请求区面板内容区第 `row_in_pane` 行对应的内容下标（光标坐标系）；
/// 落在固定头部或空白行时给 `None`。分组标签吸顶时逐行对齐，不会错位。
pub fn AppState::request_content_index_at(
  self : AppState,
  row_in_pane : Int32,
) -> Int32? {
  request_content_row(
    self.request_view_lines(),
    self.request_header_row_count(),
    self.request_scroll.offset,
    row_in_pane,
  )
}

///|
/// 请求区当前可见的滚动窗口行数（扣掉固定头部与吸顶的分组标签行）。
pub fn AppState::request_scroll_window(
  self : AppState,
  height : Int32,
) -> Int32 {
  request_scroll_window(
    self.request_view_lines(),
    self.request_header_row_count(),
    self.request_scroll.offset,
    height,
  )
}

///|
/// 某个右栏面板当前的行数（按当前响应视图 + 折叠态现算，渲染与导航共用）。
pub fn AppState::pane_content_length(self : AppState, pane : PaneId) -> Int32 {
  match pane {
    PaneId::Request | PaneId::Detail =>
      // 与响应区同口径：只数可滚动的正文行，固定头部（请求行 / 标签行 / 横线）不算
      max(
        self.request_view_lines().length() - self.request_header_row_count(),
        0,
      )
    PaneId::Response => {
      let total = self.cached_response_lines().length()
      let header_rows = response_header_rows(
        self.response,
        view=self.response_view,
      )
      max(total - header_rows, 0)
    }
    _ => 1
  }
}

///|
/// 详情面板当前的行数（兼容旧称，指向请求区）。
pub fn AppState::detail_content_length(self : AppState) -> Int32 {
  self.pane_content_length(PaneId::Request)
}

///|
/// 某个右栏面板的滚动视口。
pub fn AppState::pane_viewport(self : AppState, pane : PaneId) -> Viewport {
  match pane {
    PaneId::Response => self.response_scroll
    _ => self.request_scroll
  }
}

///|
/// 某个右栏面板的光标行。
pub fn AppState::pane_cursor(self : AppState, pane : PaneId) -> Int32 {
  match pane {
    PaneId::Response => self.response_cursor
    _ => self.request_cursor
  }
}

///|
/// 直接设置某个右栏面板的光标行。
pub fn AppState::set_pane_cursor(
  self : AppState,
  pane : PaneId,
  value : Int32,
) -> Unit {
  match pane {
    PaneId::Response => self.response_cursor = value
    _ => {
      self.request_cursor = value
      self.detail_cursor = value
    }
  }
}

///|
/// 右栏面板光标移动 `delta` 行（夹在内容范围内）。
pub fn AppState::move_pane_cursor(
  self : AppState,
  pane : PaneId,
  delta : Int32,
) -> Unit {
  let length = self.pane_content_length(pane)
  let next = clamp(self.pane_cursor(pane) + delta, 0, max(length - 1, 0))
  self.set_pane_cursor(pane, next)
  self.ensure_pane_cursor_visible(pane)
}

///|
/// 保证右栏面板光标在视口内。
pub fn AppState::ensure_pane_cursor_visible(
  self : AppState,
  pane : PaneId,
) -> Unit {
  let length = self.pane_content_length(pane)
  let cursor = clamp(self.pane_cursor(pane), 0, max(length - 1, 0))
  self.set_pane_cursor(pane, cursor)
  let viewport = self.pane_viewport(pane)
  let window = max(viewport.window, 1)
  if cursor < viewport.offset {
    viewport.offset = cursor
  }
  let bottom = viewport.offset + window - 1
  if cursor > bottom {
    viewport.offset = cursor - window + 1
  }
  viewport.clamp()
}

///|
/// 详情面板光标移动 `delta` 行（兼容旧称，指向请求区）。
pub fn AppState::move_detail_cursor(self : AppState, delta : Int32) -> Unit {
  self.move_pane_cursor(PaneId::Request, delta)
}

///|
/// 保证详情光标在视口内（兼容旧称）。
pub fn AppState::ensure_detail_cursor_visible(self : AppState) -> Unit {
  self.ensure_pane_cursor_visible(PaneId::Request)
}

///|
fn AppState::toggle_fold_at_path(self : AppState, path : String) -> Unit {
  if self.folds.contains(path) {
    self.folds.remove(path)
  } else {
    self.folds.set(path, ())
  }
  self.folds_version = self.folds_version + 1
}

///|
fn AppState::clear_response_folds(self : AppState) -> Unit {
  let to_remove : Array[String] = []
  for path, _ in self.folds {
    if !path.has_prefix("req:") {
      to_remove.push(path)
    }
  }
  for path in to_remove {
    self.folds.remove(path)
  }
  self.folds_version = self.folds_version + 1
}

///|
/// 全折 / 全展响应区 JSON/XML 节点（`z` / `Z`）。
pub fn AppState::fold_json_all(self : AppState) -> Unit {
  let lines = self.cached_response_lines()
  for line in lines {
    match line.fold_path {
      Some(path) => self.folds.set(path, ())
      None => ()
    }
  }
  self.folds_version = self.folds_version + 1
}

///|
pub fn AppState::unfold_json_all(self : AppState) -> Unit {
  self.clear_response_folds()
}

///|
/// 全折 / 全展请求区 JSON/XML 节点（`z` / `Z`）。
pub fn AppState::fold_request_all(self : AppState) -> Unit {
  guard self.editor is None else { return }
  match self.details {
    Some(details) => {
      let lines = request_lines_for(
        details,
        tab=self.request_tab,
        folds=self.folds,
        show_secrets=self.show_auth_secrets,
      )
      for line in lines {
        match line.fold_path {
          Some(path) => self.folds.set(path, ())
          None => ()
        }
      }
      self.folds_version = self.folds_version + 1
    }
    None => ()
  }
}

///|
pub fn AppState::unfold_request_all(self : AppState) -> Unit {
  let to_remove : Array[String] = []
  for path, _ in self.folds {
    if path.has_prefix("req:") {
      to_remove.push(path)
    }
  }
  for path in to_remove {
    self.folds.remove(path)
  }
  self.folds_version = self.folds_version + 1
}

///|
/// 浏览态 `headers` 标签下 `[+ builtin (n)]` 切换行在内容区中的相对行号（无内置头时返回 `None`）。
pub fn AppState::request_builtin_toggle_row(self : AppState) -> Int32? {
  guard self.editor is None && self.request_tab == Some(RequestTab::Headers) else {
    return None
  }
  match self.details {
    Some(details) =>
      match request_header_row_target(details, self.show_builtin_headers, 0) {
        Some(RequestHeaderRowTarget::BuiltinToggle) => Some(0)
        _ => None
      }
    None => None
  }
}

///|
/// 浏览态 `headers` 标签下当前请求区光标所在行的交互目标。
pub fn AppState::request_header_target_at_cursor(
  self : AppState,
) -> RequestHeaderRowTarget? {
  guard self.editor is None && self.request_tab == Some(RequestTab::Headers) else {
    return None
  }
  match self.details {
    Some(details) =>
      request_header_row_target(
        details,
        self.show_builtin_headers,
        self.request_cursor,
        show_secrets=self.show_auth_secrets,
      )
    None => None
  }
}

///|
/// 当前请求区光标是否停在 `[+ builtin (n)]` 切换行上。
pub fn AppState::request_cursor_is_builtin_toggle(self : AppState) -> Bool {
  match self.request_builtin_toggle_row() {
    Some(row) => self.request_cursor == row
    None => false
  }
}

///|
/// 切换请求区内置请求头（mpost / auth / body）的查看与隐藏。
pub fn AppState::toggle_builtin_headers(self : AppState) -> Unit {
  self.show_builtin_headers = !self.show_builtin_headers
  self.request_scroll.set_content(self.pane_content_length(PaneId::Request))
  self.request_scroll.clamp()
  self.ensure_pane_cursor_visible(PaneId::Request)
}

///|
/// 切换 auth 敏感字段（token / password / apikey key 等）的显示与隐藏。
pub fn AppState::toggle_auth_secrets(self : AppState) -> Unit {
  self.show_auth_secrets = !self.show_auth_secrets
}

///|
/// 浏览态勾选/取消勾选某条内置请求头（按名称大小写不敏感）。
pub fn AppState::toggle_builtin_header_by_name(
  self : AppState,
  name : String,
) -> Unit {
  let lower = name.trim().to_lower().to_owned()
  if lower == "" {
    return
  }
  guard self.details is Some(details) else { return }
  let current = match self.disabled_builtins_by_path.get(details.path) {
    Some(arr) => arr.copy()
    None =>
      match details.request {
        Some(req) => req.disabled_builtins.copy()
        None => []
      }
  }
  let mut found : Int32 = -1
  for i, item in current {
    if item == lower {
      found = i
      break
    }
  }
  if found >= 0 {
    ignore(current.remove(found))
  } else {
    current.push(lower)
  }
  self.disabled_builtins_by_path.set(details.path, current.copy())
  match self.draft {
    Some(draft) if draft.path == details.path =>
      self.draft = Some({ ..draft, disabled_builtins: current.copy(), })
    _ => ()
  }
  self.details = self.apply_disabled_builtins(self.details)
  if self.backend is Some(_) && details.id is Some(_) {
    match raw_request_of(self.collection, details.path) {
      Some(raw) => {
        let editor = EditorState::from_prepared(
          details.path,
          raw,
          name=details.name,
          id=details.id,
          initial_tab=self.request_tab,
          defaults=self.limits,
        )
        match self.draft {
          Some(draft) if draft.path == details.path => editor.apply_draft(draft)
          _ => ()
        }
        editor.disabled_builtins.clear()
        for item in current {
          editor.disabled_builtins.push(item)
        }
        self.pending_effect = Some(
          Effect::SaveRequest(editor.to_request_draft()),
        )
      }
      None => ()
    }
  }
}

///|
/// 浏览态勾选/取消勾选第 `index` 条自定义请求头（同步写回草稿并在工作区会话中落盘）。
pub fn AppState::toggle_custom_header_enabled(
  self : AppState,
  index : Int32,
) -> Unit {
  guard self.details is Some(details) else { return }
  guard raw_request_of(self.collection, details.path) is Some(raw) else {
    return
  }
  let editor = EditorState::from_prepared(
    details.path,
    raw,
    name=details.name,
    id=details.id,
    initial_tab=self.request_tab,
    defaults=self.limits,
  )
  match self.draft {
    Some(draft) if draft.path == details.path => editor.apply_draft(draft)
    _ => ()
  }
  if index < 0 || index >= editor.headers.length() {
    return
  }
  editor.headers[index].enabled = !editor.headers[index].enabled
  let saved_tab = self.request_tab
  let saved_cursor = self.request_cursor
  let saved_offset = self.request_scroll.offset
  self.draft = Some(editor.to_draft())
  self.refresh_details()
  self.request_tab = saved_tab
  self.request_cursor = saved_cursor
  self.request_scroll.offset = saved_offset
  self.request_scroll.clamp()
  if self.backend is Some(_) && details.id is Some(_) {
    self.pending_effect = Some(Effect::SaveRequest(editor.to_request_draft()))
  }
}

///|
/// 当前请求区光标所在行是否对应可折叠 JSON/XML 节点。
pub fn AppState::request_cursor_has_fold(self : AppState) -> Bool {
  guard self.editor is None else { return false }
  let details = match self.details {
    Some(details) => details
    None => return false
  }
  let lines = request_lines_for(
    details,
    tab=self.request_tab,
    folds=self.folds,
    show_builtin=self.show_builtin_headers,
    show_secrets=self.show_auth_secrets,
  )
  let header_rows = request_header_rows(self.request_tab)
  let index = self.request_cursor + header_rows
  if index < 0 || index >= lines.length() {
    return false
  }
  lines[index].fold_path is Some(_)
}

///|
/// 请求区光标所在行对应的可折叠 JSON/XML 节点 → 切折叠态。
pub fn AppState::toggle_request_fold_at_cursor(self : AppState) -> Bool {
  guard self.editor is None else { return false }
  let details = match self.details {
    Some(details) => details
    None => return false
  }
  let lines = request_lines_for(
    details,
    tab=self.request_tab,
    folds=self.folds,
    show_builtin=self.show_builtin_headers,
    show_secrets=self.show_auth_secrets,
  )
  let header_rows = request_header_rows(self.request_tab)
  let index = self.request_cursor + header_rows
  if index < 0 || index >= lines.length() {
    return false
  }
  match lines[index].fold_path {
    Some(path) => {
      self.toggle_fold_at_path(path)
      true
    }
    None => false
  }
}

///|
/// 响应区光标所在行对应的可折叠 JSON/XML 节点 → 切折叠态。
pub fn AppState::toggle_fold_at_cursor(self : AppState) -> Unit {
  let lines = self.cached_response_lines()
  let header_rows = response_header_rows(self.response, view=self.response_view)
  let index = self.response_cursor + header_rows
  if index < 0 || index >= lines.length() {
    return
  }
  match lines[index].fold_path {
    Some(path) => self.toggle_fold_at_path(path)
    None => ()
  }
}

///|
/// 点击右栏某面板的第 `screen_row` 行（内容区相对行）：落光标 + 切焦点。
///
/// 点在内容区空白处（越过最后一行）只切焦点、不动光标，返回 `false`。
pub fn AppState::select_pane_at_screen_row(
  self : AppState,
  pane : PaneId,
  screen_row : Int32,
) -> Bool {
  self.focus = match pane {
    PaneId::Response => Focus::Response
    _ => Focus::Request
  }
  if screen_row < 0 {
    return false
  }
  let index = match pane {
    PaneId::Response => self.response_scroll.offset + screen_row
    // 请求区有分组标签吸顶，行号要按同一套映射换算，否则点到的不是眼睛看到的那行
    _ =>
      match
        self.request_content_index_at(
          screen_row + self.request_header_row_count(),
        ) {
        Some(index) => index
        None => return false
      }
  }
  if index < 0 || index >= self.pane_content_length(pane) {
    return false
  }
  self.set_pane_cursor(pane, index)
  true
}

///|
/// 点击详情面板的第 `screen_row` 行（兼容旧称，指向请求区）。
pub fn AppState::select_detail_at_screen_row(
  self : AppState,
  screen_row : Int32,
) -> Bool {
  self.select_pane_at_screen_row(PaneId::Request, screen_row)
}

///|
/// 右键点右栏行：落光标 + 切该行 JSON 节点的折叠态（不可折叠的行只落光标）。
pub fn AppState::toggle_pane_fold_at_screen_row(
  self : AppState,
  pane : PaneId,
  screen_row : Int32,
) -> Bool {
  if !self.select_pane_at_screen_row(pane, screen_row) {
    return false
  }
  if pane == PaneId::Response {
    self.toggle_fold_at_cursor()
  } else if pane == PaneId::Request {
    ignore(self.toggle_request_fold_at_cursor())
  }
  true
}

///|
/// 右键点详情行（兼容旧称）。
pub fn AppState::toggle_detail_fold_at_screen_row(
  self : AppState,
  screen_row : Int32,
) -> Bool {
  self.toggle_pane_fold_at_screen_row(PaneId::Request, screen_row)
}

///|
/// `i` 进入编辑模式：喂**未插值**的原文（url 里的 `{{var}}` 留着），
/// 这样工作区原生请求存回去时不会把插值结果写进文件。
///
/// 编辑是**就地**的（#53）：表单画在右栏 `request` 面板里，所以右栏得在
/// （窄屏退化时右栏被藏掉，表单看不见 → 不进编辑态，只在状态行说一句）。
pub fn AppState::open_editor(self : AppState) -> Unit {
  if !self.editor_pane_fits() {
    self.refuse_small_terminal("edit")
    return
  }
  guard self.details is Some(details) else { return }
  guard details.request is Some(_) else { return }
  guard raw_request_of(self.collection, details.path) is Some(request) else {
    return
  }
  let editor = EditorState::from_prepared(
    details.path,
    request,
    name=details.name,
    id=details.id,
    initial_tab=self.request_tab,
    defaults=self.limits,
  )
  editor.show_builtin_headers = self.show_builtin_headers
  match self.disabled_builtins_by_path.get(details.path) {
    Some(disabled) => {
      editor.disabled_builtins.clear()
      for item in disabled {
        editor.disabled_builtins.push(item)
      }
    }
    None => ()
  }
  // 上次提交留下的内存草稿（`Esc` / `Ctrl+S` 存下的）要套回来，否则重开编辑态
  // 看到的是 collection 原文，接着改就把刚才的改动丢了。
  match self.draft {
    Some(draft) if draft.path == details.path => editor.apply_draft(draft)
    _ => ()
  }
  self.editor = Some(editor)
}

///|
/// 打开编辑态并直接聚焦到第 `index` 条查询参数（双击进入编辑用）。
pub fn AppState::open_editor_on_param(
  self : AppState,
  index : Int32,
  field : EditField,
) -> Unit {
  self.open_editor()
  match self.editor {
    Some(editor) => {
      editor.tab = Some(RequestTab::Params)
      if editor.params.is_empty() {
        editor.add_param()
      } else {
        editor.param_index = clamp(index, 0, editor.params.length() - 1)
        editor.active = field
      }
    }
    None => ()
  }
}

///|
/// 打开编辑态并直接聚焦到 body 的指定字段（与可选表单行下标）。
pub fn AppState::open_editor_on_body(
  self : AppState,
  field : EditField,
  form_index~ : Int32? = None,
) -> Unit {
  self.open_editor()
  match self.editor {
    Some(editor) => {
      editor.tab = Some(RequestTab::Body)
      match form_index {
        Some(idx) => {
          let rows = match editor.body_mode {
            BodyMode::UrlEncoded => editor.urlencoded
            BodyMode::FormData => editor.formdata
            _ => []
          }
          if rows.is_empty() {
            editor.add_form_row()
          } else {
            editor.form_index = clamp(idx, 0, rows.length() - 1)
            editor.active = field
          }
        }
        None =>
          editor.active = if field == EditField::BodyTree {
            editor.body_content_field()
          } else {
            field
          }
      }
    }
    None => ()
  }
}

///|
/// 打开编辑态并直接聚焦到 `ws` 标签的发送输入行（浏览态双击用）。
pub fn AppState::open_editor_on_ws(self : AppState) -> Unit {
  self.open_editor()
  match self.editor {
    Some(editor) => {
      editor.tab = Some(RequestTab::Ws)
      editor.active = EditField::WsMessage
    }
    None => ()
  }
}

///|
/// 打开编辑态并直接聚焦到第 `index` 条自定义请求头（双击进入编辑用）。
pub fn AppState::open_editor_on_header(
  self : AppState,
  index : Int32,
  field : EditField,
) -> Unit {
  self.open_editor()
  match self.editor {
    Some(editor) => {
      editor.tab = Some(RequestTab::Headers)
      if !editor.headers.is_empty() {
        editor.header_index = clamp(index, 0, editor.headers.length() - 1)
        editor.active = field
      }
    }
    None => ()
  }
}

///|
/// 退出编辑模式（`Esc` / `Ctrl+S`）并提交改动；`then_send` 时提交完立刻发一次
/// （`Ctrl+Enter`）。
///
/// 落盘口径不变：工作区请求（有后端 + 有 id 或新建）写回
/// `.mpost/requests/<id>.json`；`mpost <file>` 一次性入口的请求没有 id，
/// 只能存内存草稿（状态行说明）。
///
/// 两件与 #53 相关的事：
/// - **没改过就不落盘**：`Esc` 只是退出编辑模式，不该因为它常常被按而反复写文件；
/// -落盘是异步的，所以提交的当下就先把内容套在 `draft` 上（`replace_collection`
///   回执到了会清掉），这样「Esc 完马上 Enter」发出去的是刚改过的内容。
pub fn AppState::commit_editor(
  self : AppState,
  editor : EditorState,
  then_send~ : Bool = false,
) -> Unit {
  if !editor.prepare_tree_commit() {
    let message = match editor.tree_error_message() {
      Some(m) => m
      None => "invalid body value"
    }
    self.set_status(message, error=true)
    return
  }
  match editor.verb_error() {
    Some(message) => {
      self.set_status(message, error=true)
      editor.active = EditField::Method
      return
    }
    None => ()
  }
  match editor.settings_error() {
    Some(message) => {
      self.set_status(message, error=true)
      editor.tab = Some(RequestTab::Settings)
      editor.active = if parse_setting_value(editor.settings_timeout.text())
        is None {
        EditField::SettingTimeout
      } else if parse_setting_value(editor.settings_connect_timeout.text())
        is None {
        EditField::SettingConnectTimeout
      } else {
        EditField::SettingMaxBody
      }
      return
    }
    None => ()
  }
  self.editor = None
  ignore(editor.absorb_curl_in_url())
  self.show_builtin_headers = editor.show_builtin_headers
  if editor.path != "" {
    self.disabled_builtins_by_path.set(
      editor.path,
      editor.disabled_builtins.copy(),
    )
  }
  if !editor.is_dirty() {
    let saved_tab = self.request_tab
    let saved_cursor = self.request_cursor
    let saved_offset = self.request_scroll.offset
    self.refresh_details()
    self.request_tab = saved_tab
    self.request_cursor = saved_cursor
    self.request_scroll.offset = saved_offset
    self.request_scroll.clamp()
    if then_send {
      self.request_send()
    }
    return
  }
  let can_persist = self.backend is Some(_) &&
    (editor.id is Some(_) || editor.is_new)
  self.draft = Some(editor.to_draft())
  self.refresh_details()
  if can_persist {
    self.pending_effect = Some(Effect::SaveRequest(editor.to_request_draft()))
    self.set_status_now("saving request...")
    if then_send {
      self.send_after_commit = true
    }
  } else {
    self.set_status_now("draft saved in memory only (not a workspace request)")
    if then_send {
      self.request_send()
    }
  }
}

///|
/// 后端回执落到状态上：换数据源、落状态行消息、结束待办。
pub fn AppState::apply_effect_outcome(
  self : AppState,
  outcome : EffectOutcome,
) -> Unit {
  self.pending_effect = None
  let is_env = outcome.envs is Some(_)
  match outcome.envs {
    Some(result) => {
      self.env_busy = false
      match result.info {
        Some(info) => {
          self.env_info = info
          self.workspace_paths = {
            ..self.workspace_paths,
            env: info.active_file,
          }
          match self.env_manager {
            Some(manager) => manager.apply_info(info)
            None => ()
          }
        }
        None =>
          if result.op is EnvOp::ListOp && !self.env_info.loaded {
            // 首次加载失败：别停在永远 loading 的界面
            self.env_manager = None
          }
      }
    }
    None => ()
  }
  match outcome.collection {
    Some(collection) =>
      if is_env {
        self.replace_env_collection(collection)
      } else {
        self.replace_collection(collection, focus_id=outcome.focus_id)
      }
    None => ()
  }
  // 候选文件是 `o` / 文件选择器要的：浮层还开着就填进去
  if outcome.directory != "" {
    match self.importer {
      Some(importer) => importer.abs_dir = outcome.directory
      None => ()
    }
    match self.file_picker {
      Some(picker) => picker.abs_dir = outcome.directory
      None => ()
    }
  }
  if !outcome.files.is_empty() {
    match self.importer {
      Some(importer) => importer.set_files(outcome.files)
      None => ()
    }
    match self.file_picker {
      Some(picker) => picker.set_files(outcome.files)
      None => ()
    }
  }
  match outcome.error {
    Some(message) => self.set_status(message, error=true)
    None => if outcome.message != "" { self.set_status_now(outcome.message) }
  }
  // `Ctrl+Enter`：等这次落盘回执到了再发，不然发出去的是改之前的旧请求
  if self.send_after_commit {
    self.send_after_commit = false
    self.request_send()
  }
}

///|
/// 换数据源（后端落盘 / 导入之后）：重建请求树与变量作用域，尽量把光标留在
/// 原来那条请求上（按原生 id 找回，找不到就退首行），旧响应与草稿一并清掉。
pub fn AppState::replace_collection(
  self : AppState,
  collection : @collection.Collection,
  focus_id~ : String? = None,
) -> Unit {
  // 换树后的光标落点：后端点名的 id 优先（新建 / 保存的那条），否则按旧选中项找
  let previous_id = match focus_id {
    Some(id) => Some(id)
    None =>
      match self.details {
        Some(details) => details.id
        None => None
      }
  }
  self.collection = collection
  self.vars = @collection.VarScope::from_collection(collection)
  self.view = ListView::from_collection(collection)
  self.details = None
  self.response = ResponseState::Idle
  self.responses.clear()
  self.draft = None
  self.disabled_builtins_by_path.clear()
  self.folds.clear()
  self.folds_version = self.folds_version + 1
  self.response_version = self.response_version + 1
  self.response_preview_bytes = max_body_preview_bytes
  self.response_hscroll = 0
  self.request_cursor = 0
  self.response_cursor = 0
  self.detail_cursor = 0
  match previous_id {
    Some(id) =>
      match self.view.index_of_id(id) {
        Some(index) => self.view.move_to(index)
        None => ()
      }
    None => ()
  }
  self.refresh_details()
}

///|
/// 环境切换 / 保存 / 删除后的数据源更新：只换 `collection` 与变量作用域并
/// 刷新当前详情，不清响应缓存、折叠状态、草稿和滚动位置。
pub fn AppState::replace_env_collection(
  self : AppState,
  collection : @collection.Collection,
) -> Unit {
  self.collection = collection
  self.vars = @collection.VarScope::from_collection(collection)
  self.refresh_details()
}

///|
/// 这个会话有没有工作区（有没有后端）。`mpost <file>` 一次性入口没有：
/// 请求只能存内存草稿，新建 / 删除 / 导入 / 改变量都不成立。
fn AppState::has_workspace(self : AppState) -> Bool {
  self.backend is Some(_)
}

///|
/// 写盘的键在没工作区的会话里只说一句话、不做动作（`i` + `Esc` 的内存草稿仍然可用）。
fn AppState::refuse_no_workspace(self : AppState, what : String) -> Unit {
  self.set_status(
    "\{what}: no workspace in this session (run `mpost` with no arguments to create one)",
    error=true,
  )
}

///|
/// 就地编辑（#53）要求右栏 `request` 面板在：表单画在那儿，右栏被窄屏藏掉就
/// 没地方画了。还没画过一帧（`last_layout` 空）时按放得下算。
fn AppState::editor_pane_fits(self : AppState) -> Bool {
  match self.last_layout {
    Some(layout) => editor_pane_fits_in(layout)
    None => true
  }
}

///|
/// 窗口尺寸变了：编辑是就地的（画在右栏），缩到右栏被藏掉时表单没地方画。
/// 不退出的话就成了「键被编辑态吃掉、屏幕上看不见在改什么」，所以这时直接提交
/// 并退出编辑模式 —— 改过的内容不会丢。
pub fn AppState::on_resize(self : AppState, cols : Int32, rows : Int32) -> Unit {
  let layout = Layout::compute(
    cols,
    rows,
    request_rows_hint=Some(self.desired_request_rows()),
    show_response=self.should_show_response(),
    list_title=self.title,
  )
  match self.editor {
    Some(editor) =>
      if !editor_pane_fits_in(layout) {
        self.commit_editor(editor)
      }
    None => ()
  }
  // 单栏时若焦点停在右栏，挪回树，别让 ↑↓ 没有可见落点
  if layout.pane(PaneId::Request) is None && self.focus != Focus::List {
    self.focus = Focus::List
  }
  self.single_view = single_view_of_focus(self.focus)
  match layout.pane(PaneId::Request) {
    Some(_) => {
      let height = if layout.single_column {
        layout.body_height()
      } else {
        layout.request_rows
      }
      self.request_scroll.window = self.request_scroll_window(height)
      self.request_scroll.clamp()
      self.ensure_pane_cursor_visible(PaneId::Request)
    }
    None => ()
  }
  let resp_hdr = response_header_rows(self.response, view=self.response_view)
  match layout.pane(PaneId::Response) {
    Some(pane) => {
      self.response_scroll.window = max(
        if layout.single_column {
          pane.inner_height() - resp_hdr
        } else {
          pane.inner_height() - resp_hdr - 1
        },
        1,
      )
      self.response_scroll.clamp()
      self.ensure_pane_cursor_visible(PaneId::Response)
    }
    None => ()
  }
}

///|
/// 就地编辑要求右栏 `request` 面板在：表单画在那儿。
fn editor_pane_fits_in(layout : Layout) -> Bool {
  popup_fits(layout) && layout.pane(PaneId::Detail) is Some(_)
}

///|
/// 终端放不放得下模态浮层（选择器 / env / 删除确认）。
///
/// 放不下还进模态态就是「进去了看不见、键还被吃掉」——整屏不动像死了。
/// 所以这些键在进模态态之前先问一句，放不下就在状态行说要开大窗口。
/// 还没画过一帧（`last_layout` 空）时按放得下算。
fn AppState::modal_fits(self : AppState) -> Bool {
  match self.last_layout {
    Some(layout) => popup_fits(layout)
    None => true
  }
}

///|
/// 浮层放不下时的唯一出口：一行红字，不进模态态。
fn AppState::refuse_small_terminal(self : AppState, what : String) -> Unit {
  self.set_status(
    "\{what}: terminal too small for a dialog (need 20 cols x 4 rows)",
    error=true,
  )
}

///|
/// `a` 新建请求：开一个空编辑器（方法 GET、url 留 `http://`，光标在 name）。
pub fn AppState::open_new_editor(self : AppState) -> Unit {
  if !self.has_workspace() {
    self.refuse_no_workspace("new request")
    return
  }
  if !self.editor_pane_fits() {
    self.refuse_small_terminal("new request")
    return
  }
  let name_prefix = match self.view.cursor_row() {
    Some(row) if row.is_native => row.folder.join("/")
    _ => ""
  }
  self.editor = Some(EditorState::blank(name_prefix~, defaults=self.limits))
}

///|
/// `d` 删除当前选中的原生请求：按一次挂确认，再按 `y` 才真的删。
/// 选中的不是工作区原生请求（文件夹 / 导入来的只读项）→ 只在状态行说一句。
pub fn AppState::request_delete(self : AppState) -> Unit {
  if !self.has_workspace() {
    self.refuse_no_workspace("delete")
    return
  }
  match self.details {
    Some(details) =>
      match details.id {
        Some(id) => {
          if !self.modal_fits() {
            self.refuse_small_terminal("delete")
            return
          }
          self.confirm_delete = Some(id)
        }
        None =>
          self.set_status(
            "delete: only workspace requests can be deleted (press a to make one)",
            error=true,
          )
      }
    None => ()
  }
}

///|
/// 删除确认：`y` 确认、别的键取消。
pub fn AppState::resolve_delete_confirm(
  self : AppState,
  confirmed : Bool,
) -> Unit {
  guard self.confirm_delete is Some(id) else { return }
  self.confirm_delete = None
  if confirmed {
    self.pending_effect = Some(Effect::DeleteRequest(id))
    self.set_status_now("deleting...")
  }
}

///|
/// `i` 导入文件：打开选择器并让后端列候选文件。
pub fn AppState::open_importer(self : AppState) -> Unit {
  if !self.has_workspace() {
    self.refuse_no_workspace("import")
    return
  }
  if !self.modal_fits() {
    self.refuse_small_terminal("import")
    return
  }
  self.importer = Some(ImportState::new())
  self.pending_effect = Some(Effect::ListFiles(""))
}

///|
/// 导入选择器里回车：目录条目进入目录；有输入就用输入，没输入就用高亮文件候选。
pub fn AppState::confirm_import(self : AppState) -> Unit {
  guard self.importer is Some(importer) else { return }
  let typed = importer.query.text().trim()
  if typed == "" {
    let entry = importer.selected()
    if picker_is_dir_entry(entry) {
      let next = picker_navigate_dir(importer.dir, entry)
      importer.enter_dir(next)
      self.pending_effect = Some(Effect::ListFiles(next))
      return
    }
  }
  let path = if typed != "" {
    typed.to_owned()
  } else {
    importer.selected_path()
  }
  if path == "" {
    importer.set_error("type a path or pick a file below")
    return
  }
  // 输入框里是一段 curl 命令（通常是粘贴进来的）：直接解析落盘，
  // 不当文件路径读、也不写 imports/ 快照
  if typed != "" && @curl.looks_like_curl(typed[:]) {
    self.importer = None
    self.pending_effect = Some(Effect::ImportCurl(typed.to_owned()))
    self.set_status_now("importing curl command ...")
    return
  }
  self.importer = None
  self.pending_effect = Some(Effect::ImportFile(path))
  self.set_status_now("importing " + path + " ...")
}

///|
/// 编辑态 `file` / `formdata [file]` 打开文件选择器浮层。
pub fn AppState::open_file_picker(self : AppState) -> Unit {
  guard self.editor is Some(editor) else { return }
  let (target, initial) = match editor.active {
    EditField::BodyFile => (FilePickerTarget::BodyFile, editor.body_file.text())
    EditField::FormValue =>
      if editor.body_mode == BodyMode::FormData &&
        editor.form_index >= 0 &&
        editor.form_index < editor.formdata.length() &&
        editor.formdata[editor.form_index].kind == FormFieldKind::File {
        (
          FilePickerTarget::FormRow(editor.form_index),
          editor.formdata[editor.form_index].value.text(),
        )
      } else {
        return
      }
    _ => return
  }
  if !self.modal_fits() {
    self.refuse_small_terminal("file picker")
    return
  }
  self.file_picker = Some(FilePickerState::new(target, initial~))
  if self.backend is Some(_) {
    self.pending_effect = Some(Effect::ListBodyFiles(""))
  }
}

///|
/// 文件选择器里回车：目录条目进入目录；文件条目或手输路径（含 `{{var}}` / 相对路径）写回编辑态字段。
pub fn AppState::confirm_file_picker(self : AppState) -> Unit {
  guard self.file_picker is Some(picker) else { return }
  let typed = picker.query.text().trim()
  if typed == "" || picker.prefer_selected {
    let entry = picker.selected()
    if picker_is_dir_entry(entry) {
      let next = picker_navigate_dir(picker.dir, entry)
      picker.enter_dir(next)
      if self.backend is Some(_) {
        self.pending_effect = Some(Effect::ListBodyFiles(next))
      }
      return
    }
  }
  let path = picker.resolved_path()
  if path == "" {
    picker.set_error("type a path or pick a file below")
    return
  }
  match self.editor {
    Some(editor) =>
      match picker.target {
        FilePickerTarget::BodyFile => editor.body_file.set_text(path)
        FilePickerTarget::FormRow(idx) =>
          if idx >= 0 && idx < editor.formdata.length() {
            editor.formdata[idx].value.set_text(path)
          }
      }
    None => ()
  }
  self.file_picker = None
}

///|
/// 终端粘贴（bracketed paste）：把整段文本塞进当前打开的输入框。
///
/// - 导入选择器开着：进它的输入框（粘贴 `curl ...` 回车即导入）
/// - 编辑态开着：进当前字段的缓冲（单行字段把换行换成空格）
/// - env 编辑器开着：追加到变量文本
/// - 哪个模态都没有：整段是 curl 命令 → 直接开导入选择器并填进去
pub fn AppState::handle_paste(self : AppState, text : String) -> Unit {
  if self.confirm_quit ||
    self.confirm_delete is Some(_) ||
    self.workspace_paths.show_paths {
    return
  }
  // 环境管理器模态：只有 NewName 输入框接受粘贴（去掉换行），其余模式吞掉，
  // 不能落到后面的“粘贴 curl 开导入选择器”分支。
  match self.env_manager {
    Some(manager) =>
      match manager.mode {
        EnvManagerMode::NewName(buf) => {
          let flat = text.split("\n").map(fn(line) { trim_cr(line) }).join("")
          buf.insert_text(flat)
          return
        }
        _ => return
      }
    None => ()
  }
  match self.importer {
    Some(importer) => {
      importer.query.insert_text(text)
      return
    }
    None => ()
  }
  match self.file_picker {
    Some(picker) => {
      picker.insert_text(text)
      return
    }
    None => ()
  }
  if self.env_editor is Some(editor) {
    editor.buf.insert_text(text)
    return
  }
  if self.settings_editor is Some(editor) {
    editor.insert_text(text)
    return
  }
  if self.editor is Some(editor) {
    // 编辑态 URL 框里粘一段 curl 命令（`a` 新建后在 url 输入框粘贴）：
    // 直接解析成 method / url / headers / body / auth 填进表单，
    // 不把整段命令当 URL 文本插进去
    if editor.active == EditField::Url && @curl.looks_like_curl(text[:]) {
      if editor.apply_curl(text) {
        self.set_status("curl command parsed into the form")
        return
      }
    }
    match editor.active {
      EditField::Method => editor.insert_verb_text(text)
      EditField::Body => editor.body.insert_text(text)
      EditField::GraphQLQuery => editor.graphql_query.insert_text(text)
      EditField::GraphQLVariables => editor.graphql_variables.insert_text(text)
      EditField::WsMessage => editor.ws_message.insert_text(text)
      EditField::WsPreset => ()
      EditField::SettingTimeout
      | EditField::SettingConnectTimeout
      | EditField::SettingMaxBody => {
        let buf = editor.active_buffer()
        for ch in text {
          if ch >= '0' && ch <= '9' {
            buf.insert(ch)
          }
        }
      }
      EditField::SettingVerifyTls | EditField::SettingFollowRedirects => ()
      EditField::BodyTree =>
        match editor.tree_editing_buffer() {
          Some(buf) => {
            let flat = text
              .split("\n")
              .map(fn(line) { trim_cr(line) })
              .join(" ")
            buf.insert_text(flat)
          }
          None => ()
        }
      EditField::Tab
      | EditField::BodyMode
      | EditField::AuthType
      | EditField::AuthIn
      | EditField::FormKind
      | EditField::BuiltinHeaders
      | EditField::BuiltinItem
      | EditField::HeaderCheck => ()
      other => {
        let flat = text.split("\n").map(fn(line) { trim_cr(line) }).join(" ")
        editor.active_buffer().insert_text(flat)
        sync_editor_url_params(editor)
        ignore(other)
      }
    }
    return
  }
  if self.filter_input {
    self.view.append_query(text)
    self.refresh_details()
    return
  }
  // 浏览态直接粘贴一段 curl：开导入选择器并预填
  if @curl.looks_like_curl(text[:]) && self.has_workspace() && self.modal_fits() {
    self.importer = Some(ImportState::new())
    match self.importer {
      Some(importer) => importer.query.insert_text(text)
      None => ()
    }
    self.set_status_now("curl command pasted: enter to import")
  }
}

///|
/// `V` 打开环境管理器：先用缓存展示，发 `ListEnvs` 刷新；在途期间 `env_busy`。
pub fn AppState::open_env_manager(self : AppState) -> Unit {
  if !self.has_workspace() {
    self.refuse_no_workspace("env")
    return
  }
  if !self.modal_fits() {
    self.refuse_small_terminal("env")
    return
  }
  if self.env_busy {
    self.set_status_now("env operation in progress")
    return
  }
  self.env_manager = Some(EnvManagerState::from_info(self.env_info))
  self.env_busy = true
  self.pending_effect = Some(Effect::ListEnvs)
}

///|
/// 管理器里按 `e` 打开已有环境文件的编辑器；缺失 / 坏文件只在状态行报错。
pub fn AppState::open_named_env_editor(self : AppState, name : String) -> Unit {
  match self.env_manager {
    Some(manager) =>
      match manager.envs.entry_for(name) {
        Some(entry) =>
          match entry.load_error {
            Some(message) => self.set_status(message, error=true)
            None => {
              self.env_manager = None
              self.env_editor = Some(
                EnvEditorState::from_env_pairs(name, entry.values),
              )
            }
          }
        None => self.set_status("env \{name} is missing", error=true)
      }
    None => ()
  }
}

///|
/// `a` 校验通过后开一个空的新环境编辑器。
pub fn AppState::new_env_editor(self : AppState, name : String) -> Unit {
  self.env_manager = None
  self.env_editor = Some(EnvEditorState::from_env_pairs(name, []))
}

///|
/// 管理器中激活当前选中行（`NoEnv` / `Env(name)` / `MissingEnv` 分行处理）。
pub fn AppState::activate_env_selected(self : AppState) -> Unit {
  guard self.env_manager is Some(manager) else { return }
  if !manager.envs.loaded {
    return
  }
  if self.env_busy {
    self.set_status_now("env operation in progress")
    return
  }
  match manager.selected_row() {
    EnvRow::NoEnv => {
      self.env_busy = true
      self.env_manager = None
      self.pending_effect = Some(Effect::ActivateEnv(None))
      self.set_status_now("activating env...")
    }
    EnvRow::Env(name) => {
      self.env_busy = true
      self.env_manager = None
      self.pending_effect = Some(Effect::ActivateEnv(Some(name)))
      self.set_status_now("activating env...")
    }
    EnvRow::MissingEnv(name) =>
      self.set_status(
        "env \{name} is missing; choose (none) to clear",
        error=true,
      )
  }
}

///|
/// 删除确认按 `y`：回到 Browse、挂 DeleteEnv、置 `env_busy`。
pub fn AppState::confirm_env_delete(self : AppState, name : String) -> Unit {
  if self.env_busy {
    self.set_status_now("env operation in progress")
    return
  }
  match self.env_manager {
    Some(manager) => manager.cancel_mode()
    None => ()
  }
  self.env_busy = true
  self.pending_effect = Some(Effect::DeleteEnv(name))
  self.set_status_now("deleting env...")
}

///|
/// `v` 打开 env 编辑器：把工作区变量铺成 `KEY=VALUE` 多行文本。
pub fn AppState::open_env_editor(self : AppState) -> Unit {
  if !self.has_workspace() {
    self.refuse_no_workspace("env")
    return
  }
  if !self.modal_fits() {
    self.refuse_small_terminal("env")
    return
  }
  self.env_editor = Some(
    EnvEditorState::from_variables(self.collection.variables),
  )
}

///|
/// env 编辑器保存：解析成键值对交给后端（带打开时的 baseline）。
pub fn AppState::confirm_env(self : AppState) -> Unit {
  guard self.env_editor is Some(editor) else { return }
  let pairs = parse_env_lines(editor.buf.text())
  self.env_editor = None
  match editor.target {
    EnvTarget::Workspace => {
      self.pending_effect = Some(Effect::SaveVariables(pairs, editor.baseline))
      self.set_status_now("saving env...")
    }
    EnvTarget::EnvFile(name) => {
      self.env_busy = true
      self.pending_effect = Some(Effect::SaveEnv(name, pairs, editor.baseline))
      self.set_status_now("saving env...")
    }
  }
}

///|
/// workspace 设置浮层：把当前生效的默认限制铺成五个字段（
/// 入口在左侧 workspace 面板底部，也可按 `S`）。
pub fn AppState::open_settings_editor(self : AppState) -> Unit {
  if !self.has_workspace() {
    self.refuse_no_workspace("workspace settings")
    return
  }
  if !self.modal_fits() {
    self.refuse_small_terminal("workspace settings")
    return
  }
  self.settings_editor = Some(SettingsEditorState::from_limits(self.limits))
}

///|
/// `s`（或 req 页 settings 标签下按 `i`）就地进入当前请求编辑态的 settings 标签，
/// 和 headers 一样直接在 req 页表单里编辑，不弹浮层。
pub fn AppState::open_request_settings_editor(self : AppState) -> Unit {
  let has_request = match self.details {
    Some(details) => details.request is Some(_)
    None => false
  }
  if !has_request {
    self.set_status("select a request to edit its settings", error=true)
    return
  }
  self.open_editor()
  match self.editor {
    Some(editor) => {
      editor.tab = Some(RequestTab::Settings)
      editor.active = EditField::SettingTimeout
    }
    None => ()
  }
}

///|
/// 从 req 页 settings 标签的某一行内容直接进入就地编辑并聚焦对应字段。
pub fn AppState::open_editor_on_setting(self : AppState, row : Int32) -> Unit {
  self.open_request_settings_editor()
  let field = match row {
    0 => EditField::SettingTimeout
    1 => EditField::SettingConnectTimeout
    2 => EditField::SettingMaxBody
    3 => EditField::SettingVerifyTls
    _ => EditField::SettingFollowRedirects
  }
  match self.editor {
    Some(editor) => editor.active = field
    None => ()
  }
}

///|
/// workspace 设置浮层保存：校验通过才挂 `SaveSettings`；不合法留在浮层里给一行红字。
pub fn AppState::confirm_settings(self : AppState) -> Unit {
  guard self.settings_editor is Some(editor) else { return }
  match editor.to_draft() {
    Ok(draft) => {
      self.settings_editor = None
      // 当次会话内立刻生效（下一次发送就按新限制走）
      self.limits = draft.to_limits()
      self.pending_effect = Some(Effect::SaveSettings(draft))
      self.set_status_now("saving settings...")
    }
    Err(message) => editor.error = Some(message)
  }
}

///|
/// `P`：打开路径浮层（完整路径 + 显示模式切换）。没有工作区路径 / 终端太小时
/// 只在状态行说一句，不进模态态。
pub fn AppState::open_paths_popup(self : AppState) -> Unit {
  if self.workspace_paths.config is None {
    self.set_status("no workspace paths", error=true)
    return
  }
  if !self.modal_fits() {
    self.refuse_small_terminal("paths")
    return
  }
  self.workspace_paths = { ..self.workspace_paths, show_paths: true, }
}

///|
pub fn AppState::close_paths_popup(self : AppState) -> Unit {
  self.workspace_paths = { ..self.workspace_paths, show_paths: false, }
}

///|
/// 在 `auto / cwd / home / abs` 之间循环切换命令带路径显示模式。
pub fn AppState::cycle_path_mode(self : AppState, delta : Int32) -> Unit {
  let mode = if delta >= 0 {
    self.workspace_paths.mode.next()
  } else {
    self.workspace_paths.mode.prev()
  }
  self.workspace_paths = { ..self.workspace_paths, mode, }
}

///|
/// 状态行落一句临时消息（`error` 为真时标红）。
pub fn AppState::set_status(
  self : AppState,
  text : String,
  error~ : Bool = false,
) -> Unit {
  self.status = Some(text)
  self.status_error = error
}

///|
/// 立刻写状态行（不等后端回执）。
pub fn AppState::set_status_now(self : AppState, text : String) -> Unit {
  self.status = Some(text)
  self.status_error = false
}

///|
/// `y`：把当前请求的 curl 命令写进剪贴板（`Effect::CopyText`，由 `run_app`
/// 就地用 OSC 52 消费）。没有可复制的请求时只在状态行说一句。
pub fn AppState::copy_current_curl(self : AppState) -> Unit {
  match self.details {
    Some(details) =>
      match details.curl_text {
        Some(text) => {
          self.pending_effect = Some(Effect::CopyText(text))
          self.set_status_now("copied curl command to clipboard")
        }
        None => self.set_status("no request to copy", error=true)
      }
    None => self.set_status("no request to copy", error=true)
  }
}

///|
/// 请求发送：只在选中的是请求时有效。把状态切到 `Sending` 并置 `pending_send`，
/// 由 `run_app` 起任务——这里不做 IO，因此「按 Enter 之后状态变成了什么」可单测。
pub fn AppState::request_send(self : AppState) -> Unit {
  match self.details {
    Some(details) =>
      match details.request {
        Some(request) => {
          // graphql 的 variables 不是合法 JSON：发送前拦下，给状态行提示
          if request.body_config.mode == BodyMode::GraphQL {
            match
              graphql_variables_error(request.body_config.graphql_variables) {
              Some(message) => {
                self.set_status(message, error=true)
                return
              }
              None => ()
            }
          }
          // 连接还在跑时：WS 连接把输入行内容发一帧（`x` 才是停连），
          // SSE 流仍旧把这一下当「停流」，不挂第二条长连接
          if self.stream_is_running() {
            if self.response is Ws(_) {
              self.ws_send_message(request.ws_message)
            } else {
              self.stop_stream()
            }
            return
          }
          self.ws_outbox = WsOutbox::new()
          self.response = ResponseState::Sending
          self.response_version = self.response_version + 1
          self.response_preview_bytes = max_body_preview_bytes
          self.response_hscroll = 0
          self.pending_send = true
        }
        None => ()
      }
    None => ()
  }
}

///|
/// WS 连接还在时，把输入行内容发一帧（塞进 `ws_outbox`，发送 task 取走）。
/// 内容为空只提示一句，不发空帧。
pub fn AppState::ws_send_message(self : AppState, message : String) -> Unit {
  if message == "" {
    self.set_status("ws message is empty (edit it in the editor)", error=true)
    return
  }
  self.ws_outbox.push(message)
  self.set_status_now(
    "sent " + @utf8.encode(message).length().to_string() + " B",
  )
}

///|
/// 当前选中的请求有没有正在跑的 WS 连接。
pub fn AppState::ws_is_connected(self : AppState) -> Bool {
  self.response is Ws(outcome) && outcome.running
}

///|
/// 发送任务完成后的回落：写回响应状态。
pub fn AppState::on_send_done(
  self : AppState,
  outcome : SendOutcome?,
  error : String?,
) -> Unit {
  let state = match outcome {
    Some(outcome) => ResponseState::Received(outcome)
    None =>
      match error {
        Some(message) => ResponseState::Failed(message)
        None => ResponseState::Idle
      }
  }
  self.response = state
  self.response_version = self.response_version + 1
  self.response_preview_bytes = max_body_preview_bytes
  self.response_hscroll = 0
  // 与当前选中请求绑定缓存，切走再切回来时恢复最近一次响应
  match self.view.cursor_path_from_visible() {
    Some(path) => self.responses.set(path, state)
    None => ()
  }
  self.pending_send = false
}

///|
/// 当前响应是不是一条还在跑的流。
pub fn AppState::stream_is_running(self : AppState) -> Bool {
  match self.response {
    Streaming(outcome) => outcome.running
    Ws(outcome) => outcome.running
    _ => false
  }
}

///|
/// 正在跑的流的请求路径（没有则 `None`）。
pub fn AppState::active_stream_path(self : AppState) -> String? {
  match self.stream_path {
    Some(path) => Some(path)
    None => None
  }
}

///|
/// `x`：停掉当前这条流（取消后台任务 + 把状态标成已停止）。
/// 只影响当前选中的流，不动别的东西。
pub fn AppState::stop_stream(self : AppState) -> Unit {
  guard self.stream_is_running() else { return }
  let path = match self.stream_path {
    Some(path) => path
    None => ""
  }
  match self.stream_task {
    Some(task) => task.cancel()
    None => ()
  }
  self.stream_task = None
  self.stream_path = None
  match self.responses.get(path) {
    Some(Streaming(outcome)) =>
      self.responses.set(
        path,
        Streaming({
          ..outcome,
          running: false,
          ending: Some("stopped by user"),
        }),
      )
    Some(Ws(outcome)) =>
      self.responses.set(
        path,
        Ws({ ..outcome, running: false, ending: Some("stopped by user"), }),
      )
    _ => ()
  }
  self.sync_response()
  self.set_status("stream stopped")
}

///|
/// 流式更新落到 `responses[path]`（`Opened` / `Event` / `Completed`）。
pub fn AppState::on_stream_update(
  self : AppState,
  path : String,
  update : StreamUpdate,
) -> Unit {
  match update {
    Opened(status, reason, headers, timeline) => {
      let next : ResponseState = Streaming({
        status,
        reason,
        headers,
        events: [],
        bytes: 0,
        elapsed_ms: 0,
        timeline,
        running: true,
        ending: None,
        dropped: 0,
      })
      self.responses.set(path, next)
      self.stream_follow = true
      self.sync_if_current(path)
    }
    Event(event) =>
      match self.responses.get(path) {
        Some(Streaming(outcome)) =>
          if outcome.running {
            let events = outcome.events.copy()
            events.push(event)
            let mut dropped = outcome.dropped
            while events.length() > max_stream_events {
              ignore(events.remove(0))
              dropped = dropped + 1
            }
            let bytes = outcome.bytes + @utf8.encode(event.data).length()
            self.responses.set(
              path,
              Streaming({
                ..outcome,
                events,
                bytes,
                dropped,
                elapsed_ms: max(outcome.elapsed_ms, event.at_ms),
              }),
            )
            self.sync_if_current(path)
            if self.stream_follow && self.stream_path == Some(path) {
              let length = self.pane_content_length(PaneId::Response)
              self.response_cursor = max(length - 1, 0)
              self.ensure_pane_cursor_visible(PaneId::Response)
            }
          }
        _ => ()
      }
    WsOpened(status, reason, headers, timeline) => {
      let next : ResponseState = Ws({
        status,
        reason,
        headers,
        frames: [],
        bytes: 0,
        dropped: 0,
        elapsed_ms: 0,
        timeline,
        running: true,
        ending: None,
      })
      self.responses.set(path, next)
      self.stream_follow = true
      self.sync_if_current(path)
    }
    WsFrame(frame) =>
      match self.responses.get(path) {
        Some(Ws(outcome)) =>
          if outcome.running {
            let frames = outcome.frames.copy()
            frames.push(frame)
            let mut dropped = outcome.dropped
            while frames.length() > max_stream_events {
              ignore(frames.remove(0))
              dropped = dropped + 1
            }
            self.responses.set(
              path,
              Ws({
                ..outcome,
                frames,
                bytes: outcome.bytes + frame.size,
                dropped,
                elapsed_ms: max(outcome.elapsed_ms, frame.at_ms),
              }),
            )
            self.sync_if_current(path)
            if self.stream_follow && self.stream_path == Some(path) {
              let length = self.pane_content_length(PaneId::Response)
              self.response_cursor = max(length - 1, 0)
              self.ensure_pane_cursor_visible(PaneId::Response)
            }
          }
        _ => ()
      }
    Completed(outcome) => {
      self.responses.set(path, Received(outcome))
      self.sync_if_current(path)
    }
  }
}

///|
/// 流结束（对端关闭 / 用户停止 / 出错）：只改状态，事件保留着给人看。
pub fn AppState::on_stream_end(
  self : AppState,
  path : String,
  end : StreamEnd,
) -> Unit {
  self.stream_task = None
  if self.stream_path == Some(path) {
    self.stream_path = None
  }
  match self.responses.get(path) {
    Some(Ws(outcome)) => {
      let (ending, message) : (String?, String?) = match end {
        Closed => (Some("closed"), None)
        Stopped => (Some("stopped by user"), None)
        Failed(text) => (Some("failed: " + text), Some(text))
      }
      self.responses.set(path, Ws({ ..outcome, running: false, ending, }))
      self.sync_if_current(path)
      match message {
        Some(message) => self.set_status(message, error=true)
        None => ()
      }
    }
    Some(Streaming(outcome)) => {
      let (ending, message) : (String?, String?) = match end {
        Closed => (Some("closed"), None)
        Stopped => (Some("stopped by user"), None)
        Failed(text) => (Some("failed: " + text), Some(text))
      }
      self.responses.set(
        path,
        Streaming({ ..outcome, running: false, ending, }),
      )
      self.sync_if_current(path)
      match message {
        Some(message) => self.set_status(message, error=true)
        None => ()
      }
    }
    _ =>
      // 还没等到响应头就挂了（连不上 / 头解析失败 / 超时）：响应区直接进 Failed
      match end {
        Failed(text) => {
          self.responses.set(path, Failed(text))
          self.response_version = self.response_version + 1
          self.sync_if_current(path)
          self.set_status(text, error=true)
        }
        _ => ()
      }
  }
}

///|
/// 更新的是当前选中的请求才同步到响应区视图。
fn AppState::sync_if_current(self : AppState, path : String) -> Unit {
  if self.view.cursor_path_from_visible() == Some(path) {
    self.sync_response()
  }
}

///|
/// 待发的请求（`pending_send` 为真且有请求时给 `Some`）。
pub fn AppState::pending_request(self : AppState) -> SendRequest? {
  guard self.pending_send else { return None }
  match self.details {
    Some(details) =>
      match details.request {
        Some(request) => Some(request.to_send_request())
        None => None
      }
    None => None
  }
}

///|
/// 主循环：读到退出键、或输入被关闭时结束。
///
/// 结构就是方案 §1.2 的形态：`with_task_group` 里起一个读事件的任务与（按需）
/// 请求任务，主任务在 `EventQueue` 上等；`read_event` 是 async 的，所以等输入时
/// 请求任务照常跑。
///
/// 全屏的进出都在这里：进之前先 `enter`，退出走 `defer`，因此 panic / 取消 /
/// 正常读到 `q` 三条路都会还原终端；鼠标跟踪的开关与进出全屏对称配对。
///
/// 键盘协议也在进出时成对协商：只推 kitty 的 `disambiguate` 标志（不打开
/// `full`，否则带 Shift 的可打印键会报成未移位 code，破坏现有按 code 输入的
/// 逻辑），让 `Ctrl+Enter` 报成 `CSI 13;5u`；Windows 上再加 win32-input-mode
/// （`CSI ?9001h`），覆盖不把 Enter 修饰报成 kitty 序列的 Windows Terminal。
pub async fn run_app(tty : @tty.Tty, state : AppState, sender : Sender) -> Unit {
  let painter = Painter::new()
  let alt = AltScreen::new()
  alt.enter(tty)
  defer @async.protect_from_cancel(() => alt.leave(tty))
  tty.push_keyboard_enhancement_flags(
    @tty.KeyboardEnhancementFlags::disambiguate(),
  )
  defer @async.protect_from_cancel(() => tty.pop_keyboard_enhancement_flags())
  if @async.platform is Windows {
    tty.write("\u{1b}[?9001h")
    defer @async.protect_from_cancel(() => tty.write("\u{1b}[?9001l"))
  }
  tty.enable_mouse(mouse_tracking_mode(pixel_mouse=false))
  defer @async.protect_from_cancel(() => tty.disable_mouse())
  // bracketed paste：让终端把粘贴内容包成 Paste 事件，而不是逐字符当按键喂进来
  // （多行 curl 命令粘贴时不会把换行当回车提前提交）
  tty.enable_bracketed_paste()
  defer @async.protect_from_cancel(() => tty.disable_bracketed_paste())
  draw_frame(tty, painter, state)
  let events : @aqueue.Queue[AppEvent] = @aqueue.Queue::Queue(
    kind=@aqueue.Kind::Unbounded,
  )
  @async.with_task_group(group => {
    // 读事件的任务：把 tty 事件翻成 `AppEvent` 放进队列
    group.spawn_bg(no_wait=true, () => {
      for ;; {
        let event = tty.read_event(esc_timeout_ms~) catch { _ => break }
        events.put(AppEvent::Terminal(event)) catch {
          _ => break
        }
      }
    })
    // 主任务：等事件、施加动作、重画。画帧路径上没有同步等待
    defer @async.protect_from_cancel(() => events.close())
    let mut quit = false
    while !quit {
      let event = events.get() catch { _ => break }
      let mut quit_now = false
      match event {
        AppEvent::Terminal(@tty.Event::Input(@input.InputEvent::Key(key))) =>
          match handle_text_mode(key, state) {
            Some(quit) => quit_now = quit
            None => {
              let action = action_of_key(key)
              quit_now = apply_action(action, state)
            }
          }
        AppEvent::Terminal(@tty.Event::Input(@input.InputEvent::Paste(text))) =>
          state.handle_paste(text)
        AppEvent::Terminal(@tty.Event::Input(@input.InputEvent::Mouse(mouse))) => {
          let size = window_size(tty)
          let mouse = resolve_mouse(mouse, size.cols, size.rows)
          quit_now = handle_mouse(mouse, state)
        }
        AppEvent::Terminal(@tty.Event::Input(_)) => ()
        AppEvent::Terminal(@tty.Event::Resize(_)) => {
          let size = window_size(tty)
          state.on_resize(size.cols, size.rows)
        }
        AppEvent::StreamUpdate(path, update) =>
          state.on_stream_update(path, update)
        AppEvent::StreamFinished(path, end) => state.on_stream_end(path, end)
        AppEvent::EffectDone(outcome) => state.apply_effect_outcome(outcome)
      }
      // 动作可能改了光标（换选中项），也可能要求发请求
      state.refresh_details_after_action()
      match state.pending_request() {
        Some(request) => {
          state.pending_send = false
          let path = match state.view.cursor_path_from_visible() {
            Some(path) => path
            None => ""
          }
          state.stream_path = Some(path)
          state.stream_follow = true
          state.stream_task = Some(
            spawn_send(
              group,
              sender,
              request,
              state.limits,
              events,
              path,
              state.ws_outbox,
            ),
          )
        }
        None => ()
      }
      match state.pending_effect {
        Some(Effect::CopyText(text)) => {
          state.pending_effect = None
          tty.set_clipboard(text[:]) catch {
            _ => state.set_status("cannot copy to clipboard", error=true)
          }
        }
        Some(effect) =>
          match state.backend {
            Some(backend) => {
              state.pending_effect = None
              spawn_effect(group, backend, effect, events)
            }
            None => ()
          }
        None => ()
      }
      if quit_now {
        quit = true
        events.close()
      } else {
        draw_frame(tty, painter, state)
      }
    }
  })
}

///|
/// 发送任务：在独立 task 里跑 `sender`，流式更新与终结原因送回 `EventQueue`。
/// 返回任务句柄（`x` 停止流时取消它）。
fn spawn_send(
  group : @async.TaskGroup[Unit],
  sender : Sender,
  request : SendRequest,
  limits : RequestLimits,
  events : @aqueue.Queue[AppEvent],
  path : String,
  outbox : WsOutbox,
) -> @async.Task[Unit] {
  group.spawn(no_wait=true, allow_failure=true, () => {
    let update : (StreamUpdate) -> Unit = fn(update) {
      ignore(
        events.try_put(AppEvent::StreamUpdate(path, update)) catch {
          _ => false
        },
      )
    }
    let end = sender(request, limits, update, outbox) catch {
      error => StreamEnd::Failed(error.to_string())
    }
    ignore(
      events.try_put(AppEvent::StreamFinished(path, end)) catch {
        _ => false
      },
    )
  })
}

///|
fn is_write_effect(effect : Effect) -> Bool {
  match effect {
    ListFiles(_) | ListBodyFiles(_) | CopyText(_) | ListEnvs => false
    SaveRequest(_)
    | DeleteRequest(_)
    | ImportFile(_)
    | ImportCurl(_)
    | SaveVariables(_, _)
    | ActivateEnv(_)
    | SaveEnv(_, _, _)
    | DeleteEnv(_)
    | SaveSettings(_) => true
  }
}

///|
/// 环境类 effect 的失败回执也要带 `EnvOp`，保证异常路径也能清 `env_busy`。
fn env_op_of(effect : Effect) -> EnvOp? {
  match effect {
    ListEnvs => Some(EnvOp::ListOp)
    ActivateEnv(_) => Some(EnvOp::ActivateOp)
    SaveEnv(_, _, _) => Some(EnvOp::SaveOp)
    DeleteEnv(name) => Some(EnvOp::DeleteOp(name))
    _ => None
  }
}

///|
/// 工作区副作用任务：在独立 task 里跑后端，回执送回 `EventQueue`。
/// 写盘动作受取消保护，避免 `Ctrl+S` 后立即 `q` 退出时把写盘掐断。
fn spawn_effect(
  group : @async.TaskGroup[Unit],
  backend : Backend,
  effect : Effect,
  events : @aqueue.Queue[AppEvent],
) -> Unit {
  let env_op = env_op_of(effect)
  group.spawn_bg(no_wait=true, allow_failure=true, () => {
    let outcome = try {
      if is_write_effect(effect) {
        @async.protect_from_cancel(() => backend(effect))
      } else {
        backend(effect)
      }
    } catch {
      error => {
        let failed = match env_op {
          Some(op) => EffectOutcome::env_failed(op, error.to_string())
          None => EffectOutcome::failed(error.to_string())
        }
        events.put(AppEvent::EffectDone(failed)) catch {
          _ => ()
        }
        return
      }
    }
    events.put(AppEvent::EffectDone(outcome)) catch {
      _ => ()
    }
  })
}

///|
/// 主循环里传递的事件：终端事件 + 发送任务回传 + 工作区副作用回执。
/// 普通响应也走 `StreamUpdate::Completed`，不再单独分一路。
priv enum AppEvent {
  Terminal(@tty.Event)
  StreamUpdate(String, StreamUpdate)
  StreamFinished(String, StreamEnd)
  EffectDone(EffectOutcome)
}

///|
/// 动作之后刷详情：光标路径变了才重建，避免每帧白算；
/// 响应也跟着清回 Idle（换了一条请求，旧响应不该挂在新请求下面）。
pub fn AppState::refresh_details_after_action(self : AppState) -> Unit {
  let path = self.view.cursor_path_from_visible()
  let current = match path {
    Some(path) => path
    None => ""
  }
  let changed = match self.details {
    Some(details) => details.path != current
    None => true
  }
  if changed {
    // 换了请求：响应从缓存恢复（没有则 Idle），折叠路径与光标不再有意义
    self.folds.clear()
    self.show_builtin_headers = false
    self.show_auth_secrets = false
    self.last_header_click_index = None
    self.last_param_click_index = None
    self.last_body_click_index = None
    self.request_cursor = 0
    self.response_cursor = 0
    self.detail_cursor = 0
    self.refresh_details()
  }
}

///|
/// 画一帧：按当前终端尺寸重算布局，回填翻页步长，然后交给 painter。
async fn draw_frame(
  tty : @tty.Tty,
  painter : Painter,
  state : AppState,
) -> Unit {
  let size = window_size(tty)
  let layout = Layout::compute(
    size.cols,
    size.rows,
    help_visible=state.help_visible,
    overlay_title="keys",
    request_rows_hint=Some(state.desired_request_rows()),
    show_response=state.should_show_response(),
    list_title=state.title,
  )
  // 翻页步长 = 主体可视行数 - 1，留一行重叠
  state.view.page_height = max(layout.body_height() - 1, 1)
  // 鼠标的坐标反查要用「画面上那一版」布局，与渲染共用同一份
  state.last_layout = Some(layout)
  state.view.clamp_offset()
  match layout.pane(PaneId::Request) {
    Some(pane) => {
      // 单栏时请求区占满主体；双栏时面板本身就是 request_rows 高
      state.request_scroll.window = state.request_scroll_window(
        pane.inner_height(),
      )
      state.request_scroll.clamp()
    }
    None => ()
  }
  let resp_hdr = response_header_rows(state.response, view=state.response_view)
  match layout.pane(PaneId::Response) {
    Some(pane) => {
      state.response_scroll.window = max(
        if layout.single_column {
          pane.inner_height() - resp_hdr
        } else {
          pane.inner_height() - resp_hdr - 1
        },
        1,
      )
      state.response_scroll.clamp()
    }
    None => ()
  }
  state.detail_scroll.window = layout.request_rows
  state.detail_scroll.clamp()
  // 标签条偏移：展开的标签换了就 reveal，否则夹紧（渲染永远拿夹紧后的值）
  state.sync_tab_hscroll()
  let resp_wrap_w = match layout.pane(PaneId::Response) {
    Some(pane) =>
      if state.response_wrap {
        max(pane.inner_width() - 2, 1)
      } else {
        0
      }
    None =>
      if layout.single_column {
        match layout.pane(PaneId::List) {
          Some(pane) =>
            if state.response_wrap {
              max(pane.inner_width() - 2, 1)
            } else {
              0
            }
          None => 0
        }
      } else {
        0
      }
  }
  let cached_resp_lines = state.cached_response_lines(wrap_width=resp_wrap_w)
  let screen = Screen::new(layout.cols, layout.rows)
  let frame : Frame = {
    layout,
    view: state.view,
    title: state.title,
    workspace_paths: state.workspace_paths,
    details: state.details,
    response: state.response,
    focus: state.focus,
    request_scroll: state.request_scroll,
    response_scroll: state.response_scroll,
    detail_scroll: state.detail_scroll,
    help_visible: layout.help_visible,
    response_view: state.response_view,
    request_tab: state.request_tab,
    show_builtin_headers: state.show_builtin_headers,
    show_auth_secrets: state.show_auth_secrets,
    folds: state.folds,
    request_cursor: state.request_cursor,
    response_cursor: state.response_cursor,
    detail_cursor: state.detail_cursor,
    response_hscroll: state.response_hscroll,
    request_tab_hscroll: state.request_tab_hscroll,
    response_tab_hscroll: state.response_tab_hscroll,
    response_lines: Some(cached_resp_lines),
    editor: state.editor,
    filter_input: state.filter_input,
    status: state.status,
    status_error: state.status_error,
    confirm_delete: state.confirm_delete,
    confirm_quit: state.confirm_quit,
    confirm_quit_yes: state.confirm_quit_yes,
    importer: state.importer,
    file_picker: state.file_picker,
    env_editor: state.env_editor,
    env_manager: state.env_manager,
    env_busy: state.env_busy,
    settings_editor: state.settings_editor,
  }
  draw(screen, frame)
  let cursor = cursor_cell_for(layout, frame)
  painter.paint(tty, screen, cursor=Some(cursor))
}

///|
/// 浏览态 `params` 标签下的左键点击：
/// 单击选中参数行，双击（含空态 `(none)`）直接进入编辑态对应字段。
fn handle_browse_params_click(
  state : AppState,
  layout : Layout,
  col : Int32,
  row_in_pane : Int32,
  req_hdr : Int32,
) -> Bool {
  let content_row = match state.request_content_index_at(row_in_pane) {
    Some(index) => index
    None => -1
  }
  guard state.details is Some(details) && details.request is Some(request) else {
    state.last_param_click_index = None
    return false
  }
  if request.query_params.is_empty() {
    if content_row == 0 {
      if state.last_param_click_index == Some(0) {
        state.last_param_click_index = None
        state.open_editor_on_param(0, EditField::ParamKey)
        return true
      }
      state.last_param_click_index = Some(0)
      ignore(
        state.select_pane_at_screen_row(PaneId::Request, row_in_pane - req_hdr),
      )
      return true
    }
    state.last_param_click_index = None
    return false
  }
  if content_row >= 0 && content_row < request.query_params.length() {
    if state.last_param_click_index == Some(content_row) {
      state.last_param_click_index = None
      let col_in_pane = request_pane_inner_col(layout, col)
      let pad_w = table_pad_width(request.query_params)
      let field = if col_in_pane >= pad_w {
        EditField::ParamValue
      } else {
        EditField::ParamKey
      }
      state.open_editor_on_param(content_row, field)
      return true
    }
    state.last_param_click_index = Some(content_row)
    ignore(
      state.select_pane_at_screen_row(PaneId::Request, row_in_pane - req_hdr),
    )
    return true
  }
  state.last_param_click_index = None
  false
}

///|
/// 浏览态 `urlencoded` / `formdata` 表单行左键点击：
/// 单击选中行，双击（含空态 `(empty)`）直接进入编辑态对应行与 key/value 列。
fn handle_browse_form_body_click(
  state : AppState,
  layout : Layout,
  col : Int32,
  row_in_pane : Int32,
  req_hdr : Int32,
  content_row : Int32,
  rows : Array[(String, String)],
) -> Bool {
  if rows.is_empty() {
    if content_row == 1 {
      if state.last_body_click_index == Some(1) {
        state.last_body_click_index = None
        state.open_editor_on_body(EditField::FormKey, form_index=Some(0))
        return true
      }
      state.last_body_click_index = Some(1)
      ignore(
        state.select_pane_at_screen_row(PaneId::Request, row_in_pane - req_hdr),
      )
      return true
    }
    state.last_body_click_index = None
    return false
  }
  let f_idx = content_row - 1
  if f_idx >= 0 && f_idx < rows.length() {
    if state.last_body_click_index == Some(content_row) {
      state.last_body_click_index = None
      let col_in_pane = request_pane_inner_col(layout, col)
      let pad_w = table_pad_width(rows)
      let field = if col_in_pane >= pad_w {
        EditField::FormValue
      } else {
        EditField::FormKey
      }
      state.open_editor_on_body(field, form_index=Some(f_idx))
      return true
    }
    state.last_body_click_index = Some(content_row)
    ignore(
      state.select_pane_at_screen_row(PaneId::Request, row_in_pane - req_hdr),
    )
    return true
  }
  state.last_body_click_index = None
  false
}

///|
/// 浏览态 `ws` 标签下的左键点击：总是直接进编辑态并聚焦发送输入行
/// （发送消息是常驻可编辑字段，点它就是要改）。
fn handle_browse_ws_click(
  state : AppState,
  row_in_pane : Int32,
  req_hdr : Int32,
) -> Bool {
  guard state.details is Some(details) && details.request is Some(request) else {
    return false
  }
  if !request.is_websocket() {
    return false
  }
  let content_row = match state.request_content_index_at(row_in_pane) {
    Some(index) => index
    None => -1
  }
  if content_row < 0 {
    return false
  }
  ignore(
    state.select_pane_at_screen_row(PaneId::Request, row_in_pane - req_hdr),
  )
  state.open_editor_on_ws()
  true
}

///|
/// 浏览态 `body` 标签下的左键点击：
/// - 第 0 行（模式徽标 / `- body (none)`）单击进入编辑态并聚焦 `BodyMode`（与 `auth` 一致）
/// - 可折叠 JSON/XML 节点保持单击折叠/展开
/// - 其余内容行单击选中、双击直接进入编辑态对应字段
fn handle_browse_body_click(
  state : AppState,
  layout : Layout,
  col : Int32,
  row_in_pane : Int32,
  req_hdr : Int32,
) -> Bool {
  let content_row = match state.request_content_index_at(row_in_pane) {
    Some(index) => index
    None => -1
  }
  guard state.details is Some(details) && details.request is Some(request) else {
    state.last_body_click_index = None
    return false
  }
  if content_row == 0 {
    state.last_body_click_index = None
    state.open_editor_on_body(EditField::BodyMode)
    return true
  }
  let body_cfg = request_body_config(request)
  match body_cfg.mode {
    BodyMode::None => {
      state.last_body_click_index = None
      false
    }
    BodyMode::Raw => {
      if body_cfg.raw == "" {
        state.last_body_click_index = None
        return false
      }
      let view_lines = state.request_view_lines()
      let line_idx = req_hdr + content_row
      if line_idx >= 0 && line_idx < view_lines.length() {
        if view_lines[line_idx].fold_path is Some(_) {
          state.last_body_click_index = None
          return false
        }
        if state.last_body_click_index == Some(content_row) {
          state.last_body_click_index = None
          state.open_editor_on_body(EditField::Body)
          return true
        }
        state.last_body_click_index = Some(content_row)
        ignore(
          state.select_pane_at_screen_row(
            PaneId::Request,
            row_in_pane - req_hdr,
          ),
        )
        return true
      }
      state.last_body_click_index = None
      false
    }
    BodyMode::Json | BodyMode::Xml => {
      // 点 type 徽标进编辑态开类型菜单，点 value 进编辑态直接编辑值；
      // 折叠标记行仍交给通用折叠逻辑
      let view_lines = state.request_view_lines()
      let line_idx = req_hdr + content_row
      if line_idx >= 0 && line_idx < view_lines.length() {
        if view_lines[line_idx].fold_path is Some(_) {
          state.last_body_click_index = None
          return false
        }
      }
      let format = if body_cfg.mode == BodyMode::Json {
        JsonFormat
      } else {
        XmlFormat
      }
      let (_, targets) = body_tree_preview_lines(
        format,
        body_cfg.raw,
        state.folds,
      )
      let target_index = content_row - 1
      if target_index >= 0 && target_index < targets.length() {
        state.last_body_click_index = None
        state.open_editor_on_body(EditField::BodyTree)
        match state.editor {
          Some(editor) => {
            let target = targets[target_index]
            editor.tree_set_selected(target)
            match target {
              JsonNodeRow(_) =>
                match
                  editor_tree_cell_at_col(
                    editor,
                    target,
                    request_pane_inner_col(layout, col),
                  ) {
                  Some(KindCell) => {
                    editor.body_tree.unwrap().set_cell(KindCell)
                    ignore(editor.tree_activate())
                  }
                  Some(ValueCell) => {
                    editor.body_tree.unwrap().set_cell(ValueCell)
                    ignore(editor.tree_activate())
                  }
                  Some(KeyCell) => editor.body_tree.unwrap().set_cell(KeyCell)
                  _ => ()
                }
              _ => ()
            }
          }
          None => ()
        }
        return true
      }
      state.last_body_click_index = None
      false
    }
    BodyMode::File => {
      if content_row == 1 {
        if state.last_body_click_index == Some(1) {
          state.last_body_click_index = None
          state.open_editor_on_body(EditField::BodyFile)
          return true
        }
        state.last_body_click_index = Some(1)
        ignore(
          state.select_pane_at_screen_row(
            PaneId::Request,
            row_in_pane - req_hdr,
          ),
        )
        return true
      }
      state.last_body_click_index = None
      false
    }
    BodyMode::GraphQL => {
      let view_lines = state.request_view_lines()
      let line_idx = req_hdr + content_row
      if line_idx >= 0 && line_idx < view_lines.length() {
        let field = body_cfg.graphql_field_at_row(content_row)
        if state.last_body_click_index == Some(content_row) {
          state.last_body_click_index = None
          state.open_editor_on_body(field)
          return true
        }
        state.last_body_click_index = Some(content_row)
        ignore(
          state.select_pane_at_screen_row(
            PaneId::Request,
            row_in_pane - req_hdr,
          ),
        )
        return true
      }
      state.last_body_click_index = None
      false
    }
    BodyMode::UrlEncoded =>
      handle_browse_form_body_click(
        state,
        layout,
        col,
        row_in_pane,
        req_hdr,
        content_row,
        body_cfg.urlencoded,
      )
    BodyMode::FormData => {
      let rows = body_cfg.formdata.map(fn(f) { (f.key, "") })
      handle_browse_form_body_click(
        state, layout, col, row_in_pane, req_hdr, content_row, rows,
      )
    }
  }
}

///|
/// 把一次鼠标事件落到「哪个面板、哪一行」，再施加到状态上。
///
/// 滚轮只滚鼠标所在面板、**不抢焦点**（修「滚一下响应，键盘焦点被抢」）；
/// 内容标签点击走组内单选展开，命中即消费这次点击。
pub fn handle_mouse(event : @input.MouseEvent, state : AppState) -> Bool {
  if state.filter_input ||
    state.workspace_paths.show_paths ||
    state.importer is Some(_) ||
    state.file_picker is Some(_) ||
    state.env_editor is Some(_) ||
    state.env_manager is Some(_) ||
    state.settings_editor is Some(_) ||
    state.confirm_delete is Some(_) ||
    state.confirm_quit {
    return false
  }
  let action = action_of_mouse(event)
  if action == MouseAction::None {
    return false
  }
  match state.editor {
    Some(editor) => {
      let layout = match state.last_layout {
        Some(layout) => layout
        None => return false
      }
      if editor.method_menu_open {
        if action == MouseAction::Select {
          let col0 = event.col - 1
          let row0 = event.row - 1
          match method_dropdown_rect(layout) {
            Some(rect) if col0 >= rect.left &&
              col0 <= rect.right &&
              row0 >= rect.top &&
              row0 <= rect.bottom => {
              if row0 > rect.top && row0 < rect.bottom {
                editor.select_method_index(row0 - rect.top - 1)
              }
              return false
            }
            _ => {
              editor.close_method_menu()
              return false
            }
          }
        }
        return false
      }
      if editor.auth_menu_open {
        if action == MouseAction::Select {
          let col0 = event.col - 1
          let row0 = event.row - 1
          match auth_dropdown_rect(layout) {
            Some(rect) if col0 >= rect.left &&
              col0 <= rect.right &&
              row0 >= rect.top &&
              row0 <= rect.bottom => {
              if row0 > rect.top && row0 < rect.bottom {
                editor.select_auth_index(row0 - rect.top - 1)
              }
              return false
            }
            _ => {
              editor.close_auth_menu()
              return false
            }
          }
        }
        return false
      }
      if editor.body_menu_open {
        if action == MouseAction::Select {
          let col0 = event.col - 1
          let row0 = event.row - 1
          match body_dropdown_rect(layout) {
            Some(rect) if col0 >= rect.left &&
              col0 <= rect.right &&
              row0 >= rect.top &&
              row0 <= rect.bottom => {
              if row0 > rect.top && row0 < rect.bottom {
                editor.select_body_index(row0 - rect.top - 1)
              }
              return false
            }
            _ => {
              editor.close_body_menu()
              return false
            }
          }
        }
        return false
      }
      let kind_menu_open = match editor.body_tree {
        Some(tree) => tree.kind_menu_open
        None => false
      }
      if kind_menu_open {
        if action == MouseAction::Select {
          let col0 = event.col - 1
          let row0 = event.row - 1
          match
            kind_dropdown_rect(
              layout,
              editor,
              scroll_offset=state.request_scroll.offset,
            ) {
            Some(rect) if col0 >= rect.left &&
              col0 <= rect.right &&
              row0 >= rect.top &&
              row0 <= rect.bottom => {
              if row0 > rect.top && row0 < rect.bottom {
                ignore(editor.tree_select_kind_index(row0 - rect.top - 1))
              }
              return false
            }
            _ => {
              editor.tree_close_kind_menu()
              return false
            }
          }
        }
        return false
      }
      if action == MouseAction::Select {
        match send_button_rect(layout, state.focus.canonical()) {
          Some(rect) if event.row - 1 == rect.top &&
            event.col - 1 >= rect.left &&
            event.col - 1 <= rect.right => {
            state.commit_editor(editor, then_send=true)
            return false
          }
          _ => ()
        }
      }
      let target = hit_test(layout, event.row, event.col)
      let (hit_pane_id, row_in_pane) = match target {
        Some(target) => target
        None => return false
      }
      if hit_pane_id != PaneId::Request {
        return false
      }
      if action == MouseAction::ScrollUp {
        state.request_scroll.scroll_by(-scroll_step())
      } else if action == MouseAction::ScrollDown {
        state.request_scroll.scroll_by(scroll_step())
      } else if action == MouseAction::Select {
        let pane = match layout.pane(PaneId::Request) {
          Some(pane) => pane
          None => return false
        }
        let col_in_pane = event.col - 1 - pane.inner_left()
        if row_in_pane == 0 {
          // 标题行点击：就地聚焦 name 输入框（光标落到末尾）
          editor.active = EditField::Name
          editor.name.move_end()
        } else if row_in_pane == 1 {
          let method_end = 1 + display_width(editor.verb()) + 1
          if col_in_pane < method_end {
            editor.active = EditField::Method
            editor.toggle_method_menu()
          } else {
            editor.active = EditField::Url
            let url_width = match
              send_button_rect(layout, state.focus.canonical()) {
              Some(_) => max(pane.inner_width() - 7, 1)
              None => pane.inner_width()
            }
            editor.url.caret = url_caret_at_col(editor, col_in_pane, url_width)
          }
        } else if row_in_pane == 2 {
          let strip = editor_tab_strip(
            editor,
            pane.inner_width(),
            state.request_tab_hscroll,
          )
          match
            editor_tab_hit_at_col(
              editor,
              pane.inner_width(),
              col_in_pane,
              state.request_tab_hscroll,
            ) {
            TabStripHit::Tab(i) => {
              let has_ws = is_websocket_url(editor.url_text())
              editor.toggle_tab(
                match i {
                  0 => RequestTab::Params
                  1 => RequestTab::Body
                  2 => RequestTab::Auth
                  3 => RequestTab::Headers
                  4 =>
                    if has_ws {
                      RequestTab::Ws
                    } else {
                      RequestTab::Settings
                    }
                  _ =>
                    if has_ws {
                      RequestTab::Settings
                    } else {
                      RequestTab::Params
                    }
                },
              )
            }
            TabStripHit::LeftArrow => state.request_tab_hscroll = strip.step(-1)
            TabStripHit::RightArrow => state.request_tab_hscroll = strip.step(1)
            TabStripHit::None => ()
          }
        } else if row_in_pane >= 4 {
          match editor.tab {
            Some(RequestTab::Settings) => {
              let idx = state.request_content_index_at(row_in_pane).unwrap_or(0)
              editor.active = match idx {
                0 => EditField::SettingTimeout
                1 => EditField::SettingConnectTimeout
                2 => EditField::SettingMaxBody
                3 => EditField::SettingVerifyTls
                _ => EditField::SettingFollowRedirects
              }
            }
            Some(RequestTab::Curl) => ()
            Some(RequestTab::Ws) => {
              let idx = state
                .request_content_index_at(row_in_pane)
                .unwrap_or(-1)
              if idx == 0 {
                editor.active = EditField::WsMessage
              } else {
                let row = clamp(idx - 1, 0, editor.ws_preset_row_count() - 1)
                editor.ws_preset_index = row
                editor.active = EditField::WsPreset
                if row == editor.ws_presets.length() {
                  editor.save_ws_preset()
                } else {
                  ignore(editor.load_current_ws_preset())
                }
              }
            }
            Some(RequestTab::Body) => {
              let idx = state
                .request_content_index_at(row_in_pane)
                .unwrap_or(-1)
              if idx == 0 {
                editor.active = EditField::BodyMode
                editor.toggle_body_menu()
              } else {
                match editor.body_mode {
                  BodyMode::None => ()
                  BodyMode::Raw => editor.active = EditField::Body
                  BodyMode::Json | BodyMode::Xml =>
                    match editor.body_tree {
                      Some(_) => {
                        editor.active = EditField::BodyTree
                        match editor_tree_target_at_content_row(editor, idx) {
                          Some(target) => {
                            editor.tree_set_selected(target)
                            let clicked_cell = editor_tree_cell_at_col(
                              editor, target, col_in_pane,
                            )
                            match clicked_cell {
                              Some(cell) =>
                                editor.body_tree.unwrap().set_cell(cell)
                              None => ()
                            }
                            let is_action = match target {
                              JsonAddMemberRow(_)
                              | JsonAddItemRow(_)
                              | XmlAddChildRow(_)
                              | XmlAddAttrRow(_)
                              | EmptyRootRow => true
                              _ => false
                            }
                            // JSON 节点：点 type 格像 auth 类型一样直接开类型菜单；
                            // 点 value 格直接进入值编辑（boolean 值格切换 true/false）
                            let opens_kind_menu = match (target, clicked_cell) {
                              (JsonNodeRow(_), Some(KindCell)) => true
                              _ => false
                            }
                            let edits_value = match (target, clicked_cell) {
                              (JsonNodeRow(_), Some(ValueCell)) => true
                              _ => false
                            }
                            if is_action {
                              ignore(editor.tree_activate())
                              state.last_body_click_index = None
                            } else if opens_kind_menu {
                              state.last_body_click_index = None
                              editor.body_tree.unwrap().set_cell(KindCell)
                              ignore(editor.tree_activate())
                            } else if edits_value {
                              state.last_body_click_index = None
                              editor.body_tree.unwrap().set_cell(ValueCell)
                              ignore(editor.tree_activate())
                            } else if state.last_body_click_index == Some(idx) {
                              state.last_body_click_index = None
                              ignore(editor.tree_activate())
                            } else {
                              state.last_body_click_index = Some(idx)
                            }
                          }
                          None => ()
                        }
                      }
                      None => editor.active = EditField::Body
                    }
                  BodyMode::File => editor.active = EditField::BodyFile
                  BodyMode::GraphQL =>
                    // 内容行 1 = `query` 标签，接着是 query 各行，再是 `variables` 块
                    editor.active = editor.graphql_field_for_content_row(idx)
                  BodyMode::UrlEncoded =>
                    if editor.urlencoded.is_empty() {
                      editor.add_form_row()
                    } else {
                      let r = clamp(idx - 1, 0, editor.urlencoded.length() - 1)
                      editor.form_index = r
                      let pad_w = form_table_pad_width(editor.urlencoded)
                      editor.active = if col_in_pane >= 2 + pad_w + 2 {
                        EditField::FormValue
                      } else {
                        EditField::FormKey
                      }
                    }
                  BodyMode::FormData =>
                    if editor.formdata.is_empty() {
                      editor.add_form_row()
                    } else {
                      let r = clamp(idx - 1, 0, editor.formdata.length() - 1)
                      editor.form_index = r
                      let pad_w = form_table_pad_width(editor.formdata)
                      let kind_start = 2 + pad_w
                      let kind_end = kind_start + 7
                      if col_in_pane >= kind_start && col_in_pane < kind_end {
                        editor.active = EditField::FormKind
                        editor.cycle_next()
                      } else if col_in_pane >= kind_end + 2 {
                        editor.active = EditField::FormValue
                      } else {
                        editor.active = EditField::FormKey
                      }
                    }
                }
              }
            }
            Some(RequestTab::Headers) => {
              let idx = match state.request_content_index_at(row_in_pane) {
                Some(idx) => idx
                None => return false
              }
              let (row_target, pad_w) = editor_header_hit_target(editor, idx)
              match row_target {
                EditorHeaderRowTarget::BuiltinToggle => {
                  editor.active = EditField::BuiltinHeaders
                  editor.show_builtin_headers = !editor.show_builtin_headers
                }
                EditorHeaderRowTarget::BuiltinRow(b_idx) => {
                  editor.builtin_index = b_idx
                  editor.active = EditField::BuiltinItem
                  editor.toggle_current_builtin()
                }
                EditorHeaderRowTarget::AddHeader => editor.add_header()
                EditorHeaderRowTarget::CustomRow(c_idx) => {
                  editor.header_index = c_idx
                  if col_in_pane >= 2 && col_in_pane < 6 {
                    editor.active = EditField::HeaderCheck
                    editor.toggle_current_header_enabled()
                  } else if col_in_pane < 6 + pad_w {
                    editor.active = EditField::HeaderKey
                  } else {
                    editor.active = EditField::HeaderValue
                  }
                }
                EditorHeaderRowTarget::None => ()
              }
            }
            Some(RequestTab::Params) =>
              if editor.params.is_empty() {
                editor.add_param()
              } else {
                let idx = clamp(
                  state.request_content_index_at(row_in_pane).unwrap_or(0),
                  0,
                  editor.params.length() - 1,
                )
                editor.param_index = idx
                editor.active = EditField::ParamKey
              }
            Some(RequestTab::Auth) => {
              let idx = state
                .request_content_index_at(row_in_pane)
                .unwrap_or(-1)
              if idx == 0 {
                if editor.auth_type != AuthType::NoAuth &&
                  auth_reveal_button_at_col(
                    editor.auth_type.label(),
                    2,
                    col_in_pane,
                  ) {
                  editor.toggle_auth_secrets()
                } else {
                  editor.active = EditField::AuthType
                  editor.toggle_auth_menu()
                }
              } else if idx == 1 && editor.auth_type != AuthType::NoAuth {
                editor.active = EditField::AuthField1
              } else if idx == 2 &&
                (
                  editor.auth_type == AuthType::Basic ||
                  editor.auth_type == AuthType::ApiKey
                ) {
                editor.active = EditField::AuthField2
              } else if idx == 3 && editor.auth_type == AuthType::ApiKey {
                editor.active = EditField::AuthIn
                match
                  auth_pill_at_col(
                    auth_in_options(),
                    editor.auth_in,
                    col_in_pane,
                  ) {
                  Some(opt) => editor.auth_in = opt
                  None => ()
                }
              }
            }
            None => ()
          }
        }
      }
      return false
    }
    None => ()
  }
  if state.help_visible {
    if action == MouseAction::Select ||
      action == MouseAction::SetFocus ||
      action == MouseAction::SetFocusBack {
      state.help_visible = false
    }
    return false
  }
  let layout = match state.last_layout {
    Some(layout) => layout
    None => return false
  }
  // 点顶部命令带：打开路径浮层（查看完整路径 / 切换显示模式）
  if action == MouseAction::Select && event.row - 1 == layout.header_row {
    state.open_paths_popup()
    return false
  }
  // 请求顶线末尾 `[SEND]` 按钮：始终显示且可点击
  if action == MouseAction::Select {
    match send_button_rect(layout, state.focus.canonical()) {
      Some(rect) if event.row - 1 == rect.top &&
        event.col - 1 >= rect.left &&
        event.col - 1 <= rect.right => {
        state.request_send()
        return false
      }
      _ => ()
    }
  }
  let target = hit_test(layout, event.row, event.col)
  let (hit_pane_id, row_in_pane) = match target {
    Some(target) => target
    None => return false
  }
  let pane_id = if layout.single_column && hit_pane_id == PaneId::List {
    match state.focus.canonical() {
      Focus::Request | Focus::Detail => PaneId::Request
      Focus::Response => PaneId::Response
      Focus::List => PaneId::List
    }
  } else {
    hit_pane_id
  }
  // 单栏下按 content 视图命中：左栏占满时 row_in_pane 要扣掉过滤条
  let req_hdr = request_header_rows(state.request_tab)
  let resp_hdr = response_header_rows(state.response, view=state.response_view)
  let resp_tab_row : Int32 = match state.response {
    Idle => 1
    Sending | Failed(_) | Received(_) | Streaming(_) | Ws(_) => 2
  }
  if action == MouseAction::Select {
    if pane_id == PaneId::Request &&
      state.details is None &&
      !state.view.has_query() &&
      row_in_pane == 2 {
      let col_in_pane = request_pane_inner_col(layout, event.col)
      if col_in_pane >= 0 && col_in_pane < 15 {
        state.open_new_editor()
        return false
      }
      if col_in_pane >= 20 && col_in_pane < 35 {
        state.open_importer()
        return false
      }
    }
    if pane_id == PaneId::Request && row_in_pane == 1 {
      state.open_editor()
      return false
    }
    if pane_id == PaneId::Request &&
      state.request_tab == Some(RequestTab::Auth) &&
      state.request_content_index_at(row_in_pane) == Some(0) {
      let auth_type = match state.details {
        Some(details) =>
          match details.request {
            Some(request) => request.auth.auth_type
            None => AuthType::NoAuth
          }
        None => AuthType::NoAuth
      }
      let col_in_pane = request_pane_inner_col(layout, event.col)
      if auth_type != AuthType::NoAuth &&
        auth_reveal_button_at_col(auth_type.label(), 0, col_in_pane) {
        state.toggle_auth_secrets()
        return false
      }
      state.open_editor()
      match state.editor {
        Some(editor) => editor.active = EditField::AuthType
        None => ()
      }
      return false
    }
    if pane_id == PaneId::Request &&
      row_in_pane == 2 &&
      state.select_request_tab_at_col(event.col) {
      return false
    }
    if pane_id == PaneId::Request &&
      state.request_tab == Some(RequestTab::Settings) &&
      row_in_pane >= req_hdr {
      // req 页 settings 标签内容：点击直接就地进入编辑态并聚焦对应字段
      let content_row = match state.request_content_index_at(row_in_pane) {
        Some(index) => index
        None => 0
      }
      state.open_editor_on_setting(content_row)
      return false
    }
    if pane_id == PaneId::Response &&
      row_in_pane == resp_tab_row &&
      state.select_response_tab_at_col(event.col) {
      return false
    }
    if pane_id == PaneId::List {
      // workspace 面板底部固定入口：点击打开 workspace 设置（不穿透到树）
      let footer_clicked = match layout.pane(PaneId::List) {
        Some(list_pane) =>
          list_pane.inner_height() >= 2 &&
          row_in_pane == list_pane.inner_height() - 1
        None => false
      }
      if footer_clicked {
        state.focus = Focus::List
        state.single_view = Tree
        state.open_settings_editor()
        return false
      }
      let filter_rows = if state.view.has_query() { 1 } else { 0 }
      if state.view.toggle_fold_at_screen_row(row_in_pane - filter_rows) {
        state.focus = Focus::List
        state.single_view = Tree
      }
    } else if pane_id == PaneId::Request {
      if state.request_tab == Some(RequestTab::Headers) &&
        row_in_pane >= req_hdr {
        state.last_param_click_index = None
        state.last_body_click_index = None
        let content_row = match state.request_content_index_at(row_in_pane) {
          Some(index) => index
          None => -1
        }
        match state.details {
          Some(details) =>
            match
              request_header_row_target(
                details,
                state.show_builtin_headers,
                content_row,
                show_secrets=state.show_auth_secrets,
              ) {
              Some(RequestHeaderRowTarget::BuiltinToggle) => {
                state.last_header_click_index = None
                state.toggle_builtin_headers()
                return false
              }
              Some(RequestHeaderRowTarget::BuiltinRow(key)) => {
                state.last_header_click_index = None
                state.toggle_builtin_header_by_name(key)
                return false
              }
              Some(RequestHeaderRowTarget::CustomRow(c_idx)) => {
                let col_in_pane = request_pane_inner_col(layout, event.col)
                if col_in_pane < 4 {
                  state.last_header_click_index = None
                  state.toggle_custom_header_enabled(c_idx)
                  return false
                }
                if state.last_header_click_index == Some(c_idx) {
                  state.last_header_click_index = None
                  let pad_w = request_header_pad_width(
                    details,
                    state.show_builtin_headers,
                    show_secrets=state.show_auth_secrets,
                  )
                  let field = if col_in_pane >= 4 + pad_w {
                    EditField::HeaderValue
                  } else {
                    EditField::HeaderKey
                  }
                  state.open_editor_on_header(c_idx, field)
                  return false
                }
                state.last_header_click_index = Some(c_idx)
                ignore(
                  state.select_pane_at_screen_row(
                    PaneId::Request,
                    row_in_pane - req_hdr,
                  ),
                )
                return false
              }
              None => state.last_header_click_index = None
            }
          None => state.last_header_click_index = None
        }
      } else if state.request_tab == Some(RequestTab::Params) &&
        row_in_pane >= req_hdr {
        state.last_header_click_index = None
        state.last_body_click_index = None
        if handle_browse_params_click(
            state,
            layout,
            event.col,
            row_in_pane,
            req_hdr,
          ) {
          return false
        }
      } else if state.request_tab == Some(RequestTab::Ws) &&
        row_in_pane >= req_hdr {
        state.last_header_click_index = None
        state.last_param_click_index = None
        state.last_body_click_index = None
        if handle_browse_ws_click(state, row_in_pane, req_hdr) {
          return false
        }
      } else if state.request_tab == Some(RequestTab::Body) &&
        row_in_pane >= req_hdr {
        state.last_header_click_index = None
        state.last_param_click_index = None
        if handle_browse_body_click(
            state,
            layout,
            event.col,
            row_in_pane,
            req_hdr,
          ) {
          return false
        }
      } else {
        state.last_header_click_index = None
        state.last_param_click_index = None
        state.last_body_click_index = None
      }
      if state.select_pane_at_screen_row(PaneId::Request, row_in_pane - req_hdr) {
        ignore(state.toggle_request_fold_at_cursor())
        state.request_scroll.set_content(
          state.pane_content_length(PaneId::Request),
        )
      }
    } else if pane_id == PaneId::Response {
      if state.select_pane_at_screen_row(
          PaneId::Response,
          row_in_pane - resp_hdr,
        ) {
        state.toggle_fold_at_cursor()
        state.response_scroll.set_content(
          state.pane_content_length(PaneId::Response),
        )
      }
    }
    return false
  }
  // 横向滚轮：滚指针所在面板的标签条一档（不抢焦点，不改正文偏移）
  if action == MouseAction::ScrollLeft || action == MouseAction::ScrollRight {
    let dir = if action == MouseAction::ScrollRight { 1 } else { -1 }
    if pane_id == PaneId::Request {
      let width = state.request_tab_row_width()
      let strip = state.request_tab_strip(width)
      state.request_tab_hscroll = strip.step(dir)
    } else if pane_id == PaneId::Response {
      let width = state.response_tab_row_width()
      let strip = state.response_tab_strip(width)
      state.response_tab_hscroll = strip.step(dir)
    }
    return false
  }
  match action {
    MouseAction::Select => ()
    MouseAction::SetFocus =>
      match pane_id {
        PaneId::List => {
          state.focus = Focus::List
          state.single_view = Tree
        }
        PaneId::Request => {
          state.focus = Focus::Request
          state.single_view = Request
        }
        PaneId::Response => {
          state.focus = Focus::Response
          state.single_view = Response
        }
        _ => ()
      }
    MouseAction::SetFocusBack => {
      state.focus = state.focus.prev()
      state.single_view = single_view_of_focus(state.focus)
    }
    MouseAction::ToggleFold =>
      if pane_id == PaneId::List {
        state.focus = Focus::List
        state.single_view = Tree
        let filter_rows = if state.view.has_query() { 1 } else { 0 }
        ignore(state.view.toggle_fold_at_screen_row(row_in_pane - filter_rows))
      } else if pane_id == PaneId::Response {
        ignore(
          state.toggle_pane_fold_at_screen_row(pane_id, row_in_pane - resp_hdr),
        )
        state.response_scroll.set_content(
          state.pane_content_length(PaneId::Response),
        )
      } else if pane_id == PaneId::Request {
        ignore(
          state.toggle_pane_fold_at_screen_row(pane_id, row_in_pane - req_hdr),
        )
      }
    MouseAction::ScrollUp =>
      if pane_id == PaneId::List {
        state.view.move_to(state.view.cursor - scroll_step())
      } else if pane_id == PaneId::Request {
        state.request_scroll.scroll_by(-scroll_step())
      } else if pane_id == PaneId::Response {
        state.response_scroll.scroll_by(-scroll_step())
      }
    MouseAction::ScrollDown =>
      if pane_id == PaneId::List {
        state.view.move_to(state.view.cursor + scroll_step())
      } else if pane_id == PaneId::Request {
        state.request_scroll.scroll_by(scroll_step())
      } else if pane_id == PaneId::Response {
        state.response_scroll.scroll_by(scroll_step())
      }
    MouseAction::None | MouseAction::ScrollLeft | MouseAction::ScrollRight => ()
  }
  false
}

///|
/// 标签行在面板内的可视列宽：面板内容宽扣掉编辑态的光标前缀 `> `。
fn tab_row_width(pane_width : Int32, prefix : Int32) -> Int32 {
  max(pane_width - prefix, 1)
}

///|
/// 请求区标签行的当前滚动偏移（渲染 `tab_row_line` 前夹紧）。
pub fn AppState::request_tab_strip(self : AppState, width : Int32) -> TabStrip {
  let labels : Array[String] = []
  match self.editor {
    Some(editor) => {
      labels.push(
        params_tab_label(
          editor.tab == Some(RequestTab::Params),
          editor.params.length(),
        ),
      )
      labels.push(
        body_tab_label(
          editor.tab == Some(RequestTab::Body),
          editor.body_config(),
        ),
      )
      labels.push(
        auth_tab_label(
          editor.tab == Some(RequestTab::Auth),
          editor.auth_config(),
        ),
      )
      labels.push(
        editor.headers_tab_label(editor.tab == Some(RequestTab::Headers)),
      )
      if is_websocket_url(editor.url_text()) {
        labels.push(
          ws_tab_label(
            editor.tab == Some(RequestTab::Ws),
            @utf8.encode(editor.ws_message.text()).length(),
          ),
        )
      }
    }
    None =>
      match self.details {
        Some(details) =>
          match details.request {
            Some(request) =>
              for entry in request_tab_labels(request, self.request_tab) {
                labels.push(entry.1)
              }
            None => ()
          }
        None => ()
      }
  }
  tab_strip(labels, width, self.request_tab_hscroll)
}

///|
/// 响应区标签行的当前状态。
pub fn AppState::response_tab_strip(self : AppState, width : Int32) -> TabStrip {
  let labels : Array[String] = []
  for entry in response_tab_labels(self.response, self.response_view) {
    labels.push(entry.1)
  }
  tab_strip(labels, width, self.response_tab_hscroll)
}

///|
/// 请求标签行（浏览态 / 编辑态）在面板内的可视宽；拿不到布局时给 0。
pub fn AppState::request_tab_row_width(self : AppState) -> Int32 {
  let layout = match self.last_layout {
    Some(layout) => layout
    None => return 0
  }
  let pane = match
    layout.pane(
      if layout.single_column {
        PaneId::List
      } else {
        PaneId::Request
      },
    ) {
    Some(pane) => pane
    None => return 0
  }
  let mut prefix = 0
  match self.editor {
    Some(editor) => if editor.active == EditField::Tab { prefix = 2 }
    None => ()
  }
  tab_row_width(pane.inner_width(), prefix)
}

///|
/// 是否需要显示右栏下段 `response`：有选中请求且已发过请求（非 `Idle`）时才显示。
pub fn AppState::should_show_response(self : AppState) -> Bool {
  self.details is Some(_) && self.response != ResponseState::Idle
}

///|
/// 计算 1-based 鼠标列号在请求面板内容区的 0-based 列偏移（兼容双栏与单栏模式）。
fn request_pane_inner_col(layout : Layout, col : Int32) -> Int32 {
  match layout.pane(PaneId::Request) {
    Some(p) => col - 1 - p.inner_left()
    None =>
      match layout.pane(PaneId::List) {
        Some(p) => col - 1 - p.inner_left()
        None => -1
      }
  }
}

///|
/// 响应标签行在面板内的可视宽。
pub fn AppState::response_tab_row_width(self : AppState) -> Int32 {
  let layout = match self.last_layout {
    Some(layout) => layout
    None => return 0
  }
  let pane = match
    layout.pane(
      if layout.single_column {
        PaneId::List
      } else {
        PaneId::Response
      },
    ) {
    Some(pane) => pane
    None => return 0
  }
  pane.inner_width()
}

///|
/// 当前展开的请求标签在标签条里的下标（编辑态只有 4 个标签，`curl` 在浏览态才有）。
fn AppState::request_tab_selected_index(self : AppState) -> Int32 {
  // 标签条里到底有没有 `ws` 这一格：有就往后挪一位（`curl` 的下标跟着变）
  let has_ws_tab = match self.editor {
    Some(editor) => is_websocket_url(editor.url_text())
    None =>
      match self.details {
        Some(details) =>
          match details.request {
            Some(request) => request.is_websocket()
            None => false
          }
        None => false
      }
  }
  match self.editor {
    Some(editor) =>
      match editor.tab {
        Some(tab) =>
          match tab {
            Curl => -1
            _ => request_tab_index(tab, has_ws_tab)
          }
        None => -1
      }
    None =>
      match self.request_tab {
        Some(tab) => request_tab_index(tab, has_ws_tab)
        None => -1
      }
  }
}

///|
/// 每帧前同步两条标签行的滚动偏移：
/// 展开的标签换了 → `reveal` 把它整条揭示出来；没换 → 只夹回合法范围
/// （这样手动滚过去看别的标签不会被下一帧弹回来）。
fn AppState::sync_tab_hscroll(self : AppState) -> Unit {
  let req_width = self.request_tab_row_width()
  if req_width > 0 {
    let strip = self.request_tab_strip(req_width)
    let index = self.request_tab_selected_index()
    if index != self.request_tab_revealed {
      self.request_tab_hscroll = strip.reveal_index(index)
      self.request_tab_revealed = index
    } else {
      self.request_tab_hscroll = clamp(
        self.request_tab_hscroll,
        0,
        strip.max_hscroll,
      )
    }
  }
  let resp_width = self.response_tab_row_width()
  if resp_width > 0 {
    let strip = self.response_tab_strip(resp_width)
    let index = match self.response_view {
      Some(view) => response_view_index(view)
      None => -1
    }
    if index != self.response_tab_revealed {
      self.response_tab_hscroll = strip.reveal_index(index)
      self.response_tab_revealed = index
    } else {
      self.response_tab_hscroll = clamp(
        self.response_tab_hscroll,
        0,
        strip.max_hscroll,
      )
    }
  }
}

///|
fn request_tab_index(tab : RequestTab, has_ws_tab : Bool) -> Int32 {
  match tab {
    Params => 0
    Body => 1
    Auth => 2
    Headers => 3
    Ws => if has_ws_tab { 4 } else { -1 }
    Settings => if has_ws_tab { 5 } else { 4 }
    Curl => if has_ws_tab { 6 } else { 5 }
  }
}

///|
fn response_view_index(view : ResponseView) -> Int32 {
  match view {
    Body => 0
    Headers => 1
    Raw => 2
    Timeline => 3
  }
}

///|
/// 编辑态标签行的标签条（光标前缀 `> ` 占 2 列时不参与滚动）。
/// 渲染（`editor_lines`）与命中共用这一份宽度口径。
fn editor_tab_strip(
  editor : EditorState,
  pane_width : Int32,
  hscroll : Int32,
) -> TabStrip {
  let prefix = if editor.active == EditField::Tab { 2 } else { 0 }
  let labels = [
    params_tab_label(
      editor.tab == Some(RequestTab::Params),
      editor.params.length(),
    ),
    body_tab_label(editor.tab == Some(RequestTab::Body), editor.body_config()),
    auth_tab_label(editor.tab == Some(RequestTab::Auth), editor.auth_config()),
    editor.headers_tab_label(editor.tab == Some(RequestTab::Headers)),
  ]
  // ws 请求才多出 `ws` 标签（与 `editor_lines` 同一口径）
  if is_websocket_url(editor.url_text()) {
    labels.push(
      ws_tab_label(
        editor.tab == Some(RequestTab::Ws),
        @utf8.encode(editor.ws_message.text()).length(),
      ),
    )
  }
  labels.push(settings_tab_label(editor.tab == Some(RequestTab::Settings)))
  tab_strip(labels, tab_row_width(pane_width, prefix), hscroll)
}

///|
/// 编辑态标签行点击结果：标签 / 箭头 / 空。
fn editor_tab_hit_at_col(
  editor : EditorState,
  pane_width : Int32,
  col_in_pane : Int32,
  hscroll : Int32,
) -> TabStripHit {
  let prefix = if editor.active == EditField::Tab { 2 } else { 0 }
  if col_in_pane < prefix {
    return TabStripHit::None
  }
  editor_tab_strip(editor, pane_width, hscroll).hit_at(col_in_pane - prefix)
}

///|
/// 点击请求内容标签 `[+ params]  [- body]  [+ auth]  [+ headers]`：支持再次点击折叠为 `None`，不抢焦点。
pub fn AppState::select_request_tab_at_col(
  self : AppState,
  col : Int32,
) -> Bool {
  let layout = match self.last_layout {
    Some(layout) => layout
    None => return false
  }
  let target_pane = if layout.single_column {
    PaneId::List
  } else {
    PaneId::Request
  }
  let pane = match layout.pane(target_pane) {
    Some(pane) => pane
    None => return false
  }
  guard self.details is Some(details) && details.request is Some(request) else {
    return false
  }
  let col0 = col - 1
  if col0 < pane.inner_left() || col0 > pane.inner_right() {
    return false
  }
  let col_in_pane = col0 - pane.inner_left()
  let entries = request_tab_labels(request, self.request_tab)
  let labels = entries.map(fn(t) { t.1 })
  let width = pane.inner_width()
  let strip = tab_strip(labels, width, self.request_tab_hscroll)
  match strip.hit_at(col_in_pane) {
    TabStripHit::Tab(i) => {
      let tab = entries[i].0
      self.request_tab = if self.request_tab == Some(tab) {
        None
      } else {
        Some(tab)
      }
      self.request_cursor = 0
      self.request_scroll.to_top()
      true
    }
    TabStripHit::LeftArrow => {
      self.request_tab_hscroll = strip.step(-1)
      true
    }
    TabStripHit::RightArrow => {
      self.request_tab_hscroll = strip.step(1)
      true
    }
    TabStripHit::None => false
  }
}

///|
/// 点击响应标签行 `[- body]` / `[+ headers (n)]` / `[+ raw]`：单选展开、不抢焦点。
pub fn AppState::select_response_tab_at_col(
  self : AppState,
  col : Int32,
) -> Bool {
  let layout = match self.last_layout {
    Some(layout) => layout
    None => return false
  }
  let target_pane = if layout.single_column {
    PaneId::List
  } else {
    PaneId::Response
  }
  let pane = match layout.pane(target_pane) {
    Some(pane) => pane
    None => return false
  }
  let col0 = col - 1
  if col0 < pane.inner_left() || col0 > pane.inner_right() {
    return false
  }
  let col_in_pane = col0 - pane.inner_left()
  let entries = response_tab_labels(self.response, self.response_view)
  let labels = entries.map(fn(t) { t.1 })
  let strip = tab_strip(labels, pane.inner_width(), self.response_tab_hscroll)
  match strip.hit_at(col_in_pane) {
    TabStripHit::Tab(i) => {
      let view = entries[i].0
      let shown = self.response_view == Some(view)
      self.response_view = if shown { None } else { Some(view) }
      self.clear_response_folds()
      self.response_cursor = 0
      self.response_scroll.to_top()
      true
    }
    TabStripHit::LeftArrow => {
      self.response_tab_hscroll = strip.step(-1)
      true
    }
    TabStripHit::RightArrow => {
      self.response_tab_hscroll = strip.step(1)
      true
    }
    TabStripHit::None => false
  }
}

///|
/// 坐标落在哪块面板的哪一行：返回 `(面板 id, 面板内容区内的相对行)`。
///
/// 只认**内容区**（跳过边框与标题那圈）：点在边框上不算点中面板，
/// 免得「点框 → 相对行变成负数」一路传下去。窄屏退化没有详情栏时，
/// `layout.pane(Detail)` 是 `None`，落到左栏。
pub fn hit_test(layout : Layout, row : Int32, col : Int32) -> (PaneId, Int32)? {
  let (row, col) = (row - 1, col - 1)
  if row < 0 || col < 0 {
    return None
  }
  let panes : Array[PaneId] = [PaneId::List, PaneId::Request, PaneId::Response]
  for id in panes {
    match layout.pane(id) {
      Some(pane) => {
        if pane.rect.width() == 0 || pane.rect.height() == 0 {
          continue
        }
        let (left, right) = (pane.inner_left(), pane.inner_right())
        let (top, bottom) = (pane.inner_top(), pane.inner_bottom())
        if right < left || bottom < top {
          continue
        }
        if col < left || col > right {
          continue
        }
        if row < top || row > bottom {
          continue
        }
        return Some((id, row - top))
      }
      None => ()
    }
  }
  None
}

///|
/// ESC 拼帧的等待窗口（毫秒）。
let esc_timeout_ms : Int32 = 50

///|
/// 取终端尺寸；拿不到时退到 80x24。
pub fn window_size(tty : @tty.Tty) -> WindowSize {
  try tty.window_size() catch {
    _ => { cols: 80, rows: 24, }
  } noraise {
    size =>
      {
        cols: if size.cols < 1 {
          80
        } else {
          size.cols
        },
        rows: if size.rows < 1 {
          24
        } else {
          size.rows
        },
      }
  }
}

///|
/// 终端尺寸（本地类型，避免在渲染层依赖 `@tty`）。
#derive(Eq, Debug)
pub(all) struct WindowSize {
  cols : Int32
  rows : Int32
}

///|
/// 进 alt screen 之前探 `/dev/tty`：拿得到才进界面，拿不到就退化成一行错误提示、
/// 不切屏。返回 `None` 表示可用；`Some(原因)` 是给 stderr 的一句话。
///
/// 探测本身失败一律当「没有终端」：多降级一次是能看的提示，猜错一次是坏掉的终端。
pub async fn probe_terminal() -> String? {
  try @tty.Tty::open() catch {
    _ =>
      return Some(
        "tui skipped: cannot open /dev/tty (no controlling terminal; run it in a real terminal)",
      )
  } noraise {
    tty => tty.close()
  }
  None
}

///|
pub extend StartConfig with Eq::{equal, not_equal}

///|
pub extend StartConfig with @debug.Debug::{to_repr}

///|
pub extend WindowSize with Eq::{equal, not_equal}

///|
pub extend WindowSize with @debug.Debug::{to_repr}
