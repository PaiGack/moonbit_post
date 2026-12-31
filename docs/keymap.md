# 键位与鼠标操作

`mpost` 全屏 TUI 的完整键盘与鼠标操作说明（v0.2.0）。启动方式见 [README](../README.mbt.md)，整体方案见 [design.md](design.md)，架构与设计规范见 [tui-page-design.md](tui-page-design.md)。

## 页面骨架（80×24）

```
行 0   mpost v0.2.0   ~/repo/.mpost   env: dev                              [Settings]
行 1   ╭─ Workspace ──────────╮╭─ Request · /auth/login ─────────────────────────────╮
行 2   │ ▾ auth               ││ [POST] http://127.0.0.1:8080/auth/login      [Send] │
行 3   │>  login          POST││ Params   ▸ Body (raw)   Auth   Headers (7)          │
行 4   │ ▾ users              ││ [json]                                              │
...    │                      ││ ╰───────────────────────────────────────────────────╯
行 10  │                      │╭─ Response   ✓ 200 OK · 12ms · 5 B · dev ────────────╮
行 11  │                      ││ ▸ Body   Headers   Raw   Timeline        wrap:on   │
行 12  │                      ││ ▾ "token": "abc"                                    │
...    │                      ││                                                     │
行 22  ╰──────────────────────╯╰─────────────────────────────────────────────────────╯
行 23  tab pane  enter/space send/fold  / search  i edit  ctrl+p palette  ? help   2/5
```

- 左栏在 `80×24` 下占 24 列（连续单调宽度断点：`19` 极限、`57..79` 窄双栏、`80..109` 标准双栏、`≥110` 宽双栏 1 列间距、`<57` 单栏视图），右栏占 56 列；三块均使用独立圆角卡片 `╭ ╮ ╰ ╯ │ ─` 与右边框滚动条 `┃`/`│`
- Top Bar 行 0 展示 `mpost v0.2.0`、`.mpost` 目录路径与 `env: <激活 env>`（未激活灰显 `(none)`），右侧固定 `[Settings]`（替代旧版左栏底部入口）；路径显示模式（`auto` / `cwd` / `home` / `abs`）合并进 `Settings` 浮层
- 双通道焦点与编辑标示：当前焦点卡片边框高亮青色并在标题前带 `▸`；请求编辑态边框高亮黄色并在标题末尾附 `* (editing)`（或 `Name` 输入光标）
- `[Send]` 固定在 Request 内行 0（`[Method] URL [Send]`）末尾；浏览态/编辑态 Tab 行统一在 Request 内行 1，采用无方括号 `▸ Body (raw)` 高亮（横向溢出自动显示 `‹` / `›` 滚动箭头）
- Request 与 Response 右栏高度由纯函数约束计算：Browse `9 / 13`、Edit `15 / 7`、`Idle` 状态 3 行锚点 `19 / 3`，高/矮屏按 5 档高度规则平滑降级
- `ws://` / `wss://` 请求自动在请求标签栏追加 `WS` / `WS (n)` 标签；响应框顶部边框实时显示状态、耗时、大小、`env` 标记及 `(stale)` 过期标记

## 键盘（6 层统一小写事件表）

> 按第 0 层到第 5 层优先级分发：弹窗/确认框与文本输入格**严格不穿透**到全局快捷键。

| 键 | 动作 |
|---|---|
| `↑↓ j k` | 移动当前聚焦面板的光标（树 / 请求区 / 响应区） |
| `←→ h l` | 树上折/展文件夹；响应区折/展 JSON/XML 节点或非折行左右滚动；请求 Headers 中切换分组/开关，JSON/XML 折叠节点 |
| `[` / `]` | 在当前焦点面板（Request 或 Response）内部标签页间左/右切换 |
| `z` | 全局折叠 / 展开切换（树上全折/全展，Request/Response 中折叠/展开当前 JSON/XML 节点） |
| `Space` | 在树焦点且选中文件夹时**折叠/展开容器**；选中请求行或位于 Request 焦点时**发送当前请求**（WS 连接中发帧 / SSE 流中无误触） |
| `Enter` | 发送当前选中请求（WS 在线发帧，SSE 在途按需管理） |
| `pgup / pgdn`、`g` | 翻页、到顶 |
| `Tab / Shift+Tab` | 焦点在 `Workspace → Request → Response` 间正向 / 反向轮转（单栏模式下轮转三视图；编辑态让给字段焦点切换） |
| `i` | 进入就地编辑模式（右上角高亮黄色 `* (editing)`；已激活某个 Request Tab 时同步对齐对应编辑器标签） |
| `a` | 新建请求（支持 `folder/sub/name` 路径语法自动建目录；自动预填当前选中目录） |
| `d` | 删除请求 → 居中确认框 `44×6`，默认高亮 `[ Cancel ]`，仅 `y` / 选择 `[ Delete ]` 回车删除 |
| `o` | 打开文件/目录选择器（导入 Postman v2.1 / OpenAPI / cURL 命令，导入后展示 `Import Summary` 弹窗含环境变量/断言/告警明细） |
| `v` | 打开分栏环境与变量管理器（左侧环境列表 + 右侧实时预览环境变量、Workspace Globals 与动态变量；`e` 进入结构化 `Key / Value / [secret]` 编辑器，无 active env 按 `e` 编辑 Globals） |
| `s` | 打开 `Workspace Settings` 居中浮层（总超时 / 连接超时 / 响应体上限 / `verify_tls` / `follow_redirects` / `Path Display` 模式 + 完整路径）；单请求设置则按 `i` 编辑 Request 的 `Settings` 标签 |
| `c` | 打开居中 `cURL` 预览浮层（等同点击 req 标签行的 `cURL` 标签；默认对 Secret 与敏感头字面量脱敏，按 `m` 或点右上角 `[show secrets]` 切换明文/脱敏，按 `y` 或点左上角 `[copy]` 复制当前所见版本） |
| `y` | Response 焦点复制当前响应视图内容（脱敏后）；其余焦点复制当前请求的**脱敏 cURL**（Secret 变量转为 `${VAR}`，敏感头字面量转为 `<REDACTED>`，保留普通 `{{var}}`） |
| `r` | Response 处于 `Failed` 时直接重试发送；其余响应状态按 `Body → Headers → Raw → Timeline` 循环切换视图 |
| `ctrl+r` | 任何焦点下重试/重发当前请求（发送中 / 流式进行中不重复发送） |
| `ctrl+p` | 打开 `Command Palette`（模糊筛选全部常用命令、主题切换 `Dark / Light / High-Contrast` 与 `--accessible` 无障碍光标开关，内置 Secrets 复制通道） |
| `w` | 当前焦点面板的软折行开关：Response 焦点折响应区、其余焦点折请求区；也可直接点击面板右上角的 `wrap:on` / `wrap:off` 徽标切换 |
| `m` | 响应正文超过 64KB 预览窗口时再加载 +64KB |
| `x` | 停止当前选中的后台 SSE 流 / 断开当前选中的 WS 连接（支持多请求并发运行，不互相覆盖） |
| `/` | 树焦点或 Request 焦点进入树过滤；Response 焦点进入响应内容搜索 |
| `?` | 打开 `Help` 对照浮层（`Esc` / `q` / `?` 关闭） |
| `q` / `Esc` | 层级化退栈：依次关闭确认框 / 浮层 / 搜索栏 / 编辑态（若脏则弹 `Unsaved Changes`）；最顶层 `q` / `Esc` 弹 `Quit mpost`（默认高亮 `[ Cancel ]`） |
| `Ctrl+C` | 第 0 层无条件立即退出（任何模态/输入卡死兜底） |

> 注：已移除旧版容易误触发或与小写冲突的 `1/2/3/V/S/P/B/W/b/H/A/p/G/Z` 快捷键；所有快捷入口均可通过小写单键、`ctrl+*` 或 `ctrl+p` 命令面板访问。

- `--version` / `-V` 打印与 `moon.mod` 同步的版本号；
- `--accessible` 或 `MPOST_ACCESSIBLE=1` 启用无障碍模式，使用 ASCII 安全符号与始终跟随当前选中行的终端硬件光标；
- `NO_COLOR` 非空时全局剥离 ANSI 前/背景色序列，保留加粗 / `dim` / 下划线 / 反显语义样式。
- 初次在空工作区启动时自动展示居中 `Welcome` 引导卡（`o` 导入 / `a` 新建 / `v` 环境 / `s` 设置 / `ctrl+p` 命令面板）。

## 编辑模式（`i` / `a`，第 2 / 第 3 层）

编辑模式分为**第 3 层结构化导航**（可在卡片与字段间移动）与**第 2 层单元格内文本输入**（高亮光标，直接键入字符）：

- **第 3 层结构化状态**：`Tab` / `Shift+Tab` 或 `↑↓` 在 `Name`（顶边框内嵌）、`Method`、`URL`、Tabs、`Body`、KV 行、`Auth`、`WS`、`Settings` 间切换；文本类格（`URL` / `Name` / `Key` / `Value` / `Raw Body` / `Auth` 等）按 `Enter` 或直接输入可进入第 2 层单元格编辑，下拉/开关类格按 `Space` / `Enter` 切换。
- **保存与退出语义分离**：
  - `Ctrl+S`：**保存当前修改并留在编辑态**（工作区请求写盘并刷新 `*` 脏标记为干净，之后按 `Esc` 无确认直接返回浏览态）；
  - `Ctrl+Enter`：**保存并立刻发送**；
  - `Esc`（位于第 2 层文本单元格时）：先退出第 2 层回到第 3 层字段导航；
  - `Esc`（位于第 3 层结构化编辑态时）：若无未保存改动则直接回到浏览态；若有未保存改动（`*`）则弹出 `Unsaved Changes` 确认框（`44×6`，默认高亮 `[ Cancel ]`：`s` 保存并退出 / `d` 放弃修改并退出 / `Esc` 取消并留回编辑态）。

| 编辑态快捷键 | 动作 |
|---|---|
| `Ctrl+S` | 保存并留在编辑态（清除 `*` 脏标记） |
| `Ctrl+Enter` | 保存并立即发送 |
| `Ctrl+D` | Headers / Params / Form / UrlEncoded / WS Presets 删除当前行；Request `Settings` 标签内将当前项**重置为 `(inherited)` 继承工作区默认值** |
| `Ctrl+B` / `Ctrl+H` | 直达 `Body` / `Headers` 标签（含 Body 树第 3 层导航下保持通用） |
| `Ctrl+A` / `Ctrl+E` / `Ctrl+U` / `Ctrl+K` / `Ctrl+W` | 文本格行首 / 行尾 / 删至行首 / 删至行尾 / 前删一词 |
| `Ctrl+P`（在 `URL` 框内） | 切换 `https://` ↔ `http://` 前缀（在非 URL 文本格被阻止或让步；外层 `ctrl+p` 仍走第 5 层） |
| JSON / XML Body 树 `↑↓←→` / `Enter` / `Space` / `t` / `a` / `Ctrl+D` / `Ctrl+R` | 选行切格 / 改节点或布尔切换 / 折叠或打开类型菜单 / 切换类型 / 新增子节点 / 删节点 / 重解析文本 |

## 鼠标

采用 SGR 鼠标跟踪（点击边框外或模态遮罩外部不穿透）：

| 操作 | 动作 |
|---|---|
| 左键点 Top Bar 右侧 `[Settings]` | 打开 `Workspace Settings` 浮层（任意浏览/焦点下可用） |
| 左键点 Request 顶边框标题区 | 进入/聚焦 Request `Name` 字段 |
| 左键点树行 / 文件夹 | 选中并聚焦树面板；文件夹点击折叠/展开 |
| 左键点 Request 内行 0 末尾 `[Send]` | 发送当前请求（编辑态先保存再发送） |
| 左键点 Request / Response 标签或 `‹` / `›` 滚动箭头 | 组内单选切换标签或滚动标签栏，不抢走当前文本焦点 |
| 左键点 Request Headers / Params / Settings 内容行 | 聚焦对应字段（未编辑时直接进入就地编辑态并落到对应行） |
| 左键点 Response 内容行 | 落光标并聚焦 Response |
| 滚轮 | 仅滚动光标所在的卡片面板（编辑态在左/右三栏仍可滚轮对照 Response，不打断编辑焦点） |
| `Ctrl` + 左键 / `Ctrl` + 右键 | 正向 / 反向切换焦点卡片 |
| 浮层 / 确认框外部单击 | 若无破坏性操作则关闭最上层浮层（确认框需明确选择按钮），不穿透到底层 |
