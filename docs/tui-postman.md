# Moonbit TUI Postman 整体方案

> 一句话：**用 MoonBit 写一个终端 HTTP 客户端 —— 读 Postman Collection v2.1，
> 在 TUI 里挑一条请求发出去，看响应、看 header、看耗时，并且能把整个 collection 批量跑完。**

## 一、约束（先钉死，后面所有取舍都从这三条推出）

| 约束 | 含义 | 后果 |
|---|---|---|
| **TUI 用 `PaiGack/moonbit_dive/tui`** | 整个 `tui` 包完整 copy 过来：画布 / 布局 / 面板 / 焦点 / 按键解码 / 鼠标 / alt-screen / 增量重绘，连鼠标都保留 | 我们不发明新的终端抽象，也不引 `rabbita_tui`、`mizchi/tui` |
| **其余全部自己写** | Collection 解析、变量插值、HTTP 客户端、runner、断言、响应格式化、状态机、测试 | 不引 `moonpostman`、`moonfetch`、`curl` 绑定 |
| **TUI 底座用 `moonbit-community/tty`** | 与 `moonbit_dive/tui` 同款依赖，直接复用它的 `Tty` / 事件 / 鼠标 / 命令序列 | 除 `moonbit-community/tty` 与 `moonbitlang/async` 外不加其它第三方模块；不引 `moonfetch` / `moonpostman` |

`moonbit-community/tty` 是必须的：`moonbit_dive/tui` 的按键解码、鼠标、命令序列都长在它上面，
换成 core 的 `async/tty` 反而要把这些重写一遍、并且会丢掉鼠标支持。所以**直接用它**。

**一个要你拍的口子**：`moonbitlang/async` 是**官方但不是 core**（要在 `moon.mod` 里写版本号），
socket / TLS / 定时器只有它提供。本方案的判断是：**把它算作运行时基座、放行**——
不放行的话，等于自己写 socks5 与 TLS 握手，那是几千行且没有选题价值。
`moon.mod` 里就 `moonbit-community/tty` + `moonbitlang/async` 这两行依赖，除它们之外不写任何别的。

### 1.1 「TUI 用 `moonbit_dive/tui`」怎么用

`moonbit_dive/tui` 是一个**包**，不是一个可安装的库——它在 `PaiGack/dive` 模块里。
所以用法是**把整个 `tui` 包完整 copy 过来**，作为本仓 `tui` 包，`tty` 底座用同款
`moonbit-community/tty`，**鼠标等能力全部保留**，只把数据源从 `layer_tree` 换成 `collection`。

它自己的分层是：

```
screen.mbt      L0 按列×行的字符画布（每格带样式），写入即标脏
style.mbt       L0 样式：前景/背景/加粗 → SGR
width.mbt       L0 显示宽度（按 grapheme cluster：CJK 两列）
width_tables.mbt L0 零宽码点区间表（生成）
terminal.mbt    L0 画布 → 终端字节流（首帧全量、之后只吐脏格）
alt_screen.mbt  L0 alternate screen 进/出序列，退出幂等
layout.mbt      L1 分栏布局引擎：面板矩形 + 边框 + 内容区
viewport.mbt    L1 滚动视口：偏移 + 夹取
components.mbt  L2 面板组件：画框 / 标题高亮 / 清内容区 / 溢出提示
tree_view.mbt   L2 树拍平成行 + 展开折叠 + 滚动
render.mbt      L2 画一帧
keys.mbt        L3 按键 → 动作 → 状态
mouse.mbt       L3 鼠标 → 动作
focus.mbt       L3 焦点顺序与循环
app.mbt         L4 主循环：进全屏 → 组帧 → 等事件 → 还原
```

搬过来时**要改掉的**只有两处：

1. **`tree_view.mbt` 换成 `list_view.mbt`（请求树）**。
2. **`model.mbt` 换成「collection → 详情数据源」**：数据源从 `layer_tree` 换成 `collection`，
   `render.mbt` / `app.mbt` 里读 `@layer_tree.*` 的那几处换成读自己的模型。

其余文件**整个 `tui` 包原样 copy**，用同款 `moonbit-community/tty` 底座，
`keys.mbt` / `mouse.mbt` / `style.mbt` / `terminal.mbt` / `alt_screen.mbt` 一并保留，
**鼠标支持不砍**。

| 文件 | 行数 | 处理 |
|---|---|---|
| `screen.mbt` | 199 | ✅ 原样 copy |
| `width.mbt` + `width_tables.mbt` | 277 + 356 | ✅ 原样 copy（含生成脚本） |
| `layout.mbt` | 363 | ✅ 原样 copy |
| `viewport.mbt` | 84 | ✅ 原样 copy |
| `components.mbt` | 98 | ✅ 原样 copy |
| `focus.mbt` | 78 | ✅ 原样 copy |
| `util.mbt` | 43 | ✅ 原样 copy |
| `style.mbt` | 178 | ✅ 原样 copy（依赖 `@tty.color.Color`，底座同款，无需改） |
| `terminal.mbt` | 218 | ✅ 原样 copy（依赖 `@tty.Command`，同款） |
| `alt_screen.mbt` | 97 | ✅ 原样 copy |
| `keys.mbt` | 309 | ✅ 原样 copy（依赖 `@input.KeyEvent`，同款） |
| `mouse.mbt` | 148 | ✅ 原样 copy（鼠标保留） |
| `render.mbt` | 771 | 🔧 数据源从 `@layer_tree` 换成读 `collection` 的行 |
| `app.mbt` | 560 | 🔧 主循环原样，数据源换掉 |
| `tree_view.mbt` | 679 | ❌ 换成 `list_view.mbt`（请求树） |
| `model.mbt` | 60 | ❌ 换成「collection → 详情数据源」 |

一句话：**`tui` 整包完整 copy，`tty` 底座用同款 `moonbit-community/tty`，只改数据源那两处
（`tree_view.mbt` → `list_view.mbt`、`model.mbt` → 「collection → 详情数据源」），
`render.mbt` / `app.mbt` 跟着换数据读取。** 鼠标、按键解码、命令序列全部保留。

#### 依赖对照（同款底座，无需替换）

| `moonbit_dive/tui` 用的 | 本方案用 | 差异 |
|---|---|---|
| `@tty.Tty::stdio()` | 同——`moonbit-community/tty` 的 `@tty` | 无 |
| `tty.window_size()` | 同 | 无 |
| `with_raw_mode` | 同 | 无 |
| `tty.read_event(esc_timeout_ms~)` | 同 | 无，ESC 序列解码沿用它的 |
| `tty.execute(commands)` | 同 | 无 |
| `tty.enable_mouse / disable_mouse` | 同 | 无，鼠标保留（见 2.2） |
| `@tty.color.Color` | 同 | 无 |
| `with_synchronized_update` | 同 | 无 |

`moonbit-community/tty` 是 async 的（`read_event` 等都在 async 上），和 `moonbitlang/async`
任务组天然共存（下文 1.2 有端到端验证），所以上一轮「同步 `read_key()` 堵死调度器」的卡点不成立。

### 1.2 异步模型（上一轮的坑，结论已变）

上一轮实测的结论是：「`mizchi/tui` 的同步阻塞 `read_key()` 会把 async 调度器堵死，
所以只能用 `rabbita_tui` 的 Cmd 效果系统」。**这条现在不成立**——因为底座是
async 的 `moonbit-community/tty`，`read_event` 是 async 的。实测（pty 里跑）：

```
一次 with_task_group：
  ├─ spawn: @http.get("https://example.com/")   → status 200
  └─ 主任务: tty.read_event()                     → 收到一个事件
pty 里写一个 'k' 进去，程序输出：
  key: 1
  result: http=200
```

两条同时活着，互不阻塞。因此主循环可以写成最朴素的形态：

```moonbit
async fn run_app(tty : @tty.Tty, state : AppState) -> Unit {
  let alt = AltScreen::new()
  alt.enter(tty)                       // 进 alternate screen
  defer alt.leave(tty)                 // 异常也还原
  draw_frame(tty, painter, state)
  while not(state.quitting) {
    // read_event 是 async 的，等输入期间别的 task 照常跑
    let ev = tty.read_event() catch { _ => break }
    let actions = decode(ev)             // 事件 → Action（含鼠标）
    apply_and_spawn(actions, state)      // 纯函数改状态 + 起请求任务
    draw_frame(tty, painter, state)      // 只重画脏格
  }
}
```

（`read_event` 的签名/返回类型以 `moonbit-community/tty` 为准，
ESC 序列与鼠标事件的解码沿用 `moonbit_dive/tui` 里的 `keys.mbt` / `mouse.mbt`。）

请求在**独立的 task 里跑**，跑完通过一个共享的 `EventQueue`（或 `mut` 字段 + 标记）
把结果送回主循环。**不阻塞画帧**是硬约束：任何一条 `read_event()` 之外的同步等待，
都不能出现在画帧路径上。

## 二、范围

### 2.1 做什么（P0 必做）

1. **Collection 读入**：Postman Collection v2.1 的 `collection.json`，能读
   `info / item(嵌套) / request(url/header/body/query/auth) / variable / 环境文件`。
2. **变量插值引擎**：`{{var}}` 替换、优先级（环境 > collection > 内置）、
   `{{$timestamp}}` 这类动态变量、`{{$guid}}`、未定义变量报错而不是静默替换成空。
3. **请求树 UI**：左侧请求列表（可折叠、可搜索、上下走、`/` 过滤），右侧响应面板。
4. **发送与响应查看**：状态码（按 2xx/3xx/4xx/5xx 着色）、响应头、响应体（JSON 格式化 + 折叠）、
   耗时、响应大小。
5. **请求编辑**：URL、method、headers、body 在 TUI 里改（内存态，能回写 collection 更好）。
6. **Runner + 断言**：批量跑一个 collection，按 `tests` 脚本里的断言条数/JSON 路径
   检查响应，输出通过/失败表。

### 2.2 不做什么（明确排除，写进 README）

- **不实现完整的 Postman scripting**（`pm.*` 那套 JS 沙箱）。Runner 的断言只支持
  **声明式的一小组**：`status`、`header`、`json_path 等于/包含/存在`、`response_time < N`。
  写清楚「这是子集」，别假装兼容。
- **不引 `curl` 子进程**，也不做 `curl` 命令回显（要做也只做「复制为 curl」，不执行）。
- **不做 GraphQL / gRPC / WebSocket**。HTTP/1.1 明文 + TLS 够。
- **不做多用户 / 云同步 / workspace**。本地文件一把梭。
- **鼠标支持保留**：`mouse.mbt` 原样 copy，滚轮/点击可用；键盘仍是主线。

## 三、包划分

单仓库多包，一个包一个目录。与 `moonbit_dive` 同一套约定。

```
collection/      v2.1 对象模型 + JSON 读写 + 环境文件
  types.mbt      Collection / Item / Request / Url / Header / Body / Auth
  parse.mbt      JSON → 模型（core/json，不引第三方）
  variable.mbt   {{var}} 插值 + 作用域 + 动态变量
  script.mbt     断言脚本的解析与求值（子集）
http_client/     自研 HTTP 客户端（不引 moonfetch）
  url.mbt        URL 解析（scheme/host/port/path/query，含编码）
  request.mbt    组装请求行 + header + body（Content-Length / chunked）
  client.mbt     socket 连接（core/async/socket + core/async/tls）、发送、读响应
  response.mbt   状态行 / header / body / 计时 / 大小，流式截断
  redirect.mbt   重定向、cookie（可选 P2）
runner/          批量执行 + 断言判定
  runner.mbt     按 collection 顺序跑，收集 Result
  assert.mbt     断言求值 → Pass/Fail 报告
  report.mbt     text / JSON 两种输出
tui/             完整 copy moonbit_dive/tui（见 1.1），底座 moonbit-community/tty
  screen.mbt style.mbt width.mbt width_tables.mbt
  terminal.mbt alt_screen.mbt            ← 同款 tty 底座，原样
  layout.mbt viewport.mbt components.mbt util.mbt focus.mbt
  keys.mbt mouse.mbt                     ← 按键解码 / 鼠标，原样保留
  list_view.mbt   请求树（替代 tree_view.mbt）
  model.mbt       「collection → 详情数据源」（替代原 model.mbt）
  render.mbt app.mbt                     ← 数据源改读 collection
cmd/main/         CLI 入口（`moonpostman-tui <collection.json>`）
```

**依赖方向单向**：`collection` → `http_client` → `runner` → `cmd/main`
（左边被右边依赖：collection 不依赖任何本仓包，http_client 依赖 collection 的数据类型，依此类推）。

`tui` 是**旁支**：它依赖 `collection` / `runner` 的数据类型，但**不依赖 `http_client` 的实现**——
发请求这件事由 `cmd/main` 以回调（或返回任务描述）的方式注入。这条是刻意的：
`tui` 的可测性全靠「不碰 IO」，把 http 关在门外，L0–L3 的单测就不会被真实网络拖住。

## 四、核心设计要点

### 4.1 变量插值（这是真正容易做错的一块）

Postman 的坑都在这里：

- **优先级**：环境变量 > collection 变量 > 内置动态变量。同一个 key 多处定义时，越靠前越高。
- **递归展开**：`{{host}}` 展开成 `{{base}}/api`，要再展开一次；**必须有循环检测**
  （`a` → `b` → `a` 直接报错，而不是死循环）。
- **作用域顺序**：URL 里的 `{{var}}`、header 里的、body 里的，用的是**同一份解析后的快照**
  ——一条请求要么全部展开成功，要么整体报错（变量缺失时给「`{{token}}` 未定义」的红色提示）。
- **不做「悄悄替换成空串」**：未定义变量保持原样 `{{token}}` 并在 UI 上标红。这是 curl 与
  Postman 的分歧点，必须选一边并写进文档。

### 4.2 HTTP 客户端：自己写的那部分到底有多少

`moonbitlang/core/async` 提供 `socket` 与 `tls`，所以**传输不写**；要写的是协议层：

- 请求行 + header 拼装（`Host` 必须带端口；`Content-Length` 或 `chunked`；`Accept-Encoding: gzip` 要显式带上才拿压缩体）
- 响应解析：状态行、头（多值合并、大小写不敏感）、body
  （`Content-Length` / `Transfer-Encoding: chunked` / 读到 EOF 三种模式）
- **gzip / deflate** 解压（`Content-Encoding`）：core 有 `compress/gzip` 与 `compress/flate` / `compress/zlib`，`zlib` 是 deflate 的外层
- 重定向：3xx 跟不跟、跳几次、跨域时要不要带 `Authorization`
- 超时与取消：用一个 deadline + `with_timeout`，请求能被 Cancel（切到另一条请求时）
- **响应体截断**：TUI 里动辄 10MB 的 body 会把内存吃光，读前 N 字节 + 大小原样显示

### 4.3 响应体渲染

- JSON：解析（`core/json`）→ 树形折叠 → 语法着色（key / string / number / bool）
- 非 JSON（text、html、二进制）：原样按行显示；二进制给前 512 字节 + 十六进制
- 大响应：只解析前 64KB 做格式化，剩余显示「…截断，共 N 字节」

### 4.4 TUI 布局

```
+--collection------------------+--request-----------------------------+
| v auth                      | POST https://api.example.com/login    |
|   > login                   | Authorization: Bearer ***            |
|   v users                   | Content-Type: application/json       |
|     > list                  | { "user": "a", "pass": "***" }       |
+-----------------------------+--response----------------------------+
| ? help                      | 200 OK  142ms  1.2 KB                |
| / filter                    | {                                    |
+-----------------------------+   "token": "..."                      |
                              | }                                    |
+--status------------------------------------+  [1/12] [GET]  idle    |
+--------------------------------------------------------------------+
```

面板与 `moonbit_dive/tui` 的 `Layout` / `Pane` / `Focus` 完全同构，只是 PaneId 换成
`Collection / Request / Response / Status / Help / Popup`。**窄屏退化成单栏**（沿用它的
`left_width() / right_width()` 规则）。

键位（沿用它的 `action_of_key` 风格、一张表到底）：

| 键 | 动作 |
|---|---|
| `↑↓ j k` | 请求列表 / 响应滚动 |
| `←→ h l` | 折叠 / 展开、在面板间切换焦点 |
| `Tab / Shift+Tab` | 切焦点 |
| `Enter` | 发送当前请求 |
| `e` | 编辑请求（URL / headers / body） |
| `s` | 切换响应视图（body / headers / raw） |
| `/` | 过滤请求 |
| `?` | 帮助 |
| `q` / `Ctrl+C` / `Esc` | 退出（`Esc` 在浮层开着时只关浮层） |

### 4.5 状态机与可测性

`moonbit_dive/tui` 最值得抄的是它的**可测性设计**：L0–L3 全是纯函数（`action_of_key`、
`Layout::compute`、`Screen::to_repr`），只有 L4 碰 IO。本方案沿用：

- `apply_action(Action, AppState) -> Bool` 纯状态转移 → 单测直接喂 `Action`
- `Screen` 有 `row_string(row)` → 单测断言「画出来是什么字样」
- 关键帧可比对：给定 AppState，画到 `Screen`，断言若干行
- **请求的发起是「返回一个待执行的任务描述」**，执行在 L4 里 —— 于是「按 Enter 之后
  状态变成 `Sending`」这件事本身可单测，不用真发请求

## 五、里程碑

| 阶段 | 交付 | 验收 |
|---|---|---|
| **P0 骨架** | `collection` 模型 + `parse` + `variable`；`moon.mod` + 包骨架；Apache-2.0 | `parse` 能把一个真实 `postman_collection.json` 读成模型；插值单测（含循环检测、未定义变量） |
| **P1 发请求** | `http_client`：URL 解析、请求拼装、socket + TLS、响应解析、chunked / gzip | 对着 `httpbin`（或任意公网）打通 GET/POST/带 header/带 body；状态码、header、body 都拿到 |
| **P2 界面** | 完整 copy `moonbit_dive/tui`（同款 `moonbit-community/tty` 底座）；`list_view.mbt` 替代 `tree_view.mbt`、`model.mbt` 换「collection → 详情数据源」；请求树 UI | pty 里跑：加载 collection → 选一条 → 按 Enter → 响应显示出来；`q` 退出后终端干净 |
| **P3 体验** | 编辑请求、响应格式化/折叠、耗时/大小、状态着色、帮助浮层、过滤 | 上面那些键位表里的键全可用；窄屏退化正常 |
| **P4 Runner** | `runner` + `assert` + `report`（text / JSON） | `moon run ... -- run collection.json` 批量跑完出报告；断言失败退出码非 0 |
| **P5 收尾** | README、申报书、demo fixture、CI（`moon check` / `moon test` / `moon fmt --check`） | 全套 CI 绿 |

**规模预估**（有效代码行）：collection 1,000 + http_client 1,200 + runner 600 +
tui 移植/改写 2,500 + cmd 300 + 测试 1,500 ≈ **7,000 行**，
落在 4,000–10,000 行区间里。

`tui` 那 2,500 行的来历：`moonbit_dive/tui` 全包 4,518 行，整包原样 copy（`tty` 底座同款），
只有 `tree_view.mbt` → `list_view.mbt`、`model.mbt` → 「collection → 详情数据源」这两处重写，
`render.mbt` / `app.mbt` 换数据读取，再加请求编辑约 500 行。
**可搬的部分占九成**，所以 P2 的工期比从零写界面短得多。

## 六、与 `moonbit_dive/tui` 的借用与合规

- `moonbit_dive` 是 **Apache-2.0**，与本项目同许可，Apache-2.0 允许在保留声明的前提下
  派生与再分发——所以「搬」是许可允许的，**前提是声明到位**。
- 做法：搬来的文件**头部保留来源声明**（`Derived from PaiGack/moonbit_dive tui/<file>`，
  Apache-2.0，含原仓库链接），仓库根部放本项目 `LICENSE`（Apache-2.0）+
  一个 `NOTICE` 逐条列出派生文件。原仓库不复制进来，只引用链接。
- README 写清：**TUI 分层与 L0–L1 实现来自 PaiGack/moonbit_dive，其余（collection 解析、
  变量插值、HTTP 客户端、runner、断言、响应格式化、list_view、collection 数据源）为本项目自写。**
  这是对「TUI 用 moonbit_dive/tui，其他自己写」这条要求的直接落实。
- `width_tables.mbt` 是**生成文件**（原仓用 `scripts/gen_width_tables.py` 生成）。
  要连生成脚本一起带过来，或按它重跑一遍生成过程——都不算第三方依赖。
- 不引的（与上面无关，另外说明）：`rabbita_tui`、`mizchi/tui`、
  `moonfetch`、`moonpostman`。本方案 `moon.mod` 只有 `moonbit-community/tty` +
  `moonbitlang/async` 两行依赖。

## 七、风险

| 风险 | 影响 | 应对 |
|---|---|---|
| **鼠标 / ESC 事件保留** | copy 时漏掉 `mouse.mbt` 或事件路径 | `keys.mbt` / `mouse.mbt` 原样 copy，`tty` 用同款底座，pty 单测钉住 |
| **事件循环里同时跑「读键」和「请求」** | 请求卡住 UI，或读键排不到调度 | 已实测：`with_task_group` 下两者共存。请求走独立 task；**画帧路径上禁止同步阻塞** |
| **`/dev/tty` 拿不到**（CI、重定向、容器无 tty） | 一进就崩 | 进 alt screen **之前**先探测；拿不到就退化成一行错误提示，不切屏 |
| **`moonbit-community/tty` API 变动** | 编译失败 | 版本在 `moon.mod` 里钉死；事件入口包一层薄封装隔离 |
| **chunked / gzip / 重定向边界** | 响应解析错 | 每个模式都有 fixture 单测（手工构造字节流） |
| **Postman collection 的方言** | 别人的 collection 读不了 | 只承诺读 v2.1；读不了的字段**保留原样不丢**（写回时还在） |

**其它上游参考**（只对语义，不引代码）：`blackmann/go-gurl`、`HalfToothed/gostman`、
`mustafasegf/neoman`（都是别的语言里的成熟 TUI HTTP 客户端），许可与版本各自核过、
只在 README 里写「参考了它们的交互」。

## 八、要定的事（每条给了我的建议，说一句就按建议走）

| # | 事 | 建议 | 另一条路 |
|---|---|---|---|
| 1 | `moonbitlang/async` 算不算「第三方依赖」 | **放行**（官方、非 core；socket/TLS 只有它有） | 不放行 → 要自己写 socket + TLS 握手，多 2,000+ 行且没选题价值 |
| 2 | 项目叫什么 | 先按 **`moonpostman-tui`** 写；发布前可改 | 名字别带 `postman` 字样（Postman 是商标），**建议改成 `mbtui-http` 之类**，见下 |
| 3 | 断言子集够不够 | **声明式子集**（status / header / json_path / response_time） | 完整 `pm.*` JS 沙箱 → 得在 MoonBit 里塞一个 JS 解释器，直接砍掉 |
| 4 | 要不要真的写回 `collection.json` | **先不做**（P0–P2 只读），要写回再单开 | 写回要处理「注释、字段顺序、未知字段」的全保留，工作量不小 |
| 5 | 第一步先做哪块 | **P0 `collection` 解析 + 插值**，纯逻辑、能单测、先把数据摸清 | 也可以先打 P1 的 HTTP 客户端（能立刻看到真响应） |

**第 2 条单独说**：Postman 是 Postman Inc. 的商标，项目名带 `postman` 有商标风险
（上一轮讨论 cpui 时也碰到过同一类问题）。
所以方案里用 `moonpostman-tui` 只是**内部代号**，正式发布前要换名
（README、目录名、moon.mod 的 `name` 都要跟着改）。**现在就换还是发布前换，你说。**

## 九、下一步

方案定了就按 P0 开工：

1. `moon.mod`（`name` 待定、Apache-2.0、`moonbitlang/async` 一行依赖）
2. `collection/` 包骨架 + `types.mbt` + `parse.mbt`（`core/json` 读 v2.1）
3. `variable.mbt`：`{{var}}` 插值 + 循环检测 + 未定义变量报错，一套单测
4. 拿一个真 `postman_collection.json` 当 fixture，`moon test` 跑绿

跑完把「能读一个真 collection 并完成插值」这个最小闭环给你看。
