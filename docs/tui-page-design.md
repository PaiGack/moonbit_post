# `mpost` TUI 页面与交互设计规范（修订版）

> **文档状态**：完整页面、交互与工程约束设计规范（**仅设计文档，未改动任何代码**；已结合 [tui-gpt.md](tui-gpt.md) 评审意见与 TUI 设计规范修订）。
> **核心原则**：
> - **一次运行**：启动即进入完整单屏工作台，浏览、编辑、发送、流式监控、环境切换在会话内闭环完成。
> - **随时可导、入口克制**：通过 `o` 导入 Postman Collection / OpenAPI / cURL，资产并入同一棵请求树，日常工作区不被导入 UI 干扰。
> - **一等环境管理**：多环境（Environments）与工作区全局变量（Workspace Globals）收拢为顶栏一等入口，支持变量作用域覆盖、实时预览与一键切换。
> - **单请求与全局分层配置**：单请求支持就地编辑与独立 `Settings`；全局配置收拢到顶栏 `[Settings]`，避免分散入口。
> - **克制、一致、可访问**：去掉面板编号与冗余装饰；全 TUI 按键标识（单字母、组合键与功能键）**统一小写**；专业术语规范统一；不以颜色作为唯一状态表达；支持全尺寸响应式与无障碍访问。

---

## 1. 为什么要做「减法」与「规范化」

现网界面与初版草稿存在两类问题：
1. **视觉噪音过多**：左框闭合右框不闭合、中间 1 列断缝、Tab 满屏 `[+ body (raw)] [- headers (1+6)]` 方括号和加减号、请求区仅剩 1~2 行、弹窗铺满 `78×22`、状态行带 `Tip:` 且反复出现 `[POST]` / `[200]`。
2. **交互与工程边界未闭合**：面板强行暴露 `1 / 2 / 3` 编号；全局入口散落且单字母大小写混用（`v/V`、`s/S`、`P`）；缺少上下文按键优先级、高度降级规则、性能与终端兼容约束。

**修订方向：视觉上做减法，交互上建状态机，工程上以约束驱动布局。**

---

## 2. 整体画面设计（80×24 基准）

整个屏幕由 **Top Bar + 三块闭合圆角卡片 + 动态 Status Bar** 组成，行高精确对齐 24 行：

```text
行0   mpost v0.2.0   ~/repo/.mpost   env: dev                        [Settings]
行1  ╭─ ▸ Workspace ────────╮╭─ Request · /auth/login ─────────────────────────╮
行2  │ ▾ auth               ││ POST  https://127.0.0.1:8080/auth/login  [Send] │
行3  │   login        POST  ││ Params   Body   Auth   Headers (7)   Settings   │
行4  │   refresh      POST  ││ {                                               │
行5  │ ▸ users              ││   "user": "alice",                              │
行6  │ ▸ orders             ││   "role": "admin",                              │
行7  │   health       GET   ││   "remember": true                              │
行8  │   ws-chat      WS    ││ }                                               │
行9  │                      │╰─────────────────────────────────────────────────╯
行10 │                      │╭─ Response ────────── 200 OK · 12ms · 5 B · dev ╮
行11 │                      ││ Body   Headers (5)   Raw   Timeline             │
行12 │                      ││ ▾ {                                             │
行13 │                      ││     "token": "eyJhbGciOiJIUzI1Ni...",           │
行14 │                      ││     "expires_in": 3600,                         │
行15 │                      ││     "user": {                                   │
行16 │                      ││       "id": 42,                                 │
行17 │                      ││       "active": true                            │
行18 │                      ││     }                                           │
行19 │                      ││   }                                             │
行20 │                      ││                                                 │
行21 │                      ││                                                 │
行22 ╰──────────────────────╯╰─────────────────────────────────────────────────╯
行23  tab 切区  enter 发送  i 编辑  / 搜索  ctrl+p 命令  ? 帮助  q 退出    2/12
```

### 2.1 基准行高分配（80×24）

严格区分外框总行数，避免浏览态与编辑态算术冲突：

| 区域 | 浏览态（有响应） | 编辑态 | Idle 态（未发送） | 说明 |
|---|---:|---:|---:|---|
| **Top Bar（行 0）** | 1 | 1 | 1 | 固定 1 行 |
| **Workspace（左栏）** | 22（行 1~22） | 22（行 1~22） | 22（行 1~22） | 含上下边框 |
| **Request（右上）** | 9（行 1~9，正文 5 行） | 15（行 1~15，正文 11 行） | 19（行 1~19，正文 15 行） | 含上下边框 + URL 行 + Tab 行 |
| **Response（右下）** | 13（行 10~22，正文 9 行） | 7（行 16~22，正文 3 行） | 3（行 20~22，仅显示 `Idle`） | 含上下边框 + Tab 行 |
| **Status Bar（行 23）** | 1 | 1 | 1 | 上下文动态快捷键 + 计数 |
| **合计** | **24** | **24** | **24** | 严丝合缝 |

### 2.2 一眼可见的设计约束

1. **去掉 `[1]` `[2]` `[3]` 面板编号，双通道表达焦点**：
   - 谁处于焦点，由**边框颜色 + 标题焦点符号/高亮**共同表达：
     - 普通面板：暗灰色边框 + 普通标题；
     - 当前焦点：亮青色边框 + 标题前 `▸` + 加粗标题（无颜色终端仍可清晰辨认）；
     - 正在编辑：亮黄色边框 + 标题后缀 `(editing)`；
     - 未保存修改：请求路径后缀 `*`（如 `Request · /auth/login *`）。
2. **左栏 `Workspace` 纯净且防截断**：
   - 基准外宽 24 列（内容 22 列），取消底部横线和杂项按钮，全部高度留给目录和请求树。
   - 文件夹目录树设置最大缩进深度（最多 3 级视觉缩进），避免深层目录挤压请求名称。
   - 长名称使用省略号 `…` 截断；选中行用整行背景高亮，并在 Request 标题栏显示完整路径 `/folder/.../name`。
   - **HTTP Method 规范展示**：禁用 `PAT`/`DEL` 等不统一自造缩写；方法列固定右对齐展示标准名词（`GET` / `POST` / `PUT` / `PATCH` / `DELETE` / `HEAD` / `OPTIONS` / `WS`，窄屏右栏不足时优先截断名称保留完整方法名）。
3. **Top Bar（行 0）信息层级与点击边界**：
   - 展示内容：`mpost v0.2.0`（版本号与 `moon.mod` 单一来源同步，使用暗淡样式；窄于 80 列时优先省略版本号）+ `<Workspace 路径>` + `env: <环境名>` + `[Settings]`。
   - **职责区分不重复**：
     - 点击路径：查看完整工作区路径与切换路径显示模式（`auto` / `cwd` / `home` / `abs`）；
     - 点击 `env: <name>` 或按 **`v`**：打开 Environments 管理浮层；
     - 点击 `[Settings]` 或按 **`s`**：打开 Workspace Settings 浮层。
4. **去掉多余横线与方括号**：
   - Request 标题和 Response 状态摘要直接嵌进各自圆角框顶边；
   - Tab 行去掉 `[+ ...]` / `[- ...]` 方括号，激活 Tab 使用亮色 + 下划线 + 前导标记，非激活 Tab 使用暗灰色。
5. **动态 Status Bar（行 23）**：
   - 去掉 `"Tip:"` 前缀和末尾重复的 `[POST]` / `[200]`；
   - **实时随当前上下文更新可用快捷键**（焦点面板、编辑态、表格、弹窗、单栏模式各有对应提示），降低用户学习成本；右侧仅保留列表进度计数（如 `2/12`）。

---

## 3. 启动路由与核心原则落点

### 3.1 启动路由规则（版本展示 & 跳过首页）

根据启动参数与本地配置状态决定首屏视图，避免老用户或带参启动被引导页打断：

| 启动条件 | 首屏行为 | 版本信息展示 | 说明 |
|---|---|---|---|
| `mpost run ...` | 跳过整个 TUI | CLI 输出（`--version` 可查） | 批量运行子命令，按断言结果退出 |
| `mpost <file>` / `mpost -`（携带文件或 stdin 参数） | **跳过首页**，直接进入三栏工作台 | Top Bar 显示 `mpost v0.2.0` | 默认选中第 1 条请求；仅当文件内 0 条请求时在右侧显示只读空提示，禁写工作区 |
| 无参启动，工作区已有请求（`requests > 0`） | **跳过首页**，直接进入三栏工作台 | Top Bar 显示 `mpost v0.2.0` | 默认选中上次/第 1 条请求，直接可发送与编辑 |
| 无参启动，`.mpost/` 配置已存在（含 env/globals/settings）但 `requests == 0` | **跳过全屏引导卡**，进入三栏工作台 | Top Bar 显示 `mpost v0.2.0` | 右侧 `Request` 空白区显示轻量提示 `o import · a new`，保留顶栏 `env` 与 `[Settings]` 可见 |
| 无参启动，全新空工作区（`requests == 0` 且无既有自定义配置） | 显示 **Home / Get Started 引导卡** | 引导卡标题与 Top Bar 均显示 `v0.2.0` | 新手 30 秒内完成首次导入、新建或配置 |

#### 首次启动空工作区引导卡（所有单字母小写、术语规范）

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
- **导入后结构化反馈**：不能把「文件读取成功」等同于「100% 无损转换」。导入 Postman（脚本/继承鉴权）、OpenAPI（复杂 `$ref`）或 cURL 后，展示简洁导入摘要报告：
  ```text
  ╭─ Import Completed ───────────────────────╮
  │  ✓ Imported       42 requests            │
  │    Folders        6                      │
  │    Environments   3                      │
  │  ! Warnings       2 (scripts skipped)    │
  │                                          │
  │              [View Details]  [Close]     │
  ╰──────────────────────────────────────────╯
  ```
- 导入完成后资产直接并入 `Workspace` 请求树；用户可随时再次按 `o` 追加导入，但日常主界面不常驻导入入口。

### 3.3 多环境管理（Environments & Workspace Globals）

通过顶栏 `env: <name>` 或小写 **`v`** 打开居中分栏浮层（合并原 `v` 与 `V` 两个入口）：

```text
╭─ Environments ──────────────────────────────────────────────────────╮
│  Environments        │  Variables in "staging"                      │
│  ▸ dev      (active) │   BASE_URL   https://staging.api.example.com │
│    staging           │   TOKEN      ****8f2a                        │
│    prod              │                                              │
│    (none)            │  Workspace Globals                           │
│                      │   ORG_ID     acme-corp                       │
│                      │   BASE_URL   (overridden by env)             │
│ ─────────────────────┴───────────────────────────────────────────── │
│  ↑↓/jk 预览  enter 激活  e 编辑  a 新建  d 删除  tab 切全局变量     │
╰─────────────────────────────────────────────────────────────────────╯
```

- **变量解析优先级**（必须全链路一致，适用于 URL / Query Params / Headers / Body / Auth）：
  `Workspace Globals` → `Environment Variables` → `Request Variables` → 最终请求。
- **敏感变量隔离**：标记为 Secret 的变量默认以 `****` 遮蔽，禁止写入明文日志、调试导出与默认 cURL 导出。
- **环境切换一致性**：
  - 切换 `env` 后，同步重算当前 `Request` 中的 `{{var}}` 解析与未定义校验（未定义变量逐段以红色下划线 + `?` 标记提示）；
  - 若旧 `Response` 来自其他环境，顶框保留来源环境名并标记过期（如 `200 OK · 12ms · 5 B · dev (stale)`），防止误将旧环境结果当成当前环境结果；
  - 若切换环境时有请求正在发送，明确提示或保持原请求上下文直到返回，不串台。

### 3.4 单请求就地编辑与独立配置

每一条请求在右上 `Request` 卡片内平等支持**就地编辑（`i`）**与**单请求配置（`Settings` Tab）**：

#### A. 编辑态（Request 扩至 15 行，Response 缩至 7 行）

```text
行0   mpost v0.2.0   ~/repo/.mpost   env: dev                        [Settings]
行1  ╭─ Request · /auth/login * (editing) ─────────────────────────────────────╮
...  │ [POST▾]  https://api.example.com/auth/login_                     [Send] │
     │ Params   Body   Auth   Headers (7)   Settings                           │
     │ ▸ builtin (6)                                                           │
     │ [*] Content-Type    : application/json                                  │
     │ [*] Authorization   : Bearer {{token}}                                  │
     │ [ ] X-Debug         : 1                                                 │
     │ + add header                                                            │
     ...
     ╰─────────────────────────────────────────────────────────────────────────╯
```

- **`Params` / `Headers`**：结构化 `key : value` 两列编辑。
  - `enter`：新增行或进入当前单元格编辑；`tab` / `shift+tab`：切换 Key / Value；`ctrl+d`：删除当前行；`space`：仅当焦点在复选框列时切换启用状态；`esc`：退出当前单元格编辑。
  - 支持重复 Key 并保留参数顺序；明确区分内置自动注入 Header（可折叠查看来源）与用户自定义 Header 的覆盖关系。
- **`Body`（单一数据源原则）**：
  - 顶部模式切换 `Mode: [json▾]`，支持 Raw / JSON Tree / XML Tree / GraphQL / FormData / UrlEncoded / File。
  - **Raw 与 Tree 共享同一份底层原始正文**：切换视图不产生两套同步副本；JSON/XML 解析失败时保留原始内容并给出明确错误定位，禁止静默覆盖或丢数据；格式化失败时保留原文。
- **`Auth`**：分段选择 `noauth / bearer / basic / apikey` + `[show secrets]` 遮蔽开关 + 底部一行自动注入头预览。
- **`WS`**（仅 `ws://` / `wss://` 请求出现）：消息输入区与预设列表。
- **`Settings`（单请求独立配置）**：
  - 继承工作区默认值的字段保持暗灰；单请求覆盖项以亮青色 + `[custom]` 文本标记共同标识。
- **保存与退出语义（重要修订）**：
  - **`ctrl+s`**：保存当前请求修改；
  - **`ctrl+enter`**：保存并立即发送（同时在 URL 行保留可点击 `[Send]` 及命令面板入口，兼容不支持 `ctrl+enter` 的终端）；
  - **`esc`**：退出当前编辑层级。若当前无修改直接退出；**若有未保存修改（`*`）**，弹出轻确认框：
    ```text
    ╭─ Unsaved Changes ─────────────────────╮
    │  Save changes before leaving?         │
    │                                       │
    │  [Save]     [Discard]     [ Cancel ]  │
    ╰───────────────────────────────────────╯
    ```

#### B. `cURL` 导出与请求日常操作
- 浏览态下按 **`y`** 一键复制当前请求的 `curl` 命令（不支持 OSC 52 时在底部提示原因或提供文本复制视图）；按 **`c`** 查看只读 `cURL` 预览。
- 通过命令面板（`ctrl+p`）支持请求复制（Duplicate）、就地重命名（Rename）与目录内排序。

### 3.5 全局配置（Workspace Settings）

点击顶栏 `[Settings]` 或按 **`s`** 打开居中中框浮层（与路径显示设置合并）：

```text
╭─ Workspace Settings ──────────────────────────────────────╮
│  timeout_ms           30000 ms                            │
│  connect_timeout_ms   10000 ms                            │
│  max_body_bytes       4194304 B                           │
│  verify_tls           [true]                              │
│  follow_redirects     [true]                              │
│ ───────────────────────────────────────────────────────── │
│  Path Display         auto   cwd   home   abs             │
│  Workspace            /home/alice/repo/.mpost             │
│ ───────────────────────────────────────────────────────── │
│  ↑↓/jk 选择   ←→/space 切换   ctrl+s 保存   esc 取消      │
╰───────────────────────────────────────────────────────────╯
```

---

## 4. 响应区、缓存与流式生命周期

1. **Idle 常驻锚点**：未发送请求时，Response 保持底部 **3 行**紧凑卡片（显示 `Idle`），发送后展开为 **13 行**（浏览态）或 **7 行**（编辑态），避免无响应时的布局空洞。
2. **状态可视化与反馈（Spinner + 语义标识）**：
   - 发送中/连接中：顶框显示动态 Spinner（`⠋⠙⠹⠸⠼⠴⠦⠧⠇⠏`，不支持 Unicode 的终端自动回退 `| / - \`）+ `Sending...`（或 `Connecting...`）+ 耗时计时；
   - 成功：`✓ 200 OK · 12ms · 5 B · dev`；
   - 失败：顶框显示 `✗ Failed: Connection refused`，**正文区提供结构化错因与一键恢复建议**（如可能原因 + `[r] 重试`、`[i] 编辑请求`、`[v] 检查环境`、`[esc] 关闭提示`）；
   - 流式：`SSE · 14 ev · 1.2 KB (streaming)` / `WS · 6 msg · 310 B (connected)`。
3. **视图、复制与搜索**：
   - Tab 固定 `Body   Headers (5)   Raw   Timeline`，右侧放 `wrap` 状态开关，右边框绘制滚动条 `┃`/`│`；
   - 焦点在 Response 时，`/` 支持响应正文实时搜索，`y` 支持复制当前视图内容/选中字段。
4. **按请求缓存与过期跟踪**：
   - 维护 `ResponseState { request_id, request_revision, environment_id, status, response_data, received_at, streaming_state }`；
   - 切换请求恢复各自响应；当请求配置修订号或激活环境变化时，将旧响应标记为 `(stale)`。
5. **SSE / WebSocket 独立生命周期**：
   - HTTP：`Idle / Sending / Success / Failed`；
   - SSE：`Connecting / Streaming / Completed / Failed`；
   - WebSocket：`Disconnected / Connecting / Connected / Closed`；
   - 后台流式连接（WS/SSE）在用户切换浏览其他请求时**不得被静默断开**，并在请求树对应条目保留活动状态标识，提供明确的建连、发帧、断连（`x`）动作。

---

## 5. 浮层与弹窗规范（自适应居中与尺寸钳位）

所有弹窗均与主界面保持一致的圆角细线框，并遵守统一的响应式钳位公式，禁止硬编码超出终端边界的尺寸：

```text
overlay_width  = min(preferred_width,  max(20, terminal_width  - 4))
overlay_height = min(preferred_height, max(6,  terminal_height - 4))
```

内容超出 `overlay_height` 时，弹窗内部自动启用滚动与滚动条提示。

| 弹窗 | 期望尺寸 | 设计与容错要点 |
|---|---|---|
| **确认框（删除 `d` / 未保存 `esc`）** | 宽 44 × 高 6 | 明确列出影响对象，默认高亮 `[ Cancel ]` 防止误删误丢 |
| **Workspace Settings（`s`）** | 宽 60 × 高 13 | 合并 5 项全局策略 + 路径显示模式；非法数值留在框内行内报错 |
| **Environments（`v`）** | 宽 70 × 高 14 | 左侧选环境，右侧实时预览变量及 Workspace Globals 覆盖关系 |
| **Import / File Picker（`o`）** | 宽 70 × 高 16 | 手输路径、目录跳转、粘贴 `curl` 命令；导入后展示摘要与警告报告 |
| **Command Palette（`ctrl+p`）** | 宽 60 × 高 14 | 实时模糊搜索并跳转任意功能/请求/环境/设置（现代 IDE 级快捷入口） |
| **Help（`?`）** | 宽 70 × 高 15 | 分组对照展示当前有效键位，`esc` / `q` / `?` 或点击外部关闭 |

---

## 6. 交互状态机、快捷键规范与响应式降级

### 6.1 5 层事件分发优先级（禁止全局键穿透）

所有键盘输入统一经过 `EventDispatcher → Context Resolver → Handler` 处理，按以下优先级从高到低命中，高优先级拦截后不向下穿透：

1. **第一优先级 · 弹窗/浮层态**：`Command Palette` / `Import` / `Settings` / `Environments` / `Help` / `Confirm`
2. **第二优先级 · 文本输入态**：`URL` / `Search /` / `Header Cell` / `Body Raw` / `Variable Editor` / `Name`（此时 `/`、`q`、`i`、`space` 等一律作为输入字符）
3. **第三优先级 · 结构化编辑态**：`JSON/XML Tree` / `Key-Value Table` / `Settings Form`（`tab` 切格、`enter` 改值、`space` 切布尔或折叠）
4. **第四优先级 · 面板交互态**：`Workspace` / `Request` / `Response` 浏览焦点（`↑↓/jk`、`←→/hl`、面板内 Tab 切换）
5. **第五优先级 · 全局快捷键**：`ctrl+p`、`ctrl+c`、`tab`/`shift+tab`、`?`、`q`、`o`、`v`、`s` 等

### 6.2 统一快捷键体系（全小写标准 + Vim 兼容）

* **全局导航与退出**：
  * `tab` / `shift+tab`：主面板焦点轮转（`Workspace → Request → Response`）；编辑/表格态让位给字段切换。
  * `↑↓` / `jk`：列表/树/正文上下移动（非文本输入态）。
  * `←→` / `hl`：Workspace 树折叠/展开；Request/Response 面板内部 Tab 切换或 JSON 节点折叠/展开（`active_panel` 与 `active_tab` 在状态机中严格分离）。
  * `enter`：确认选择 / 发送请求（浏览态）/ 激活项（弹窗）。
  * `space`：浏览态在无复选框上下文时等价发送请求；复选框/树容器/文本态分别执行切换、折叠或输入空格。
  * `/`：按上下文触发**实时模糊搜索**（在 Workspace 过滤名称/路径/Method/URL；在 Response 内搜索响应正文，像 `fzf` 一样输入即筛选并高亮命中片段）。
  * `ctrl+p`：唤出**命令面板（Command Palette）**，输入功能名/请求名/环境名直接跳转执行（原 URL 框内 `ctrl+p` 切换 `http/https` 改为 `alt+p` 或命令面板动作，避免冲突）。
  * `?`：打开分组帮助浮层。
  * `q` / `esc`：层级退出（弹窗 → 搜索 → 编辑 → 主界面确认或退出）。
  * `ctrl+c`：全局强制退出（退出前恢复终端状态与光标）。
* **工作区与请求动作（全部小写）**：
  * `i`：进入当前请求就地编辑（`ctrl+s` 保存、`ctrl+enter` 保存并发送、`esc` 退出/未保存确认）。
  * `a` / `d`：新建请求 / 删除请求（带默认 `Cancel` 确认框）。
  * `o`：打开导入选择器（Postman / OpenAPI / cURL）。
  * `v`：打开 Environments 与全局变量管理。
  * `s`：打开 Workspace Settings。
  * `y` / `c`：复制 cURL（或响应内容）/ 查看 cURL 预览。
  * `r`：失败态重试请求 / 切换响应视图。
  * `x`：停止当前 SSE 流或断开当前 WebSocket 连接。

### 6.3 终端尺寸连续响应式与高度降级

补全 `81~109` 列缺口与 `<24` 行高度降级，布局由纯函数 `calculate_layout(w, h, active_panel, editing, response_state)` 计算：

* **宽度规则**：
  * `w ≥ 110`：宽屏双栏，左栏 `left_w = min(32, max(26, w / 4))` + 1 列呼吸缝 + 右栏剩余宽度。
  * `80 ≤ w ≤ 109`：标准双栏，左栏 `left_w = min(28, max(24, w - 56))`，无额外间隙（80 列时恰好 `24 + 56`）。
  * `57 ≤ w ≤ 79`：窄屏双栏，左栏 `left_w = max(18, w - 39)`，URL 保留尾部，Tab 栏支持横向滚动。
  * `20 ≤ w < 57`：单栏模式，全屏仅显示当前焦点面板（`Workspace` / `Request` / `Response`），`tab` 轮转，底栏显示当前视图与 `tab 切视图`。
  * `w < 20` 或 `h < 4`：极限保护模式，关闭边框与弹窗，仅展示核心列表与「请放大终端窗口」提示。
* **高度降级规则（当 `h < 24` 时按优先级保障可用性）**：
  1. 始终保留 Top Bar（1 行）与动态 Status Bar（1 行）；`h < 8` 时可隐藏 Top Bar 保正文；
  2. 编辑态或活动面板优先保底高度（至少 5 行正文），非活动面板压缩至最小 3 行摘要；
  3. 高度仍不足（如 `80×12`）时自动降级为单焦点面板全高展示 + 内部滚动。

---

## 7. TUI 视觉、性能、兼容性与无障碍规范

### 7.1 视觉层次与色彩约束
* **严格限制核心语义强调色（≤4 种）**：
  1. **主焦点/自定义色**（青色 Cyan）：焦点边框、`[custom]` 标记、激活路径；
  2. **成功色**（绿色 Green）：`2xx` 状态码、`✓` 成功提示、`GET` 方法标签；
  3. **警告/编辑色**（黄色 Yellow）：编辑态边框、`3xx` 状态码、流式/加载提示、`POST`/`PUT` 标签；
  4. **错误/危险色**（红色 Red）：`4xx`/`5xx` 状态码、请求失败、`✗` 报错、未定义 `{{var}}`、`DELETE` 标签。
  *(其余文本、次要元信息统一使用终端默认前景色与暗灰 `dim`，不再为每个 HTTP 方法分配独立彩虹色。)*
* **主题适应**：默认采用 ANSI-16 语义色槽以自适应终端自身的深色/浅色背景；在命令面板提供 `Light / Dark / High-Contrast` 主题与 `NO_COLOR` 支持。

### 7.2 无障碍（Accessibility）规范
* **非颜色冗余标识**：任何依赖颜色传递的信息都必须同时具备文本、符号或字重差异（如焦点标题 `▸` + 加粗、编辑态 `(editing)`、脏状态 `*`、覆盖项 `[custom]`、成功/失败前缀 `✓`/`✗`）。
* **屏幕阅读器支持**：虽然默认浏览态可隐藏闪烁光标以减少视觉干扰，但必须提供配置项/CLI 开关（如 `--accessible` 或 `MPOST_ACCESSIBLE=1`），开启后始终将终端硬件光标精确定位到当前选中行首，确保 VoiceOver / NVDA / Orca 等屏幕阅读器能正常朗读当前焦点。

### 7.3 性能与终端兼容性指标
* **性能基线**：
  * **按键响应延迟 `< 100ms`**：所有网络请求、TLS 握手、大文件导入/解析均在异步任务中执行，不得阻塞主事件循环与帧渲染；
  * **1000+ 项流畅滚动**：Workspace 请求树、JSON/XML 树、超长响应体、SSE/WS 日志列表必须采用**按可见视口窗口化切片渲染（Virtual Scrolling）**与增量脏格重绘，避免每帧全量构造数千行字符串；
  * 大响应体（如数 MB）支持流式截断预览、懒折叠与搜索索引限制，防止 OOM。
* **终端兼容矩阵**：
  * 重点验证目标：**iTerm2、Alacritty、Windows Terminal**（以及常用 Linux 终端与 tmux/zellij 嵌套会话）；
  * **按键兼容**：针对不支持区分 `ctrl+enter` 或 `alt+←→` 的终端，所有关键操作均提供可用替代路径（如 `ctrl+s` + `[Send]` 按钮、命令面板 `ctrl+p`、`tab`/`shift+tab`）；
  * **剪贴板与输入法**：OSC 52 复制失败或不被终端支持时给出明确提示；CJK 宽字符严格按显示宽度截断与对齐，文本编辑态精确定位硬件光标以保证中文/日文 IME 候选框跟随。

---

## 8. 后续代码改造映射（按阶段实施）

在进入 `.mbt` 代码改动前，建议按「状态模型 → 纯函数布局 → 视图组件 → 交互完善」分阶段落地：

1. **状态模型与事件层（`tui/app.mbt`、`tui/keys.mbt`、`tui/focus.mbt`）**：
   - 建立分层的 `AppState`（Workspace / Environment / Request / Response / UI / Settings）与 5 层 `EventDispatcher`；
   - 落地全小写按键规范、`ctrl+p` 命令面板、`esc` 未保存确认与 `*` 脏标记、启动路由（跳过首页规则）及版本常量注入。
2. **样式与基础组件（`tui/style.mbt`、`tui/components.mbt`、`tui/terminal.mbt`）**：
   - 扩展 `underline` / `reverse` / `dim`、圆角框、双通道焦点标题、右边框滚动条、Spinner 动画帧、≤4 语义色、`NO_COLOR` 与无障碍光标模式。
3. **纯函数约束布局（`tui/layout.mbt`）**：
   - 实现 `calculate_layout` 纯函数，对齐 `80×24`（`9+13` / `15+7` / `19+3`）、`81~109` 连续宽度、`<24` 高度降级及弹窗钳位，补充全边界尺寸单测。
4. **视图与弹窗实现（`tui/render.mbt`、`tui/detail_view.mbt`、`tui/editor_view.mbt`、`tui/body_tree_view.mbt`、`tui/overlay.mbt`、`tui/env_manager.mbt`、`docs/keymap.md`）**：
   - 实现带版本的 `Get Started` 引导页、去重 Top Bar、上下文动态 Status Bar、Body 单一数据源同步、结构化失败恢复面板、导入摘要报告、Response 缓存与 SSE/WS 独立生命周期，并同步更新 `docs/keymap.md`。
