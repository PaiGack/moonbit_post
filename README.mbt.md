# PaiGack/post

用 MoonBit 写的**终端 HTTP 客户端**——一个跑在终端里的「类 Postman」工具：
在 TUI 里浏览、编辑、发送 HTTP 请求，看状态码 / header / 响应体 / 耗时，
还能批量执行请求并做断言。

它兼容 Postman Collection v2.1：可以把一份 `collection.json` 直接导入成请求列表，
连变量插值和测试断言一起复用。但 **Collection 只是当前的导入格式 / 互通入口，
不是这个工具的定义**——目标是做一个独立的、键盘与鼠标都顺手的 Postman 式终端调试器。

整体方案见 [docs/design.md](docs/design.md)（约束、包划分、核心设计、里程碑、风险）。

## 定位

| 想做的事 | 对应能力 |
|---|---|
| 组织、分组、查找请求 | 左侧请求树（折叠 / 展开、`/` 过滤、鼠标点击） |
| 改 method / URL / header / body 再发 | `e` 打开请求编辑器，改内存草稿，`Enter` 发送 |
| 看响应 | 状态码 / header / body / 耗时 / 大小；`s` 切 body / headers / raw，JSON 格式化 + 折叠 |
| 用变量拼不同目标 | `{{var}}` 插值（环境 > collection > 内置动态变量），未定义变量标红 |
| 一次性跑完并校验 | `run` 子命令批量执行 + 声明式断言，输出 text / JSON 报告 |

**当前形态**：启动时读入一份 Postman Collection v2.1 作为请求列表，编辑只落在内存草稿、
不写回原文件；后续演进方向见文末。

## 当前进度：P0 骨架 + P1 发请求 + P2 界面 + P3 体验 + P4 Runner

已交付：

- `moon.mod`：`PaiGack/post`，Apache-2.0，依赖只有 `moonbit-community/tty` 与
  `moonbitlang/async`（版本钉死）
- `collection/` 包：
  - `types.mbt`：Collection / Item / Request / Url / Header / Body / Auth / Variable
  - `parse.mbt`：`core/json` 读 Postman Collection v2.1（`info / item(嵌套) /
    request(url/header/body/query/auth) / variable`），未知字段原样保留进 `extra`
  - `variable.mbt`：`{{var}}` 插值 + 作用域优先级（环境 > collection > 内置）、
    `{{$guid}}` / `{{$timestamp}}` / `{{$randomInt}}` 动态变量、循环检测、未定义变量报出
- `collection/fixtures/postman_collection.json`：一份真的 v2.1 fixture
- `http_client/` 包（全部自研，不引 `moonfetch`）：
  - `url.mbt`：URL 解析（scheme / host / port / path / query / userinfo，
    组件级百分号编码；`Host` 头非默认端口带端口号、IPv6 加方括号）
  - `request.mbt`：请求行 + header 拼装（`Host` 必带、`Content-Length` 或
    `Transfer-Encoding: chunked`、`Accept-Encoding: gzip, deflate`），
    以及 `collection.Request` → `HttpRequest`（URL / header / body / auth 一起插值）
  - `response.mbt`：状态行 / header（大小写不敏感、多值合并）/ body 三种分帧
    （`Content-Length`、chunked、读到 EOF）/ gzip、deflate 解压 / 大小与截断
  - `client.mbt`：`@socket.Tcp` + `@tls.Tls` 连接、发送、读响应，
    整条流程套 `with_timeout_opt` 做超时，`RequestOptions` 控超时 / 截断 / 证书校验
  - 单测：chunked / gzip / deflate 的手工字节流 fixture、本地环回 TCP 服务端、
    以及连 httpbin 的真实 GET/POST/gzip（外网不可达时自动跳过）
- `tui/` 包（P2）：沿用自有的 `PaiGack/moonbit_dive` 的 `tui` 包，`tty` 底座用同款
  `moonbit-community/tty`，鼠标保留
  - 直接沿用：`screen` / `width` / `width_tables` / `layout` / `viewport` /
    `components` / `focus` / `util` / `style` / `terminal` / `alt_screen` /
    `keys` / `mouse`
  - `list_view.mbt`（替代 `tree_view.mbt`）：请求树，可折叠、上下走
  - `model.mbt`（替代原 `model.mbt`）：「collection → 详情数据源」
  - `render.mbt` / `app.mbt`：数据源改读 collection；主循环用 `with_task_group`
    让 `tty.read_event()` 与请求 task 共存，画帧路径上不做同步等待
  - 进 alt screen 之前先探 `/dev/tty`，拿不到就退化成一行错误提示、不切屏
- `cmd/main/`：CLI 入口
  - `mpost <collection.json>`：全屏 TUI（发送器改注入 `@http_client.send`）
  - `mpost run <collection.json> [--json] [--timeout ms]`：批量跑出报告，
    断言失败或请求出错退出码 1
- `tui/`（P3 体验）：
  - `detail_view.mbt`：详情面板的行构造 —— 响应视图 `body / headers / raw`（`s` 循环切换）、
    JSON 格式化 + 树形折叠 + 语法着色（key 青 / string 绿 / number 黄 / bool 洋红）、
    响应体只解析前 64KB 并给「…截断，共 N 字节」提示、二进制给前 512 字节十六进制 dump
  - `text_line.mbt`：带样式片段（`Span`）的行 + 按 grapheme 落格（控制字符换 `?`）
  - `editor.mbt`：请求编辑（内存态，`e` 打开）—— URL / method / headers / body 四个字段，
    `Ctrl+S` 存草稿按路径覆盖选中请求（不写回 `collection.json`），未定义变量照样原样保留并标红
  - `filter_test.mbt` / `editor_test.mbt` / `detail_view_test.mbt`：P3 单测
  - 键位全表落齐：`↑↓ j k`、`←→ h l`、`Tab / Shift+Tab`、`Enter`、`e`、`s`、`/`、`?`、`q / Ctrl+C / Esc`
  - 帮助浮层（`?`）换成正表；窄屏退化成单栏（沿用 `Layout::compute` 的规则）
  - 鼠标点击：左键点请求树行落光标（文件夹行顺带折叠）、左键点详情行落详情光标、
    右键点详情 JSON 节点折叠 / 展开、滚轮移光标、帮助浮层 / 编辑器 / 过滤输入态不穿透；
    点边框 / 标题 / 状态行不算点中
- `collection/script.mbt`（P4）：断言脚本的**声明式子集**解析与单条求值
  （`status` / `header` / `json_path` / `response_time`），外加 `pm.test` /
  `pm.response.to.have.status` / `pm.expect(...).to.eql(...)` 这几种常见写法的糖
- `runner/` 包（P4）：
  - `runner.mbt`：按 collection 顺序批量跑（插值 → 发送 → 断言），收集 `RunReport`；
    单条出错不中断后面的请求
  - `assert.mbt`：把响应压成 `ResponseFacts` 快照、跑一条请求的全部断言 → Pass/Fail
  - `report.mbt`：`text`（给人看）/ `JSON`（给机器读）两种输出
后续里程碑（P5 收尾）见方案第五节。

## 目录

```
collection/      v2.1 对象模型 + JSON 解析 + 变量插值(variable.mbt) + 断言脚本(script.mbt)
runner/          批量执行 + 断言求值 + text/JSON 报告
http_client/     自研 HTTP 客户端（url / request / response / client）
tui/             TUI 包（沿用自有 moonbit_dive/tui + 请求树/数据源改写）
scripts/         width_tables 生成脚本（随 width_tables.mbt 一起沿用）
tests/           跑 fixture 的黑盒测试 + pty 界面单测（原生目标）
docs/            方案与文档索引
cmd/main/        CLI 入口（读 collection → 全屏 TUI）
```

## 跑测试

```bash
moon check --deny-warn
moon test --target all
moon fmt
```

## 用法

```bash
# 全屏 TUI
moon run cmd/main -- collection/fixtures/postman_collection.json

# 批量跑整个 collection，打印报告（断言失败退出码 1）
moon run cmd/main -- run collection/fixtures/postman_collection.json
moon run cmd/main -- run collection/fixtures/postman_collection.json --json --timeout 5000
```

键位（与 `docs/design.md` §4.4 一致）：

| 键 | 动作 |
|---|---|
| `↑↓ j k` | 请求列表 / 详情滚动（详情焦点下移光标，`←→` 折叠 JSON 节点） |
| `←→ h l` | 折叠 / 展开、在面板间切换焦点 |
| `Tab / Shift+Tab` | 切焦点 |
| `Enter` | 发送当前请求（编辑器里是下一字段 / body 换行） |
| `e` | 编辑请求（URL / method / headers / body，`Ctrl+S` 存草稿、`Esc` 取消） |
| `s` | 切换响应视图（body / headers / raw） |
| `/` | 过滤请求（`Enter` 保留过滤、`Esc` 清空） |
| `?` | 帮助浮层 |
| `q` / `Ctrl+C` / `Esc` | 退出（浮层 / 编辑器 / 过滤态下 `Esc` 只关那一层） |

鼠标（`mouse.mbt` 保留的 SGR 鼠标跟踪，`?` 帮助里也有一行）：

| 操作 | 动作 |
|---|---|
| 左键点请求树行 | 落光标；文件夹行顺带折叠 / 展开 |
| 左键点详情面板行 | 焦点切到详情并落详情光标（`>` 标记） |
| 右键点文件夹 / 详情 JSON 节点 | 折叠 / 展开（`+` / `-` 标记） |
| `Ctrl` + 左键 / `Ctrl` + 右键 | 切焦点 / 反向切焦点 |
| 滚轮（列表 / 详情区） | 列表走行 / 详情移光标 |
| 单击（帮助浮层开着时） | 关浮层，不穿透到下面的面板 |

点边框、标题行、状态行不算点中；编辑器 / 过滤输入态下鼠标不穿透。

### Runner 的断言子集（**是子集，不是完整 Postman**）

Runner 读每条请求 `event[listen=test].script.exec` 里的脚本，只认下面这些**声明式**写法：

```text
status == 200
header Content-Type exists
header Content-Type contains application/json
header Content-Type == application/json
json_path $.token exists
json_path $.user.id == 42
json_path $.items contains foo
response_time < 500
```

外加几种 `pm.*` 常见写法的糖：`pm.response.to.have.status(200)`、
`pm.response.to.have.header("X-Trace-Id")`、`pm.expect(pm.response.responseTime).to.be.below(500)`、
`pm.expect(pm.response.json().user.id).to.eql(42)`，以及 `pm.test("name", function () { ... })` 这层壳。
`pm.collectionVariables.*` / `pm.environment.*` / `console.*` 这些不是断言，静默跳过。

- `json_path` 只支持 `$.a.b`、`$.a[0]`、`$['a b']`，**不支持 `[*]` 通配与过滤表达式**
- `==` 的右值能当 JSON 解析就按 JSON 值比（`42` / `true` / `"a"`），否则按字符串比
- **认不出的行不会让整次跑挂掉**：记一条 warning 跳过，报告末尾列出
- 不做 `pm.*` 的 JS 沙箱（没有变量回写、没有 `pm.sendRequest`、没有脚本执行）

## 明确不做（当前边界）

- 不实现完整的 Postman scripting（`pm.*` JS 沙箱），Runner 的断言只支持声明式子集
- 不引 `curl` 子进程，不引 `moonfetch` / `moonpostman`
- 不做 GraphQL / gRPC / WebSocket；只做 HTTP/1.1 明文 + TLS
- 不跟重定向、不存 cookie（P2 之后按需再加，方案里标的是可选）
- 不做多用户 / 云同步 / workspace，本地文件一把梭
- 未定义变量**不静默替换成空串**：保持原样 `{{token}}` 并在 `Resolution.undefined` 里报出来

## 演进方向

当前从「导入 Postman Collection v2.1」起步，是为了复用现成的请求组织方式与测试资产；
往「完整的类 Postman 终端工具」演进，计划补齐的方向包括：

- 原生请求 / 工作区格式，脱离 `collection.json` 也能直接新建、保存请求
- 环境变量文件的加载与切换、请求历史与响应回放
- 更多导入来源（curl 命令、OpenAPI 等）与认证方式
- 逐步扩展断言与脚本能力

以上均为方向，尚未实现；具体取舍以 [docs/design.md](docs/design.md) 为准。

## 许可

本项目 Apache-2.0，见 [LICENSE](LICENSE)。
