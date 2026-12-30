# `mpost` TUI 页面与交互设计规范（修订版）

> **文档状态**：完整页面、交互与工程约束设计规范（**仅设计文档，未改动任何代码**；已对照当前仓库实现与 [keymap.md](keymap.md)、[ctrl-enter-spec.md](ctrl-enter-spec.md)、[security.md](security.md) 及 [moon.mod](../moon.mod) 完成一致性修订）。
> **核心原则**：
> - **一次运行**：启动即进入完整单屏工作台，浏览、编辑、发送、流式监控、环境切换在会话内闭环完成。
> - **随时可导、入口克制**：通过 `o` 导入 Postman Collection / OpenAPI / cURL，资产并入同一棵请求树，日常工作区不被导入 UI 干扰。
> - **一等环境管理**：多环境（Environments）与工作区全局变量（Workspace Globals）收拢为顶栏一等入口，支持作用域覆盖预览与一键切换。
> - **单请求与全局分层配置**：单请求支持就地编辑与独立 `Settings`；全局配置收拢到顶栏 `[Settings]`，避免分散入口。
> - **克制、一致、可访问**：去掉面板编号与冗余装饰；全 TUI 按键标识（单字母、组合键与功能键）**统一小写**；专业术语规范统一；不以颜色作为唯一状态表达；支持全尺寸响应式与无障碍访问。

---

## 1. 为什么要做「减法」与「规范化」

对照现网界面与初版草稿，主要存在两类问题：
1. **视觉噪音过多**：左框闭合右框不闭合、中间 1 列断缝、Tab 满屏 `[+ body (raw)] [- headers (1+6)]` 方括号和加减号、`80×24` 下请求区总高 6 行（去掉 URL / Tab / 分隔线后正文仅剩约 3 行）、弹窗铺满 `78×22`、状态行带 `Tip:` 且反复出现 `[POST]` / `[200]`。
2. **交互与工程边界未闭合**：面板强行暴露 `1 / 2 / 3` 编号；全局入口散落且单字母大小写混用（`v/V`、`s/S`、`P`）；缺少上下文按键优先级、单调连续宽度/高度降级规则、性能与终端兼容约束。

**修订方向：视觉上做减法，交互上建状态机，工程上以约束驱动布局。**

---

## 2. 整体画面设计（80×24 基准）

整个屏幕由 **Top Bar（80 列）+ 左栏 `Workspace`（外宽 24 列，内宽 22 列）+ 右栏上下两块闭合圆角卡片（外宽 56 列，内宽 54 列）+ 动态 Status Bar（80 列）** 组成，行高精确对齐 24 行、列宽精确对齐 80 列（`24 + 56 = 80`，下图中 `行N  ` 仅作行号标注）：

```text
行0   mpost v0.2.0   ~/repo/.mpost   env: dev                               [Settings]
行1   ╭─ ▸ Workspace ────────╮╭─ Request · /auth/login ──────────────────────────────╮
行2   │ ▾ auth               ││ POST  https://127.0.0.1:8080/auth/login       [Send] │
行3   │   login        POST  ││ Params   ▸ Body   Auth   Headers (8)   Settings      │
行4   │   refresh      POST  ││ {                                                    │
行5   │ ▸ users              ││   "user": "alice",                                   │
行6   │ ▸ orders             ││   "role": "admin",                                   │
行7   │   health       GET   ││   "remember": true                                   │
行8   │   ws-chat      WS    ││ }                                                    │
行9   │                      │╰──────────────────────────────────────────────────────╯
行10  │                      │╭─ Response ─────────── ✓ 200 OK · 12ms · 110 B · dev ─╮
行11  │                      ││ ▸ Body   Headers (5)   Raw   Timeline       wrap:on  │
行12  │                      ││ ▾ {                                                  ┃
行13  │                      ││     "token": "eyJhbGciOiJIUzI1Ni...",                ┃
行14  │                      ││     "expires_in": 3600,                              │
行15  │                      ││     "user": {                                        │
行16  │                      ││       "id": 42,                                      │
行17  │                      ││       "active": true                                 │
行18  │                      ││     }                                                │
行19  │                      ││   }                                                  │
行20  │                      ││                                                      │
行21  │                      ││                                                      │
行22  ╰──────────────────────╯╰──────────────────────────────────────────────────────╯
行23  tab 切区  enter 发送  i 编辑  / 搜索  ctrl+p 命令  ? 帮助  q 退出            2/7
```

> 说明：示例响应 JSON（含缩进与换行）按 UTF-8 计为 `110 B`，与顶边摘要一致；`Headers (8)` 表示已启用请求头总数（自定义 2 + 内置 6，已禁用项不计入）；右下角 `2/7` 表示当前选中行在**可见树行**中的位置（可见行总数 7，当前高亮第 2 行 `login`）。

### 2.1 基准行高分配（80×24）

严格区分外框总行数与正文可用行数，避免浏览态与编辑态算术冲突：

| 区域 | 浏览态（有响应） | 编辑态 | Idle 态（未发送） | 说明 |
|---|---:|---:|---:|---|
| **Top Bar（行 0）** | 1 | 1 | 1 | 固定 1 行 |
| **Workspace（左栏）** | 22（行 1~22） | 22（行 1~22） | 22（行 1~22） | 含上下边框（内容 20 行） |
| **Request（右上）** | 9（行 1~9，正文 5 行） | 15（行 1~15，正文 11 行） | 19（行 1~19，正文 15 行） | 含上下边框 + URL 行 + Tab 行 |
| **Response（右下）** | 13（行 10~22，正文 10 行） | 7（行 16~22，正文 4 行） | 3（行 20~22，正文 1 行 `Idle`） | 浏览/编辑含上下边框 + Tab 行；Idle 态无 Tab 行 |
| **Status Bar（行 23）** | 1 | 1 | 1 | 上下文动态快捷键 + 可见行计数 |
| **合计** | **24** | **24** | **24** | 严丝合缝（`1 + 9 + 13 + 1` / `1 + 15 + 7 + 1` / `1 + 19 + 3 + 1`） |

### 2.2 一眼可见的设计约束

1. **去掉 `[1]` `[2]` `[3]` 面板编号，双通道表达焦点**：
   - 谁处于焦点，由**边框颜色 + 标题焦点符号/高亮**共同表达：
     - 普通面板：暗灰色边框 + 普通标题；
     - 当前焦点：亮青色边框 + 标题前 `▸` + 加粗标题（无颜色终端仍可清晰辨认）；
     - 正在编辑：亮黄色边框 + 标题后缀 `(editing)`（同时保留焦点前导 `▸`）；
     - 未保存修改：请求路径后缀 `*`（如 `Request · /auth/login *`）。
2. **左栏 `Workspace` 纯净且防截断**：
   - 基准外宽 24 列（内容 22 列），取消底部横线和杂项按钮，全部高度留给目录和请求树。
   - 文件夹目录树设置最大缩进深度（最多 3 级视觉缩进），避免深层目录挤压请求名称。
   - 长名称使用 1 列省略号 `…` 截断（不支持 Unicode 时回退 `...`；注：现网 `tui/width.mbt` 的 `truncate_to_width` 使用 3 列 ASCII `"..."`，需一并改造）；选中行用整行背景高亮，并在 Request 标题栏显示完整路径 `/folder/.../name`。
   - **HTTP Method 规范展示（禁止自造缩写）**：不得引入 `PAT` / `DEL` 等不统一缩写；方法列保持右对齐标准名词（`GET` / `POST` / `PUT` / `PATCH` / `DELETE` / `HEAD` / `OPTIONS`），列宽沿用现网 `tui/render.mbt::method_badge_width` 口径按当前可见最长方法动态取 `4~8` 列（超过 8 列的自定义方法截断加 `…`；窄屏右栏不足时优先截断请求名称保留完整方法名）。
   - **`WS` 派生徽标**：仓库内 WebSocket 由 `ws://` / `wss://` URL scheme 决定（见 `cmd/mpost/main.mbt`），底层 `http_method` 仍为 HTTP 方法；树行右侧的 `WS` 属于派生展示徽标，不改变存储层字段。
3. **Top Bar（行 0）信息层级与点击边界**：
   - 展示内容：`mpost v0.2.0`（与 [moon.mod](../moon.mod) 版本号保持一致：因 MoonBit 不自动导出 `moon.mod` 为编译期常量，需在 `cmd/mpost` 集中定义版本常量并通过校验脚本/测试与 `moon.mod` 同步；**待改造**：现网 `tui/render.mbt` 硬编码了 `"mpost v0.1.0"`；窄于 80 列时优先省略版本号）+ `<Workspace 路径>` + `env: <环境名>` + `[Settings]`。
   - **职责区分不重复**：
     - 点击路径：打开路径显示模式切换（或在 `Workspace Settings` 内切换 `auto` / `cwd` / `home` / `abs`）；
     - 点击 `env: <name>` 或按 **`v`**：打开 Environments 管理浮层；
     - 点击 `[Settings]` 或按 **`s`**：打开 Workspace Settings 浮层。
4. **去掉多余横线、方括号与 Tab 栏溢出保护**：
   - Request 标题和 Response 状态摘要直接嵌进各自圆角框顶边；
   - Tab 行去掉 `[+ ...]` / `[- ...]` 方括号，激活 Tab 使用亮色 + 下划线 + 前导标记 `▸`，非激活 Tab 使用暗灰色；
   - 当 Tab 行宽度超过面板内宽（如 `ws://` 请求增加 `WS` Tab、`Headers (100)`，或窄双栏 `57 ≤ w ≤ 79` 内宽最低 37 列）时，保留激活 Tab 可见并通过 `request_tab_hscroll` / `response_tab_hscroll` 横向滚动（边缘展示 `‹` / `›` 溢出指示）；Response 窄于 52 列时自动收窄间距或将 `wrap:on` 简写为 `w:on`（过窄时转由底栏显示），禁止截断或挤掉激活 Tab。
5. **动态 Status Bar（行 23）**：
   - 去掉 `"Tip:"` 前缀和末尾重复的 `[POST]` / `[200]`；
   - **实时随当前上下文更新可用快捷键**（焦点面板、编辑态、表格、弹窗、单栏模式各有对应提示）；右侧仅保留**可见树行进度计数**（如 `2/7`；单栏切到 Request/Response 时改为当前面板滚动位置或行计数）。

---

## 3. 启动路由与核心原则落点

### 3.1 启动路由规则（版本展示 & 跳过首页）

根据启动参数与工作区状态决定首屏视图，避免老用户或带参启动被引导页打断：

> **实现说明**：现网 `cmd/mpost/main.mbt` 无参启动若无 `.mpost/` 会自动创建空 `.mpost/workspace.json`，因此判定「全新空工作区」时不能仅检查目录是否存在，而应检查 `requests == 0` **且** `env/` 目录为空 **且** `workspace.json` 的 `name == ""`、`active_env is None`，且 `variables` / `settings` / `sources` 均为默认空态。此外 `--version` 为**待新增 CLI 参数**。

| 启动条件 | 首屏行为 | 版本信息展示 | 说明 |
|---|---|---|---|
| `mpost run ...` | 跳过整个 TUI | CLI 输出（`--version` 待新增） | 批量运行子命令，按断言结果退出 |
| `mpost <file>` / `mpost -`（携带文件或 stdin 参数） | **跳过首页**，直接进入三栏工作台 | Top Bar 显示 `mpost v0.2.0` | 默认选中第 1 条请求；仅当文件内 0 条请求时在右侧显示只读空提示，禁写工作区（`a` / `d` / `o` / `v` / `s` 不落盘并提示只读） |
| 无参启动，工作区已有请求（`requests > 0`） | **跳过首页**，直接进入三栏工作台 | Top Bar 显示 `mpost v0.2.0` | 默认选中上次/第 1 条请求，直接可发送与编辑 |
| 无参启动，`requests == 0`，但存在既有自定义配置（`env/` 非空，或 `name`/`active_env`/`variables`/`settings`/`sources` 非默认空态） | **跳过全屏引导卡**，进入三栏工作台 | Top Bar 显示 `mpost v0.2.0` | 右侧 `Request` 空白区显示轻量提示 `o import · a new`，保留顶栏 `env` 与 `[Settings]` 可见；进入工作台后若删至 0 条请求亦停留此视图，不退回引导卡 |
| 无参启动，全新空工作区（`requests == 0` 且无既有自定义配置） | 显示 **Home / Get Started 引导卡** | 引导卡标题与 Top Bar 均显示 `v0.2.0` | 新手 30 秒内完成首次导入、新建或配置 |

#### 首次启动空工作区引导卡（56×13，所有单字母小写、术语规范）

```text
╭─ Welcome to mpost v0.2.0 ────────────────────────────╮
│                                                      │
│  This workspace has no requests yet.                 │
│                                                      │
│    o       Import Postman / OpenAPI / cURL           │
│    a       New Request                               │
│    v       Environments & Globals                    │
│    s       Workspace Settings                        │
│    ctrl+p  Command Palette                           │
│    ?       Help                                      │
│    q       Quit                                      │
│                                                      │
╰──────────────────────────────────────────────────────╯
```

### 3.2 导入体验（随时可导，入口克制）

- 按 **`o`** 打开居中导入选择器（支持手输路径、目录浏览、直接粘贴 `curl ...` 命令）。
- **导入后结构化反馈**：不能把「文件读取成功」等同于「100% 无损转换」。导入 Postman、OpenAPI 或 cURL 后，展示居中摘要报告（`46×9`）：
  ```text
  ╭─ Import Completed ─────────────────────────╮
  │  ✓ Imported       42 requests              │
  │    Folders        6                        │
  │    Environments   3 (planned)              │
  │  ! Warnings       2 (scripts skipped)      │
  │                                            │
  │              [View Details]  [Close]       │
  │  enter 确认  tab 切按钮  esc/q 关闭        │
  ╰────────────────────────────────────────────╯
  ```
- > **待扩展后端能力**：现网 `workspace/import.mbt::import_source` 暂不导入 Postman 环境文件，也不返回结构化导入警告（`SyncReport::warnings()` 仅覆盖启动同步时的缺源/重导失败）；且 `collection/script.mbt` 已将部分 test script 转为 `assertions`，并非全部 skipped。实施时需扩展导入报告结构以区分「已转断言 / 已跳过脚本 / 复杂 `$ref`」。
- 导入完成后资产直接并入 `Workspace` 请求树；用户可随时再次按 `o` 追加导入，但日常主界面不常驻导入入口。

### 3.3 多环境管理（Environments & Workspace Globals）

通过顶栏 `env: <name>` 或小写 **`v`** 打开居中分栏浮层（合并原 `v` 与 `V` 两个入口，期望尺寸 `70×14`）：

```text
╭─ Environments ─────────────────────────────────────────────────────╮
│  Environments        │  Variables in "staging"     [show secrets]  │
│    dev      (active) │   BASE_URL   https://staging.api.example    │
│  ▸ staging           │   TOKEN      ****8f2a  (secret)             │
│    prod              │                                             │
│    (none)            │  Workspace Globals                          │
│                      │   ORG_ID     acme-corp                      │
│                      │   BASE_URL   (overridden by env)            │
│                      │                                             │
│                      │  Dynamic Builtins (read-only)               │
│                      │   {{$guid}}  {{$timestamp}}  {{$randomInt}} │
├──────────────────────┴─────────────────────────────────────────────┤
│ ↑↓/jk 预览 enter 激活 e 编辑 a 新建 d 删除 tab 全局 m 显隐 esc 关  │
╰────────────────────────────────────────────────────────────────────╯
```

> 说明：`▸` 严格标识**当前光标/正在预览的行**（图中正在预览 `staging`）；`(active)` 严格标识**当前已激活生效的环境**（图中 `dev`），两者不再混淆。右侧 `(overridden by env)` 始终相对**左侧当前正在预览的环境**实时计算；`tab` 在左侧环境列表与右侧 `Workspace Globals` 间切焦点，聚焦 `Workspace Globals` 时按 `e` 直接编辑全局变量；按 **`m`** 或点击 `[show secrets]` 切换 Secret 明文显示（关闭浮层自动重置为隐藏）。

- **变量解析优先级**（对齐当前 `collection/variable.mbt`，从低到高覆盖，适用于 URL / Query Params / Headers / Body / Auth）：
  `动态内置变量 ({{$guid}} / {{$timestamp}} / {{$randomInt}})` → `Workspace Globals (collection.variables)` → `Environment Variables (active env)` → 最终请求。
  - 保留既有**循环引用检测**（`VarError::Circular`）与展开预算限制；未定义变量保持原样并逐段标红提示。
  - *注：当前代码库不存在 `Request Variables` 层；若后续引入，再作为最高优先级插入。*
- **敏感变量隔离（待新增能力）**：当前仓库仅对 `Auth` 字段做了默认遮蔽（见 [security.md](security.md)），变量层仅在序列化时透传 `Variable.type_ = Some("secret")`。后续需扩展变量层与编辑器对 Secret 变量的遮蔽：
  - **结构化 Secret 编辑**：由于现网 `tui/env_editor.mbt` 的纯 `KEY=VALUE` 多行文本无法表达 `type: "secret"` 元数据，按 `e` 编辑环境或 `Workspace Globals` 时采用结构化 `Key / Value / [secret]` 表格编辑（`space` 切换 Secret 标记、`ctrl+d` 删行、`enter` 加行/改值、`ctrl+s` 保存并写回 `type: "secret"`，同时保留粘贴多行 `KEY=VALUE` 批量导入能力）；
  - 标记为 Secret 的变量默认以 `****` 遮蔽（可显示尾 4 位辅助辨认或纯 `****`，并提供 `[show secrets]` / `m` 显式切换开关），禁止写入明文日志与调试导出；
  - **cURL 预览与导出默认脱敏（有别于现网 `y` 行为）**：
    - **脱敏作用域边界**：现网 `curl/emit.mbt::curl_of` 接收未插值的 `Request` 并保留 `{{var}}` 占位符。为避免破坏命令可执行性，**普通非 Secret 变量（如 `{{BASE_URL}}`）在导出时保持原样**；仅对标记为 `secret` 的变量占位符（导出 `${VAR}` 或 `<REDACTED>`）以及硬编码在 `Auth` 字段或已知敏感请求头（如 `Authorization`、`Proxy-Authorization`、`Cookie`、`X-API-Key`）中的字面量凭据导出 `<REDACTED>`；
    - **状态栏明确反馈**：`y` 复制脱敏版后提示 `✓ copied curl (secrets redacted · ctrl+p to include)`；
    - **所见即所得与显式明文出口**：在 `c` 预览浮层主动切换 `[show secrets]` 后按 `y` 可直接复制当前看到的明文命令（此时对 Secret 变量按当前激活环境展开或保留明文凭据）；也可通过命令面板 `Copy cURL (include secrets)` 显式复制（实施时需同步更新 [security.md](security.md)）。
- **环境切换一致性**：
  - 切换 `env` 后，同步重算当前 `Request` 中的 `{{var}}` 解析与未定义校验（未定义变量逐段以红色下划线 + `?` 标记提示）；
  - 若旧 `Response` 来自其他环境，顶框保留来源环境名并标记过期（如 `✓ 200 OK · 12ms · 110 B · dev (stale)`），防止误将旧环境结果当成当前环境结果；
  - 若切换环境时有请求正在发送，明确提示并保持原请求上下文直到返回，不串台。

### 3.4 单请求就地编辑与独立配置

每一条请求在右上 `Request` 卡片内平等支持**就地编辑（`i`）**与**单请求配置（`Settings` Tab）**：

#### A. 编辑态（80×24 完整布局：左栏保持 24 列，Request 扩至 15 行，Response 缩至 7 行）

```text
行0   mpost v0.2.0   ~/repo/.mpost   env: dev                               [Settings]
行1   ╭─ Workspace ──────────╮╭─ ▸ Request · /auth/login * (editing) ────────────────╮
行2   │ ▾ auth               ││ [POST▾] https://127.0.0.1:8080/auth/login     [Send] │
行3   │   login        POST  ││ Params   Body   Auth   ▸ Headers (8)   Settings      │
行4   │   refresh      POST  ││ ▸ builtin (6)                                        │
行5   │ ▸ users              ││ [*] Content-Type   : application/json                │
行6   │ ▸ orders             ││ [*] Authorization  : Bearer {{token}}                │
行7   │   health       GET   ││ [ ] X-Debug        : 1                               │
行8   │   ws-chat      WS    ││ + add header                                         │
行9   │                      ││                                                      │
行10  │                      ││                                                      │
行11  │                      ││                                                      │
行12  │                      ││                                                      │
行13  │                      ││                                                      │
行14  │                      ││                                                      │
行15  │                      │╰──────────────────────────────────────────────────────╯
行16  │                      │╭─ Response ─────────── ✓ 200 OK · 12ms · 110 B · dev ─╮
行17  │                      ││ ▸ Body   Headers (5)   Raw   Timeline       wrap:on  │
行18  │                      ││ ▾ {                                                  ┃
行19  │                      ││     "token": "eyJhbGciOiJIUzI1Ni...",                ┃
行20  │                      ││     "expires_in": 3600,                              │
行21  │                      ││     "user": {                                        │
行22  ╰──────────────────────╯╰──────────────────────────────────────────────────────╯
行23  tab 切格  enter 改值/加行  space 勾选  ctrl+s 保存  ctrl+enter 发送  esc 退出   
```

> 说明：`Authorization : Bearer {{token}}` 显示的是未展开的模板变量占位符，而非 Secret 明文；若该头内包含硬编码凭据，则受 `[show secrets]` 开关控制默认遮蔽。

- **表单全局导航、`Name` 与新建请求 `a`**：
  - 全表单 `tab` / `shift+tab` 轮转顺序：`Name`（标题行就地编辑，空名占位 `(unnamed)`）→ `[Method▾]` → `URL` → `[Send]` → `Tab` 栏（`Params | Body | Auth | Headers | [WS] | Settings`）→ 当前激活 Tab 内容字段；在 Tab 栏聚焦时用 `←→` 或 `[`/`]` 切换 Tab（编辑态同时保留 `ctrl+b`/`ctrl+h`/`ctrl+t`/`ctrl+q` 直达 `Body`/`Headers`/`Auth`/`Params`）。
  - 按 **`a`** 新建请求时直接进入就地编辑态并默认聚焦 `Name`（若光标在文件夹或原生请求上自动预填父目录路径，支持 `folder/sub/name` 路径语法自动建/复用嵌套目录；留空保存时自动从 URL 末段派生名称）。
- **`Params` / `Headers`**：结构化 `key : value` 两列编辑。
  - `enter`：焦点在 **`+ add header` / `+ add param` 动作行**时新增一行并聚焦其 Key 格；焦点在**已有数据行**时进入当前单元格编辑；
  - `tab` / `shift+tab`：在当前行的复选框 / Key / Value 列间切换（首行前/末行后顺延到表单上一/下一区域）；
  - `space`：仅当焦点在复选框列（含 `builtin` 开关项）时切换启用状态；
  - `ctrl+d`：删除当前行；
  - `esc`：在**单元格文本输入态**按 `esc` 仅退出当前单元格（回到表格行导航），**不**触发未保存退出确认框。
  - 支持重复 Key 并保留参数顺序；明确区分内置自动注入 Header（可折叠展开 `builtin` 分组查看来源并禁用单项）与用户自定义 Header 的覆盖关系。
- **`Body`（单一数据源原则）**：
  - 顶部模式切换 `Mode: [json▾]`，支持全部既有模式：`none / raw / json / xml / graphql / formdata / urlencoded / file`（对齐 `tui/model.mbt::BodyMode`）。
  - **`graphql` 模式**：`Body` 内分为上下两段独立缓冲 `Query` 与 `Variables`，通过 `tab` / `shift+tab`（或在首尾行 `↑↓`）切换。
  - **Raw 与 Tree 共享同一份底层原始正文**：切换视图不产生两套同步副本；JSON/XML 解析失败时保留原始内容并给出明确错误定位（`ctrl+r` 仅在文本回退编辑态保留「重新解析回树」语义），禁止静默覆盖或丢数据；格式化失败时保留原文。
- **`Auth`**：分段选择 `noauth / bearer / basic / apikey` + `[show secrets]` 遮蔽开关 + 底部一行自动注入头预览。
- **`WS`**（仅 `ws://` / `wss://` 请求出现）：
  - 编辑态提供多行消息输入区（`enter` 换行）与预设列表（`↑↓` 选预设、`enter` 载入或保存为预设、`ctrl+d` 删除预设）；
  - 浏览态在 `Disconnected`/`Closed` 时按 `enter`（或点击 `[Send]`）建连，在 `Connected` 时按 `enter` 直接将当前 `WS` 消息区内容发出为一帧（无需先按 `i`）；编辑态按 `ctrl+enter` 保存修改并建连（若已连接则发送当前消息）。
- **`Settings`（单请求独立配置）**：
  - 继承工作区默认值的字段保持暗灰；单请求覆盖项以亮青色 + `[custom]` 文本标记共同标识；
  - 在任意 `[custom]` 覆盖字段按 **`ctrl+d`**（或清空后确认重置）可将单项清除回 `inherited`，重新继承工作区默认值（留空直接保存仍按非法数值提示，防止误清）。
- **保存与退出语义（重要修订，有别于现网）**：
  - 现网 [keymap.md](keymap.md) 中 `Esc` 与 `Ctrl+S` 均为「保存并退出」；本规范有意调整为更安全的现代编辑器语义：
    - **`ctrl+s`**：在编辑态任意层级（含第 2 层文本输入）保存当前请求修改并**留在编辑态**（清除 `*` 脏标记，便于继续编辑）；
    - **`ctrl+enter`**：在编辑态任意层级保存并立即发送（成功后退出编辑态；现网 `tui/app.mbt` 与 [ctrl-enter-spec.md](ctrl-enter-spec.md) 已实现 kitty `disambiguate` + Windows `CSI ?9001h/l` + `Ctrl+J` + Win32 `GetAsyncKeyState` 链路；完全不支持的旧终端仍可点击 `[Send]` 或通过命令面板 `ctrl+p` 触发）；
    - **`esc`**：退出当前编辑层级。第 2 层单元格/节点内联输入按 `esc` 退回第 3 层表格/树导航；第 3 层编辑器根级按 `esc` 时，若当前无修改直接退出编辑态，**若有未保存修改（`*`）**，弹出轻确认框（`44×6`，默认焦点落在 `[ Cancel ]`）：
      ```text
      ╭─ Unsaved Changes ────────────────────────╮
      │  Save changes before leaving?            │
      │                                          │
      │   [Save]     [Discard]     [ Cancel ]    │
      │  s 保存   d 放弃   ←→/tab 选择  esc 取消 │
      ╰──────────────────────────────────────────╯
      ```

#### B. `cURL` 预览导出与请求日常操作
- **`c`**：打开**居中只读 `cURL` 预览浮层**（替代现网 `[+ curl]` Tab，避免挤占 Request Tab 栏），默认脱敏 Auth 凭据与 Secret 变量（`${VAR}` / `<REDACTED>`），支持 `[show secrets]` 切换；浮层内按 `y` **所见即所得**（脱敏态复制脱敏版、明文态复制明文版），`esc`/`q` 关闭。
- **`y`**：复制当前上下文内容——焦点在 `Workspace` / `Request` 时默认复制脱敏 `curl` 命令并提示 `✓ copied curl (secrets redacted · ctrl+p to include)`（详见 §3.3）；焦点在 `Response` 时复制当前视图内容或选中字段。命令面板提供 `Copy cURL (include secrets)` 显式复制明文命令。
- 通过命令面板（`ctrl+p`）支持请求复制（Duplicate）、就地重命名（Rename）、目录内排序以及 URL 协议快速切换（`Toggle http/https`）。

### 3.5 全局配置（Workspace Settings）

点击顶栏 `[Settings]` 或按 **`s`** 打开居中中框浮层（与路径显示设置合并，期望尺寸 `60×13`）：

```text
╭─ Workspace Settings ─────────────────────────────────────╮
│  timeout_ms           30000 ms                           │
│  connect_timeout_ms   10000 ms                           │
│  max_body_bytes       4194304 B                          │
│  verify_tls           [true]                             │
│  follow_redirects     [true]                             │
├──────────────────────────────────────────────────────────┤
│  Path Display         [auto]   cwd   home   abs          │
│  Workspace            /home/alice/repo/.mpost            │
│                                                          │
├──────────────────────────────────────────────────────────┤
│ ↑↓/jk 选择   ←→/space 切换   ctrl+s 保存   esc 取消      │
╰──────────────────────────────────────────────────────────╯
```

> 说明：`Path Display` 选中项同时使用方括号 `[auto]` + 高亮色表达，符合 §7.2 非颜色冗余标识规范；浮层内仅用 `esc` 取消关闭（`q` 不退出程序）。

---

## 4. 响应区、缓存与流式生命周期

1. **Idle 常驻锚点**：未发送请求时，Response 保持底部 **3 行**紧凑卡片（显示 `Idle`），发送后展开为 **13 行**（浏览态）或 **7 行**（编辑态），避免无响应时的布局空洞。
2. **状态可视化与反馈（Spinner + 语义标识）**：
   - 发送中/连接中：顶框显示动态 Spinner（`⠋⠙⠹⠸⠼⠴⠦⠧⠇⠏`，不支持 Unicode 的终端自动回退 `| / - \`）+ `Sending...`（或 `Connecting...`）+ 耗时计时；
   - 成功：`✓ 200 OK · 12ms · 110 B · dev`；
   - 失败：顶框显示 `✗ Failed: Connection refused`，**正文区提供结构化错因与一键恢复动作**（如可能原因 + `[ctrl+r] 重试`、`[i] 编辑请求`、`[v] 检查环境`、`[r] 切视图排查 Timeline/Raw`），不再占用 `r` 键；
   - 流式：`SSE · 14 ev · 1.2 KB (streaming)` / `WS · 6 msg · 310 B (connected)`。
3. **视图、折行、加载更多与搜索**：
   - Tab 固定 `Body   Headers (5)   Raw   Timeline`，右侧放 `wrap:on` / `wrap:off` 状态开关（`w` 或点击徽标切换；Request 面板顶边右侧同样有该徽标），右边框绘制滚动条 `┃`/`│`；
   - 响应体超过默认预览上限（64KB）时显示截断提示，支持 **`m`** 分批加载更多字节；
   - 焦点在 Response 时，`/` 支持响应正文实时搜索，`y` 支持复制当前视图内容/选中字段，`r` 始终用于循环切换视图（包括失败态）。
4. **按请求缓存与过期跟踪（目标重构模型）**：
   - 现网 `tui/model.mbt` 中 `ResponseState` 是 enum，`tui/app.mbt` 中 `responses : Map[String, ResponseState]` 按**层级路径**索引（重命名/移动目录会导致缓存失配）。
   - 现网 `Row.item_id` 与 `DetailSource.id` 为 `String?`（工作区原生/导入请求有持久 id，但 `mpost <file>` / `mpost -` 一次性只读入口或尚未首次落盘的新建草稿为 `None`）。目标重构保留 `ResponseState` enum 不变，外包一层 `ResponseEntry { request_key, request_revision, environment_id, state: ResponseState, received_at }` 并统一按 **`request_key`** 索引：优先使用持久 `request_id`，无持久 id 的临时/一次性条目在加载或创建时分配会话内唯一合成键（或回退 `"path:" + path`），避免多条请求撞到同一个 `None` 槽位；当请求配置修订号或激活环境变化时，将旧响应标记为 `(stale)`。
5. **SSE / WebSocket 独立生命周期（需重构并发管理）**：
   - HTTP：`Idle / Sending / Success / Failed`；
   - SSE：`Connecting / Streaming / Completed / Failed`；
   - WebSocket：`Disconnected / Connecting / Connected / Closed`；
   - 后台流式连接（WS/SSE）在用户切换浏览其他请求时**不得被静默断开**，并在请求树对应条目保留活动状态标识，提供明确的建连、发帧、断连（`x`）动作。
   - > **实现差异提示**：现网 `tui/app.mbt` 仅维护单个 `stream_task : @async.Task[Unit]?` 与 `stream_path : String?`，实施时需改为按 `request_key` 索引的活动流映射表，并同步支持独立取消与 `WsOutbox` 路由。

---

## 5. 浮层与弹窗规范（自适应居中与尺寸钳位）

所有弹窗均与主界面保持一致的圆角细线框，并遵守统一的响应式钳位公式，禁止硬编码超出终端边界的尺寸：

```text
overlay_width  = min(preferred_width,  max(20, terminal_width  - 4))
overlay_height = min(preferred_height, max(6,  terminal_height - 4))
```

内容超出 `overlay_height` 时，弹窗内部自动启用滚动与滚动条提示。关闭规则：**仅只读无输入弹窗（Help / cURL 预览 / 导入摘要）支持 `q` 或 `esc` 关闭**；带输入/选择/编辑语义的弹窗统一使用 `esc` 取消关闭（`q` 保持为普通输入字符或忽略，防止误退）。

| 弹窗 | 期望尺寸 | 关闭键 | 设计与容错要点 |
|---|---|---|---|
| **确认框（删除 `d` / 未保存 `esc` / 退出）** | 宽 44 × 高 6 | `esc` | 明确列出影响对象，默认高亮 `[ Cancel ]`；确认框内按键集合全由第 1 层消费（`s` 保存 / `d` 放弃 / `y` 确认 / `n` 取消 / `←→`·`tab` 切按钮 / `enter` 确认焦点按钮 / `esc` 取消），严禁穿透到全局 `s` / `d` / `y` |
| **导入摘要（Import Completed）** | 宽 46 × 高 9 | `esc` / `q` | 展示导入计数与警告，支持 `[View Details]` 查看跳过项明细 |
| **Workspace Settings（`s`）** | 宽 60 × 高 13 | `esc` | 合并 5 项全局策略 + 路径显示模式（带 `[auto]` 等非颜色标记）；非法数值行内报错 |
| **Environments（`v`）** | 宽 70 × 高 14 | `esc` | 左侧 `▸` 标预览行、`(active)` 标生效环境；`tab` 切右侧 `Workspace Globals`；`m` 或 `[show secrets]` 显隐密钥；右侧实时预览覆盖关系与动态变量 |
| **cURL 预览（`c`）** | 宽 70 × 高 15 | `esc` / `q` | 居中只读预览，默认脱敏（`${VAR}` / `<REDACTED>`），支持 `[show secrets]` 切换；`y` 按当前预览态复制 |
| **Import / File Picker（`o`）** | 宽 70 × 高 16 | `esc` | 手输路径、目录跳转、粘贴 `curl` 命令；完成后弹出导入摘要 |
| **Command Palette（`ctrl+p`）** | 宽 60 × 高 14 | `esc` | 实时模糊搜索并跳转任意功能/请求/环境/设置/协议切换/含密钥复制 |
| **Help（`?`）** | 宽 70 × 高 15 | `esc` / `q` / `?` | 分组对照展示当前有效键位，点击外部也可关闭 |

---

## 6. 交互状态机、快捷键规范与响应式降级

### 6.1 6 层事件分发优先级（禁止全局键穿透）

所有键盘输入统一经过 `EventDispatcher → Context Resolver → Handler` 处理，按以下优先级从高到低命中，高优先级拦截后不向下穿透：

0. **第 0 优先级 · 全局紧急中断**：`ctrl+c`（在任何弹窗、文本输入、编辑态下均立即触发，成对恢复终端状态、键盘协议与光标后退出）
1. **第一优先级 · 弹窗/浮层态**：`Command Palette` / `Import` / `Settings` / `Environments` / `cURL 预览` / `导入摘要` / `Help` / `Confirm`（注：确认框全权截获 `y`/`s`/`n`/`d`/`←→`/`tab`/`enter`/`esc`，不穿透至全局 `s`/`d`/`y`；编辑器内按 `ctrl+p` 唤出命令面板跳转其他请求时，若当前存在 `*` 未保存修改，须先弹出 `Unsaved Changes` 确认框）
2. **第二优先级 · 文本输入态**：`Name` / `URL` / `Search /` / `Header Cell` / `Body Raw` / `GraphQL` / `WS Message` / `Variable Cell`（此时 `/`、`q`、`i`、`space`、`[`/`]`、`ctrl+r`[json/xml 文本回退重解析] 等按普通输入或文本命令消费；**当 Request 编辑器打开时，`ctrl+s`、`ctrl+enter` 与 `ctrl+p` 优先作为编辑器保存/发送/命令面板动作处理，不落为普通输入**；`esc` 仅退出当前子输入回到第 3 层）
3. **第三优先级 · 结构化编辑态**：`JSON/XML Tree` / `Key-Value Table` / `Settings Form`（`tab` 切格与表单跳转、`enter` 改值或动作行新增、`space` 切布尔/复选框或折叠、`ctrl+d` 删行或重置单请求覆盖、`ctrl+s` / `ctrl+enter` 保存或发送、`ctrl+p` 命令面板、`esc` 退出编辑器并按 `*` 检查确认）
4. **第四优先级 · 面板交互态**：`Workspace` / `Request` / `Response` 浏览焦点（`↑↓/jk` 移动、`←→/hl` 树节点折叠/展开、`[`/`]` 面板内切换 Tab、`enter` 发送或折展文件夹、`space` 按所在行语义发送或折展容器）
5. **第五优先级 · 全局快捷键**：`ctrl+p`、`tab`/`shift+tab`、`?`、`q`、`o`、`v`、`s`、`r`、`ctrl+r`、`w`、`m`、`x` 等

### 6.2 统一快捷键体系（全小写标准 + Vim 兼容）

* **全局导航与退出**：
  * `tab` / `shift+tab`：主面板焦点轮转（`Workspace → Request → Response`）；编辑/表格/弹窗态让位给字段切换。
  * `↑↓` / `jk` / `pgup` / `pgdn` / `home` / `end` / `g`：列表/树/正文移动（非文本输入态；`g` 跳顶，`end` 跳底）。
  * `←→` / `hl`：仅负责**树节点折叠/展开**（`Workspace` 文件夹、`Request` `builtin`/JSON/XML 节点、`Response` JSON/XML 节点）与文本/表格水平移动；仅当光标明确停在 Tab 栏行时切 Tab，不与正文树折叠冲突。
  * `[` / `]`：专用于**当前面板内部 Tab 切换**（在 `Request` 面板切换 `Params / Body / Auth / Headers / [WS] / Settings`；在 `Response` 面板切换 `Body / Headers / Raw / Timeline`），完全避开树节点 `←→/hl` 冲突。
  * `z`：Workspace 或 JSON/XML 树全折叠/全展开切换（`ctrl+space` 保留备选）。
  * `enter`：浏览态三面板统一支持发送请求（焦点在 `Workspace` 文件夹行时改为折叠/展开；`WS` 已连接时发送当前消息帧）；编辑态/弹窗态执行当前焦点动作（加行/进格/激活项）。
  * `space`：浏览态请求行或不可折叠正文行等价 `enter` 发送请求；若光标落在可折叠容器行（`Workspace` 文件夹、`builtin (6)`、JSON/XML 对象/数组节点）则切换折叠/展开；复选框与文本态分别执行勾选或输入空格。
  * `/`：按上下文触发**实时模糊搜索**（在 Workspace 过滤名称/路径/Method/URL；在 Response 内搜索响应正文，输入即筛选并高亮命中片段）。
  * `ctrl+p`：唤出**命令面板（Command Palette）**，输入功能名/请求名/环境名直接跳转执行（原 URL 框内 `ctrl+p` 切换 `http/https` 收拢为命令面板动作 `Toggle http/https`，避免依赖 macOS/部分终端易被吞掉的 `alt+p`）。
  * `?`：打开分组帮助浮层。
  * `esc`：层级退出/取消（弹窗 → 搜索 → 单元格编辑 → 编辑器根级[有 `*` 弹确认] → 主界面确认退出）。
  * `q`：主界面顶层退出（或关闭 Help / cURL 预览 / 导入摘要等只读浮层）；输入与编辑浮层内不触发退出。
  * `ctrl+c`：第 0 层全局强制退出（退出前成对恢复终端状态、键盘协议与光标）。
* **工作区、请求与响应动作（全部小写）**：
  * `i`：进入当前请求就地编辑（`ctrl+s` 保存并留在编辑态、`ctrl+enter` 保存并发送、`esc` 退出/未保存确认）。
  * `a` / `d`：新建请求 / 删除请求（带默认 `Cancel` 确认框）。
  * `o`：打开导入选择器（Postman / OpenAPI / cURL）。
  * `v`：打开 Environments 与全局变量管理。
  * `s`：打开 Workspace Settings（含 Path Display）。
  * `y`：复制当前上下文（Workspace/Request 焦点默认复制脱敏 cURL 并提示，含密钥复制经 `ctrl+p` 或 `c` 预览切 `[show secrets]` 后按 `y`；Response 焦点复制当前视图内容/选中字段）。
  * `c`：打开居中只读 cURL 预览浮层（默认脱敏，支持 `[show secrets]` 切换与所见即所得复制）。
  * `r`：循环切换响应视图 `Body → Headers → Raw → Timeline`（**全状态生效，含失败态**）。
  * `ctrl+r`：重试/重新发送当前请求（浏览态与失败态生效；JSON/XML 文本回退编辑态仍优先保留重新解析语义）。
  * `w`：切换当前焦点面板的软折行（Response 焦点折响应区、其余焦点折请求区）；Request 面板顶边右侧与 Response 标签行右侧各有 `wrap:on` / `wrap:off` 徽标，点击即可切换。
  * `m`：响应体被截断（>64KB）时加载更多字节。
  * `x`：停止当前 SSE 流或断开当前 WebSocket 连接。

#### 与现网 [keymap.md](keymap.md) 的关键变更对照

| 现网键位 | 新规范去向 | 原因 |
|---|---|---|
| `1` / `2` / `3` | 移除（改用 `tab` / `shift+tab`、鼠标或 `ctrl+p`） | 不再强行暴露面板编号 |
| `V` / `S` | 合并到小写 `v` / `s`（单请求设置经 `i` + `Settings` Tab） | 消除大小写混用，收拢入口 |
| `P` | 并入 `Workspace Settings`（`s`）与顶栏路径点击 | 减少顶层弹窗碎片 |
| `B` / `W` / `b` / `H` / `A` / `p` | 改由 `[` / `]` 切 Tab、鼠标点击、`ctrl+p` 直达（编辑态保留 `ctrl+b`/`h`/`t`/`q`） | 统一全小写，避免单字母拥挤且不与树折叠 `←→/hl` 冲突 |
| `G` / `Z` | 使用 `end` / `z`（全折叠/全展开切换） | 统一全小写 |
| `esc`（编辑态） | 由「保存并退出」改为「退出/有修改弹确认」 | 防止误触落盘，符合现代编辑器直觉 |
| `ctrl+s`（编辑态） | 由「保存并退出」改为「保存并留在编辑态」 | 支持连续编辑与阶段性保存 |
| URL 框 `ctrl+p` | 迁入 `ctrl+p` 命令面板 `Toggle http/https` | 解除与全局命令面板冲突，避开 `alt+p` 兼容问题 |
| `c`（Request Tab） | 改为居中只读 `cURL` 预览浮层 | 保持 Request Tab 栏简洁 |

#### 鼠标交互兼容基线（SGR 鼠标跟踪）

保留现网完整鼠标能力并适配新布局：
- 左键点击树行选行/折展文件夹；点击 `[Send]` 发送（编辑态保存并发送）；点击 Request/Response Tab 切换且不抢焦点；点击 `[show secrets]` 切换遮蔽；点击顶栏路径 / `env` / `[Settings]` 打开对应浮层；
- 右键折叠/展开文件夹或 JSON/XML 节点；
- 滚轮仅滚动鼠标所在面板，**不抢焦点**；
- `ctrl` + 左键 / 右键 正向/反向切换焦点；
- **阻塞弹窗浮层**（`Command Palette` / `Import` / `Workspace Settings` / `Environments` / `cURL 预览` / `Confirm` / `Help`）打开时，点击与滚轮不穿透底层面板（只读浮层点击外部区域关闭）；**就地请求编辑态**下左右三栏仍可见，滚轮允许正常滚动 `Response` 对照字段而不抢焦点，点击 `Workspace` 树行切请求前须先触发 `Unsaved Changes` 确认（有 `*` 时）。

### 6.3 终端尺寸连续响应式与高度降级

布局由纯函数 `calculate_layout(w, h, active_panel, editing, response_state)` 计算。以下宽度公式已保证在 `57..200+` 全区间**单调不减且边界连续无跳变**：

* **宽度规则**：
  * `w ≥ 110`：宽屏双栏，`gap = 1`，`left_w = clamp(w / 4, 28, 32)`，`right_w = w - left_w - 1`。（`w = 110` 时 `left = 28, gap = 1, right = 81`）
  * `80 ≤ w ≤ 109`：标准双栏，`gap = 0`，`left_w = clamp(w - 56, 24, 28)`，`right_w = w - left_w`。（`w = 80` 时 `24 + 56`；`w = 109` 时 `28 + 81`，与 `w = 110` 连续衔接）
  * `57 ≤ w ≤ 79`：窄屏双栏，`gap = 0`，`left_w = clamp(w - 39, 18, 24)`，`right_w = w - left_w`。（`w = 57` 时 `18 + 39`；`w = 79` 时 `24 + 55`，与 `w = 80` 连续衔接）
  * `20 ≤ w < 57`：单栏模式，全屏仅显示当前焦点面板（`Workspace` / `Request` / `Response`），`tab` 轮转，底栏显示当前视图与 `tab 切视图`。
  * `w < 20` 或 `h < 4`：极限保护模式，关闭边框与弹窗，仅展示核心列表与「请放大终端窗口」提示。
* **高度降级规则（全区间无缺口）**：
  * `h ≥ 24`：标准切分（`h = 24` 见 §2.1；`h > 24` 多余高度优先分配给浏览态的 Response 或编辑态的 Request）；
  * `14 ≤ h ≤ 23`：紧凑双栏（Top 1 + Status 1 + 左栏外高 `h - 2` + 右栏 Request 与 Response；活动/编辑面板保底 5 行正文，非活动面板压缩至最小 3 行外框。当焦点在 `Response` 且 `Request` 缩至 3 行外框时，`Request` 保留 `Method + URL + [Send]` 行并隐藏 Tab/正文；当 `Response` 处于 `Idle` 态时固定保持 3 行锚点，不将空白 `Idle` 卡片拉高至 5 行正文；编辑态 Request 含边框/URL/Tab 最小 9 行，满足 `1 + 9 + 3 + 1 = 14`）；
  * `8 ≤ h ≤ 13`：高度单栏模式（复用单栏视图切换逻辑：Top 1 + Status 1 + 当前焦点面板占满 `h - 2` 行内部滚动，`tab` 在 `Workspace / Request / Response` 间轮转）；
  * `4 ≤ h ≤ 7`：隐藏 Top Bar 保正文（Status 1 + 当前焦点面板占满 `h - 1` 行；`env` 切换仍可通过 `v` 或 `ctrl+p` 触发）；
  * `h < 4`：极限保护模式（同上）。

---

## 7. TUI 视觉、性能、兼容性与无障碍规范

### 7.1 视觉层次与色彩约束
* **UI 框架与状态语义严格限定 ≤4 种强调色**：
  1. **主焦点/自定义/长连接色**（青色 Cyan）：焦点边框、`[custom]` 标记、激活路径、`WS` 派生徽标；
  2. **成功/安全方法色**（绿色 Green）：`2xx` 状态码、`✓` 成功提示、`GET` / `HEAD` / `OPTIONS` 方法标签；
  3. **警告/编辑/写入方法色**（黄色 Yellow）：编辑态边框、`3xx` 状态码、流式/加载提示、`POST` / `PUT` / `PATCH` 方法标签；
  4. **错误/危险方法色**（红色 Red）：`4xx`/`5xx` 状态码、请求失败、`✗` 报错、未定义 `{{var}}`、`DELETE` 方法标签。
  *(其余文本与次要元信息统一使用终端默认前景色与暗灰 `dim`；JSON/XML 语法着色属于可选的内容区调色板——默认沿用 ANSI-16 槽位，在 `High-Contrast` / `NO_COLOR` 模式下收敛到 ≤4 色或纯文本字重。)*
* **主题适应**：默认采用 ANSI-16 语义色槽以自适应终端自身的深色/浅色背景；在命令面板提供 `Light / Dark / High-Contrast` 主题与 `NO_COLOR` 支持。

### 7.2 无障碍（Accessibility）规范
* **非颜色冗余标识**：任何依赖颜色传递的信息都必须同时具备文本、符号或字重差异（如焦点标题 `▸` + 加粗、激活 Tab `▸` + 下划线、编辑态 `(editing)`、脏状态 `*`、覆盖项 `[custom]`、选项 `[auto]`、成功/失败前缀 `✓`/`✗`）。
* **屏幕阅读器支持（待新增配置）**：默认浏览态可隐藏闪烁光标以减少视觉干扰，同时新增 `--accessible` CLI 参数与 `MPOST_ACCESSIBLE=1` 环境变量，开启后始终将终端硬件光标精确定位到当前选中行首，确保 VoiceOver / NVDA / Orca 等屏幕阅读器能正常朗读当前焦点。

### 7.3 性能与终端兼容性指标
* **性能基线**：
  * **按键响应延迟 `< 100ms`**：所有网络请求、TLS 握手、大文件导入/解析均在异步任务中执行，不得阻塞主事件循环与帧渲染；
  * **1000+ 项流畅滚动**：Workspace 请求树、JSON/XML 树、超长响应体、SSE/WS 日志列表必须采用**按可见视口窗口化切片渲染（Virtual Scrolling）**与增量脏格重绘，避免每帧全量构造数千行字符串；
  * 大响应体（如数 MB）支持流式截断预览（64KB 起、`m` 分批扩容）、懒折叠与搜索索引限制，防止 OOM。
* **终端兼容矩阵**：
  * 重点验证目标：**iTerm2、Alacritty、Windows Terminal**（以及常用 Linux 终端与 tmux/zellij 嵌套会话）；
  * **增强键盘与终端兼容保障**：
    - `ctrl+enter`：沿用并维护 `tui/app.mbt` 与 [ctrl-enter-spec.md](ctrl-enter-spec.md) 既有实现（kitty `disambiguate` `CSI >1u/<1u` + Windows `CSI ?9001h/l` + `Ctrl+J` + Win32 `GetAsyncKeyState` 兜底）；对完全不支持的旧终端仍提供 `[Send]` 按钮与 `ctrl+p` 命令面板替代路径；
    - `ctrl+s` / `ctrl+p`：`ctrl+s` 保存依赖终端 raw 模式关闭 `IXON` 流控（升级或替换 `tty` 依赖时必须回归验证 `Ctrl+S` 不被 XOFF 吞掉）；`ctrl+p` 在部分旧 readline/终端环境可能受限，对应功能（发送、环境、设置、视图）均保留鼠标点击/主快捷键入口；
  * **剪贴板与输入法**：OSC 52 复制失败或不被终端支持时给出明确提示；CJK 宽字符严格按显示宽度截断与对齐，文本编辑态精确定位硬件光标以保证中文/日文 IME 候选框跟随。

---

## 8. 后续代码改造映射（按阶段实施）

在进入 `.mbt` 代码改动前，建议按「模型与后端能力 → 样式与布局 → 视图与弹窗 → 测试与文档同步」分阶段落地：

1. **状态模型、事件与后端能力**：
   - `tui/model.mbt`：保留 `ResponseState` enum，新增 `ResponseEntry`（`request_key` / `request_revision` / `environment_id` / `state` / `received_at`），保持 `BodyMode::None` 等 8 种模式齐全；
   - `tui/app.mbt`：将单槽 `stream_task` / `stream_path` 重构为按 `request_key`（优先持久 `request_id`，`mpost <file>` 与未落盘草稿等 `id == None` 场景分配会话合成键或路径兜底）管理的多流表；`responses` 改为按 `request_key` 索引；落地启动路由（排除自动初始化空 `workspace.json`）、`ctrl+s` 保存留在编辑态与 `esc` 未保存确认；同步改造 `desired_request_rows`、`request_rows_hint` 与行点击换算逻辑以匹配三块闭合框动态高度（`9/13`、`15/7`、`19/3`）；
   - `tui/keys.mbt` & `tui/focus.mbt`：建立 6 层 `EventDispatcher`（`ctrl+c` 置第 0 层、确认框截获 `y/s/n/d`），保留现网已有的 `w` / `m` / `r` 全局动作并拦截文本态穿透，补齐 `[`/`]` 切 Tab、`←→/hl` 树折叠、`ctrl+r` 重试（增加无选中请求与发送中/流式进行中状态保护）、`c` 预览、`y` 复制、`ctrl+p` 命令面板；
   - `collection/variable.mbt` & `curl/emit.mbt`：补充 Secret 变量 UI 遮蔽标记；在保留普通 `{{var}}` 可执行占位符的前提下，仅对 Secret 变量（转 `${VAR}` / `<REDACTED>`）及 Auth/敏感头（`Authorization`/`Proxy-Authorization`/`Cookie`/`X-API-Key`）字面量做默认脱敏；
   - `workspace/import.mbt` & `cmd/mpost/import.mbt`：扩展导入摘要结构（环境数、已转断言数、跳过脚本/复杂 `$ref` 警告明细）；
   - `cmd/mpost/main.mbt` & `cmd/mpost/cli.mbt`：集中维护版本常量并通过脚本/测试校验与 `moon.mod` 一致（消除 `tui/render.mbt` 硬编码），新增 `--version` 与 `--accessible` / `MPOST_ACCESSIBLE=1` 参数及 `usage()` 文案。
2. **样式、文本度量与基础组件**：
   - `tui/style.mbt`、`tui/components.mbt`、`tui/terminal.mbt`、`tui/tab_strip.mbt`：在 `Style`（现网仅 `fg/bg/bold`）扩展 `underline` / `reverse` / `dim` 字段并同步全包 `Style` 字面量构造、`Style::is_default`、`Style::sgr`/`commands`、真实 `dim`（替代 `BrightBlack` 模拟）与 SGR 差分逻辑；在 `tui/terminal.mbt` / `Style::sgr` 输出层统一拦截 `NO_COLOR`（保留字重/下划线/反显）；扩展圆角框、双通道焦点标题、右边框滚动条、Tab 栏无方括号样式与横向溢出滚动（`‹`/`›`）、Spinner 动画帧、≤4 语义色与无障碍光标模式（确保 `tty.with_raw_mode` 维持关闭 `IXON`）；
   - `tui/width.mbt`：`truncate_to_width` 支持 1 列省略号 `…` 与 ASCII `...` 回退。
3. **纯函数约束布局**：
   - `tui/layout.mbt`：实现 `calculate_layout` 纯函数（三块独立 `bordered: true` 闭合框，替代原右栏无框+空行分隔假设），对齐 `80×24`（`9+13` / `15+7` / `19+3`）、单调连续宽度公式（`57..79` / `80..109` / `≥110`）、5 档高度降级及弹窗钳位。
4. **视图、树、鼠标与弹窗实现**：
   - `tui/render.mbt`、`tui/list_view.mbt`（最大 3 级缩进、活动流标识、派生 `WS` 徽标）、`tui/detail_view.mbt`（移除自绘 `── response ───` 分隔线并按闭合框内坐标渲染）、`tui/editor.mbt` & `tui/editor_view.mbt`（脏标记、`esc` 确认、Body 单一数据源、`ctrl+d` 重置单请求覆盖）、`tui/body_tree_view.mbt`、`tui/overlay.mbt`（含 cURL 预览与导入摘要浮层）、`tui/env_manager.mbt` & `tui/env_editor.mbt`（合并 `v`/`V` 并支持结构化 Secret 标记/显隐）、`tui/settings_editor.mbt` & `tui/path_display.mbt`（合并 `P` 路径显示模式到 Workspace Settings）、`tui/mouse.mbt`（移除 `1/2/3`、适配三框命中边界、顶栏点击边界与就地编辑不阻断滚轮）、`tui/importer.mbt`。
5. **测试与文档同步**：
   - 更新 `tui/render_test.mbt`（现网断言了 `"mpost v0.1.0"` 与 `"Tip: "`）、`tui/layout_test.mbt`、`tui/keys_test.mbt`、`tui/editor_test.mbt`（覆盖 `esc` 确认与 `ctrl+s` 留在编辑态）、`tui/mouse_click_wbtest.mbt` 以及 `tests/pty_tui_test.mbt` / `tests/pty_tui_plan_test.mbt`；
   - 同步更新 [keymap.md](keymap.md)、[ctrl-enter-spec.md](ctrl-enter-spec.md) 与 [security.md](security.md)（同步 §一/§二 `s`/`S` 入口说明与 §五 `y` 复制默认脱敏 / `c` 预览所见即所得策略）。
