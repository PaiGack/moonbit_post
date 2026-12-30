# Moonbit TUI Post 整体方案

> 一句话：**用 MoonBit 写一个「类 Postman」的终端 HTTP 客户端 —— 在 TUI 里组织、
> 编辑、发送 HTTP 请求，看状态码 / header / 响应体 / 耗时，并能批量执行与断言。**

## 定位

产品目标是做一个跑在终端里的 Postman 式 HTTP 调试器，而不是「一个 collection 文件浏览器」。
围绕这个目标，核心能力是：请求树的组织与查找、请求编辑、发送与响应查看、`{{var}}` 变量、
以及批量执行与断言。

**Postman Collection v2.1 与 OpenAPI / Swagger 是当前的两个数据入口**：第一版从导入
`collection.json` 起步，复用现成的请求组织方式和测试资产；OpenAPI / Swagger（含 YAML，
三个版本）已作为第二个入口落地，见 [import.md](import.md)。模型仍是内部那一个
`collection.Collection`——Collection 不是工具的定义，也不是唯一可能的数据来源。
工作区（`.mpost/`：原生请求、向上查找、导入源缓存引用）也已落地，见 §4.7；
剩余演进方向（环境变量文件与历史、更多导入来源、断言扩展）见第五节末尾，
那些尚未实现，本方案其余章节描述的都是已落地的架构。

## 一、约束（先钉死，后面所有取舍都从这三条推出）

| 约束 | 含义 | 后果 |
|---|---|---|
| **TUI 沿用自有的 `PaiGack/moonbit_dive/tui`** | 整个 `tui` 包直接搬过来用：画布 / 布局 / 面板 / 焦点 / 按键解码 / 鼠标 / alt-screen / 增量重绘，连鼠标都保留 | 这是自己项目里的代码，不算第三方依赖；不发明新的终端抽象，也不引 `rabbita_tui`、`mizchi/tui` |
| **其余全部自己写** | Collection 解析、变量插值、HTTP 客户端、runner、断言、响应格式化、状态机、测试 | 不引 `moonpostman`、`moonfetch`、`curl` 绑定 |
| **TUI 底座用 `moonbit-community/tty`** | 与 `moonbit_dive/tui` 同款依赖，直接复用它的 `Tty` / 事件 / 鼠标 / 命令序列 | 除 `moonbit-community/tty` 与 `moonbitlang/async` 外不加其它第三方模块；不引 `moonfetch` / `moonpostman` |
| **YAML 用 `moonbit-community/yaml`** | OpenAPI 文档里的 `.yaml` 占绝大多数；这个库只当「YAML → Json」的前置步骤用 | 依赖表新增第三行 `moonbit-community/yaml@0.0.10`（MIT）；**只吃它的事件流**，不走 `Yaml::to_json`（详见 [import.md](import.md)） |
| **pty 单测用 `moonbit-community/pty`** | `moon test` 的进程没有控制终端，界面验收必须把 app 跑在一个真伪终端里；自写 `fork` + `/dev/ptmx` 的 C stub 不划算，也只在 Unix 成立 | 依赖表第四行 `moonbit-community/pty@0.5.0`（Apache-2.0），**只加到 `tests/`**，产品代码不引；native 走 `/dev/ptmx`，Windows 走 ConPTY |
| **XML 解析用 `moonbit-community/XMLParser`** | TUI 树形预览与请求 `Content-Type` 推断需要解析良构 XML | 依赖表新增 `moonbit-community/XMLParser@0.2.7`；`moonbit-community/` 生态在 MoonBit 中约等于社区标准库（std），优先复用而非手写解析器 |

> 注：**`moonbit-community/` 约等于 MoonBit 的社区标准库（std）**（涵盖 `tty`、`yaml`、`pty`、`XMLParser` 等基础能力），与 `moonbitlang/core`、`moonbitlang/async` 一同作为基础底座使用。

`moonbit-community/tty` 是必须的：`moonbit_dive/tui` 的按键解码、鼠标、命令序列都长在它上面，
换成 core 的 `async/tty` 反而要把这些重写一遍、并且会丢掉鼠标支持。所以**直接用它**。

### 1.1 「TUI 沿用自有 `moonbit_dive/tui`」怎么用

`moonbit_dive/tui` 是自己项目 `PaiGack/dive` 里的一个**包**，不是第三方库，也不涉及
授权 / 派生 / NOTICE 这类合规问题——它就是自己的代码，直接搬过来用。
用法是**把整个 `tui` 包搬过来**作为本仓 `tui` 包，`tty` 底座用同款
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

搬过来后**要改掉的**只有两处：

1. **`tree_view.mbt` 换成 `list_view.mbt`（请求树）**。
2. **`model.mbt` 换成「collection → 详情数据源」**：数据源从 `layer_tree` 换成 `collection`，
   `render.mbt` / `app.mbt` 里读 `@layer_tree.*` 的那几处换成读自己的模型。

其余文件**整个 `tui` 包原样沿用**，用同款 `moonbit-community/tty` 底座，
`keys.mbt` / `mouse.mbt` / `style.mbt` / `terminal.mbt` / `alt_screen.mbt` 一并保留，
**鼠标支持不砍**。

| 文件 | 行数 | 处理 |
|---|---|---|
| `screen.mbt` | 199 | ✅ 原样沿用 |
| `width.mbt` + `width_tables.mbt` | 277 + 356 | ✅ 原样沿用（含生成脚本） |
| `layout.mbt` | 363 | ✅ 原样沿用 |
| `viewport.mbt` | 84 | ✅ 原样沿用 |
| `components.mbt` | 98 | ✅ 原样沿用 |
| `focus.mbt` | 78 | ✅ 原样沿用 |
| `util.mbt` | 43 | ✅ 原样沿用 |
| `style.mbt` | 178 | ✅ 原样沿用（依赖 `@tty.color.Color`，底座同款，无需改） |
| `terminal.mbt` | 218 | ✅ 原样沿用（依赖 `@tty.Command`，同款） |
| `alt_screen.mbt` | 97 | ✅ 原样沿用 |
| `keys.mbt` | 309 | ✅ 原样沿用（依赖 `@input.KeyEvent`，同款） |
| `mouse.mbt` | 148 | ✅ 原样沿用（鼠标保留） |
| `render.mbt` | 771 | 🔧 数据源从 `@layer_tree` 换成读 `collection` 的行 |
| `app.mbt` | 560 | 🔧 主循环原样，数据源换掉 |
| `tree_view.mbt` | 679 | ❌ 换成 `list_view.mbt`（请求树） |
| `model.mbt` | 60 | ❌ 换成「collection → 详情数据源」 |

一句话：**`tui` 整包直接沿用，`tty` 底座用同款 `moonbit-community/tty`，只改数据源那两处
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

1. **文档导入（两个入口，产物同一个模型）**：
   - Postman Collection v2.1 的 `collection.json`，能读 `info / item(嵌套) /
     request(url/header/body/query/auth) / variable / 环境文件`；
   - OpenAPI / Swagger（swagger 2.0 / openapi 3.0 / 3.1，JSON 与 YAML 都认），
     按 tag 分组、路径参数转 `{{var}}`、请求体按 schema 生成示例、认证转 collection auth。
   两者都不是产品的边界；见「定位」、[import.md](import.md) 与第五节末尾的演进方向。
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
- **GraphQL 只做请求体**：`body.mode = "graphql"`（`query` + `variables`，发出去是
  `POST` + `application/json` 的 `{"query":…,"variables":{…}}`），variables 必须是
  合法 JSON 对象/数组否则拦下不发；不做订阅 / WebSocket 传输 / introspection / 语法校验。
  **不做 gRPC**。HTTP/1.1 明文 + TLS 够。
- **SSE（`text/event-stream`）支持**：靠响应头里的 `Content-Type` 自动识别，逐条事件
  增量读，不当成一次性响应读干（见 `http_client/sse.mbt` / `http_client/stream.mbt`）。
- **WebSocket（`ws://` / `wss://`）支持**：按 URL 的 scheme 判定（不加声明字段），
  握手 / 收发 / close 由 `http_client/ws.mbt` 薄封装 `moonbitlang/async` 的 websocket
  实现；TUI 里连接活着的期间复用同一个请求（`Enter` 发一帧、`x` 断连），
  发送输入行与预设消息存在请求的 `x-mpost-ws` 里（见 §5 的 ws 小节）。
- **不做多用户 / 云同步**。本地 `.mpost/` 工作区一把梭（工作区本身已落地，见 §4.7）。
- **鼠标支持保留**：`mouse.mbt` 原样沿用，滚轮/点击可用；键盘仍是主线。

## 三、包划分

单仓库多包，一个包一个目录。与 `moonbit_dive` 同一套约定。

```
collection/      公共对象模型（导入来源的公共产物）+ JSON 读写
  types.mbt      Collection / Item / Request / Url / Header / Body / Auth
  parse.mbt      Postman Collection v2.1 的 JSON → 模型（core/json，不引第三方）
  build.mbt      构造器（给 openapi 等其它导入包用；字段对外只读）
  variable.mbt   {{var}} 插值 + 作用域 + 动态变量
  script.mbt     断言脚本的解析与求值（子集）
openapi/         OpenAPI / Swagger 文档 → Collection（第二个导入入口）
  doc.mbt          parse_document（JSON / YAML → Json）+ kind_of（版本识别）
  yaml.mbt         @yaml 事件流 → Json（绕开非字符串键报错与 BadValue panic）
  ref.mbt          JSON 指针 + $ref 解析 + {var} → {{var}}
  schema.mbt       schema → 示例值（example / default / enum / allOf / oneOf / 环检测）
  to_collection.mbt  swagger 2.0 / openapi 3.0 / 3.1 → Collection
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
tui/             沿用自有 moonbit_dive/tui（见 1.1），底座 moonbit-community/tty
  screen.mbt style.mbt width.mbt width_tables.mbt
  terminal.mbt alt_screen.mbt            ← 同款 tty 底座，原样
  layout.mbt viewport.mbt components.mbt util.mbt focus.mbt
  keys.mbt mouse.mbt                     ← 按键解码 / 鼠标，原样保留
  list_view.mbt   请求树（替代 tree_view.mbt）
  model.mbt       「collection → 详情数据源」（替代原 model.mbt）
  render.mbt app.mbt                     ← 数据源改读 collection
cmd/mpost/         CLI 入口（`mpost <collection.json>`）
  import.mbt      文本 → Collection 的分发（认 JSON/YAML × Postman/OpenAPI）
```

**依赖方向单向**：`collection` → `http_client` → `runner` → `cmd/mpost`
（左边被右边依赖：collection 不依赖任何本仓包，http_client 依赖 collection 的数据类型，依此类推）。
`openapi` 与 `http_client` 同层：**只依赖 `collection`**，不依赖 `http_client` / `runner`；
`cmd/mpost` 同时依赖两者。反过来 `collection` **不认识** `openapi`——否则成环。
于是「导入来源」是并列的适配器，模型只有一个，见 [import.md](import.md)。

`tui` 是**旁支**：它依赖 `collection` / `runner` 的数据类型，但**不依赖 `http_client` 的实现**——
发请求这件事由 `cmd/mpost` 以回调（或返回任务描述）的方式注入。这条是刻意的：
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

80×24 主目标画面（设计方案见 [tui-redesign.md](tui-redesign.md)）：

```
行 0   mpost v0.1.0  │  workspace: ~/repo/.mpost  │  env: dev
行 1   ┌─ >workspace───────┬ ── request · /auth/login ─────────────────────────────────
行 2   │  - auth            │ [POST] http://127.0.0.1:8080/auth/login     [SEND]
行 3   │>     login     POST│ ─────────────────────────────────────────────────────────
行 4   │  - users           │ { "user": "a" }
...
行 7   │                    │ ── response ──
行 8   │                    │ ● 200 OK        12ms      5 B
行 9   │                    │ [- body]  [+ headers (1)]  [+ raw]
行 10  │                    │ ─────────────────────────────────────────────────────────
行 11  │                    │ - "token": "abc"
...
行 22  └────────────────────└──────────────────────────────────────────────────────────
行 23  ↵/space send  / find  i edit  a new  ? keys                        [3/3]  [POST]
```

- 左栏 22 列（外层，内容 20 列，占 27%），画直角框 `┌ ┬ │ └ ┴ ─`，框标题显示当前工作区名（工作区即唯一根，树里不再有根节点）；右侧主体 57 列（71%），用横线分节替代双层方框
- `PaneId` / `Focus` 均有 `List / Request / Response` 三格（`Detail` 保留为 `Request` 兼容别名）；右栏在 `Layout` 里按固定行数切分（80×24 下请求 6 行、响应 16 行，浏览态与编辑态一致），`── response ───` 锚点绝对不漂移
- 请求与响应共用 `[- 当前显示] [+ 未显示]` 单选标签语法；请求编辑态 `method / protocol / uri` 同行，`headers` 为结构化 k/v 编辑（key、value 各自独立 `TextBuffer`），`Esc` 保存退出、`Ctrl+Enter` 保存并发送
- 命令带行 0 用 `│` 分段：`mpost v0.1.0`、`workspace: <.mpost 目录>`（青色标签）、`env: <激活 env 名称>`（蓝色标签，未激活暗色显示 `(none)`）；`workspace` 路径默认 `auto` 显示（cwd 相对 / `~/` 相对 / 绝对路径最短优先，cwd 相对不允许 `../..`，并列 cwd 优先），`env` 只显示激活名；路径太长在保住标签前提下保留尾部；编辑态右端显示 `[edit]`；`P` 打开路径浮层查看完整路径并切换显示模式（`auto` / `cwd` / `home` / `abs`）；状态行 80 列内完整可读，临时消息占前缀而不抹掉键位提示
- 请求区顶线显示 `── request · /<path> ──`（请求在工作区树里的路径，顶层请求为 `/name`，嵌套请求为 `/folder/.../name`；无请求占位为 `── request ──`）；下一行 `[METHOD] URL` 末尾固定 `[SEND]`（始终可见且可点击；编辑态点击=保存并立刻发送）
- 窄屏（< 57 列）退化成单栏：左栏占满，`1` / `2` / `3` 切「树 / 请求 / 全屏响应」三视图；删除确认改小居中框且默认高亮 `cancel`

完整键位表见 [keymap.md](keymap.md)。

### 4.5 状态机与可测性

`moonbit_dive/tui` 最值得抄的是它的**可测性设计**：L0–L3 全是纯函数（`action_of_key`、
`Layout::compute`、`Screen::to_repr`），只有 L4 碰 IO。本方案沿用：

- `apply_action(Action, AppState) -> Bool` 纯状态转移 → 单测直接喂 `Action`
- `Screen` 有 `row_string(row)` → 单测断言「画出来是什么字样」
- 关键帧可比对：给定 AppState，画到 `Screen`，断言若干行
- **请求的发起是「返回一个待执行的任务描述」**，执行在 L4 里 —— 于是「按 Enter 之后
  状态变成 `Sending`」这件事本身可单测，不用真发请求

### 4.6 导入与底层数据抽象

两个入口（Postman v2.1 / OpenAPI 三代）汇流到同一个 `collection.Collection`：

```
文本 ──► parse_document ──► Json ──► kind_of ──┬─ openapi/swagger ─► openapi/ ─┐
            (JSON 或 YAML)                     ├─ 有 info+item ────► collection/─┤─► Collection
                                               └─ 都不是 ──────────► 报错退 2   ┘
```

**「抽象一层」的答案是：`Json` 就是那一层，不再造 `Value`。**

- YAML 只是另一种写法的 JSON，解析完就是同一棵树；再包一层自有类型只会多出双向转换。
- Postman Collection 的入口同样是 `Json`，三种来源汇到同一类型，下游只认它。
- 真正要抽象的是「文本 → Json」这一步，落在 `openapi/doc.mbt` 的
  `parse_document` / `kind_of` 两个函数上，各只做一次。

YAML 依赖 `moonbit-community/yaml@0.0.10`，但**只吃它的事件流**（`Parser` +
`MarkedEventReceiver`），自己拼 `Json`：这个库的 `Yaml::to_json()` 遇到非字符串键
（OpenAPI 里 `responses: { 200: ... }` 很常见）会整份文档报错，`BadValue` 还会 panic。
细节与全部转换口径见 [import.md](import.md)。

### 4.7 工作区（`.mpost/`）与 TUI 的写路径

工作区是**本地的、文件即数据库**的一层：不依赖任何全局路径，`.mpost/` 放在项目根。

```
<ws>/.mpost/workspace.json      版本 1 + 名字 + workspace 变量 + 导入源引用 + active_env
<ws>/.mpost/requests/<id>.json  一条原生请求一个文件（id 内容无关、随文件存下来）
<ws>/.mpost/imports/<hash>.json 导入源原文快照（sha256 命名，可读可 diff）
<ws>/.mpost/env/<name>.json     环境变量文件（{ name, values: [Variable] }）
```

**向上查找语义**（同 git）：从当前目录逐级向上找 `.mpost/`，命中第一个就用它；
一路到根都没有就在当前目录建一个空工作区。`$MPOST_WORKSPACE` 是唯一旁路
（给了就直接用，不再向上找；测试 / CI 用）。

**一请求一文件**：`requests/<id>.json` 存 `id` / `name` / `request` / `assertions` /
`source` / `folder`（原生请求的嵌套文件夹路径，顶层缺省），本层不认识的顶层字段进 `extra` 原样写回（对齐 `collection` 的 `extra` 路子，
字段顺序稳定、diff 友好）。id 字符集锁死在 `[A-Za-z0-9_-]`、长度 1..64，杜绝路径穿越；
生成后随文件存下来，改内容 id 不变。`assertions` 是 `collection.parse_script` 认的
原始脚本行，喂给 runner 前还原成 `listen: test` 的 `event[].script.exec`。

**导入源缓存引用**：`workspace.json` 的 `sources[]` 记
`{source, hash, imported_at, ids, tree}` —— 源路径、原文 sha256、导入时间、这个源过来的
请求 id 列表，以及导入时的目录树 `tree`（文件夹 / 请求叶子的嵌套结构，空文件夹也保留；
旧工作区没有这个字段时按 ids 平铺）。一次导入落三样东西：原文快照（`imports/<hash>.json`，
原文 + 规范化后的 collection）、按 collection 重建的 `requests/<id>.json`、`sources` 引用
（旧 id 的请求文件随之删掉，不留孤儿）。同源同 hash 且快照还在时幂等，什么都不写。

启动时按 `sources` 逐个对账：hash 没变直接信快照（不重解析——YAML / OpenAPI 打起来
不便宜）；变了重导并换快照；源文件没了只报一条 warning、走快照继续，工作区不瘫；
源在但解析失败保留旧缓存。`o` 是唯一的导入落盘入口，`mpost <file>` 只读不写工作区。

**环境变量文件**：`env/<name>.json` 存 `{ name, values: [Variable] }`（`type_` / `disabled` /
`extra` 跟着变量走）。`workspace.json` 只记 `active_env`（缺省=没有激活环境，`version` 仍是 1，
旧文件照读）；环境名走 `check_env_name`（小写 `[a-z0-9_-]`，长度 1..64，比请求 id 更严，
避免大小写不敏感文件系统同名冲突，也堵路径穿越）。作用域优先级：激活环境 > workspace 变量 >
导入源快照里的 collection 变量。

**变量基线与合并**：编辑器打开时记录展示的启用 key 作为 `baseline`；保存时调用
`merge_variables(existing, pairs, baseline~)`：已有条目的 `type_` / `disabled` / `extra` 只换 value；
旧启用变量不在 pairs 里且属于 baseline 才删除（用户删行），不在 baseline 的旧变量（磁盘新增 /
未展示）保留；disabled 变量未见保留、同名出现在 pairs 里则更新并启用；`baseline` 缺省不删除。
`v`（工作区变量）与 `V` 管理器里的环境文件共用这套合并规则。编辑器文本解析 / 格式化支持双引号
转义（换行 / 制表 / 引号 / 反斜杠），保证 `format → parse` 往返值不丢。

**环境管理器（`V`，`tui/env_manager.mbt`）**：`V` 打开浮层，首次先用缓存并可显示 loading，
同时发 `Effect::ListEnvs`；同一时刻只允许一个环境类 effect 在途（`env_busy`），回执带
`EnvOutcome { op, info? }`（失败也带 op 以清 busy）。列表含 `(none)`、环境文件行，以及
`active_env` 指向缺失文件时的 `[missing]` 行；坏文件行标 `[error]`。支持新建（小写名字校验）、
编辑（target / baseline）、激活 / 切回 `(none)`、删除确认（`y`）；激活 / 保存 / 删除后只更新
`collection` 与 `vars` 并刷新详情（`replace_env_collection`），不清响应缓存 / 折叠 / 草稿 /
滚动位置。删除 active 环境时先删文件、再清 `workspace.json` 的 `active_env`。

**保存不丢字段**：编辑器只覆盖 method / url / headers / query / body / auth，其余以原请求为基底
原样带走——`description`、请求级 `extra`、url 的其它字段与 `extra`、请求头 / query 的
`disabled` 与 `description`、同 mode body 的 `extra`（v2.1 的 `options`）；老的禁用项不在
新列表里就补回末尾。

**请求限制（`cmd/mpost/limits.mbt`）**：总超时 / 连接超时 / 响应体上限 / 是否校验 TLS /
是否跟随重定向五项，优先级 **单请求 `x-mpost-settings`（`Request.extra`，随请求文件落盘）>
CLI flag（`--timeout` / `--connect-timeout` / `--max-body` / `--verify-tls` /
`--no-verify-tls` / `--follow-redirects` / `--no-redirect`）> 环境变量
（`MPOST_TIMEOUT_MS` / `MPOST_CONNECT_TIMEOUT_MS` / `MPOST_MAX_BODY_BYTES` /
`MPOST_VERIFY_TLS` / `MPOST_FOLLOW_REDIRECTS`）> `workspace.json` 的 `settings` 段 > 默认
（30000 / 10000 / 4194304 / verify_tls=true / follow_redirects=true）**。非法值（非整数、<=0、
超 Int32、非布尔）给一行明确报错退 2，不静默回退。`RequestOptions` 与 `RunOptions` 都带
`connect_timeout_ms` / `max_head_bytes` / `verify_tls` / `follow_redirects`，连接段单独套超时
（超了抛 `ConnectTimeout`，与整包的 `Timeout` 区分）；timeline 开头把生效设置都打出来。

**TUI 设置**：分两层——req 页的 `[+ settings]` 标签展示当前请求的单请求设置（浏览态只读；
按 `i` 或直接按 `s` 进入**就地编辑态**的 settings 标签，表单像 headers 一样画在右栏，
不弹浮层）：`↑↓` / `Tab` 换字段；前三个数值字段只吃数字，后两个布尔开关用 `Space` /
`Enter` / `←→` 切换；`Ctrl+S` / `Esc` 保存并随 `Effect::SaveRequest` 写回该请求文件的
`x-mpost-settings`（只保留原有覆盖与改动过的字段，没动过的继续继承 workspace 默认值）；
非法值留在编辑态并在状态行给一行红字，**不关编辑态、不挂副作用**。左侧 workspace 面板
底部固定一条分隔横线 + `[settings]` 入口（也可按 `S`）打开 `workspace settings` 浮层，
`SettingsEditorState` 只服务这个浮层：同样的字段操作，校验不通过留在浮层里给一行红字，
**不关浮层、不挂副作用**；保存挂 `Effect::SaveSettings` 写 `workspace.json` 的 `settings` 段
作为整个 workspace 的默认值。保存后**当次会话内立刻生效**：单请求 inline 提交先生成内存草稿
覆盖当前详情，workspace 浮层直接更新 `AppState.limits`；`Sender` 每次发送把
`SendRequest.request_settings` 叠在 `RequestLimits` 上（HTTP、SSE、WS 都按当前值组
`RequestOptions`），后端回执带回新 collection；批量跑 `runner.run_one` 也逐请求应用
`x-mpost-settings`。

**`run` 无参**：`mpost run [file] [--json] [--timeout ms]` —— 不带文件时跑当前工作区
的全部请求（原生请求与各导入源的请求合并在同一棵工作区树里），变量取 `workspace.json` 的
collection 级变量，原生请求的 `assertions` 照常参与断言。定位规则与无参启动同一条，
差别只有一条：找不到工作区时报错退 2，**不就地新建**（批量跑是只读动作，不该顺手在
当前目录留一个空 `.mpost/`）。报告与退出码与带文件时一致：全过退 0、断言失败或请求
出错退 1、定位不到工作区 / 参数不对退 2（`cmd/mpost/cli.mbt`）。

**写路径的分工**：`tui` 包不碰 IO，所以新建 / 编辑 / 删除 / 导入 / 改变量都编成一个
`Effect`（`effect.mbt`），由 `cmd/mpost` 注入的 `Backend` 去落盘——与发请求的 `Sender`
一个路子。`apply_action` / 文本态只把 `pending_effect` 置上（纯状态机，可单测），
`run_app` 消费它、在独立 task 里跑 `Backend`，回执带着**新的 `Collection`** 回到主循环，
TUI 直接换数据源（省得自己维护一份与工作区并行的内存模型）。

- 编辑器的数据来源是**未插值原文**（`raw_request_of`）：显示的是插值后的值、写回的是原文，
  不然保存一次就把 `{{var}}` 换成真实地址了
- 树上的行挂原生请求 id：`i`（编辑）/ `d`（删除）靠它找回 `requests/<id>.json`；换数据源后光标按 id 找回原行
- **工作区是唯一的根**：左栏框标题显示工作区名，树里没有「工作区」根节点，也不给导入源套源文件名节点；
  原生请求与所有导入源的请求合并在同一棵树里（原生优先，导入按 `sources` 顺序追加）
- 导入源内容按 `sources[].tree` 直接并入工作区树，还原原 collection 的多级目录
  （顺序、空文件夹都保留）；同名文件夹递归合并（原生目录与导入目录、多个导入源之间都按名字合并）
- 原生请求按各自的 `folder` 路径构成嵌套目录（TUI 新建时名称写 `folder/name`，
  或光标停在任意工作区目录 / 请求上按 `a` 继承当前目录）；导入目录同样可作为新请求的父目录
- 非工作区的请求（`mpost <file>` 一次性入口的）没有 id，`Ctrl+S` 仍只落内存草稿，
  状态行说明原因，不静默
- `mpost <file>` **只读**：打开一份文档不碰工作区，不建 `.mpost/`、不写 `imports/`；
  要存进工作区就在 TUI 里按 `o` 导入（唯一落盘入口，不偷偷写）
- 键位按 vim 的直觉：`i` 进编辑模式（insert）、`Esc` 退出编辑模式并保存（#53：退出后
  `Enter` 就是发送）、`a` 新增、`d` 删除、`o` 导入（`i` 让给编辑后导入挪到 `o`/open）、
  `v` 变量；编辑里 `Ctrl+S` 与 `Esc` 等价、`Ctrl+Enter` 提交后立刻发一次；响应视图切换用 `r`
- 请求编辑是**就地**的：表单画在右栏 `request` 面板里（框标题 `edit request`），不再盖一块
  模态浮层——左栏请求树照旧可见，`Esc` 退出后响应区原样回来；改没改过用编辑器的字段快照判，
  没改过只退出不落盘
- 落盘是异步的，提交的当下就先把改动套在内存 `draft` 上（`Esc` 后马上 `Enter` 发的是改过的
  内容）；`Ctrl+Enter` 的「提交后发送」要等落盘回执回来才发（`send_after_commit`）
- 所有失败的落盘都折成一句话在状态行标红，不 panic、不改退出码
- 回执里的 `focus_id` 决定换树后光标落点：新建 / 保存后靠它把光标移到那条请求上，
  否则光标留在原来那行，接着按 `Enter` 发出去的是旧请求（「新增了用不了」的根因）

## 五、里程碑

| 阶段 | 交付 | 验收 |
|---|---|---|
| **P0 骨架** | `collection` 模型 + `parse` + `variable`；`moon.mod` + 包骨架；Apache-2.0 | `parse` 能把一个真实 `postman_collection.json` 读成模型；插值单测（含循环检测、未定义变量） |
| **P1 发请求** | `http_client`：URL 解析、请求拼装、socket + TLS、响应解析、chunked / gzip | 对着 `httpbin`（或任意公网）打通 GET/POST/带 header/带 body；状态码、header、body 都拿到 |
| **P2 界面** | 沿用自有 `moonbit_dive/tui`（同款 `moonbit-community/tty` 底座）；`list_view.mbt` 替代 `tree_view.mbt`、`model.mbt` 换「collection → 详情数据源」；请求树 UI | pty 里跑：加载 collection → 选一条 → 按 Enter → 响应显示出来；`q` 退出后终端干净 |
| **P3 体验** | 编辑请求、响应格式化/折叠、耗时/大小、状态着色、帮助浮层、过滤 | 上面那些键位表里的键全可用；窄屏退化正常 |
| **P4 Runner** | `runner` + `assert` + `report`（text / JSON） | `moon run ... -- run collection.json` 批量跑完出报告；断言失败退出码非 0 |
| **P5 收尾** | README、申报书、demo fixture、CI（`moon check` / `moon test` / `moon fmt --check`） | 全套 CI 绿 |

**规模预估**（有效代码行）：collection 1,000 + http_client 1,200 + runner 600 +
tui 移植/改写 2,500 + cmd 300 + 测试 1,500 ≈ **7,000 行**，
落在 4,000–10,000 行区间里。

`tui` 那 2,500 行的来历：`moonbit_dive/tui` 全包 4,518 行，整包原样沿用（`tty` 底座同款），
只有 `tree_view.mbt` → `list_view.mbt`、`model.mbt` → 「collection → 详情数据源」这两处重写，
`render.mbt` / `app.mbt` 换数据读取，再加请求编辑约 500 行。
**可搬的部分占九成**，所以 P2 的工期比从零写界面短得多。

### 5.1 演进方向（尚未实现）

第一版以「导入 Postman Collection v2.1」作为请求组织入口，是为了快速复用现成的请求
资产与测试脚本。**工作区（`.mpost/`）已经落地**（目录布局、向上查找、一请求一文件、
导入源快照引用与 `run` 无参见 §4.7），`collection` 包已是内部通用请求模型
（`Collection` 只是它的容器）。往「完整的类 Postman 终端工具」演进，剩下的方向是：

- **请求历史**：保存请求与响应，支持回放（环境变量文件已落地：`env/<name>.json`、
  `active_env` 与 `V` 环境管理器见 §4.7）。
- **Cookie Jar**：自动收 `Set-Cookie`、按域 / 路径 / 安全策略回传与工作区持久化，见
  [cookies.md](cookies.md)（方案稿，尚未实现）。
- **更多导入来源**：OpenAPI / Swagger 已落地（含 YAML，见 [import.md](import.md)）；
  下一步是 curl 命令、Insomnia / HAR 等，与 v2.1 / OpenAPI 并列为入口。
  新增来源照 `openapi/` 的路子：只依赖 `collection`，产出同一个模型。
- **断言与脚本能力扩展**：在声明式子集之外逐步增强，同时保持「不内嵌完整 JS 沙箱」的边界。

这些方向均未排期，与 README 的「演进方向」一致；当前实现仍以第五节上表的 P0–P5 为准。

## 六、自有 TUI 底座与依赖边界

- `moonbit_dive` 是自己的项目，`tui` 包是自有代码，**直接沿用，不涉及第三方授权、
  派生声明或 NOTICE**：整个 `tui` 包搬进本仓作为 `tui/`，由本项目统一维护。
  （文件头部的来源注释只说明来自哪个自有项目，便于追溯，不是合规义务。）
- 分工：**TUI 分层与 L0–L1 实现沿用自 `PaiGack/moonbit_dive`，其余（collection 解析、
  变量插值、HTTP 客户端、runner、断言、响应格式化、list_view、collection 数据源）为本项目自写。**
- `width_tables.mbt` 是**生成文件**（用 `scripts/gen_width_tables.py` 生成），
  生成脚本一并沿用，不算第三方依赖。
- 不引的第三方库：`rabbita_tui`、`mizchi/tui`、`moonfetch`、`moonpostman`。
  本方案 `moon.mod` 的依赖是 `moonbit-community/tty` + `moonbitlang/async` +
  `moonbit-community/yaml@0.0.10`（MIT，只用于「YAML → Json」这一步）+
  `moonbit-community/pty@0.5.0`（Apache-2.0，只用于 pty 界面单测）+
  `moonbit-community/XMLParser@0.2.7`（用于 XML 解析与节点折叠），版本全部钉死。
  其中 `moonbit-community/` 约等于 MoonBit 的社区标准库（std），优先复用其基础库能力。

## 七、风险

| 风险 | 影响 | 应对 |
|---|---|---|
| **鼠标 / ESC 事件保留** | 沿用 / 改数据源时漏掉 `mouse.mbt` 或事件路径 | `keys.mbt` / `mouse.mbt` 原样沿用，`tty` 用同款底座，pty 单测钉住 |
| **事件循环里同时跑「读键」和「请求」** | 请求卡住 UI，或读键排不到调度 | 已实测：`with_task_group` 下两者共存。请求走独立 task；**画帧路径上禁止同步阻塞** |
| **`/dev/tty` 拿不到**（CI、重定向、容器无 tty） | 一进就崩 | 进 alt screen **之前**先探测；拿不到就退化成一行错误提示，不切屏 |
| **`moonbit-community/tty` API 变动** | 编译失败 | 版本在 `moon.mod` 里钉死；事件入口包一层薄封装隔离 |
| **chunked / gzip / 重定向边界** | 响应解析错 | 每个模式都有 fixture 单测（手工构造字节流） |
| **Postman collection 的方言** | 别人的 collection 读不了 | 只承诺读 v2.1；读不了的字段**保留原样不丢**（写回时还在） |
| **OpenAPI 文档的方言**（`$ref` 环、外部引用、非字符串键、3.1 的 `type` 数组） | 导入失败或卡住 | `$ref` 带环检测与深度上限，外部引用不跟进；YAML 走事件流自己拼 `Json`（非字符串键照收）；三份 fixture 各一组断言钉住版本差异 |
| **`moonbit-community/yaml` API 变动 / 行为变化** | 编译失败 | 版本钉死；只用 `Parser` + `MarkedEventReceiver` 事件流，隔离在 `openapi/yaml.mbt` 一个文件里 |
| **导入的响应定义被误当断言** | 误报 / 假失败 | OpenAPI 的响应定义只写进请求 `description` 备注，**不生成断言** |

**其它上游参考**（只对语义，不引代码）：`blackmann/go-gurl`、`HalfToothed/gostman`、
`mustafasegf/neoman`（都是别的语言里的成熟 TUI HTTP 客户端），许可与版本各自核过、
只在 README 里写「参考了它们的交互」。

## 八、要定的事（每条给了我的建议，说一句就按建议走）

| # | 事 | 建议 | 另一条路 |
|---|---|---|---|
| 1 | 断言子集够不够 | **声明式子集**（status / header / json_path / response_time） | 完整 `pm.*` JS 沙箱 → 得在 MoonBit 里塞一个 JS 解释器，直接砍掉 |
| 2 | 要不要真的写回 `collection.json` | **先不做**（P0–P2 只读），要写回再单开 | 写回要处理「注释、字段顺序、未知字段」的全保留，工作量不小 |
| 3 | 第一步先做哪块 | **P0 `collection` 解析 + 插值**，纯逻辑、能单测、先把数据摸清 | 也可以先打 P1 的 HTTP 客户端（能立刻看到真响应） |

## 九、下一步

方案定了就按 P0 开工：

1. `moon.mod`（`name = "PaiGack/post"`、Apache-2.0、`moonbitlang/async` 一行依赖）
2. `collection/` 包骨架 + `types.mbt` + `parse.mbt`（`core/json` 读 v2.1）
3. `variable.mbt`：`{{var}}` 插值 + 循环检测 + 未定义变量报错，一套单测
4. 拿一个真 `postman_collection.json` 当 fixture，`moon test` 跑绿

跑完把「能读一个真 collection 并完成插值」这个最小闭环给你看。
