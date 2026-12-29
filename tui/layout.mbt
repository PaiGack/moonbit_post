// Derived from PaiGack/moonbit_dive tui/layout.mbt
// https://github.com/PaiGack/dive/blob/main/tui/layout.mbt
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
  /// 标题行所在行（0 起）
  header_row : Int32
  /// 主体第一行 / 最后一行（含）
  body_top : Int32
  body_bottom : Int32
  /// 左栏（请求树）列区间 [left_start, left_end]
  left_start : Int32
  left_end : Int32
  /// 右栏列区间 [right_start, right_end]；右栏宽度不足时为 -1（退化单栏）
  right_start : Int32
  right_end : Int32
  /// 提示行（位于状态行上方；终端过矮时为 -1 表示隐藏）
  tip_row : Int32
  /// 状态行
  status_row : Int32
  /// 各面板（含边框与可聚焦标记）
  panes : Array[Pane]
  /// 帮助浮层是否展开；展开时它盖在主体上，主体按 `body_bottom` 收窄
  help_visible : Bool
  /// 主体区域的外框；窄屏退化时右边界收到左栏
  list_pane : Rect
  /// 右栏上段（请求）外框；退化时为 0 宽
  request_pane : Rect
  /// 右栏下段（响应）外框；退化时为 0 宽
  response_pane : Rect
  /// 旧称：与 `request_pane` 同值，保留给兼容代码
  detail_pane : Rect
  /// 帮助浮层外框；没展开时 0 高
  help_pane : Rect
  /// 是否退化成单栏（右栏放不下）
  single_column : Bool
  /// 双栏时请求区固定占几行（`── response ───` 的行号因此绝对不漂移）
  request_rows : Int32
}

///|
/// 右栏最小可用列宽：再窄就只剩树，右栏退化掉，别把两个字符格宽的面板挤成竖条。
let min_right_width : Int32 = 26

///|
/// 左栏在 80 列下的目标宽度：外层 22 列（内容 20 列），仅占 27%，
/// 把 57 列（71%）让给右侧主体 request / response。
let preferred_left_width : Int32 = 22

///|
/// 左栏宽度上限（120 列以上也不让树无限吃宽）。
let max_left_width : Int32 = 24

///|
/// 分隔两栏的竖线所在的列数（左栏右竖线与右栏之间留 1 列）。
let gap_width : Int32 = 1

///|
/// 80×24 下请求区固定 6 行，中间留 1 行空行，响应区拿剩下的 15 行（浏览态与编辑态一致）。
/// 主体高度不同时按这个比例伸缩，但保底请求 1 行、响应 4 行。
fn split_request_rows(body_height : Int32, hint~ : Int32? = None) -> Int32 {
  let gap = if body_height > 2 { 1 } else { 0 }
  let max_with_min_resp = max(body_height - 4 - gap, 1)
  if body_height <= 9 {
    return match hint {
      Some(desired) => clamp(desired, 1, max_with_min_resp)
      None => max_with_min_resp
    }
  }
  match hint {
    Some(desired) => {
      let max_rows = clamp(body_height / 2, 5, max_with_min_resp)
      clamp(desired, 1, max_rows)
    }
    None => clamp(body_height / 3 - 1, 5, max_with_min_resp)
  }
}

///|
/// 从终端尺寸算出分栏。
///
/// 行数不足 3 时（极端小窗）压缩成「只剩列表区」，不 crash：
/// 布局函数不许抛错，否则每帧都要处理错误路径，画面代码会被错误处理淹没。
///
/// `help_visible` 打开时，帮助浮层占主体下半部分（至多一半，最少 3 行），
/// 铺满宽度——比把主体挤窄更好读，也不会把详情面板压没。
/// `overlay_title` 是这块浮层的框标题（本仓只有帮助浮层一档，给 `keys`）。
pub fn Layout::compute(
  cols : Int32,
  rows : Int32,
  with_border~ : Bool = true,
  help_visible~ : Bool = false,
  overlay_title~ : String = "keys",
  request_rows_hint~ : Int32? = None,
  show_response~ : Bool = true,
) -> Layout {
  let cols = max(cols, 1)
  let rows = max(rows, 1)
  let header_row = 0
  let status_row = max(rows - 1, 0)
  let tip_row = if rows >= 6 { status_row - 1 } else { -1 }
  let body_top = min(1, rows - 1)
  let mut body_bottom = if tip_row >= 0 {
    max(tip_row - 1, body_top)
  } else {
    max(status_row - 1, body_top)
  }
  // 帮助浮层从主体里切一块出来（至多一半，至少 3 行）。
  // 主体 < 4 行时不给浮层：切完主体只剩一两行，读树都读不成，
  // 不如把整个主体让给树，帮助内容按状态行提示触达。
  let mut help_pane : Rect = { left: 0, top: 0, right: -1, bottom: -1, }
  let body_height_total = body_bottom - body_top + 1
  if help_visible && body_height_total >= 4 {
    let help_height = clamp(body_height_total / 2, 3, body_height_total - 1)
    let help_top = body_bottom - help_height + 1
    help_pane = {
      left: 0,
      top: help_top,
      right: cols - 1,
      bottom: body_bottom,
    }
    body_bottom = help_top - 1
  }
  // 左栏优先 22 列（内容 20 列），封顶 24，至少给右栏留下 min_right_width。
  // 窄到放不下两块就单栏：左栏占满，焦点用 1/2/3 切三视图。
  let has_right = cols >= min_right_width * 2 + gap_width && cols >= 40
  let left_end = if has_right {
    clamp(
      min(preferred_left_width, max_left_width) - 1,
      0,
      cols - min_right_width - gap_width - 1,
    )
  } else {
    cols - 1
  }
  let (right_start, right_end) = if has_right {
    (left_end + gap_width + 1, cols - 1)
  } else {
    (-1, -1)
  }
  let list_rect : Rect = {
    left: 0,
    top: body_top,
    right: left_end,
    bottom: body_bottom,
  }
  // 右栏上下分节：请求区与响应区之间固定留 1 行空行，避免折叠时标签行紧贴 `── response ───`。
  // 空工作区或请求未发送时隐藏响应区，让请求区占满右栏。
  let right_height = body_bottom - body_top + 1
  let request_height = if has_right {
    if show_response {
      split_request_rows(right_height, hint=request_rows_hint)
    } else {
      right_height
    }
  } else {
    0
  }
  let request_response_gap = if show_response && right_height > 2 {
    1
  } else {
    0
  }
  let split = body_top + request_height - 1
  let (request_rect, response_rect) = if has_right {
    (
      { left: right_start, top: body_top, right: right_end, bottom: split, },
      if show_response {
        {
          left: right_start,
          top: min(split + 1 + request_response_gap, body_bottom),
          right: right_end,
          bottom: body_bottom,
        }
      } else {
        { left: 0, top: body_top, right: -1, bottom: body_top, }
      },
    )
  } else {
    let empty : Rect = { left: 0, top: body_top, right: -1, bottom: body_top, }
    (empty, empty)
  }
  // 右栏不画双层方框：只画直角/横线分节（左栏画直角框），
  // 所以右栏面板的 bordered=false，内容区从 right_start 起、宽满 57 列。
  let panes : Array[Pane] = [
    {
      id: PaneId::List,
      rect: list_rect,
      bordered: with_border,
      title: "",
      focusable: true,
    },
  ]
  if has_right {
    panes.push({
      id: PaneId::Request,
      rect: request_rect,
      bordered: false,
      title: "",
      focusable: true,
    })
    if show_response {
      panes.push({
        id: PaneId::Response,
        rect: response_rect,
        bordered: false,
        title: "",
        focusable: true,
      })
    }
  }
  panes.push({
    id: PaneId::Status,
    rect: { left: 0, top: status_row, right: cols - 1, bottom: status_row, },
    // 状态行贴着屏幕底边，画框反而占掉唯一一行内容
    bordered: false,
    title: "",
    focusable: false,
  })
  if help_pane.height() > 0 {
    panes.push({
      id: PaneId::Help,
      rect: help_pane,
      bordered: with_border,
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
    tip_row,
    status_row,
    panes,
    // 浮层真的建出来了才算「展开」：放不下时按没展开处理，
    // 免得渲染层兴冲冲去画一块 0 高的框
    help_visible: help_pane.height() > 0,
    list_pane: list_rect,
    request_pane: request_rect,
    response_pane: response_rect,
    detail_pane: request_rect,
    help_pane,
    single_column: !has_right,
    request_rows: request_height,
  }
}

///|
/// 按 id 取面板；找不到给 `None`（比如窄屏下的右栏）。
/// `Detail` 是 `Request` 的兼容别名。
pub fn Layout::pane(self : Layout, id : PaneId) -> Pane? {
  let wanted = match id {
    PaneId::Detail => PaneId::Request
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
  if self.list_pane.width() == 0 {
    return 1
  }
  match self.pane(PaneId::List) {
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
  match self.pane(PaneId::Request) {
    Some(pane) => pane.inner_width()
    None => 0
  }
}

///|
/// 主体可视行数（不含边框）。
pub fn Layout::body_height(self : Layout) -> Int32 {
  match self.pane(PaneId::List) {
    Some(pane) => pane.inner_height()
    None => max(self.body_bottom - self.body_top + 1, 1)
  }
}

///|
/// 树内容区的首行 / 首列：渲染直接从这个坐标起笔。
pub fn Layout::list_inner_origin(self : Layout) -> (Int32, Int32) {
  match self.pane(PaneId::List) {
    Some(pane) => (pane.inner_left(), pane.inner_top())
    None => (0, self.body_top)
  }
}

///|
/// 请求区内容区的首行 / 首列。
pub fn Layout::request_inner_origin(self : Layout) -> (Int32, Int32) {
  match self.pane(PaneId::Request) {
    Some(pane) => (pane.inner_left(), pane.inner_top())
    None => (self.right_start, self.body_top)
  }
}

///|
/// 响应区内容区的首行 / 首列。
pub fn Layout::response_inner_origin(self : Layout) -> (Int32, Int32) {
  match self.pane(PaneId::Response) {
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
  match self.pane(PaneId::Help) {
    Some(pane) => Some((pane.inner_left(), pane.inner_top()))
    None => None
  }
}

///|
/// 单栏下当前视图对应的面板 id（`1` 树 / `2` 请求 / `3` 响应）。
pub fn single_view_pane_id(view : SingleView) -> PaneId {
  match view {
    Tree => PaneId::List
    Request => PaneId::Request
    Response => PaneId::Response
  }
}

///|
/// 单栏下视图对应的焦点。
pub fn single_view_focus(view : SingleView) -> Focus {
  match view {
    Tree => Focus::List
    Request => Focus::Request
    Response => Focus::Response
  }
}

///|
/// 焦点对应的单栏视图。
pub fn single_view_of_focus(focus : Focus) -> SingleView {
  match focus.canonical() {
    Focus::List => Tree
    Focus::Request | Focus::Detail => Request
    Focus::Response => Response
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
