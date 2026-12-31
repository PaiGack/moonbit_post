# TUI 设计

> 本文是 TUI 的唯一设计说明；完整键位与鼠标操作表见 [keymap.md](keymap.md)，
> 整体架构见 [architecture.md](architecture.md)。

## 1. 设计原则

- **一次运行**：启动即进入完整单屏工作台，浏览、编辑、发送、流式监控、环境切换在同一
  会话内闭环完成；窄屏/矮屏按连续规则降级而不是裁切内容。
- **随时可导、入口克制**：`o` 导入 Postman / OpenAPI / cURL，导入资产并入同一棵工作区
  请求树；日常主界面不常驻导入入口。
- **一等环境管理**：环境文件（Environments）与工作区全局变量（Workspace Globals）在
  `v` 浮层中统一管理，支持作用域覆盖预览与即时切换。
- **单请求与全局配置分层**：单请求超时/TLS/重定向在 req 页 `Settings` 标签就地编辑；
  全局默认值与路径显示模式收拢到顶栏 `[Settings]` / `s` 浮层。
- **克制、一致、可访问**：去掉面板编号与冗余装饰；快捷键统一小写（`tab`/`ctrl+*` 等
  除外）；不以颜色作为唯一状态表达；支持 `NO_COLOR`、主题与 `--accessible`。
- **TUI 不碰 IO**：网络与磁盘动作都编成 effect，由 `cmd/mpost` 注入的发送器/后端执行。

## 2. 画面结构（80×24 基准）

```text
行 0   mpost v<version>   ~/repo/.mpost   env: dev                 [History] [Settings]
行 1   ╭─ Workspace ──────────╮╭─ Request · /auth/login ─────────────────────────────╮
行 2   │ ▾ auth               ││ [POST] http://127.0.0.1:8080/auth/login      [Send] │
行 3   │   login        POST  ││ Params   ▸ Body (raw)   Auth   Headers (7)  Settings cURL │
行 4   │ > refresh      POST  ││ {                                                    │
行 5   │ ▸ users              ││   "user": "alice"                                    │
行 6   │   health       GET   ││ }                                                    │
行 7   │   ws-chat      WS    ││                                                      │
行 8   │                      │╰──────────────────────────────────────────────────────╯
行 9   │                      │╭─ Response ─────────── ✓ 200 OK · 12ms · 110 B · dev ─╮
行 10  │                      ││ ▸ Body   Headers (5)   Raw   Timeline       wrap:on  │
行 11  │                      ││ ▾ {                                                  ┃
行 12  │                      ││     "token": "eyJhbGciOiJIUzI1Ni...",                ┃
行 13  │                      ││     "expires_in": 3600,                              ┃
行 14  │                      ││     "user": { "id": 42, "active": true }             ┃
行 15  │                      ││   }                                                  ┃
...    │                      ││                                                      ┃
行 22  ╰──────────────────────╯╰──────────────────────────────────────────────────────╯
行 23  tab 切区  enter 发送  i 编辑  / 搜索  ctrl+p 命令  ? 帮助  q 退出            2/7
```

行高分配（80×24，浏览态与编辑态均严格对齐）：

| 区域 | 浏览态（有响应） | 编辑态 | Idle 态（未发送） |
|---|---:|---:|---:|
| Top Bar（行 0） | 1 | 1 | 1 |
| Workspace（左栏） | 22 | 22 | 22 |
| Request（右上） | 9 | 15 | 19 |
| Response（右下） | 13 | 7 | 3 |
| Status Bar（行 23） | 1 | 1 | 1 |
| 合计 | 24 | 24 | 24 |

- **Top Bar**：`mpost v<version>`、当前 `.mpost` 路径（`auto`/`cwd`/`home`/`abs` 显示
  模式）、激活环境名（未激活显示 `(none)`）；右侧固定 `[History] [Settings]`。窄于 80 列优先
  省略版本号；只读入口弱化右侧按钮。点击 `[History]` 打开全部请求的历史浮层（汇总所有
  已存请求历史），点击 `[Settings]` 或路径区打开 Workspace Settings，点击 `env` 区打开
  环境管理器。
- **Workspace**：唯一根是工作区，树里没有工作区根节点；请求与文件夹按工作区权威树的
  显式节点顺序显示，文件夹有稳定 id、支持空文件夹，多个来源的同名文件夹保持独立节点。
  行右侧显示方法徽标（自定义方法列自动加宽至最多 8 列并截断）与派生的 `WS` 徽标；活动流
  有状态标识。`/` 实时过滤（名称/路径/方法）；`z` 全折/全展。折叠、选择、过滤按节点 id
  而不是显示路径。命令面板提供 New Folder / Rename Folder / Move Folder / Request，
  输入内容显示在状态行（`Enter` 提交 / `Esc` 取消）。
  点击 Workspace 顶边框 `[-]` 或标题，或按 `\`，可折叠左栏；折叠后左侧保留 5 列带边框
  的竖直 `workspace` 条带，右栏吃满余宽，点击条带任意位置或再次按 `\` 展开；`Tab` 切回
  Workspace 或按 `/` 过滤时也会自动展开。
- **Request**：顶边框显示 `Request · /<path>`，未保存修改加 `*`，编辑态标题显示
  `(editing)`；行 0 为 `[METHOD] URL ... [SEND]`，行 1 为无括号标签行：
  `Params  Body(...)  Auth  Headers(n)  [WS(...)]  Settings  cURL`（`Settings`/`cURL`
  居右，溢出时 `‹`/`›` 横向滚动）。`cURL` 标签是按钮，点击/`c` 打开独立预览浮层。
- **Response**：顶边框显示状态摘要（状态码、耗时、大小、来源环境 `(stale)` 标记）；
  标签行为 `Body  Headers  Raw  Timeline` 与右侧 `[wrap]` / `[nowrap]`。空闲/未发送时保留
  3 行锚点卡片，发送后展开。
- **Status Bar**：按当前上下文显示可用快捷键，右侧显示当前面板光标/行计数；临时消息
  占前缀显示而不是替换掉键位提示；错误消息红色且配合文本符号。

## 3. 响应式布局

布局由纯函数 `calculate_layout(cols, rows, active_panel, editing, response_idle, ...)`
计算，保证连续且单调：

- **宽度**：
  - `w ≥ 110`：宽屏双栏，`gap = 1`，`left_w = clamp(w / 4, 28, 32)`，`right_w = w - left_w - 1`。
  - `80 ≤ w ≤ 109`：标准双栏，`gap = 0`，`left_w = clamp(w - 56, 24, 28)`，`right_w = w - left_w`。
  - `57 ≤ w ≤ 79`：窄双栏，`gap = 0`，`left_w = clamp(w - 39, 18, 24)`，`right_w = w - left_w`。
  - `20 ≤ w < 57`：单栏，只显示当前焦点面板，`tab` 在 Workspace / Request / Response
    间轮转，底栏提示切视图。
  - `w < 20` 或 `h < 4`：极限保护模式，关闭边框与浮层，仅显示核心列表与提示。
- **高度**：
  - `h ≥ 24`：标准切分（见上表）；多余高度优先给浏览态 Response 或编辑态 Request。
  - `14 ≤ h ≤ 23`：紧凑双栏；活动/编辑面板保底正文可见，非活动面板最小 3 行外框；
    Idle 态 Response 固定 3 行；编辑态 Request 至少 9 行。
  - `8 ≤ h ≤ 13`：退化为高度单栏模式，`tab` 在三视图间轮转。
  - `4 ≤ h ≤ 7`：隐藏 Top Bar，保留 Status 与当前面板。
  - `h < 4`：极限保护模式。
- **浮层钳位**：`overlay_width = min(preferred_width, max(20, w - 4))`，
  `overlay_height = min(preferred_height, max(6, h - 4))`；内容超高时内部滚动。
  终端小于 `20×4` 时拒绝打开模态/浮层并在状态行提示。

## 4. 请求浏览与编辑

### 4.1 浏览态

- 三个面板统一发送语义：`Enter` 发送当前请求（Workspace 焦点在文件夹行时折展）；
  `Space` 在可折叠容器行切换折叠，否则发送；请求树、Request、Response 焦点均可触发。
- Request 标签：`Params` / `Body` / `Auth` / `Headers`（含内置头计数与折叠分组）/
  `WS`（仅 `ws://`/`wss://` 请求）/ `Settings` / `cURL`。`[` / `]` 在当前面板标签间
  切换；鼠标点击标签不抢当前键盘焦点。
- `r` 循环切换响应视图（Body → Headers → Raw → Timeline）；Response 处于失败态时
  `r` 直接重试。`/` 在 Workspace 过滤树，在 Response 搜索正文。
- `y`：Workspace/Request 焦点复制脱敏 cURL；Response 焦点复制当前响应视图正文。
  `c`：打开居中 cURL 预览浮层（默认脱敏，`m` 切换显隐，`y` 所见即所得复制）。
- `e`：浏览态打开当前请求的历史浮层（编辑态仍由 `Ctrl+h` 跳 Headers 标签）；命令面板
  `Request History` 与 Response 面板标签行的 `History ▾` 按钮同样打开当前请求的历史浮层。
  顶栏 `[History]` 打开全部请求的历史浮层（两者复用同一浮层组件，见 5.6）。
- `\` / `Ctrl+\`：折叠 / 展开 Workspace 左栏（编辑态 `Ctrl+\` 可用，`Ctrl+w` 仍为文本格前删一词）；命令面板
  `Toggle Workspace Pane` 与 Workspace 顶边框 `[-]` 同样切换，详见 2. Workspace。
- Request / Response 内容行左侧固定预留 2 列光标槽：选中时只在槽内画 `> `，正文始终从槽后
  同一列开始，移动光标或切换焦点不会左移/右移 JSON 缩进与表格列。

### 4.2 就地编辑（`i` / `a`）

编辑表单画在右栏 Request 面板内（不盖模态浮层），左栏树保持可见，Response 保留在上方
对照。编辑状态分两层：字段导航（第 3 层）与单元格文本输入（第 2 层）。

- **字段导航**：`Tab`/`Shift+Tab` 或 `↑↓` 在 Name / Method / URL / Tabs / 各标签内容
  字段间移动；文本格按 `Enter` 进入文本输入，下拉/开关类按 `Space`/`Enter` 切换。
- **可编辑内容**：
  - `Name`（顶边框内嵌，空名在保存时从 URL 末段派生）、`Method`（可输入下拉，支持任意
    RFC 7230 tchar 方法名，≤32 位、统一大写；非法输入留在状态行红字）、`URL`
    （`Ctrl+p` 在 URL 框不再切换协议，协议切换走命令面板 `Toggle http/https`）。
  - `Params` / `Headers` 结构化 k/v：启用勾选、删除、常驻 `+ Add` 行（`Enter`/`Space` 新增，`Ctrl+n` 直接新增）、非文本编辑态 `←→` 在列间切换；内置请求头可折叠查看
    并单独禁用；`Ctrl+d` 删除当前行/重置单请求设置。
  - `Body`：8 种模式 `none / raw / json / xml / urlencoded / formdata / file / graphql`。
    `json`/`xml` 进入树节点编辑；`graphql` 分 Query 与 Variables 两块；`file` 与
    `formdata [File]` 支持文件选择器；`Ctrl+r` 在树文本回退时重新解析。
  - `Auth`：`none / bearer / basic / apikey`，敏感字段默认遮蔽，`m` 或 `[show secrets]`
    切换；API Key 支持 `header` / `query`。
  - `WS`：多行发送内容 + 预设列表（`Enter` 载入/保存预设，`Ctrl+d` 删除预设）。
  - `Settings`：单请求覆盖项（超时 / 连接超时 / 响应体上限 / `verify_tls` /
    `follow_redirects`），继承值暗灰，`Ctrl+d` 重置回 `(inherited)`；非法值留在编辑态
    并在状态行报错，不保存。
- **保存与退出语义**：
  - `Ctrl+s`：保存当前修改并**留在编辑态**（清除 `*` 脏标记）；
  - `Ctrl+Enter`（及兼容终端的 `Ctrl+j`）：保存并立即发送；工作区请求等落盘回执后发送；
  - `Esc`：层级退出——单元格输入先退回字段导航；根级无修改直接退出，有未保存修改弹
    `Unsaved Changes` 确认框（`s` 保存 / `d` 放弃 / `←→`/`tab` 选按钮 / `esc` 取消）。
- **新建请求 `a`**：直接进入编辑态并聚焦 Name；新请求挂到当前选中的文件夹节点（或当前
  请求所在文件夹节点，顶层为根），Name 是不透明字符串不再拆目录；空名保存时自动从 URL
  末段派生。文件夹的新建 / 重命名 / 移动通过命令面板（`ctrl+p`）输入，删除文件夹同样按
  `d` 二次确认。
- 保存不丢字段：`description`、请求级 `extra`、URL 其它字段、header/query 的
  `disabled`/`description`、同 mode body `extra`、不支持的 auth/body 原样保留。
- 未改动保存不重写文件；一次性只读入口（`mpost <file>`）保存只留内存草稿并在状态行说明。

### 4.3 请求体 JSON/XML 树编辑

- `json` / `xml` 与 `raw` 并列为一等模式，但落盘仍为 Postman 兼容的
  `mode: "raw"` + `options.raw.language: "json" | "xml"`；显式 json/xml 空正文也保留类型。
- 树模型支持：JSON 对象有序成员（允许重复键）、数组、字符串/数字/布尔/null、未加引号
  `{{var}}` 占位节点；XML 元素/属性/文本，并保留声明、DTD、注释、CDATA、PI。
- 交互：`↑↓` 选行、`←→` 切格（JSON key/type/value；XML tag/attr/text）、`Enter` 进入
  内联编辑/执行动作/切布尔、`Space` 折叠或打开类型菜单、`t` 打开类型菜单、`a` 新增、
  `Ctrl+d` 删除（根不可删）、鼠标点击格/类型徽标/折叠标记/动作行。
- 打开已有文本不立即重排；只有首次结构改动才按规范 2 空格序列化写回正文。解析失败或
  超出容量（>256KB 或超深）时保留原文回退普通文本编辑，`Ctrl+r` 可重新解析回树。
- JSON 树深度上限 128；响应 JSON 预览解析深度上限 64。

### 4.4 自定义 HTTP 方法与方法校验

- 方法字符串贯通 collection、curl、runner、http_client；TUI 下拉为「可输入下拉」：
  7 项标准候选可选，也可直接键入自定义方法；下拉打开时键入字符会关闭下拉并插入缓冲。
- `←→` 在 Method 字段内移动光标，不再轮转候选；`Space`/`Enter`/`↓` 打开菜单。
- 方法名校验只此一处（`collection/method.mbt`）：1..=32 个 RFC 7230 tchar，空串回退
  `GET`，非法输入在 TUI 留在编辑态，http_client 发送前兜底抛 `InvalidMethod`。
- `Content-Length: 0` 仅对 `POST/PUT/PATCH` 自动补；自定义方法 301/302/303 重定向沿用
  保守降级为 `GET`。

### 4.5 文件选择器与导入选择器

`o` 导入选择器与 `file`/`formdata[File]` 文件选择器共用单层目录浏览模型：

- 列表展示 `../`、当前目录的子目录（`name/`）、可确认的文件；Windows 盘符根额外列出
  `C:/`、`D:/` 等可用盘符，支持跨盘切换，`C:/` 的 `../` 留在本盘。
- 标题显示当前目录绝对路径；`Enter` 在目录行进入目录并请求新列表（浮层不关闭），在
  文件行则确认回填/触发导入；目录本身不能作为最终确认值。
- 手输路径优先于高亮候选；支持相对路径、`../` 与 `{{var}}` 模板。导入选择器还可直接
  粘贴 `curl ...` 命令（提示行变 `curl:`，`Enter` 解析为原生请求落盘，不写导入快照）。
- 列表上限 50 条，跳过隐藏项与 `_build`；目录不可读时返回只含 `../` 的列表不崩溃。

## 5. 工作区、环境与浮层

### 5.1 工作区树与导入摘要

- 启动路由：无参且全新空工作区展示居中的 `Welcome to mpost` 引导卡（`o` 导入 / `a` 新建 /
  `v` 环境 / `s` 设置 / `ctrl+p` 命令面板 / `?` 帮助 / `q` 退出）；已有请求、已有配置或
  带文件/stdin 参数启动直接进入工作台（后者只读）。
- 删除请求 `d` 弹居中确认框，默认高亮 `[Cancel]`，仅 `y` 确认。
- 导入完成后展示 `Import Completed` 摘要浮层（请求/文件夹/环境/断言计数与 warning 明细，
  `Tab`/`←→` 切 `[View Details]`/`[Close]`，`Enter` 激活，`Esc`/`q` 关闭）；
  浮层外部点击可关闭只读浮层。

### 5.2 环境与全局变量管理器（`v`）

- 居中分栏浮层：左侧 `(none)` + 环境文件列表（`[active]` / `[missing]` / `[error]` 标记），
  右侧实时预览当前光标环境的变量、Workspace Globals 的覆盖关系与动态内置变量。
- `↑↓`/`jk` 移动（`Tab` 在环境列表与 Globals 间切焦点），`Enter`/`Space` 激活选中环境
  （或切回 `(none)`），`e` 编辑选中环境或 Globals，`a` 新建环境（名称小写
  `[a-z0-9_-]{1,64}`，查重），`d` 删除确认（`y` 确认），`m`/`[show secrets]` 切换 Secret
  明文，`Esc` 关闭并重置显隐。
- 环境操作串行（`env_busy`），在途时重复提交被忽略并提示；激活/保存/删除后只替换
  collection 与变量并刷新详情，不清响应缓存、折叠、草稿与滚动位置；删除 active 环境会
  清空 `active_env`。
- 结构化变量编辑器（`e`）：`Key / Value / [secret]` 表格，`↑↓` 选行、`Tab`/`←→` 切列、
  `Enter` 进入单元格编辑或切换/新增、`Space` 置/取消 Secret（焦点在删除列时删除）、
  `Ctrl+d` 删行、`Ctrl+s` 保存、`Esc` 取消；支持粘贴多行 `KEY=VALUE` 批量导入。
  Secret 变量默认以 `*` 遮蔽，`m`/`[show secrets]` 显示；保存写回 `type: "secret"`。

### 5.3 Workspace Settings（`s` / `[Settings]`）

- 浮层字段：`timeout_ms`、`connect_timeout_ms`、`max_body_bytes`、`verify_tls`、
  `follow_redirects`、`Path Display`（`auto` / `cwd` / `home` / `abs`）与完整工作区路径。
- `↑↓`/`jk`/`Tab` 选字段；数值字段只接受数字；布尔与路径模式用 `Space`/`Enter`/`←→`
  切换；`Ctrl+s` 保存（写 `workspace.json.settings`），`Esc` 取消。非法值留在浮层内
  给一行红字，不关闭也不写盘。

### 5.4 Cookie 管理器（`b`）

- 居中浮层列出与发送器共享的内存 Cookie Jar 条目，按 domain 排序分组（每行显示
  domain / path / `name=value` / 过期 / Secure / HttpOnly）；值默认 `****` 遮蔽，
  `m` 切换明文；`HttpOnly` 仅作标记展示，客户端允许查看与编辑。
- `↑↓`/`jk` 选择，`a` 新增，`e`/`Enter` 编辑，`d` 删除（`y` 确认），`X` 清空全部
  （`y` 确认），`Esc` 关闭；关闭/取消不丢已保存到 jar 的修改。
- 编辑表单字段：Name / Value / Domain / Path / Expires（epoch 毫秒，空=session）/ Secure /
  HttpOnly / SameSite；`↑↓`/`Tab` 换字段，布尔用 `Space`/`Enter`/`t/f`，`Ctrl+s` 校验并
  保存，`Esc` 取消；非法值留在浮层底部红字，不写 jar。
- 管理器直接读写共享内存 `CookieJar`（纯逻辑、非磁盘 IO），`mpost <file>` 只读入口也能用；
  工作区会话启动加载 `.mpost/cookies.json`、退出时写回；响应带 `Set-Cookie` 时状态行提示
  `stored N cookie(s)`。

### 5.5 命令面板、cURL 预览与其他浮层

- **Command Palette（`Ctrl+p`）**：模糊筛选中英文字符串（子序列）——请求动作、cURL 预览/
  复制（含显式含密钥复制）、导入、Cookie 管理器、环境管理、设置、响应视图、Response
  History、折行/停流、主题（Dark/Light/High-Contrast）、无障碍光标、帮助/退出，以及
  按名称跳转环境与请求。
- **cURL 预览（`c` / 点 cURL 标签）**：居中只读浮层，顶部右侧并排 `[Copy]` 与
  `[Show secrets]` / `[Hide secrets]`；默认脱敏（Secret 变量 → `${VAR}`，
  认证/`Authorization`/`Proxy-Authorization`/`Cookie`/`X-API-Key` 字面量 →
  `<REDACTED>`，普通 `{{var}}` 保留）；`m`/`[Show secrets]` 切换后 Secret 变量展开为
  实际值（普通 `{{var}}` 仍保留），`y`/`[Copy]` 按当前所见内容复制，`↑↓`/`PgUp/PgDn`
  滚动，`Esc`/`q`/`c` 关闭。
- **Help（`?`）**：分组键位对照，`Esc`/`q`/`?` 关闭；按其他业务键时先关闭再执行（不吞键）。
- **确认框**：退出确认默认 `Cancel`；未保存确认默认 `Cancel`；删除确认默认 `Cancel`。
  浮层/模态严格拦截键盘与鼠标，不穿透到底层。
- **剪贴板**：`y` 复制先尝试系统命令（`pbcopy`/`clip`/`wl-copy`/`xclip`/`xsel`），不可用
  时回落 OSC 52；失败在状态行提示。

### 5.6 请求历史浮层（`e` / 顶栏 `[History]`）

- 覆盖主体区域的大浮层，条目按时间倒序（最新在顶部）。顶栏 `[History]` 汇总工作区所有请求的历史
  文件（`.mpost/history/<id>.json`）合并展示（无历史时显示 `(no history yet)`，无需选中
  请求）；`e`、命令面板 `Request History`/`Response History` 与 Response 面板
  `History ▾` 只展示打开时选中的当前请求（没有历史时显示 `(no history for this request)`，
  没有选中请求时打开浮层并提示 `Select a request in Workspace to view its history.`，不在
  状态行报错）；不生成空文件，有 warning 时在浮层顶部提示。
- 左侧列表（宽屏）按本地日期 `YYYY-MM-DD` 分组分隔：单请求模式精简显示彩色状态圆点 `●`、
  本地时间 `HH:MM:SS` 与耗时，尽量把宽度留给右侧；全局模式额外显示 HTTP 方法与请求名。
  右侧详情（按 `Tab`/`Enter` 切换列表/详情）展示请求行（方法 + 请求名 + 完整 URL）、
  `Status` + 耗时、`Time`（`YYYY-MM-DD HH:MM:SS`）+ `Env`、完整 `Error`、流结束说明、
  `Headers` 与 `Body` 摘录（截断标明 `(truncated)`）；所有展示文本渲染前清洗 C0/C1/DEL 控制字符。
- 浮层覆盖主体区域（80×24 下为 76×20，四周仍露出底层界面以提示还有内容）；列表与详情
  超出视口时显示滚动条，详情带 JSON 美化、折行/不折行切换（`w` 或点击 `[wrap]` / `[nowrap]` 徽标），
  不折行时 `←→`/`hl` 横向滚动长行。
- 按键：`↑↓`/`jk` 选条目或滚动详情，`PgUp`/`PgDn`/`Home`/`End` 按当前焦点滚动列表或详情，
  `Tab` 切换列表/详情焦点，`w` 切换自动折行，`←→`/`hl` 在详情焦点下横向滚动长行，`y` 复制当前条目完整
  详情文本（沿用剪贴板/OSC 52 回落，不受可见窗口影响），`Esc`/`q`/`e` 关闭；
  滚轮与点击同样按焦点滚动/切换，模态拦截鼠标与按键不穿透。
- 历史详情是**已存结果查看**：历史浮层不回填到 Response 面板、不重新发送（`e`、顶栏
  `[History]`、命令面板 `Request History`/`Response History` 与 Response 面板 `History ▾`
  都打开同一浮层组件），不改写当前响应缓存；重试/重发仍走 `Ctrl+r`/`Enter`。
- 采集与加载：每次发送分配唯一发送序号并在结束时只消费一次；普通响应在 `Completed` 记录，
  请求失败在 `StreamEnd::Failed` 记录，SSE/WebSocket 在流结束（含 `x` 用户停止补记）记录摘要
  （首尾入站内容、入站事件/帧数、握手状态与结束说明）；迟到事件不会覆盖新发送或重复记录。
  TUI 保留按请求键索引的内存缓存，工作区请求首次打开历史时按需发 `LoadHistory`，顶栏全部
  历史首次打开时发 `LoadAllHistory` 扫描合并全部历史文件，发送完成
  后按裸 `request_id` 串行排队发 `RecordHistory`，退出时等待在途并排空队列；一次性入口
  只保留内存历史，不落盘。
- Response 面板首行右侧始终提供 `History ▾` 按钮（完整显示、不截断；面板足够宽时显示；
  响应尚为 `Idle` 时也可点击）：点击打开当前请求的居中历史浮层（不改写 Response 面板的
  当前响应，`Idle` 时也不展开 3 行锚点卡片）；浮层按键与历史浮层一致，`Esc`/`q`/`e`
  关闭，打开期间模态拦截按键与鼠标；命令面板
  `Response History` 同样打开该浮层。

## 6. 响应区与流式生命周期

- **状态**：`Idle`；`Sending`（Spinner + 耗时）；`Success`（状态码着色、耗时、大小、
  来源环境）；`Failed`（结构化错因 + `ctrl+r` 重试 / `i` 编辑 / `v` 检查环境 / `r` 切视图）；
  SSE `Streaming`（事件计数/字节数/停止）；WS `Connected`（消息数/字节数/断连）。
- **视图**：
  - `Body`：JSON/XML 树形折叠与语法着色（JSON 深度 ≤64）；二进制显示前 512 字节
    hex dump；文本按行展示；未定义变量等标记明确。
  - `Headers`：响应头列表；`Raw`：原始报文（SSE/WS 为日志/报文）；`Timeline`：生效设置、
    请求/响应过程与警告。
- **大响应与长行**：默认预览 64KB，按 `m` 每次 +64KB（UTF-8 边界对齐）；响应行缓存仅在
  响应/视图/折叠/折行/宽度/预览上限变化时失效；`w` 切换软折行，关闭时非折叠行可用
  `←→`/`hl` 每次 8 列水平滚动；JSON 大文本 >256KB 或非 `{`/`[` 开头跳过解析按文本渲染。
- **SSE**：响应头 `Content-Type: text/event-stream` 自动进入增量流；事件逐条追加，保留
  最近 2000 条（丢弃计数提示）；`x` 停止当前流，`Enter`/`Space` 在流进行中按上下文处理；
  空流时 `x` 提示 `no running stream`。
- **WebSocket**：见 [websocket.md](websocket.md)。握手/timeline 与普通响应一致；日志保留最近 2000 条，
  从末条自动跟随，手动上滚解除跟随。
- **并发**：响应、SSE 流、WS 连接按请求键分别保存，多请求后台流互不覆盖；切换请求不
  丢响应缓存。

## 7. 终端生命周期与输入协议

- **进入/退出**：启动时先探测控制终端；无 `/dev/tty` 不输出切屏序列，只打一行错误并退 2。
  进入 alternate screen 后成对 defer 恢复（鼠标跟踪、bracketed paste、键盘协议、raw mode、
  光标、alt screen）；正常退出、输入流断开与可捕获的抛错/取消路径都幂等还原。
  `SIGINT` / `SIGTERM` / `SIGHUP` 由 `moonbitlang/async` 默认作为全局取消信号处理，
  会触发上述 `defer` 还原终端并在取消保护内写回 Cookie Jar 与历史队列；
  进程级硬 panic（MoonBit panic 为 abort，不跑 defer）或 `SIGKILL` 无法被进程内
  defer 拦截，属于已声明的边界。
- **输入协议**：
  - 鼠标：SGR mouse tracking；滚轮只滚鼠标所在面板、不抢焦点；`Ctrl`+左/右键切换焦点。
  - 粘贴：bracketed paste 成对开关；多行粘贴进入当前输入框（单行字段换行转空格），
    浏览态粘贴 `curl` 命令直接打开导入选择器并预填。
  - `Ctrl+Enter`：启动时推入 kitty keyboard protocol 的 `disambiguate` 标志
    （`CSI >1u` / `CSI <1u`）；Windows 额外开启 win32-input-mode（`CSI ?9001h/l`）。
    旧终端兼容：`Ctrl+j`（`0x0A`）与物理 `Ctrl` + `Enter`（Win32 `GetAsyncKeyState`）同样
    触发保存并发送。
  - `Ctrl+s` 依赖 raw 模式关闭 `IXON` 流控，不再被系统暂停信号吞掉（`Ctrl+p` 不受 `IXON` 影响）。
  - 事件分层：`Ctrl+C` 退出（读事件任务遇到终端错误/EOF 时关闭事件队列，主循环也会
    退出并还原终端）→ 确认框/浮层 → 文本输入态 → 结构化编辑态 → 面板浏览 → 全局快捷键；
    高优先级消费后不向下穿透。
- **事件与渲染**：主循环异步读事件；请求/保存/导入在独立任务中执行，回执带回新
  collection；画帧只重绘脏格，窗口化渲染长列表/长响应。

## 8. 视觉与无障碍

- 语义色限定在少量强调色（青：焦点/自定义/连接；绿：成功/安全方法；黄：编辑/3xx/
  流式；红：错误/4xx/5xx/危险方法）；其余用终端默认前景与暗灰。
- 非颜色冗余标识：焦点标题 `▸` + 加粗、激活标签 `▸`、编辑态 `(editing)`/`*`、覆盖项
  `[custom]`、选项 `[auto]`、成功/失败 `✓`/`✗`、`WS` 徽标等。
- 主题：DSL 提供 Dark / Light / High-Contrast，经命令面板切换；`NO_COLOR` 非空时剥除
  ANSI 颜色但保留加粗/暗灰/下划线/反显；`--accessible` 或 `MPOST_ACCESSIBLE=1` 开启
  ASCII 安全符号与跟随当前行的终端硬件光标。
- CJK/宽字符按显示宽度对齐与截断；画布写入时清洗 C0/C1/DEL 控制字符防止转义注入。
- 窗口最小保护：小于 `20×4` 时关闭边框/浮层并提示放大窗口；模态打开前检查可用空间。

## 9. 性能与资源上限

- 请求/保存/导入/解析在异步任务中执行，画帧路径无同步阻塞；按键响应不等待网络。
- 响应行缓存与增量脏格重绘；长列表/长响应按视口窗口化切片。
- 资源上限：响应预览初始 64KB、每次 +64KB；二进制预览 512 字节；SSE/WS 日志各保留最近
  2000 条；JSON 树深度 ≤128；变量展开深度 ≤32、输出 ≤4MB；请求体文件/formdata 8MB；
  导入文件 32MB；详细网络限额见 [security.md](security.md)。

## 10. 代码分层

- `tui/app.mbt`：`AppState` 与主循环接线、effect 派发、模态状态转移。
- `tui/keys.mbt` / `mouse.mbt` / `focus.mbt`：按键与鼠标动作表、文本态与编辑态输入处理。
- `tui/layout.mbt` / `render.mbt` / `overlay.mbt` / `detail_view.mbt` / `editor_view.mbt` /
  `body_tree_view.mbt` / `tab_strip.mbt` / `components.mbt`：布局与渲染。
- `tui/editor.mbt` / `body_tree.mbt` / `body_tree_editor.mbt` / `settings_editor.mbt` /
  `env_editor.mbt` / `env_manager.mbt` / `cookie_manager.mbt` / `cookie_view.mbt` /
  `palette.mbt` / `importer.mbt` / `file_picker.mbt`：纯状态模型与编辑器。
- `tui/screen.mbt` / `style.mbt` / `width.mbt` / `terminal.mbt` / `alt_screen.mbt` /
  `clipboard.mbt`：终端画布、样式、显示宽度与输出。
