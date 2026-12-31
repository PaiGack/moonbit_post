// Derived from PaiGack/moonbit_dive tui/layout.mbt
// https://github.com/PaiGack/moonbit_dive/blob/main/tui/layout.mbt
// Apache-2.0 (见仓库根 LICENSE / NOTICE)

///|
/// L1 分栏布局引擎。
///
/// 一帧由若干**面板**（`Pane`）拼成：顶部命令带 / 主体左栏 `workspace` 与右栏
/// 上下两块（`request` + `response`）/ 底部状态行 / 帮助浮层。路径 A 里这一层
/// 只是「算几个数」，全屏形态要支撑三件它当时不需要的事：
///
/// - **边框**：全屏占的是 alternate screen，画一圈框才把「这是应用」和
///   「这是 shell 输出」分开；`Pane::inner_*` 把内容区从框里算出来
/// - **焦点**：多面板要能 `1` / `2` / `3` 直达与 `Tab` 轮转，每个面板得有自己的
///   可聚焦标记与标题
/// - **窄屏退化**：右栏挤不下就退成单栏（键盘用 `1` / `2` / `3` 切树 / 请求 /
///   响应三个视图），帮助浮层挤不下就只留一行提示
///
/// 这一层是纯计算，不碰终端。`render.mbt` 按结果画，`app.mbt` 用
/// `body_height()` 回填翻页步长。
#derive(Eq, Debug)
pub(all) enum PaneId {
  List
  /// 右栏上段：要发出去的请求内容
  Request
  /// 右栏下段：响应状态与结果
  Response
  /// 兼容旧称：指向 `Request`
  Detail
  Status
  Help
  /// 只有一行（或多行）提示的浮层，比如「放不下」/「没有数据」
  Popup
}

///|
/// 一块矩形区域（含边框）。`right` / `bottom` 是**闭区间**，
/// 与屏幕坐标一致，免得每处都写一次 `-1`。
#derive(Eq, Debug)
pub(all) struct Rect {
  left : Int32
  top : Int32
  right : Int32
  bottom : Int32
}

///|
pub fn Rect::width(self : Rect) -> Int32 {
  max(self.right - self.left + 1, 0)
}

///|
pub fn Rect::height(self : Rect) -> Int32 {
  max(self.bottom - self.top + 1, 0)
}

///|
/// 单个面板的定位。`bordered` 的面板内容区比外框各缩一列/一行。
#derive(Eq, Debug)
pub(all) struct Pane {
  id : PaneId
  rect : Rect
  /// 是否画边框
  bordered : Bool
  /// 边框里的标题（画在左上角），空串表示不写
  title : String
  /// 能否被 Tab 聚焦（状态行 / 帮助浮层不接焦点）
  focusable : Bool
}

///|
/// 内容区左边界：有框就跳掉左边框那一列。
pub fn Pane::inner_left(self : Pane) -> Int32 {
  if self.bordered {
    self.rect.left + 1
  } else {
    self.rect.left
  }
}

///|
pub fn Pane::inner_right(self : Pane) -> Int32 {
  if self.bordered {
    self.rect.right - 1
  } else {
    self.rect.right
  }
}

///|
pub fn Pane::inner_top(self : Pane) -> Int32 {
  if self.bordered {
    self.rect.top + 1
  } else {
    self.rect.top
  }
}

///|
pub fn Pane::inner_bottom(self : Pane) -> Int32 {
  if self.bordered {
    self.rect.bottom - 1
  } else {
    self.rect.bottom
  }
}

///|
/// 内容区宽度；框太窄（放不下两列边框）时退化成 1，不要把负数传下去。
pub fn Pane::inner_width(self : Pane) -> Int32 {
  max(self.inner_right() - self.inner_left() + 1, 1)
}

///|
/// 内容区高度；退化规则同 `inner_width`。
pub fn Pane::inner_height(self : Pane) -> Int32 {
  max(self.inner_bottom() - self.inner_top() + 1, 1)
}

///|
/// 单栏下激活的视图（`1` 树 / `2` 请求 / `3` 全屏响应）。
/// 双栏时三格同时可见，这个值只影响状态行提示与焦点语义。
#derive(Eq, Debug)
pub(all) enum SingleView {
  Tree
  Request
  Response
}

///|
/// 一帧的分栏结果。
///
/// `panes` 给边框与焦点查询，`Layout::compute` 是唯一入口。
#derive(Eq, Debug)
pub(all) struct Layout {
  /// 终端总列数 / 行数
  cols : Int32
  rows : Int32
  /// 标题行所在行（0 起，隐藏 Top Bar 时为 -1）
  header_row : Int32
  /// 主体第一行 / 最后一行（含）
  body_top : Int32
  body_bottom : Int32
  /// 左栏（请求树）列区间 [left_start, left_end]
  left_start : Int32
  left_end : Int32
  /// 右栏列区间 [right_start, right_end]；单栏时为 -1
  right_start : Int32
  right_end : Int32
  /// 状态行
  status_row : Int32
  /// 各面板（含边框与可聚焦标记）
  panes : Array[Pane]
  /// 帮助浮层是否展开
  help_visible : Bool
  /// 左栏外框；单栏时吃满宽度
  list_pane : Rect
  /// 右栏上段（请求）外框；单栏时为 0 宽
  request_pane : Rect
  /// 右栏下段（响应）外框；单栏时为 0 宽
  response_pane : Rect
  /// 旧称：与 `request_pane` 同值，保留给兼容代码
  detail_pane : Rect
  /// 帮助浮层外框；没展开时 0 高
  help_pane : Rect
  /// 是否退化成单栏（w < 57 或 4 <= h <= 13）
  single_column : Bool
  /// 双栏时请求区外框行数
  request_rows : Int32
  /// 极限保护模式（w < 20 或 h < 4）
  tiny_mode : Bool
  /// 是否隐藏 Top Bar（h <= 7）
  hide_header : Bool
  /// 左右栏间距（w >= 110 为 1，其余双栏为 0）
  gap : Int32
  /// Workspace 左栏是否已收起（右侧保留 1 列竖直 rail）
  workspace_collapsed : Bool
  /// 收起后左侧竖直 Workspace 条带的矩形（展开时 0 宽）
  workspace_rail : Rect
}

///|
/// 居中浮层统一尺寸钳位公式（§5）：
/// `overlay_width  = min(preferred_width,  max(20, terminal_width  - 4))`
/// `overlay_height = min(preferred_height, max(6,  terminal_height - 4))`
pub fn clamp_overlay_rect(
  cols : Int32,
  rows : Int32,
  preferred_width : Int32,
  preferred_height : Int32,
) -> Rect {
  let w = min(preferred_width, max(20, cols - 4))
  let h = min(preferred_height, max(6, rows - 4))
  let actual_w = min(w, max(cols, 1))
  let actual_h = min(h, max(rows, 1))
  let left = max((cols - actual_w) / 2, 0)
  let top = max((rows - actual_h) / 2, 0)
  {
    left,
    top,
    right: min(left + actual_w - 1, cols - 1),
    bottom: min(top + actual_h - 1, rows - 1),
  }
}

///|
/// 纯函数计算响应式布局（§6.3 宽度与高度连续降级）：
/// - `w >= 110`: gap=1, left=clamp(w/4, 28, 32), right=w-left-1
/// - `80 <= w <= 109`: gap=0, left=clamp(w-56, 24, 28), right=w-left
/// - `57 <= w <= 79`: gap=0, left=clamp(w-39, 18, 24), right=w-left
/// - `20 <= w < 57`: 单栏模式
/// - `w < 20 || h < 4`: 极限保护模式
pub fn calculate_layout(
  cols : Int32,
  rows : Int32,
  active_panel : Focus,
  editing : Bool,
  response_idle : Bool,
  with_border~ : Bool = true,
  help_visible~ : Bool = false,
  overlay_title~ : String = "Help",
  list_title~ : String = "Workspace",
  request_title~ : String = "Request",
  response_title~ : String = "Response",
  workspace_collapsed~ : Bool = false,
) -> Layout {
  Layout::compute(
    cols,
    rows,
    with_border~,
    help_visible~,
    overlay_title~,
    show_response=!response_idle,
    list_title~,
    editing~,
    focus=active_panel,
    request_title~,
    response_title~,
    workspace_collapsed~,
  )
}

///|
/// 算右栏上段（Request）与下段（Response）的外框行数，合计等于 `body_h`：
/// - `h >= 24`（`body_h >= 22`）：Idle 固定 Response=3；编辑态 Response=7；浏览态 Request=9
/// - `14 <= h <= 23`（`12 <= body_h <= 21`）：紧凑双栏，活动/编辑面板保底 5 行正文（7 外框行；编辑态 Request 至少 9 行），非活动面板最小 3 外框行；Idle 恒为 3
fn split_right_heights(
  body_h : Int32,
  editing : Bool,
  show_response : Bool,
  focus : Focus,
) -> (Int32, Int32) {
  if !show_response {
    let resp_h = min(3, body_h)
    let req_h = max(body_h - resp_h, 1)
    return (req_h, resp_h)
  }
  if body_h >= 22 {
    if editing {
      let resp_h : Int32 = 7
      return (body_h - resp_h, resp_h)
    } else {
      let req_h : Int32 = 9
      return (req_h, body_h - req_h)
    }
  }
  // 14 <= h <= 23（12 <= body_h <= 21）
  if editing {
    let resp_h = clamp(body_h - 9, 3, 7)
    return (max(body_h - resp_h, 1), resp_h)
  }
  match focus.canonical() {
    Response => {
      let req_h = clamp(body_h - 7, 3, 9)
      (req_h, max(body_h - req_h, 1))
    }
    _ => {
      let req_h = clamp(body_h - 3, 7, 9)
      (req_h, max(body_h - req_h, 1))
    }
  }
}

///|
/// 从终端尺寸算出分栏（三块独立闭合圆角框）。
pub fn Layout::compute(
  cols : Int32,
  rows : Int32,
  with_border~ : Bool = true,
  help_visible~ : Bool = false,
  overlay_title~ : String = "Help",
  request_rows_hint~ : Int32? = None,
  show_response~ : Bool = true,
  list_title~ : String = "Workspace",
  editing~ : Bool = false,
  focus~ : Focus = List,
  request_title~ : String = "Request",
  response_title~ : String = "Response",
  workspace_collapsed~ : Bool = false,
) -> Layout {
  ignore(request_rows_hint)
  let cols = max(cols, 1)
  let rows = max(rows, 1)
  let tiny_mode = cols < 20 || rows < 4
  let hide_header = rows <= 7
  let header_row = if hide_header { -1 } else { 0 }
  let status_row = max(rows - 1, 0)
  let body_top = if hide_header { 0 } else { min(1, rows - 1) }
  let body_bottom = if rows <= 1 { 0 } else { max(status_row - 1, body_top) }
  let body_h = max(body_bottom - body_top + 1, 1)
  let effective_border = with_border && !tiny_mode
  // 收起 Workspace 时左侧留 5 列带边框的竖直条带（`│ w │`），右栏吃满余宽；
  // 否则高度 4..=13 或宽度 < 57 退化成单栏
  let collapsed = workspace_collapsed && !tiny_mode
  let has_right = !tiny_mode && (collapsed || (cols >= 57 && rows >= 14))
  let gap : Int32 = if has_right && cols >= 110 { 1 } else { 0 }
  let left_w = if collapsed {
    5
  } else if !has_right {
    cols
  } else if cols >= 110 {
    clamp(cols / 4, 28, 32)
  } else if cols >= 80 {
    clamp(cols - 56, 24, 28)
  } else {
    clamp(cols - 39, 18, 24)
  }
  let left_end = left_w - 1
  let (right_start, right_end) = if has_right {
    (left_end + gap + 1, cols - 1)
  } else {
    (-1, -1)
  }
  let list_rect : Rect = {
    left: 0,
    top: body_top,
    right: left_end,
    bottom: body_bottom,
  }
  let rail_rect : Rect = if collapsed {
    list_rect
  } else {
    { left: 0, top: 0, right: -1, bottom: -1, }
  }
  let (request_height, _response_height) = if has_right {
    split_right_heights(body_h, editing, show_response, focus)
  } else {
    (0, 0)
  }
  let split = body_top + request_height - 1
  let (request_rect, response_rect) = if has_right {
    (
      { left: right_start, top: body_top, right: right_end, bottom: split, },
      {
        left: right_start,
        top: min(split + 1, body_bottom),
        right: right_end,
        bottom: body_bottom,
      },
    )
  } else {
    let empty : Rect = { left: 0, top: body_top, right: -1, bottom: body_top, }
    (empty, empty)
  }
  let help_pane : Rect = if help_visible &&
    !tiny_mode &&
    cols >= 20 &&
    rows >= 6 {
    clamp_overlay_rect(cols, rows, 70, 15)
  } else {
    { left: 0, top: 0, right: -1, bottom: -1, }
  }
  let panes : Array[Pane] = if collapsed {
    []
  } else {
    [
      {
        id: List,
        rect: list_rect,
        bordered: effective_border,
        title: list_title,
        focusable: true,
      },
    ]
  }
  if has_right {
    panes.push({
      id: Request,
      rect: request_rect,
      bordered: effective_border,
      title: request_title,
      focusable: true,
    })
    panes.push({
      id: Response,
      rect: response_rect,
      bordered: effective_border,
      title: response_title,
      focusable: true,
    })
  }
  panes.push({
    id: Status,
    rect: { left: 0, top: status_row, right: cols - 1, bottom: status_row, },
    bordered: false,
    title: "",
    focusable: false,
  })
  if help_pane.height() > 0 {
    panes.push({
      id: Help,
      rect: help_pane,
      bordered: effective_border,
      title: overlay_title,
      focusable: false,
    })
  }
  {
    cols,
    rows,
    header_row,
    body_top,
    body_bottom,
    left_start: 0,
    left_end,
    right_start,
    right_end,
    status_row,
    panes,
    help_visible: help_pane.height() > 0,
    list_pane: list_rect,
    request_pane: request_rect,
    response_pane: response_rect,
    detail_pane: request_rect,
    help_pane,
    single_column: !has_right,
    request_rows: request_height,
    tiny_mode,
    hide_header,
    gap,
    workspace_collapsed: collapsed,
    workspace_rail: rail_rect,
  }
}

///|
/// 按 id 取面板；找不到给 `None`（比如窄屏下的右栏）。
/// `Detail` 是 `Request` 的兼容别名。
pub fn Layout::pane(self : Layout, id : PaneId) -> Pane? {
  let wanted = match id {
    Detail => PaneId::Request
    other => other
  }
  for pane in self.panes {
    if pane.id == wanted {
      return Some(pane)
    }
  }
  None
}

///|
/// 左栏可用宽度（内容区，不含边框）。
pub fn Layout::left_width(self : Layout) -> Int32 {
  if self.workspace_collapsed {
    return 0
  }
  if self.list_pane.width() == 0 {
    return 1
  }
  match self.pane(List) {
    Some(pane) => pane.inner_width()
    None => 1
  }
}

///|
/// 右栏可用宽度（内容区，不含边框）；退化时为 0。
pub fn Layout::right_width(self : Layout) -> Int32 {
  if self.right_start < 0 {
    return 0
  }
  match self.pane(Request) {
    Some(pane) => pane.inner_width()
    None => 0
  }
}

///|
/// 主体可视行数（不含边框）。
pub fn Layout::body_height(self : Layout) -> Int32 {
  match self.pane(List) {
    Some(pane) => pane.inner_height()
    None => max(self.body_bottom - self.body_top + 1, 1)
  }
}

///|
/// 树内容区的首行 / 首列：渲染直接从这个坐标起笔。
pub fn Layout::list_inner_origin(self : Layout) -> (Int32, Int32) {
  match self.pane(List) {
    Some(pane) => (pane.inner_left(), pane.inner_top())
    None => (0, self.body_top)
  }
}

///|
/// 请求区内容区的首行 / 首列。
pub fn Layout::request_inner_origin(self : Layout) -> (Int32, Int32) {
  match self.pane(Request) {
    Some(pane) => (pane.inner_left(), pane.inner_top())
    None => (self.right_start, self.body_top)
  }
}

///|
/// 响应区内容区的首行 / 首列。
pub fn Layout::response_inner_origin(self : Layout) -> (Int32, Int32) {
  match self.pane(Response) {
    Some(pane) => (pane.inner_left(), pane.inner_top())
    None => (self.right_start, self.body_top)
  }
}

///|
/// 详情内容区的首行 / 首列（兼容旧称，指向请求区）。
pub fn Layout::detail_inner_origin(self : Layout) -> (Int32, Int32) {
  self.request_inner_origin()
}

///|
/// 帮助浮层内容区的首行 / 首列；没展开时给 `None`。
pub fn Layout::help_inner_origin(self : Layout) -> (Int32, Int32)? {
  if !self.help_visible {
    return None
  }
  match self.pane(Help) {
    Some(pane) => Some((pane.inner_left(), pane.inner_top()))
    None => None
  }
}

///|
/// 单栏下当前视图对应的面板 id（`1` 树 / `2` 请求 / `3` 响应）。
pub fn single_view_pane_id(view : SingleView) -> PaneId {
  match view {
    Tree => List
    Request => Request
    Response => Response
  }
}

///|
/// 单栏下视图对应的焦点。
pub fn single_view_focus(view : SingleView) -> Focus {
  match view {
    Tree => List
    Request => Request
    Response => Response
  }
}

///|
/// 焦点对应的单栏视图。
pub fn single_view_of_focus(focus : Focus) -> SingleView {
  match focus.canonical() {
    List => Tree
    Request | Detail => Request
    Response => Response
  }
}

///|
pub extend SingleView with Eq::{equal, not_equal}

///|
pub extend SingleView with @debug.Debug::{to_repr}

///|
pub extend PaneId with Eq::{equal, not_equal}

///|
pub extend Rect with Eq::{equal, not_equal}

///|
pub extend Pane with Eq::{equal, not_equal}

///|
pub extend Layout with Eq::{equal, not_equal}

///|
pub extend PaneId with @debug.Debug::{to_repr}

///|
pub extend Rect with @debug.Debug::{to_repr}

///|
pub extend Pane with @debug.Debug::{to_repr}

///|
pub extend Layout with @debug.Debug::{to_repr}
