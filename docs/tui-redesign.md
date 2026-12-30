# TUI 页面重设计方案

> 状态：**方案文档，不改代码**。
> 依据：当前 `tui/` 实现（含 #53 就地编辑、#54 面板焦点键）、`docs/keymap.md`、`docs/design.md` §4.4，
> 以及工作区正在进行的三面板 WIP（`tui/app.mbt`、`detail_view.mbt`、`focus.mbt`、`keys.mbt`、`layout.mbt`、`render.mbt`）。
> 本文取代旧稿 `docs/tui-ergonomics.md`：旧稿写于 #53 之前，其「模态居中编辑框」「`e` 编辑」「`i` 导入」等条目已与现状冲突。

## 0. 结论先行

**保留 80×24 的「命令带 + 左栏 `workspace` + 右侧主体的 request / response + 状态行」骨架**，把右侧改成**直角/横线分节的连续版面**：

1. **左栏 `workspace` 收窄到 22 列**（80 列下仅占 27%），右侧主体占 57 列（71%），页面主体是 request / response。
2. **右侧不用双层方框，改用制表符直角与横线**（`┌ ┬ │ └ ┴ ─`）：左栏 `workspace` 画直角框，右侧顶部 `── ... ──` 请求行、标签行 + `───` 横线，响应从 `── response ───` 起，底部 `└────┴` 收口。省下两层框的 4 行，把行高还给 URL / headers / body / 响应体。
3. **请求与响应共用一套 `[- 当前显示] [+ 未显示]` 标签语法**：`-` = 已显示、`+` = 未显示，点击其中一个即显示它、隐藏其它（单选展开，如点 `[- body]` → `[+ body]` 与 `[- headers (5)]`）；请求区是 `[- body] [+ headers (2)]`，响应区是 `[- body] [+ headers (5)] [+ raw]`。标签下方用一条横线把内容隔开，隐藏的内容不占行，响应分隔线仍在固定行。
4. **编辑态**：顶线显示 `── request · /<path> ──`，下一行 `method / url` 同行（整行完整 URL 输入 + 行编辑快捷键 + `Ctrl+P` 切换协议）；`headers` 是结构化 **k/v 编辑**（key、value 各自独立字段，不是一整段字符串）；`body` 是多行文本；`Esc` 保存退出、`Enter` 发送等 #53 口径不变。
5. **命令带与交互收口**：行 0 左为 `mpost v0.1.0` + `.mpost` 目录 + 激活 env 路径，右为编辑态才显示的 `[edit]`；`[SEND]` 固定在请求 URL 行（`[METHOD] URL`）末尾（**始终显示且可点击**，编辑态点击=保存并立刻发送）；非编辑模式 `Enter` 或 `Space` 都能发送，三焦点一致；状态行 80 列内完整可读、消息不抹提示；`1 / 2 / 3` 三格焦点、`Esc` 层级化、滚轮不抢焦点、删除确认默认 `cancel`；窄屏单栏 `3` 为全屏响应视图。

改动只调整「信息放在哪一格、哪颗键触发什么」，**不换底座、不引新依赖**：`Screen` 按格带样式、`Layout` 纯计算、`Pane`/`Focus`/`Viewport`、SGR 鼠标、alt-screen 增量重绘全部沿用。

---

## 1. 为什么重设计：现状问题清单

当前 80×24 实际画面（`tui/layout.mbt` + `tui/render.mbt` + `tui/detail_view.mbt`）：

```
行 0   mpost  moonbit_post demo                       200 OK  12ms  5 B
行 1   +--workspace-------------------------+--request-----------------------+
行 2   | > - auth                            | [POST] http://127.0.0.1:8080/auth/login
行 3   |     > login                         | - headers (2)
行 4   |   - users                           | Content-Type   application/json
       |                                     | Authorization  Bearer {{token}}
       |                                     | (空行)
       |                                     | - body
       |                                     | { "user": "a" }
       |                                     | (空行)
       |                                     | - response   [view: body] (r to switch)
       |                                     | 200 OK  12ms  5 B
       |                                     | (空行)
       |                                     | ...JSON 响应体...
行 22  +-------------------------------------+--------------------------------+
行 23  ↑↓ move enter send i edit a new d ...  |              [1/12]
```

按人体工程学判据逐项定位（代码位置可核对）：

| # | 问题 | 代码依据 | 违背的原则 |
|---|---|---|---|
| P1 | **状态行按键提示被截断**：列表焦点实测 97 列，80 列下减掉右侧 `[1/12]` 只剩 74 列，`o import / filter / ? keys` 被吞；且 `frame.status` 一有值就**整行替换**提示，学习期失去全部键位 | `render.mbt:draw_status_bar` | Fitts / Hick / 反馈可见性 |
| P2 | **标题行重复且错位**：左端 `mpost <collection>` 是启动后几乎不再看的静态信息；右端 `200 OK 12ms 5 B` 与右栏 `- response` 下一行逐字重复；反而「当前选中请求是哪条」没有常驻位置 | `render.mbt:draw_header` / `status_mark` | 视线流 |
| P3 | **右栏请求/响应混排，响应锚点漂移**：请求区行数随 description、headers 数、undefined vars、body 行数变化，`- response` 与 `[view: body]` 被推到第 10~N 行；`r` 提示埋在行里 | `detail_view.mbt:detail_lines_for` | 视线流 / 扫视成本 |
| P4 | **双光标双滚动，焦点语义含混**：树上用 `>`/`:`、详情也用 `>`；`Select` 点详情行直接把焦点切到详情，用户点一下想滚响应，结果 `↑↓` 变成移动详情光标、`Enter` 不再发送 | `app.mbt:select_detail_at_screen_row` | 可达性 / 可预期性 |
| P5 | **`Enter` 与 `←→` 语义随焦点漂移**：`Enter` 在树上是发送、在详情上无反应；详情焦点下 `←→` 折 JSON、树上折文件夹，相邻两栏行为不同却无强「谁在听」提示 | `keys.mbt:apply_action` | 一致性 |
| P6 | **响应不持久 / 三态不清晰**：换选中行时 `response = Idle`；`Sending` 与 `Failed` 没有独立可见区，失败原因混在响应段里且没有重试出口 | `app.mbt:refresh_details` / `replace_collection` | 反馈可见性 |
| P7 | **危险键与高频键邻接**：`a` 新建、`d` 删除、`i` 编辑、`o` 导入、`v` 变量同处左手指区；`d` 一次按键进入等待 `y` 的模态，确认框铺满主体且无默认高亮 | `docs/keymap.md`、`overlay.mbt:popup_pane` | 容错 / 命中面积 |
| P8 | **模态浮层一律铺满主体**：删除确认、导入选择器、env 编辑器占同样大的矩形；删除确认画的是「y confirm / any other key cancel」，`y` 与 `cancel` 无视觉权重差 | `overlay.mbt:popup_pane` | 决策负荷 |
| P9 | **帮助浮层是 9 行等宽键位表**：与状态行信息重复、占主体下半屏，读起来像日志；内容还停留在 #53 之前（`i edit`、`o` 未列入） | `render.mbt:draw_help` | 决策负荷 |
| P10 | **窄屏退化无导航提示**：< 57 列右栏消失，按 `2` 只在状态行红字报一句「太窄」，没有「单栏下怎么看响应」的替代路径 | `layout.mbt:Layout::compute` | 可达性 |
| P11 | **编辑表单是 6 个字段纵向顺序排布**，headers 作为一整段 `key: value` 字符串编辑，且 `headers` 多行时直接把 body 推出视口 | `editor.mbt:edit_field_order`、`editor_view.mbt:editor_lines` | 视线流 / 动作数 / 命中面积 |
| P12 | **左栏占 40 列、右栏只占 39 列**：请求树只需辨认与定位，却分走一半屏幕；主体 request / response 被挤窄，URL 与 JSON 频繁截断 | `layout.mbt:Layout::compute` | 视线流 / 主体权重 |

补充两条终端物理约束：**字符格命中面积小**（约 8×16px，无按钮边界，字母热键误触代价高）；**80×24 是硬约束**（任何设计先在此尺寸成立，再向大窗/窄屏扩展）。

---

## 2. 目标（可验收）

- **G1 视线动线固定**：左栏选请求 → 右侧看/编请求 → `── response ───` 之下看响应，单向流动；响应状态、耗时、大小在同一视线带一次读完。
- **G2 一屏一主任务**：列表焦点给「找与发」、请求焦点给「读与编辑请求」、响应焦点给「读与折」；状态行在 80 列内**完整可读**，不出现 `...` 截断键位提示。
- **G3 高频动作一步可达**：发送、切面板、切请求内容标签、切响应内容标签、过滤、帮助均有单点热键或单点单击，键位不随焦点改变含义。
- **G4 反馈常在固定位置**：发送中 / 成功 / 失败、临时消息、当前位置、当前焦点都在固定行/固定角，余光可捕获；消息出现时不抹掉基础键位提示。
- **G5 容错**：破坏性动作需确认且 `cancel` 是默认高亮；`Esc` 永远只退一层，绝不直接退出程序；窄屏与小窗有明确可操作的降级。

---

## 3. 信息架构与页面规格

### 3.1 目标画面（80×24）

**浏览态**（`workspace` 22 列，直角框 `┌ ┬ │ └ ┴` 贯穿全高；右侧 57 列，请求与响应都使用 `[- 已显示] [+ 未显示]` 标签，点击切换并显示其下方内容）：

```
行 0   mpost v0.1.0  │  workspace: ~/repo/.mpost  │  env: dev
行 1   ┌─ workspace ────────┬ ── request · /auth/login ─────────────────────────────────
行 2   │ > - auth           │  [POST] http://127.0.0.1:8080/auth/login     [SEND]
行 3   │     > login        │  [- body]  [+ headers (2)]
行 4   │   - users          │ ─────────────────────────────────────────────────────────
行 5   │     > list         │  { "user": "a" }
行 6   │                    │
行 7   │                    │ ── response ─────────────────────────────────────────────
行 8   │                    │  ● 200 OK 12ms 5 B
行 9   │                    │  [- body]  [+ headers (5)]  [+ raw]
行 10  │                    │ ─────────────────────────────────────────────────────────
行 11  │                    │  {
行 12  │                    │    "token": "abc"
行 13  │                    │  }
...
行 22  └────────────────────┴ ─────────────────────────────────────────────────────────
行 23  ↵/space send  / find  i edit  a new  ? keys        [1/12]  [POST]
```

点击响应区的 `[+ headers (5)]` 后，该标签变 `[- headers (5)]`，其余变 `+`，内容跟随切换：

```
行 7   │                    │ ── response ─────────────────────────────────────────────
行 8   │                    │  ● 200 OK 12ms 5 B
行 9   │                    │  [+ body]  [- headers (5)]  [+ raw]
行 10  │                    │ ─────────────────────────────────────────────────────────
行 11  │                    │  Content-Type   application/json
```

**编辑态（`i`）**：行 0 右侧出现小写 `[edit]`（非编辑态不显示），请求 URL 行末尾 `[SEND]` 始终显示且可点击；顶线保持 `── request · /auth/login ──`，下一行变为 `[GET] > https://...`，标签语义不变；`headers` 显示时是结构化 k/v 表，`── response ───` 之下响应独立维持自己的标签选择：

```
行 0   mpost v0.1.0  │  workspace: ~/repo/.mpost  │  env: dev [edit]
行 1   ┌─ workspace ────────┬ ── request · /auth/login ─────────────────────────────────
行 2   │ > - auth           │  [GET] > https://api.example.com/auth/login  [SEND]
行 3   │     > login        │  [+ body]  [- headers (2)]
行 4   │   - users          │ ─────────────────────────────────────────────────────────
行 5   │     > list         │  > Content-Type : application/json
行 6   │                    │    Authorization: Bearer {{token}}
行 7   │                    │ ── response ─────────────────────────────────────────────
行 8   │                    │  ● 200 OK 12ms 5 B
行 9   │                    │  [- body]  [+ headers (5)]  [+ raw]
行 10  │                    │ ─────────────────────────────────────────────────────────
行 11  │                    │  {
...
行 22  └────────────────────┴ ─────────────────────────────────────────────────────────
行 23  ↵/space send  / find  i edit  a new  ? keys        [1/12]  [POST]
```

> **语法约定**：边框用制表符直角与横线（`┌ ┬ │ └ ┴ ─`），左栏右竖线 `│` 贯穿全高，不再用 `+`/`-` 拼角；`-` = 已显示、`+` = 未显示，请求区与响应区共用，点击其中一项即显示它、隐藏同组其它项（单选展开），标签下方横线分隔标签与内容。`── response ───` 是请求与响应的固定分隔线，位置由 `Layout` 固定，不随任一区的标签选择漂移。

### 3.2 区域职责与时间常数

| 区域 | 职责 | 信息寿命 |
|---|---|---|
| **命令带（行 0）** | 左：`mpost v0.1.0  │  workspace: <.mpost 目录>  │  env: <激活 env 名称>`（彩色标签 + `│` 分段，workspace 走 auto/cwd/home/abs 路径显示）；右：仅编辑态显示 `[edit]` | 固定 / 随模式变 |
| **请求 URL 行末尾** | `[SEND]` 始终显示且可点击（编辑态点击=保存并发送） | 固定 |
| **左栏 `workspace`（PaneId::List）** | 定位请求：树形层级、方法徽标、过滤 | 跟随 collection；光标常驻 |
| **右侧上段 `request`（PaneId::Request）** | 要发出去的内容：请求行 + `[- body] [+ headers (n)]` 标签行 + 横线 + 当前标签内容；编辑态就地成表单 | 随选中项 / 当前标签变；可就地编辑（`i`） |
| **右侧下段 `response`（PaneId::Response）** | `── response ───` 分隔线之下的结果：状态行、`[- body] [+ headers (n)] [+ raw]` 标签行、横线、当前标签内容 | 随响应变；与请求绑定，切回时恢复最近一次响应 |
| **状态行（行 23）** | 当前焦点下的 4~5 个高频动作 + 临时消息 + 位置计数 | 动作级 |

关键改动是**右栏在 `Layout` 里从单块 `Detail` 变成上下两块可独立滚动的面板 `Request` 与 `Response`**，但视觉上用直角/横线分节替代双层方框：左栏 `workspace` 保留直角框（`┌ ┬ │ └ ┴`），右侧用 `──` 横线与 `── response ───` 分节；请求与响应各有一行 `[- 当前显示] [+ 未显示]` 标签，标签下横线分隔内容。这样既保留「响应锚点不漂移」的布局性质，又省下边框行、把宽度与行高让给主体内容。

### 3.3 命令带（行 0）

- 左：用 `│` 分段的彩色三段 —— `mpost v0.1.0`、`workspace: <.mpost 目录>`（青色标签）、`env: <激活 env 名称>`（蓝色标签，未激活整段暗色 `(none)`）；`workspace` 默认 `auto` 在 cwd 相对 / `~/` 相对 / 绝对路径中取最短，`env` 只显示激活名；路径过长时在保住标签前提下保留尾部，一次性文件入口只显示版本号；`P` 打开路径浮层查看完整绝对路径并切换显示模式（`auto` / `cwd` / `home` / `abs`）。
- 右：编辑态显示 `[edit]`（modified 黄加粗），非编辑态**不显示**；`Esc` 保存退出后 `[edit]` 消失。
- `[SEND]`：移到右侧 `request` 面板的 URL 行（`[METHOD] URL`）末尾，**始终显示且始终可点击**（非编辑态高亮/加粗；编辑态里点击即「保存并立刻发送」，等同 `Ctrl+Enter`）；键盘 `Enter` / `Space` 在非编辑态触发发送。
- 请求路径（`/<path>`）在顶线左侧，行 0 不再重复工作区名。
- 响应状态（`● 200 OK 12ms 5 B` 等）已移到 `── response ───` 下的响应状态行，命令带不再重复。
- 空间不足时路径保留尾部；请求 URL 行右侧始终预留 `[SEND]` 的位置。

### 3.4 左栏 `workspace`（PaneId::List）

- 宽度：80 列下固定 **22 列**（内容区 20 列，仅占 27%），把 57 列（71%）让给右侧主体 `request`/`response`；大窗下封顶 24 列，保证右栏至少 `min_right_width = 26` 列。
- **单一工作区 = 唯一根**：框标题显示当前工作区名，树里不画「工作区」根节点，也不给导入源套源文件名节点；原生请求与各导入源的内容合并到同一棵树，同名文件夹递归合并、请求按原生优先 + 导入顺序追加。
- 行格式保持 `> [fold] <缩进><名称>   <METHOD>`，METHOD 改为**定宽右对齐徽标**（统一 4 列），眼睛扫竖列即可辨方法；放不下长名称时保留尾部（完整名称在命令带/右侧 URL 可见）。
- 文件夹行加粗、方法徽标 dim；光标行本帧不改文字色，只用 `>`（焦点在树）/ `:`（焦点不在树），避免「颜色既表示文件夹又表示光标」的冲突。
- 过滤态顶部预留 1 行过滤条（仅当 `query` 非空时出现）：`/ filter: keyword   3 matches`，让过滤不是「状态行里一行小字」而是可见的上下文。
- 空工作区（列表为零行）时左栏给一句 dim 提示 `a new · o import`；有过滤但零命中时给 `(no match)`。右栏 `request` 面板同步画占位模板（见 §3.5）。

### 3.5 右侧上段 `request`（PaneId::Request）与请求编辑表单

**请求标题行（行 0）与请求行（行 1）**：

- 顶线（行 0）：`── request · /<路径> ──`（请求在工作区树里的路径，带前导 `/`，如 `/auth/login`；横线铺满右缘，与 `── response ───` 对称）。
- 浏览态（行 1）：`[POST] http://127.0.0.1:8080/auth/login`，方法徽标加粗，超宽时**保留尾部**（接上已有的 `truncate_keep_tail`），因为路径尾部比 scheme/host 更有辨识度；未定义变量告警用 `style_warn` 标出。
- **一条请求都没有时不留白**（issue #74）：`request` 面板照样画 3 行模板 —— 行 0 `── request ──`、行 1 dim 的 `(no request yet)`、行 2 `a new request  ·  o import file`（`a` / `o` 用 `style_key` 着色）；过滤零命中时后两行换成 `(no match)` + `esc clear filter`。占位三行全是固定行，不参与滚动与光标，`response` 位置不漂移。
- 编辑态（行 1）：同一行变成 `[POST] > http://127.0.0.1:8080/auth/login_`，**方法与完整 URL 都在这一行**（取消独立 `protocol` 下拉，改用整行完整 URL 以兼容 `{{var}}` 与后续 cURL 导入）；`method` 是下拉选择框（点击或按 `Space` / `Enter` / `↓` 展开菜单，`←→` 快速轮转），`url` 是文本输入（支持围绕光标水平滚动、`‹` / `›` 溢出提示、鼠标点击定位光标、`Ctrl+A/E/U/K/W` 行编辑及 `Ctrl+P` 切换 `https://` ↔ `http://`），两者由 `Tab` / `Alt+←→` 在行内左右换焦点（见 §4.2）。`name` 字段移出主表单，沿用树上的名称（#74 部分回退：标题行 `── request · <workspace>/<name> ──` 聚焦时就地变输入框，`Tab` / `↑` / 单击标题行可达，不新增行）。

**`[- params (2)]  [- body (raw)]  [- auth (bearer)]  [- headers (2+6)]` 标签行（行 2，浏览态与编辑态同位置、同视觉）**：

- 与响应区共用同一套标签语法：`-` = 已显示、`+` = 未显示；`headers` 带条目数 `(2)` / `(2+6)`，`params` 带启用条数 `(n)`。
- **类型挂在标签上**（#62）：`body` 为 `[± body (none)]` / `[± body (raw)]` / `[± body (urlencoded)]` / `[± body (formdata)]` / `[± body (file)]`（空 raw 为 `(empty)`），`auth` 为 `[± auth]` / `[± auth (bearer)]` / `[± auth (basic)]` / `[± auth (apikey)]`，一眼看出当前类型；`raw` 的语言仍由展开后首行的只读徽标 `[json]` / `[xml]` 给出。标签行放不下就横向滚动，不做降级。
- **组内单选展开**：点击其中一个即显示它、隐藏同组其它项；如 `[- body] [+ headers (2)]` 点 `[+ headers (2)]` 后变成 `[+ body] [- headers (2)]`。未显示的内容不占行，内容区保留，切回时恢复。
- **放不下就水平滚动，不做降级**（#62）：标签文字一个字符都不砍、标签间距恒为 2 列；整条宽于面板时两端出现 `‹` / `›`（可点击、也可横向滚轮滚一档），当前展开的标签自动整条揭示。渲染与点击命中同源 `tab_strip.mbt` 的 `TabStrip`；响应区标签行同一套算法。
- 标签行下方是一条横线 `────────`，把标签与内容视觉隔开；响应分隔线 `── response ───` 位于固定行，不受标签选择影响。

**当前显示的内容（浏览态）**：

- `headers`：两列对齐沿用 `table_lines`（key 上限 24 列），值里 `{{var}}` 标红；超过 `max_header_rows = 4` 行时只显示前 4 行 + `… +N more`，避免把请求区撑满。
- `body`：正文（`raw` 首行是只读语言徽标 `[json]` / `[xml]`；空 body 压成一行 `- body (empty)`）；description 降为 dim 单行放 URL 下或并入 body 顶部，不抢 headers 位置。
- 区块之间不再用空行；当前模式由命令带 `[edit]` 与请求 URL 行末尾 `[SEND]` 表达，标签行只保留标签本身（不含当前展开的额外说明）。

**编辑态（`i`）**——本面板就地切到 `editor_lines`，响应区仍在下段正常显示：

1. **headers 是结构化 k/v 编辑，不是字符串编辑**：
   - 每条 header 拆成**独立的 `key` 与 `value` 两个字段**（各用 `TextBuffer`），以定宽 key 列 + `:` + value 列对齐呈现；行格式 `> Content-Type : application/json` / `  Authorization: Bearer {{token}}`。
   - 不把 `key: value` 当作一整段自由文本解析或手改；`↑↓` 选 header 行、`Tab` / `←→` 在该行的 key 与 value 两格间移动、`Enter` 新增一条空 header；**删除当前 header 行用 `Ctrl+D`**（`Backspace` 退格、`d` 是普通字符，可在 key/value 里输入 `Authorization` / `id`，绝不误删）。
   - key 与 value 各自独立的编辑缓冲，切换标签或切到 body 再回来都不丢内容；`{{var}}` 留在 value 里并在渲染时标红。
   - 空表显示一行 `add header` 作为点击入口（`+` 只表示标签未显示，不用于新增动作）。
2. **`body` 编辑**：多行文本字段（`TextBuffer`），`Enter` 换行、`Space` 插入空格；与 headers 的 k/v 表各自独立，互不影响。
3. **标签行与响应区的分割**：请求标签行与横线界定「请求编辑区」，底部 `── response ───` 界定「响应区」，两者之间由 `Layout` 固定分隔行，不靠空行硬隔。
4. `Esc` 保存退出回到 URL 行的 `[SEND]`、`Ctrl+Enter` 保存并发送、`Ctrl+S` 同 `Esc`（#53 口径不变）；状态行提示同步改为编辑态专属键位（见 §3.7）。

### 3.6 右侧下段 `response`（PaneId::Response）

- **第 0 行是固定分隔线** `── response ───`：请求编辑区与响应区的唯一边界，位置由 `Layout` 固定；Idle / Sending / Failed 与已收到响应的状态行都从它下一行起算。
- **第 1 行是响应状态行**：`● 200 OK 12ms 5 B`（状态圆点按 2xx 绿 / 3xx 黄 / 4xx·5xx 红；耗时与大小定宽成两栏，便于纵向对比）；不加 `[Enter] send` 之类键位提示。
- **第 2 行是响应标签行**，与请求区同一语法：`[- body]  [+ headers (5)]  [+ raw]`，`-` = 已显示、`+` = 未显示，组内单选展开；点击其中一个即显示它、隐藏其它，`r` 键按 `body → headers → raw` 轮转，与点击等价。
- **第 3 行是横线** `────────`，分隔标签行与响应内容；响应内容独立 `Viewport` + 独立 `response_cursor`，右下角溢出提示 `[行/总行]`。
- **状态行不重复键位提示**：不加 `[Enter] send` / `[Enter] retry`，也不写「(r to switch)」——发送方式由请求 URL 行末尾 `[SEND]` 与底部状态行表达，响应区只呈现结果本身。
- 三态常驻且各有可读文案：
  - `Idle` → `● idle` / `(no selection)`，不空白；
  - `Sending` → `◌ sending...`；
  - `Failed(msg)` → `✗ failed: msg`，失败不再被埋进响应体。
- JSON 折叠标记与语法着色沿用 `detail_view.mbt`。
- **响应与请求绑定**：`responses : Map[String, ResponseState]` 按 `cursor_path_from_visible()` 缓存每条请求最近一次结果；切换选中项时 `sync_response()` 恢复缓存，没有则 `Idle`，绝不把 A 的响应错配到 B；命令带始终与当前选中请求同步。一次性入口无 id 时退化为按 path 缓存。

### 3.7 状态行（行 23）

80 列内**必须完整可读**，按「焦点给动作、全局给位置」：

```
列表焦点：  ↵/space send  / find  i edit  a new  ? keys         [1/12]  [POST]
请求焦点：  ↑↓ move  i edit  ↵/space send  1 tree  3 resp       [3/24]  [POST]
响应焦点：  ↑↓ move  ←→ fold  r view  ↵/space send  1 tree      [4/48]  [200]
临时消息：  ✓ saved  ·  ↵/space send  / find  ? keys             [1/12]  [POST]
编辑态：    tab move  esc save  ctrl+enter send  ⌃h/⌃b tab
```

规则：
- 按键提示从 11 组砍到 **5~6 组**，按当前焦点动态切换；其余键进 `?` 帮助。80 列下按上表实测总宽 ≤ 60 列，留足右侧计数与 2 列空隙。
- 临时消息**占前缀、替换 1~2 组低优先提示**，不再整行抹掉全部键位（修 `draw_status_bar` 的「消息整行替换」）；错误用 `style_removed`，成功用 `style_added`，显示至下一次动作。
- 位置计数 `[1/12]` 与当前 METHOD / 状态码固定右对齐；窄到放不下时先丢 METHOD、再丢位置计数，提示组按优先级从左往右保留。

### 3.8 帮助浮层

- 从 9 行等宽键位表改成**分组两列**（请求树 / 请求区 / 响应区 / 工作区 / 全局 / 鼠标），与 #53 后的真实键位同步（`i` 编辑、`o` 导入、`1/2/3` 焦点、`z`/`Z` 全折全展、`-`/`+` 标签单选展开）。
- 顶部一行「`Esc` 关闭（不退出）」，读起来像操作指南而不是日志；高度不足 6 行时降成状态行 `[?] keys` 短提示。

### 3.9 模态浮层与删除确认

- 导入选择器（`o`）、env 编辑器（`v`）沿用铺满主体的浮层（内容简单，不必大改）；若后续要改居中定宽，属独立小步。
- **删除确认（`d`）改为小型居中确认框**（宽 `min(48, cols-4)`、高 5）：
  ```
  +-- delete request ----------------------+
  | delete "login" from the workspace?     |
  | > [cancel]   y delete                  |
  +----------------------------------------+
  ```
  默认高亮 `cancel`（`Enter` / `Esc` / 任意非 `y` 键取消），只有明确按 `y` 才删除；`d` 保留不动（兼容肌肉记忆，也不与 `Ctrl+D` 等终端快捷键冲突），但消除「误触 `d` → 再误触 `y`」的双击陷阱。

### 3.10 尺寸降级矩阵

| 终端尺寸 | 布局 | 操作出口 |
|---|---|---|
| ≥ 100×28 | 左 24 列封顶 + 右侧横线分节（主体） + 命令带 + 状态行 | 全功能 |
| 80×24（主目标） | 左 22 列（27%）+ 右侧 57 列（71%），`── response ───` 固定分隔行 | 全功能，状态行 5~6 组提示不截断；请求/响应各自单选展开 `body` / `headers` / `raw` |
| 57~79 列 | 左 22 列 + 右侧横线分节（请求区 headers 折叠到 2 行） | 全功能，URL 保留尾部 |
| < 57 列（单栏，右栏退化） | 左栏占满；**`1` / `2` / `3` 切「树 / 请求 / 响应」三视图**，其中 `3` 是**全屏响应视图**（响应独占主体区，复用同一套 `response_lines_for` 与 `response_cursor`）；状态行明确显示 `1 tree  2 req  3 resp` | 按 `2` 进请求视图、`3` 进全屏响应视图，不再只是「右栏隐藏」红字；`Esc` 从 `3` 回树 |
| < 20×4 | 不进 `o` / `v` / `d` 模态态（沿用 `popup_fits`）；编辑态依赖右栏，右栏消失时直接提交退出（#53 已实现） | 不崩、不吞键 |

---

## 4. 键位与鼠标

### 4.1 设计原则

1. **焦点语义稳定**：`1` 请求树、`2` 请求区、`3` 响应区；`Tab / Shift+Tab` 按这三格轮转（**编辑态下 `Tab` 让给请求编辑内部的标签行、请求行与 k/v 字段切换**，焦点由 `Esc` 保存退出后回到请求区）。焦点只决定「`↑↓` 给谁」，不改变 `Enter` / `r` / `i` 等动作的含义。
2. **`Enter` 与 `Space` 在非编辑态都发送**（发送对象始终是「当前选中的请求」），三焦点一致，不再出现「在详情按 Enter 没反应」。内容标签的切换走鼠标点击或 `r` 键；标签行不抢占 `Space`，浏览态 `Space` 一律发送，符合「在可发送状态下按回车或空格」的直觉。
3. **`Esc` 永远只退一层**：关闭确认 / 浮层 / 过滤 / 编辑态（编辑态里 `Esc` 是保存退出）/ 单栏全屏响应视图回树；栈空才退出程序。`q` / `Ctrl+C` 直接退出；帮助浮层开着时按 `q` 也只关浮层，防误退。
4. **破坏性动作加摩擦、不改键位**：`d` 保留，但必须经小确认框且默认高亮 `cancel`，只有明确按 `y` 才删。
5. **#53 就地编辑口径不变**：`i` 进编辑模式、`Esc` 保存退出、`Ctrl+Enter` 保存并立刻发送、`Ctrl+S` 同 `Esc`；导入为 `o`。

### 4.2 键位表（新 / 变化处加粗）

**浏览态**（非编辑、非模态）：

| 键 | 动作 | 变化 |
|---|---|---|
| `↑↓ j k` | 移动当前聚焦面板的光标（树 / 请求 / 响应） | 请求区也可逐行读 |
| `←→ h l` | 树上折/展文件夹；响应区折/展 JSON 节点；请求区不动 | 语义由面板定义，不再跨栏误折 |
| `Space` | **发送当前选中请求**（与 `Enter` 等价，三焦点一致） | **`Space` 改为发送** |
| `z` / `Z` | 全折 / 全展（避开 Windows IME 对 `Ctrl+Space` 的截获，`Ctrl+Space` 保留为备选） | 全折全展备用键 |
| `pgup/pgdn`、`g/G` | 翻页、到顶到底 | 沿用 |
| `1` / `2` / `3` | 焦点直达请求树 / 请求区 / 响应区；单栏下为「树 / 请求 / 全屏响应」三视图 | **新增 `3`**；`2` 由「右栏整体」收窄为「请求区」 |
| `Tab / Shift+Tab` | 三面板正向 / 反向轮转 | 从 2 格扩到 3 格 |
| `Enter` | **发送当前选中请求**（三焦点一致） | **三焦点一致** |
| `i` | 进编辑模式（就地表单，顶线 `── request · /<path> ──`，请求行 `[METHOD] > <url>` 同行 + `[- body] [+ headers]` 标签 + headers 结构化 k/v 编辑） | #53 沿用，布局重排 |
| `a` | 新建请求（进编辑模式） | 沿用 |
| `d` | 删除请求 → 小确认框（默认 cancel） | 确认框升级 |
| `o` | 导入文件（collection / OpenAPI） | 沿用 |
| `v` | 编辑环境变量 | 沿用 |
| `r` | 切响应视图 `body / headers / raw` | 全局生效 |
| `/` | 过滤请求（`Enter` 保留、`Esc` 清空） | 加左栏过滤条 |
| `?` | 帮助浮层（`Esc` / `q` 关闭） | 内容分组 |
| `q` / `Ctrl+C` / `Esc` | 退出（有浮层/模态时只退最内层） | **`Esc` 层级化** |

**编辑态（`i` / `a`）**——`Tab` 不用于切面板，专用于请求编辑内部：

| 键 | 动作 |
|---|---|
| `Tab` / `Shift+Tab` | 在标签行 `[- body] [+ headers (n)]`、请求行 `method → url`、当前 header 的 `key → value` 之间左右移动焦点；焦点在 header k/v 表内时只在 `key ↔ value` 与上下行间移动，不线性穿过整张表 |
| `Alt+←` / `Alt+→` | 等价 `Shift+Tab` / `Tab`（tty 解码器支持 `KeyModifiers::alt()`，见 `decoder.mbt:148`），手不离行内即可左右换格 |
| `←→` | 下拉里轮转 method 候选；文本字段（URL / header 的 key 或 value / body）里移动光标 |
| `Space` | 下拉里轮转下一个候选；文本字段（header k-v / body）里插入空格（`url` 字段忽略空格） |
| `Ctrl+A` / `Ctrl+E` | 文本字段光标跳到行首 / 行尾 |
| `Ctrl+U` / `Ctrl+K` | 文本字段删除光标前 / 光标及之后的内容 |
| `Ctrl+W` | 文本字段向前删除一个词 / URL 路径段（按 `/ ? & = : . - _` 分隔） |
| `Ctrl+P` | `url` 字段快速切换协议前缀（`https://` ↔ `http://`，无协议前缀时补 `https://`） |
| `Enter` | 标签行聚焦时切换当前标签（单选展开）；请求行聚焦时移到标签行；headers k/v 表中新增一条空 header；body 里换行 |
| `↑↓` | 在标签行 / 请求行 / header 行之间上下移动；body 里上下移动光标行 |
| `Ctrl+D` | 删除当前 header 行（空行不落盘）；`d` 和 `Backspace` 在文本字段里都是普通输入/退格 |
| `Esc` / `Ctrl+S` | **保存并退出**编辑模式（明确 `esc save & exit`，不是放弃修改；#53） |
| `Ctrl+Enter` | 保存并立刻发送（#53） |
| `Ctrl+B` / `Ctrl+H` | 直接切到 `body` / `headers` 标签，免去 `Tab` 线性移动 |

### 4.3 鼠标

| 操作 | 新行为 | 理由 |
|---|---|---|
| 左键点树行 | 落光标 + 焦点回树；文件夹行顺带折/展 | 点树不该把焦点留在右栏 |
| 左键点请求内容标签 `[- body]` / `[+ headers (n)]` | **组内单选展开**：显示所点项，隐藏其它 | 与响应标签同一语法 |
| 左键点响应内容标签 `[- body]` / `[+ headers (n)]` / `[+ raw]` | **组内单选展开**：显示所点项，隐藏其它 | 与请求标签同一语法 |
| 左键点响应区行 | 落响应区光标 + 焦点到响应区 | 响应焦点与点击一致 |
| 左键点请求行 / header 的 key 或 value 格 / 下拉 | 落请求区光标 + 焦点到请求区；点 key/value 格直接落字符光标；点下拉轮转候选 | 与键盘焦点一致 |
| 左键点 `add header` | 新增一条空 header 并聚焦其 key 格 | 结构化 k/v 编辑入口 |
| 右键点文件夹 / JSON 节点 | 折/展 | 沿用 |
| 滚轮 | 只滚鼠标所在面板，**不抢焦点** | 修「滚一下响应，键盘焦点被抢」 |
| `Ctrl+左键` / `Ctrl+右键` | 正向 / 反向切焦点 | 沿用 |
| 模态 / 帮助浮层 | 不穿透；帮助浮层单击只关浮层 | 沿用 |

---

## 5. 代码分层映射

| 层 / 文件 | 改动性质 | 具体动作 |
|---|---|---|
| `tui/layout.mbt` | 扩展枚举与计算 | `PaneId` 加 `Request` / `Response`；80×24 下主体 22 行按 `request_rows = 6`、`response_rows = 16` 固定切分（浏览态与编辑态一致，保证响应锚点绝对不动）；视觉上用直角/横线分节代替双层方框；左栏固定 22 列（封顶 24，右栏保底 26）；单栏模式暴露三视图提示；`Detail` 作 `Request` 兼容别名 |
| `tui/focus.mbt` | 小改 | `Focus` 加 `Request` / `Response`；`focus_order = [List, Request, Response]`；`Focus::canonical()` 归一 `Detail → Request`；`focus_pane_id` 同步 |
| `tui/render.mbt` | 中改 | `draw_header` 改命令带（版本 + `.mpost` / env 路径 + 编辑态 `[edit]`）；`draw_status_bar` 改「5~6 组提示 + 消息前缀 + 右侧计数」；`draw_request_pane` 画 `──` 请求标题行 + `[METHOD] URL` 行（末尾 `[SEND]`）+ `[- body] [+ headers (n)]` 标签行 + 横线 + 当前内容；`draw_response_pane` 画 `── response ───` 固定分隔行 + 状态行 + `[- body] [+ headers (n)] [+ raw]` 标签行 + 横线 + 当前内容；`draw_help` 分组两列；`draw_delete_confirm` 改小居中框；左栏边框用直角 `┌ ┬ │ └ ┴ ─` |
| `tui/tab_strip.mbt` | 新增（#62） | 标签行水平滚动模型：`tab_strip` 算布局、`TabStrip::hit_at` 命中、`reveal_index` 跟随展开、`step` 一档步进、`tab_row_line` 出渲染行；请求与响应两条标签行共用，渲染与点击命中共源 |
| `tui/detail_view.mbt` | 拆分 | 拆 `request_lines_for`（请求行 + `[- body] [+ headers (n)]` 标签行 + 横线 + 当前内容）/ `response_lines_for`（`── response ───` 分隔行 + 状态行 + `[- body] [+ headers (n)] [+ raw]` 标签行 + 横线 + 当前内容）；headers 超长折叠；description 降权；保留 `detail_lines_for` 兼容旧调用点 |
| `tui/editor.mbt` / `tui/editor_view.mbt` | 中改 | `EditField` 收敛为请求行三字段（`Method`/`Scheme`/`Url`）+ 单选内容标签（`body` / `headers`）+ 结构化 `headers : Array[(TextBuffer, TextBuffer)]`（k/v 各一缓冲）；`editor_lines` 按「method/protocol/uri 同行 + `[- body] [+ headers (n)]` 标签行 + 横线 + 当前内容」构造；`editor_caret_line` 同步 |
| `tui/overlay.mbt` | 小改 | 仅删除确认改小居中框；`popup_fits` 沿用 |
| `tui/keys.mbt` | 中改 | 新增 `Action::FocusResponse`；`Enter` / `Space` 在非编辑态三焦点统一发送（`Action::Send`），`Space` 不再占据折叠键；`r` 全局轮转响应标签；`Esc` 层级化；`handle_text_mode` 编辑态支持标签单选切换、k/v 字段左右移动、header 行增删；`End` 用 `length - 1` 修正越界 |
| `tui/app.mbt` | 中改 | 三 `Viewport` + 三光标；`responses` 按请求路径缓存最近一次响应；`sync_response()`；滚轮只滚不切焦点；`select_request_tab_at_col` 与 `select_response_tab_at_col` 分别命中请求/响应标签行（组内单选展开）；单栏模式 `3` 切全屏响应视图 |
| `tui/mouse.mbt`、`tui/style.mbt` | 无需改 | 事件→动作映射与 16 色槽方案沿用，不引 RGB |
| `docs/keymap.md`、`docs/design.md` §4.4 | 同步 | 文档与键位、布局一起改；`docs/README.md` 指向本稿、移除旧稿 |

**不引新库、不改底座**：`Screen` 每格带 `Style`、`terminal.mbt` 按脏格增量输出、`Layout` 纯计算已支撑本次重排；改的是「信息放在哪一格、哪颗键触发什么」。

---

## 6. 分阶段落地顺序

> 当前工作区已有 P1+P2 的未完成 WIP（6 个文件，且 `moon test` 因 `render.mbt:421` 的 `match frame.focus` 非穷尽编译失败）。**下一步先收口 WIP 使其编译与测试全绿，再继续 P3/P4**；不要在其上直接叠新功能。

1. **P0 收口现有 WIP**：修 `draw_status_bar` 三焦点匹配、`Map::new()` 弃用告警、测试 fixture 补新字段；对齐 `docs/keymap.md` 的数值口径；跑通 `moon info && moon fmt && moon test`。
2. **P1 状态行与命令带**：修截断、消息整行替换；命令带改为「版本 + `.mpost` / env 路径 + 编辑态 `[edit]`」，`[SEND]` 放请求 URL 行末尾；`docs/keymap.md` 同步。
3. **P2 右栏拆成 request + response（直角/横线分节）**：`Layout` / `Focus` / `detail_view` 拆分，左栏收窄到 22 列并用直角框，`── response ───` 固定分隔行与响应锚点，响应缓存按请求路径；请求与响应各加一行 `[- 已显示] [+ 未显示]` 单选标签。
4. **P3 请求编辑表单重排**：`method/protocol/uri` 同行、`headers` 改结构化 k/v 编辑、内容标签与编辑态键位/鼠标命中同步（`editor.mbt` / `editor_view.mbt` / `keys.mbt` / `render.mbt`）。
5. **P4 交互一致性与容错**：`3` 键、`Enter` / `Space` 三焦点统一发送、`Esc` 层级化、滚轮不抢焦点、删除确认默认 cancel。
6. **P5 帮助与窄屏降级**：帮助两列分组、< 57 列单栏 `1/2/3` 三视图（`3` 为全屏响应视图）。

建议 P0+P1+P2 同一 PR 落地，P3、P4、P5 各一个 PR，每阶段可独立合并、可测。

---

## 7. 验收标准（人工 + 单测）

- **A1 80×24 无截断**：列表焦点状态行 5~6 组提示 + `[1/12]` 全部可见，不含 `...`；命令带显示版本与 `.mpost` / env 路径（编辑态 `[edit]`），请求 URL 行末尾显示 `[SEND]`；左栏 22 列、右侧主体 57 列。
- **A2 响应锚点固定**：任意请求 / 任意 headers 数量 / 任意请求与响应标签选择下，`── response ───`、响应状态行、响应标签行、横线在固定行（内容第 0 / 1 / 2 / 3 行）；状态码与耗时/大小在同一行定宽列。
- **A3 焦点可预期**：鼠标滚轮滚响应后按 `Enter` 或 `Space` 仍发送当前选中请求；`1` / `2` / `3` 后状态行位置计数切到对应面板；点击 `- body` / `+ headers (n)` 切换对应区块，点击响应标签切响应视图。
- **A4 消息不抹提示**：`i` 保存成功后的 `✓ saved` 与 `↵ send / find / ? keys` 同屏可见，下一次动作后消息消失。
- **A5 防误删**：`d` 后确认框默认高亮 `cancel`，`Enter` / `Esc` / 任意非 `y` 键取消；仅 `y` 删除，画面不残留旧确认框。
- **A6 编辑表单**：`i` 后 `method / protocol / uri` 在同一行；`headers` 以 key/value 独立字段编辑（不是整段字符串）；`- body` 与 `+ headers (n)` 点击切换且隐藏不丢内容；`Esc` 保存退出后 `Enter` 发送改过的内容。
- **A7 降级不崩**：40×12 单栏下 `1` / `2` / `3` 切三视图（`3` 为全屏响应视图），20×4 下不进模态态；`Layout::compute` 不抛错、测试不回归。
- **A8 单测补齐**：`layout_test.mbt` 覆盖新尺寸矩阵；`render_test.mbt` 断言 80 列状态行无 `...`、命令带路径与 `[edit]`、请求 URL 行 `[SEND]`、响应分隔行号、消息与提示共存、请求与响应标签行 `[- body] [+ headers (n)]`；`editor_test.mbt` 断言请求行同行与 k/v 编辑、标签切换不丢内容；`keys_test.mbt` 断言三焦点 `Enter`/`Space` 发送与 `Esc` 层级；`mouse` 与 `hit_test` 补三面板与两组标签命中。现有 `moon test --target all`、`moon check --deny-warn`、`moon fmt` 全绿。

---

## 8. 风险与取舍

- **三焦点 vs 两焦点**：多一格记忆成本，但换来「请求/响应各有固定锚点」与滚轮不抢焦点；用 `1/2/3` + 状态行常驻提示把记忆成本降到零。
- **直角/横线分节 vs 双层方框**：右侧用制表符直角与横线省下边框行、让主体更宽裕，左栏仍用直角框清晰划界；代价是右侧边界不如方框醒目，靠 `── response ───` 与标签行本身的高亮补偿。
- **请求与响应标签的独立性**：两组都用 `[- 已显示] [+ 未显示]` 单选展开语法，但各自独立维护当前选择（请求选 body 时响应仍可选 headers）；靠 `── response ───` 分隔线与状态行区分，不靠两套不同的符号体系。
- **`Tab` 在编辑态的语义切换**：浏览态 `Tab` 轮转三面板、编辑态 `Tab` 只切请求编辑内部的标签行/请求行/k-v 字段；用 `Alt+←/→` 等价键降低切换成本，编辑态状态行明确写出 `esc save & exit`，并给出 `Ctrl+B`/`Ctrl+H` 直达标签。
- **`name` 字段移出主表单**：原 `EditorState` 用 `EditField::Name` 承载请求名；移出后需保留既有工作区请求的名称不变（新建请求的名称从 URI 末段派生），历史测试里涉及 `name` 编辑的断言需同步调整。
- **响应缓存按请求路径**：比「切请求即清空」多一点状态管理，但消除「response 属于谁」的歧义；一次性入口无 id，退化为按 path 缓存。
- **左栏从 40 列收窄到 22 列**：长请求名会更早截断，但请求树职责是「辨认与定位」，完整名称在右栏 URL/命令带可见；命名建议短名 + 路径尾段。
- **`Esc` 层级化与现有 `keys_test.mbt`**：现有测试把 `Esc` 映射到 `Action::Quit` 并断言「帮助浮层只关浮层」；层级化后先由模态/浮层/过滤/编辑态消费 `Esc`，无栈时才退出，`Action::Quit` 语义保持，测试可平滑迁移。
- **兼容别名**：`Detail` 保留为 `Request` 的别名、fields 与函数保留旧称，避免一次性改动全部测试；新代码统一用 `Request` / `Response`，别名在后续清理 PR 中再移除。
- **本稿不改代码**：确认方案后再按第 6 节执行；当前工作区的未提交改动属于 P1+P2 的 WIP，需先收口再继续。
