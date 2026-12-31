# 键位与鼠标操作

`mpost` 全屏 TUI 的完整键盘与鼠标操作说明。启动方式见 [README](../README.mbt.md)，
架构见 [architecture.md](architecture.md)，页面与交互设计见 [tui.md](tui.md)。

## 页面骨架（80×24）

```
行 0   mpost v<version>   ~/repo/.mpost   env: dev                    [History] [Settings]
行 1   ╭─ Workspace ───── [-]╮╭─ Request · /auth/login ─────────────────────────────╮
行 2   │ ▾ auth               ││ [POST] http://127.0.0.1:8080/auth/login      [Send] │
行 3   │   login        POST  ││ Params   ▸ Body (raw)   Auth   Headers (7)  Settings cURL │
行 4   │ > refresh      POST  ││ {                                                    │
...    │                      ││ ╰──────────────────────────────────────────────────────╯
行 10  │                      │╭─ Response ─────────── ✓ 200 OK · 12ms · 110 B · dev ─╮
行 11  │                      ││ ▸ Body   Headers (5)   Raw   Timeline       wrap:on  │
行 12  │                      ││ ▾ "token": "abc"                                    │
...    │                      ││                                                     │
行 22  ╰──────────────────────╯╰──────────────────────────────────────────────────────╯
行 23  tab 切区  enter 发送  i 编辑  / 搜索  Ctrl+p 命令  ? 帮助  q 退出            2/7
```

- 左栏在 `80×24` 下占 24 列（宽度断点：`<20` 极限保护、`20..56` 单栏、`57..79` 窄双栏、
  `80..109` 标准双栏、`≥110` 宽双栏带 1 列间距），右栏占 56 列；三块均使用独立圆角卡片
  `╭ ╮ ╰ ╯ │ ─` 与右边框滚动条 `┃`/`│`。
- Top Bar 行 0 展示 `mpost v<version>`、`.mpost` 目录路径与 `env: <激活 env>`（未激活灰显
  `(none)`），右侧固定 `[Settings]`；路径显示模式（`auto` / `cwd` / `home` / `abs`）在
  `Workspace Settings` 中切换。
- 双通道焦点与编辑标示：当前焦点卡片边框高亮青色并在标题前带 `▸`；请求编辑态边框高亮
  黄色并在标题末尾附 `* (editing)`（或 `Name` 输入光标）。
- `[Send]` 固定在 Request 内行 0（`[Method] URL [Send]`）末尾；浏览态/编辑态 Tab 行统一在
  Request 内行 1，采用无方括号 `▸ Body (raw)` 高亮（横向溢出自动显示 `‹` / `›` 滚动箭头）。
- Request 与 Response 右栏高度由纯函数约束计算：Browse `9 / 13`、Edit `15 / 7`、`Idle`
  状态 3 行锚点 `19 / 3`，高/矮屏按规则平滑降级。
- `WS` 标签/徽标专指 WebSocket 请求（`ws://` / `wss://`，详见 [websocket.md](websocket.md)），
  与左侧 `Workspace` 面板无关；这类请求自动在请求标签栏追加 `WS` / `WS (n)` 标签；响应框
  顶部边框实时显示状态、耗时、大小、`env` 标记及 `(stale)` 过期标记。

## 键盘（6 层统一小写事件表）

> **无冲突设计原则**：
> - 按第 0 层到第 5 层优先级分发：弹窗/确认框与文本输入格**严格不穿透**到全局快捷键。
> - **同义对齐**：不与终端保留键（`Ctrl+h/i/j/m/z`）及 Readline 行编辑（`Ctrl+a/e/u/k/w`）冲突的全局开关，直接支持「浏览态 `<key>` = 编辑态 `Ctrl+<key>`」（如 `\`/`Ctrl+\` 折叠侧栏、`v`/`Ctrl+v` 环境、`x`/`Ctrl+x` 停流）。
> - **安全隔离**：`Ctrl+w` 仅用于编辑态前删一词（不控制 Workspace，避免与 `w` 折行混淆及浏览器关闭标签页冲突）；`Ctrl+h` 仅用于编辑态直达 Headers（不控制 History，避免终端 `Backspace` 冲突）；`Ctrl+e` 仅用于编辑态行尾；`Ctrl+r` 浏览态为重试，编辑态在 JSON/XML Body 树回退态为重新解析。

| 键 | 动作 |
|---|---|
| `↑↓ j k` | 移动当前聚焦面板的光标（树 / 请求区 / 响应区） |
| `←→ h l` | 树上折/展文件夹；响应区折/展 JSON/XML 节点或非折行左右滚动；请求 Headers 中切换分组/开关，JSON/XML 折叠节点 |
| `[` / `]` | 在当前焦点面板（Request 或 Response）内部标签页间左/右切换 |
| `z` | 全局折叠 / 展开切换（树上全折/全展，Request/Response 中折叠/展开当前 JSON/XML 节点） |
| `Space` | 在树焦点且选中文件夹时**折叠/展开容器**；选中请求行或位于 Request 焦点时**发送当前请求**（WS 连接中发帧 / SSE 流中无误触）；Response 焦点落在可折叠节点时折叠/展开，否则发送 |
| `Enter` | 发送当前选中请求（WS 在线发帧，SSE 在途按上下文处理；树焦点文件夹行折叠/展开） |
| `pgup / pgdn`、`Home`/`g`、`End` | 翻页、到顶、到底 |
| `Tab / Shift+Tab` | 焦点在 `Workspace → Request → Response` 间正向 / 反向轮转（单栏模式下轮转三视图；编辑态让给字段焦点切换） |
| `i` | 进入就地编辑模式（右上角高亮黄色 `* (editing)`；已激活某个 Request Tab 时同步对齐对应编辑器标签） |
| `a` | 新建请求（请求名按不透明字符串保存；自动继承当前文件夹/请求所在节点作为父目录，顶层为根） |
| `d` | 删除当前请求或文件夹 → 居中确认框 `44×6`，默认高亮 `[ Cancel ]`，仅 `y` 确认删除；其他键取消 |
| `o` | 打开文件/目录选择器（导入 Postman v2.1 / OpenAPI / cURL 命令；支持目录导航与粘贴 curl；导入后展示 `Import Completed` 摘要浮层） |
| `v` | 打开分栏环境与变量管理器（左侧环境列表 + 右侧实时预览环境变量、Workspace Globals 与动态变量；`e` 进入结构化 `Key / Value / [secret]` 编辑器，无 active env 按 `e` 编辑 Globals） |
| `b` | 打开 Cookie 管理器（查看/新增/编辑/删除/清空内存 Cookie Jar；`b` 在面板浏览态也可用） |
| `s` | 打开 `Workspace Settings` 居中浮层（总超时 / 连接超时 / 响应体上限 / `verify_tls` / `follow_redirects` / `Path Display` 模式 + 完整路径）；单请求设置按 `i` 编辑 Request 的 `Settings` 标签 |
| `c` | 打开居中 `cURL` 预览浮层（等同点击 req 标签行的 `cURL` 标签；默认对 Secret 与敏感头字面量脱敏，按 `m` 或点 `[Show secrets]` 切换明文/脱敏，按 `y` 或点 `[Copy]` 复制当前所见版本） |
| `y` | Response 焦点复制当前响应视图内容；其余焦点复制当前请求的**脱敏 cURL**（Secret 变量转为 `${VAR}`，敏感头字面量转为 `<REDACTED>`，保留普通 `{{var}}`） |
| `r` | Response 焦点处于 `Failed` 时直接重试发送；其余按响应视图 `Body → Headers → Raw → Timeline` 循环切换 |
| `Ctrl+r` | 浏览态下重试/重发当前请求（发送中 / 流式进行中不重复发送）；编辑态 JSON/XML 文本回退时重新解析回树 |
| `Ctrl+p` | 打开 `Command Palette`（模糊筛选全部命令、新建/重命名/移动文件夹与请求、`--accessible` 无障碍光标开关，内置 Secrets 复制通道、请求复制/重命名/协议切换、Request History 与请求/环境跳转） |
| `e` | 浏览态打开当前请求的历史浮层（按时间倒序回看历次成功/HTTP 错误/失败/流摘要；`Ctrl+h` 保留为编辑态直达 Headers 标签） |
| `\` / `Ctrl+\` | 折叠 / 展开 Workspace 左栏（浏览态可用 `\` 或 `Ctrl+\`，编辑态按 `Ctrl+\`，避开 VS Code `Ctrl+f` 与 `Ctrl+w`） |
| `w` | 当前焦点面板的软折行开关：Response 焦点折响应区、其余焦点折请求区；也可直接点击面板右上角的 `[wrap]` / `[nowrap]` 徽标切换 |
| `m` | 响应正文超过 64KB 预览窗口时再加载 +64KB；cURL 预览中切换密钥显隐，环境管理器中同 |
| `x` | 停止当前选中的后台 SSE 流 / 断开当前选中的 WS 连接（多请求并发运行时按当前请求独立操作） |
| `/` | 树焦点或 Request 焦点进入树过滤；Response 焦点进入响应内容搜索 |
| `?` | 打开 `Help` 对照浮层（`Esc` / `q` / `?` 关闭；其他业务键先关浮层再执行） |
| `q` | 浏览态直接退出；在只读浮层（Help / cURL 预览 / 导入摘要）中关闭当前浮层；在带输入语义的浮层中不退出 |
| `Esc` | 层级化退栈：依次关闭确认框 / 浮层 / 搜索栏 / 单元格输入 / 编辑态（若脏则弹 `Unsaved Changes`）；最顶层弹 `Quit mpost` 确认框（默认高亮 `[ Cancel ]`）；单栏非树视图先回到树视图 |
| `Ctrl+c` | 第 0 层无条件立即退出（任何模态/输入卡死兜底） |

> 注：已移除旧版容易误触发或与小写冲突的 `1/2/3/V/S/P/B/H/A/p/G/Z` 快捷键；所有
> 快捷入口均可通过小写单键、`Ctrl+*` 或 `Ctrl+p` 命令面板访问。`Ctrl+j` 是 Windows
> Terminal 对 `Ctrl+Enter` 的兼容写法，编辑态下等同保存并发送。

- `--version` / `-V` 打印与 `moon.mod` 同步的版本号；
- `--accessible` 或 `MPOST_ACCESSIBLE=1` 启用无障碍模式，使用 ASCII 安全符号与始终跟随
  当前选中行的终端硬件光标；
- `NO_COLOR` 非空时全局剥离 ANSI 前/背景色序列，保留加粗 / `dim` / 下划线 / 反显语义样式。
- 初次在空工作区启动时自动展示居中 `Welcome` 引导卡（`o` 导入 / `a` 新建 / `v` 环境 /
  `s` 设置 / `Ctrl+p` 命令面板；`?` 帮助 / `q` 退出 / `Esc` 关闭）。

## 编辑模式（`i` / `a`，第 2 / 第 3 层）

编辑模式分为**第 3 层结构化导航**（可在卡片与字段间移动）与**第 2 层单元格内文本输入**
（高亮光标，直接键入字符）：

- **第 3 层结构化状态**：`Tab` / `Shift+Tab` 或 `↑↓` 在 `Name`（顶边框内嵌）、`Method`、
  `URL`、Tabs、`Body`、KV 行、`Auth`、`WS`、`Settings` 间切换；文本类格（`URL` / `Name` /
  `Key` / `Value` / `Raw Body` / `Auth` 等）按 `Enter` 或直接输入可进入第 2 层单元格编辑，
  下拉/开关类格按 `Space` / `Enter` 切换。`Alt+←→` 在字段间前后移动。
- **保存与退出语义分离**：
  - `Ctrl+s`：**保存当前修改并留在编辑态**（工作区请求写盘并刷新 `*` 脏标记为干净，之后按
    `Esc` 无确认直接返回浏览态）；
  - `Ctrl+Enter`（含兼容写法 `Ctrl+j`）：**保存并立刻发送**；
  - `Esc`（位于第 2 层文本单元格时）：先退出第 2 层回到第 3 层字段导航；
  - `Esc`（位于第 3 层结构化编辑态时）：若无未保存改动则直接回到浏览态；若有未保存改动
    （`*`）则弹出 `Unsaved Changes` 确认框（`44×6`，默认高亮 `[ Cancel ]`：`s` 保存并退出 /
    `d` 放弃修改并退出 / `Esc` 取消并留回编辑态）。

| 编辑态快捷键 | 动作 |
|---|---|
| `Ctrl+s` | 保存并留在编辑态（清除 `*` 脏标记） |
| `Ctrl+Enter` / `Ctrl+j` | 保存并立即发送 |
| `Ctrl+d` | Headers / Params / Form / UrlEncoded / WS Presets 删除当前行；Body 树删除当前节点/属性（根不可删）；Request `Settings` 标签内将当前项**重置为 `(inherited)` 继承工作区默认值** |
| `Ctrl+n` | Headers / Params / urlencoded / formdata 表格末尾直接新增一行并聚焦 key 格（与非编辑态 `←→` 切格配合使用） |
| Headers / Params 的 `+ Add` 行 | 聚焦后 `Enter` / `Space` 新增一行并聚焦 key 格；编辑态鼠标左键点击该行同样新增；任意行也可用 `Ctrl+n` 直接新增（小写 `a` 不再作为新增快捷键） |
| Headers / Params / Form 行内 `←→` | 非单元格文本编辑态下在列间左右切格：Headers 勾选框 ↔ key ↔ value ↔ `[-]`，Params key ↔ value，表单 key ↔ (kind) ↔ value |
| `Ctrl+b` / `Ctrl+h` / `Ctrl+t` / `Ctrl+q` | 直达 `Body` / `Headers` / `Auth` / `Params` 标签 |
| `Ctrl+a` / `Ctrl+e` / `Ctrl+u` / `Ctrl+k` / `Ctrl+w` | 文本格行首 / 行尾 / 删至行首 / 删至行尾 / 前删一词 |
| `Ctrl+\` / `Ctrl+v` / `Ctrl+x` | 编辑态全局直达：折叠/展开 Workspace 左栏 / 打开环境管理器 / 停止当前 SSE·WS 流（与浏览态 `\`/`v`/`x` 同键） |
| `Ctrl+o` / `Ctrl+r` | 打开文件选择器（`file`/`formdata [File]` 路径格可用）；JSON/XML 文本回退态重新解析回树 |
| `Method` 字段 | 直接键入自定义方法（1..32 个 RFC 7230 tchar，自动大写；非法字符丢弃并提示）；`←→` 移动光标；`Space`/`Enter`/`↓` 展开 7 项标准方法下拉；下拉中 `↑↓` 选择、`Enter`/`Space` 确认、`Esc`/`Tab` 关闭 |
| JSON / XML Body 树 `↑↓←→` / `Enter` / `Space` / `t` / `a` / `Ctrl+d` / `Ctrl+r` | 选行切格 / 改节点或布尔切换 / 折叠或打开类型菜单 / 切换类型 / 新增子节点 / 删节点 / 重解析文本 |

### 浮层与选择器键位

| 场景 | 键位 |
|---|---|
| 导入 / 文件选择器 | `↑↓` 选目录或文件；`Enter` 进入目录或确认文件（目录行进入不关闭浮层，文件行回填/导入）；`Esc` 取消；直接键入路径（优先于候选，支持 `{{var}}`）；支持 `Delete` 与 `Ctrl+a/e/u/k/w` 行编辑；导入选择器可粘贴 `curl ...` 后 `Enter` 直接导入；标题显示当前绝对目录，Windows 盘符根可切盘 |
| 导入完成摘要 | `Tab` / `←→` / `h l` 切换按钮；`Enter` 激活 `[View Details]`/`[Close]`；`↑↓` 滚动明细；`Esc`/`q` 关闭 |
| 环境管理器（`v`） | `↑↓`/`jk` 选择；`Enter`/`Space` 激活；`e` 编辑选中环境或 Globals；`a` 新建（底部输入名，`Enter` 创建、`Esc` 取消）；`d` 删除确认（`y` 确认）；`Tab` 切环境列表/Globals；`m` 显隐密钥；`Esc` 关闭 |
| 结构化变量编辑器 | `↑↓`/`jk` 选行；`Tab`/`←→`/`h l` 切列（Key/Value/Secret/删除）；`Enter` 编辑单元格或切换/新增；`Space` 切换 Secret；`a` 加行；`Ctrl+d` 删行；`Ctrl+s` 保存；`Esc` 取消（单元格内先退出编辑） |
| Cookie 管理器（`b`） | `↑↓`/`jk` 选择；`a` 新增；`e`/`Enter` 编辑；`d` 删除（`y` 确认）；`X` 清空全部（`y` 确认）；`m` 显隐 Cookie 值；编辑表单 `↑↓`/`Tab` 换字段、`Space`/`Enter`/`tf` 切换布尔、`Ctrl+s` 保存、`Esc` 取消；`Esc` 关闭 |
| Workspace Settings（`s`） | `↑↓`/`jk`/`Tab` 选字段；`←→`/`Space`/`Enter` 切换布尔或路径模式；数值字段直接输入数字；`Ctrl+s` 保存；`Esc` 取消 |
| 命令面板（`Ctrl+p`） | 直接键入模糊搜索；`↑↓` 选择；`Enter` 执行；`Esc` 关闭；支持 `Ctrl+n/p/j/k` 移动选择与 `Ctrl+a/e/u/w` 行编辑（`Ctrl+k` 优先用于上移） |
| cURL 预览（`c`） | `m` 显隐密钥；`y` 复制当前所见版本；`↑↓`/`jk`/`PgUp`/`PgDn` 滚动；`Esc`/`q`/`c` 关闭 |
| 请求历史（`e` / 命令面板 `Request History` / `Response History` / Response 标签行 `History ▾`） | 打开覆盖主体区域的历史浮层；`↑↓`/`jk` 选条目或滚动详情；`PgUp`/`PgDn`/`Home`/`End` 按焦点滚动列表或详情；`Tab` 切换列表/详情；`w` 切换详情折行（`[wrap]`/`[nowrap]`）；`←→`/`hl` 详情焦点下横向滚动长行；`Enter` 聚焦详情；`y` 复制当前条目完整详情文本；`Esc`/`q`/`e` 关闭；模态拦截不穿透 |
| 全部请求历史（顶栏 `[History]`） | 打开汇总全部请求历史的同一浮层（无需选中请求），按键同「请求历史」行 |
| 删除确认 | `y` 确认；`Enter`/`Esc`/`n` 取消；其余键被拦截 |
| 文件夹输入提示（命令面板 New/Rename/Move Folder） | 直接键入单行文本（显示在状态行）；`Backspace`/`Delete`/`←→`/`Home`/`End` 与 `Ctrl+a/e/u/k/w` 行编辑；`Enter` 提交；`Esc` 取消 |
| 未保存确认 | `s` 保存；`d` 放弃；`←→`/`Tab` 移焦点；`Enter` 激活；`Esc`/`n` 取消 |
| 退出确认 | `←→`/`Tab` 移焦点；`Enter` 激活；`y`/`q` 确认退出；`n`/`Esc` 取消 |

## 鼠标

采用 SGR 鼠标跟踪（点击边框外或模态遮罩外部不穿透）：

| 操作 | 动作 |
|---|---|
| 左键点 Workspace 顶边框 `[-]` 或标题 | 折叠 Workspace 左栏，左侧保留竖直 `workspace` 条带 |
| 左键点竖直 `workspace` 条带 | 展开 Workspace 左栏 |
| 左键点 Top Bar 右侧 `[Settings]` | 打开 `Workspace Settings` 浮层（任意浏览/焦点下可用） |
| 左键点 Top Bar `[History]` | 打开全部请求的历史浮层（汇总所有请求历史，无需选中请求） |
| 左键点 Top Bar 路径区 | 打开 `Workspace Settings` 浮层（含 Path Display 模式切换） |
| 左键点 Top Bar `env:` 区 | 打开环境与全局变量管理器（`v`） |
| 左键点 Request 顶边框标题区 | 进入/聚焦 Request `Name` 字段 |
| 左键点树行 / 文件夹 | 选中并聚焦树面板；文件夹点击折叠/展开 |
| 左键点 Request 内行 0 末尾 `[Send]` | 发送当前请求（编辑态先保存再发送） |
| 左键点 Request / Response 标签或 `‹` / `›` 滚动箭头 | 组内单选切换标签或滚动标签栏，不抢走当前文本焦点；点 `cURL` 标签打开预览浮层 |
| 左键点 Response 右上 `[wrap]` / `[nowrap]` | 切换响应区软折行 |
| 左键点 Response 标签行 `History ▾` | 打开当前请求的历史浮层（与 `e` 共用浮层组件） |
| 左键点 Request Headers / Params / Settings 内容行 | 聚焦对应字段（未编辑时直接进入就地编辑态并落到对应行）；编辑态点 Headers / Params 的 `+ Add` 行直接新增一行 |
| 左键点 Response 内容行 | 落光标并聚焦 Response |
| 历史浮层（`e`） | 滚轮按焦点滚动列表或详情；点击左栏条目直接选中、点击 `[wrap]`/`[nowrap]` 切换折行、点击列表/详情切换焦点；点击浮层外部关闭；模态拦截底层鼠标 |
| 滚轮 | 仅滚动鼠标所在的卡片面板（编辑态可滚轮对照 Response，不打断编辑焦点） |
| `Ctrl` + 左键 / `Ctrl` + 右键 | 正向 / 反向切换焦点卡片 |
| 浮层 / 确认框外部单击 | 只读浮层（Help / cURL 预览 / 导入摘要）关闭最上层浮层；确认框与输入型模态不穿透，需明确选择/取消 |
