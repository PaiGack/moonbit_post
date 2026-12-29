# PaiGack/post

用 MoonBit 写的**终端 HTTP 客户端**——一个跑在终端里的「类 Postman」工具：
在 TUI 里浏览、编辑、发送 HTTP 请求，看状态码 / header / 响应体 / 耗时，
还能批量执行请求并做断言。

它认两种文档：**Postman Collection v2.1**（`collection.json`，连变量插值和测试断言一起复用）
和 **OpenAPI / Swagger**（swagger 2.0 / openapi 3.0 / 3.1，JSON 与 **YAML** 都行）。
但 **这些只是导入格式 / 互通入口，不是这个工具的定义**——目标是做一个独立的、
键盘与鼠标都顺手的 Postman 式终端调试器。

- 整体方案：[docs/design.md](docs/design.md)（约束、包划分、核心设计、里程碑、风险）
- 导入细节：[docs/import.md](docs/import.md)（OpenAPI 三版本转换、YAML 载入、底层数据抽象）

## 定位

| 想做的事 | 对应能力 |
|---|---|
| 组织、分组、查找请求 | 左侧请求树（折叠 / 展开、`/` 过滤、鼠标点击） |
| 改 method / URL / header / body 再发 | `i` 进编辑模式（就地改，method / protocol 是下拉选择），`Esc` 保存退出，`Enter` 发送 |
| 新建 / 删除请求、导入文档 | `a` 新建、`d` 删除、`o` 导入 collection / OpenAPI 文件 |
| 改环境变量 | `v` 打开变量编辑器（`KEY=VALUE`），`Ctrl+S` 写回工作区 |
| 改超时 / 响应体上限 | `s` 打开设置浮层，改三项后 `Ctrl+S` 写回 `workspace.json` 的 `settings` 段 |
| 看响应 | 状态码 / header / body / 耗时 / 大小；`r` 切 body / headers / raw，JSON 格式化 + 折叠 |
| 用变量拼不同目标 | `{{var}}` 插值（环境 > collection > 内置动态变量），未定义变量标红 |
| 一次性跑完并校验 | `run` 子命令批量执行（不带文件就跑当前工作区）+ 声明式断言，输出 text / JSON 报告 |

**当前形态**：`mpost` 无参启动就是一个**工作区**（`.mpost/`，向上逐级查找、找不到就地建一个），
请求可以新建（`a`）、编辑（`i` 就地改 + `Esc` 保存，真落盘）、删除（`d`）、导入（`o`）都写进工作区；
新建 / 保存后光标直接落到那条请求上，按 `Enter` 就发出去；
Postman Collection v2.1 与 OpenAPI / Swagger 文档是**可选入口**（`mpost <file>` 或 `i` 导入），
导入后按来源分组成文件夹。

## 当前进度：P0 骨架 + P1 发请求 + P2 界面 + P3 体验 + P4 Runner + P5 导入源 + 工作区

已交付：

- `moon.mod`：`PaiGack/post`，Apache-2.0，依赖 `moonbit-community/tty`、
  `moonbitlang/async`、`moonbit-community/yaml`（只用于「YAML → Json」一步）与
  `moonbit-community/pty`（只给 pty 界面单测用），版本钉死
- `collection/` 包：
  - `types.mbt`：Collection / Item / Request / Url / Header / Body / Auth / Variable
  - `parse.mbt`：`core/json` 读 Postman Collection v2.1（`info / item(嵌套) /
    request(url/header/body/query/auth) / variable`），未知字段原样保留进 `extra`
  - `variable.mbt`：`{{var}}` 插值 + 作用域优先级（环境 > collection > 内置）、
    `{{$guid}}` / `{{$timestamp}}` / `{{$randomInt}}` 动态变量、循环检测、未定义变量报出
  - `graphql.mbt`：`graphql` 请求体（`body.graphql.{query,variables}`）的外壳拼装与
    variables 的 JSON 校验；TUI 预览、`http_client` 发送、curl 导出共用同一份
- `collection/fixtures/postman_collection.json`：一份真的 v2.1 fixture
- `openapi/` 包（第二个导入源，见 [docs/import.md](docs/import.md)）：
  - `doc.mbt`：底层数据抽象就两层函数 —— `parse_document`（文本 → `Json`，
    先 JSON 后 YAML）与 `kind_of`（`swagger` / `openapi` 版本识别，认不出的版本报错）。
    **不再造第三种 `Value` 类型**：`Json` 就是公共那层，Postman 与 OpenAPI 都汇到它
  - `yaml.mbt`：吃 `moonbit-community/yaml` 的**事件流**自己拼 `Json` —— 这个库的
    `Yaml::to_json()` 遇到非字符串键（`responses: { 200: ... }`）会整份文档报错、
    `BadValue` 还会 panic；走事件流则数字键照收、锚点别名可用
  - `ref.mbt`：JSON 指针 + `$ref` 解析（`#/components/...`、`#/definitions/...`、
    `~0`/`~1` 反转义、环检测；外部文件引用不跟进）；`{petId}` → `{{petId}}`
  - `schema.mbt`：schema → 示例值（`example` → `examples` → `default` → `enum[0]`，
    `allOf` 合并、`oneOf`/`anyOf` 取第一支、数组给一个元素、环检测 + 深度上限）
  - `to_collection.mbt`：三代版本 → `Collection`。`baseUrl` / 路径参数进 collection 变量；
    `tags[0]` 分组；`summary` → `operationId` → `METHOD /path` 命名；
    `application/json` → raw json、表单 → `urlencoded` / `formdata`；
    `bearer`/`basic`/`apiKey` → collection auth（密钥写成 `{{token}}` 这类待填变量）；
    全局 `security` 打底、operation 级覆盖、`security: []` 不带认证；
    响应定义只写进请求 description 备注，**不生成断言**
  - `fixtures/`：`swagger2.yaml` / `openapi30.yaml` / `openapi31.yaml` 三份真文档
- `collection/build.mbt`：构造器（给 `openapi` 用；字段对外只读）
- `http_client/` 包（全部自研，不引 `moonfetch`）：
  - `url.mbt`：URL 解析（scheme / host / port / path / query / userinfo，
    组件级百分号编码；`Host` 头非默认端口带端口号、IPv6 加方括号）
  - `request.mbt`：请求行 + header 拼装（`Host` 必带、`Content-Length` 或
    `Transfer-Encoding: chunked`、`Accept-Encoding: gzip, deflate`），
    以及 `collection.Request` → `HttpRequest`（URL / header / body / auth 一起插值）；
    body 支持 `raw` / `urlencoded` / `formdata` / `file` / `graphql`
    （`graphql` 拼成 `{"query":…,"variables":{…}}` + `application/json`，
    variables 不是合法 JSON 对象/数组时报 `InvalidGraphQLVariables` 拦下）
  - `response.mbt`：状态行 / header（大小写不敏感、多值合并）/ body 三种分帧
    （`Content-Length`、chunked、读到 EOF）/ gzip、deflate 解压 / 大小与截断
  - `client.mbt`：`@socket.Tcp` + `@tls.Tls` 连接、发送、读响应，
    整条流程套 `with_timeout_opt` 做超时，`RequestOptions` 控超时 / 截断 / 证书校验
  - `stream.mbt` / `sse.mbt`：SSE（`text/event-stream`）按响应头自动识别，增量解析
  - `ws.mbt`：WebSocket 客户端（`ws://` / `wss://`）薄封装 `moonbitlang/async` 的 websocket：
    握手（复用请求头，协议保留头由库设）、`recv` / `send_text` / `send_binary` / `close`，
    超时语义与 SSE 一致（握手 + 每次读的空闲超时）
  - 单测：chunked / gzip / deflate 的手工字节流 fixture、本地环回 TCP 服务端、
    以及连 httpbin 的真实 GET/POST/gzip 端到端测试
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
- `workspace/` 包（工作区，`.mpost/`，见 [design.md](docs/design.md) §4.7）：
  - `layout.mbt`：目录布局与**向上查找**（从当前目录逐级向上找 `.mpost/`，同 git 语义）
  - `workspace.mbt` / `io.mbt`：`workspace.json`（版本 1 + 名字 + collection 级变量 + `sources` 引用）、
    读写与空工作区新建（`ensure_workspace`）
  - `request.mbt`：原生请求 `requests/<id>.json` 的读写（一请求一文件，未知字段进 `extra` 原样保留），
    `id` 规则锁死 `[A-Za-z0-9_-]`、长度 1..64
  - `import.mbt` / `hash.mbt`：导入源原文快照 `imports/<sha256>.json` + 缓存引用；
    启动时按 hash 对账（没变信快照、变了重导、源丢了走快照兜底）
  - `build.mbt`：构造器（`NativeRequest::with_assertions` / `with_source` 等）
- `cmd/mpost/`：CLI 入口
  - `import.mbt`：文本 → `Collection` 的分发 —— 有 `openapi`/`swagger` 走 `@openapi`，
    有 `info`+`item` 走 Postman v2.1，都不是就一句话列出支持格式（退出码 2）
  - `mpost`（无参）：当前目录向上找 `.mpost/`，找不到就地建一个空工作区，直接进全屏 TUI
  - `mpost <collection.json>`：全屏 TUI（可吃 JSON / YAML、Postman / OpenAPI），
    只读打开这份文档（不写工作区；要存进工作区在 TUI 里按 `o` 导入）
  - `mpost run [file] [--json] [--timeout ms] [--connect-timeout ms] [--max-body bytes]`：
    批量跑出报告，断言失败或请求出错退出码 1。
    不带文件就跑当前工作区（原生请求 + 各导入源分组的请求），变量取 `workspace.json`
    里的 collection 级变量，原生请求的 `assertions` 照常参与断言；找不到工作区时报错退 2、
    不就地新建。带文件时跑一份 Postman Collection v2.1 / OpenAPI 文档
  - `limits.mbt`：请求限制解析，优先级 **CLI flag > 环境变量（`MPOST_TIMEOUT_MS` /
    `MPOST_CONNECT_TIMEOUT_MS` / `MPOST_MAX_BODY_BYTES`）> `workspace.json` 的 `settings`
    段 > 默认（30s / 10s / 4MB）**；非法值一行报错退 2，不静默回退
- `tui/`（P3 体验）：
  - `detail_view.mbt`：详情面板的行构造 —— 请求区一行 `[方法] 协议://uri` + `- headers` 两列表 + `- body` + `- response`（状态码 / 耗时 / 大小）；
    响应视图 `body / headers / raw`（`r` 循环切换）、
    JSON 格式化 + 树形折叠 + 语法着色（key 青 / string 绿 / number 黄 / bool 洋红）、
    响应体只解析前 64KB 并给「…截断，共 N 字节」提示、二进制给前 512 字节十六进制 dump
  - `text_line.mbt`：带样式片段（`Span`）的行 + 按 grapheme 落格（控制字符换 `?`）
  - `editor.mbt` + `editor_view.mbt`：请求编辑（`i` 进编辑模式）—— name / method（下拉）/
    protocol（下拉）/ uri / headers / body，表单**就地**画在右栏 `request` 面板里；`Esc` 保存并
    退出编辑模式（退出后 `Enter` 直接发送）、`Ctrl+Enter` 提交后立刻发一次。工作区请求写回
    `.mpost/requests/<id>.json`；只有 `mpost <file>` 一次性入口的请求没有 id，才退回内存草稿
    （状态行说明）；编辑器里显示的是**未插值**原文，保存不会把 `{{var}}` 结果写进文件
  - `effect.mbt` + `overlay.mbt`：工作区副作用（`Effect` / `Backend` 注入，与 `Sender` 一个路子）
    与三块模态浮层——导入选择器、env 编辑器、删除确认；`tui` 包依旧不碰磁盘
  - `importer.mbt` / `env_editor.mbt`：导入候选文件选择、`KEY=VALUE` 变量文本解析
  - 工作区键位：`a` 新建请求、`d` 删除（二次确认 `y`）、`o` 导入文件、`v` 编辑环境变量、`s` 设置浮层
  - `filter_test.mbt` / `editor_test.mbt` / `detail_view_test.mbt`：P3 单测
  - WS 支持（[docs/ws.md](docs/ws.md)）：`ws://` / `wss://` 按 URL scheme 判定；响应区是消息日志
    （`↓` 收 / `↑` 发 / `*` 系统行），`x` 断连、连接活着时 `Enter` 发一帧；发送输入行是跟
    `body` 一样**常驻的可编辑字段**（浏览态 `[+ ws]` 标签、编辑态 `ws` 标签），编辑态能存预设消息，
    两者落盘在请求的 `x-mpost-ws`
  - 键位全表落齐：`↑↓ j k`、`←→ h l`、`1` / `2`、`Tab / Shift+Tab`、`Enter`、`i`、`a`、`d`、`o`、`v`、`r`、`x`、`W`、`/`、`?`、`q / Ctrl+C / Esc`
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
collection/      公共对象模型 + v2.1 JSON 解析 + 构造器 + 变量插值 + 断言脚本 + ws 配置
openapi/         OpenAPI / Swagger（2.0 / 3.0 / 3.1）导入：YAML 载入 + $ref + schema 示例
runner/          批量执行 + 断言求值 + text/JSON 报告
http_client/     自研 HTTP 客户端（url / request / response / client）
tui/             TUI 包（沿用自有 moonbit_dive/tui + 请求树/数据源改写）
scripts/         width_tables 生成脚本（随 width_tables.mbt 一起沿用）
tests/           跑 fixture 的黑盒测试 + pty 界面单测（原生目标）
examples/        最小演示服务端（配 runner fixture 跑端到端示例）
docs/            方案与文档索引
workspace/       .mpost/ 工作区：目录布局 / 向上查找 / 原生请求 / 导入源缓存
cmd/mpost/        CLI 入口（工作区 / 文档 → 全屏 TUI；run 批量跑）
```

## 跑测试

```bash
moon check --deny-warn
moon test --target all
moon fmt
```

## 安装

要求：MoonBit 工具链，`moonc` 版本不低于 `1.0.0-rc3`（`moon version --all` 查看）。

```bash
# 1) 装 CLI（二进制名 mpost，落在 ~/.moon/bin/）
moon install --path ./cmd/mpost          # 从本仓库装
moon install PaiGack/post/cmd/mpost      # 从 mooncakes.io 装（发布后可用）

# 2) 不装，直接用 moon run（命令见下一节）
moon run cmd/mpost -- run

# 3) 当库引到别的 MoonBit 项目
moon add PaiGack/post
```

`~/.moon/bin` 要在 `PATH` 里。`collection` / `openapi` / `runner` / `http_client` /
`workspace` / `tui` 各包都对外。

> mooncakes.io 上现有的 `0.1.0` 发布较早（没有 `openapi` / `workspace` / `tui` 里的新内容），
> 且入口包那时还叫 `cmd/main`（装出来的二进制名是 `main`）。要拿最新功能请用前两条本地命令，
> 等下一次 `moon publish` 之后再切到 `moon install PaiGack/post/cmd/mpost`。

## 用法

```bash
# 直接 mpost：进当前工作区（`.mpost/` 向上逐级查找，找不到就在当前目录建一个）
moon run cmd/mpost --

# 无参 run：跑当前工作区的全部请求，打印报告（断言失败退出码 1）
moon run cmd/mpost -- run
moon run cmd/mpost -- run --json --timeout 5000 --connect-timeout 2000 --max-body 1048576

# 全屏 TUI，只读打开一份文档（不写工作区；要存进去按 `o` 导入）
moon run cmd/mpost -- collection/fixtures/postman_collection.json

# 带文件 run：跑一份 collection / OpenAPI 文档（断言失败退出码 1）
moon run cmd/mpost -- run collection/fixtures/postman_collection.json
moon run cmd/mpost -- run collection/fixtures/postman_collection.json --json --timeout 5000

# OpenAPI / Swagger 文档（JSON 或 YAML，三版本都认）直接跑 / 直接开 TUI
moon run cmd/mpost -- openapi/fixtures/openapi30.yaml
moon run cmd/mpost -- run openapi/fixtures/swagger2.yaml
```

### 最小可运行示例（端到端，可复现）

`runner/fixtures/runner_collection.json` 加一个 30 行的本地服务端，就能看到
「发送 → 断言 → 报告」整条链路：

```bash
# 终端 A：起演示服务端（只回两个固定 JSON，默认 8080）
python3 examples/demo_server.py

# 终端 B：批量跑 fixture（baseUrl 写死 http://127.0.0.1:8080）
moon run cmd/mpost -- run runner/fixtures/runner_collection.json
```

预期输出（1 过 / 1 断言失败 / 1 变量未定义，退出码 1）：

```text
runner demo — 1 passed, 1 failed, 1 errored (3 total)

PASS   POST http://127.0.0.1:8080/auth/login  200  0ms
FAIL   GET http://127.0.0.1:8080/users  200  0ms
       json_path $.token: not found
ERROR  GET {{baseUrl}}/users/{{missingUserId}}  -  0ms
       variable error: undefined variable: missingUserId
```

加 `--json` 换成机器可读报告。想看 TUI：`moon run cmd/mpost --`（进当前工作区）。

导入的格式判别看文档自己的版本字段，不看后缀：`swagger: "2.0"` → 2.0；
`openapi: "3.0.x"` / `"3.1.x"` → 3.x；有 `info` + `item` → Postman v2.1；
都不是会打印 `not a supported document (…)` 并列出支持哪几种。

键位（与 `docs/keymap.md`、`docs/design.md` §4.4 一致，完整说明见 [docs/tui-redesign.md](docs/tui-redesign.md)）：

| 键 | 动作 |
|---|---|
| `↑↓ j k` | 移动当前聚焦面板的光标（树 / 请求区 / 响应区） |
| `←→ h l` | 树上折/展文件夹、响应区折/展 JSON 节点；请求区不动，**不切焦点** |
| `Space` / `Enter` | **发送当前选中请求**（三焦点一致） |
| `z` / `Z` | 全折 / 全展（`Ctrl+Space` 为备选） |
| `pgup / pgdn`、`g / G` | 翻页、到顶 / 到底 |
| `1` / `2` / `3` | 焦点直达请求树 / 请求区 / 响应区；单栏下为「树 / 请求 / 全屏响应」三视图 |
| `Tab / Shift+Tab` | 三面板正向 / 反向轮转（编辑态让给请求表单内部） |
| `i` | 进编辑模式（请求行 method/protocol/uri 同行 + 结构化 k/v headers；`Esc` 保存退出，退出后 `Enter` 发送） |
| `a` | 新建请求（进编辑模式，`Esc` 落盘到 `.mpost/requests/`，保存后光标落到新请求上） |
| `d` | 删除请求（小居中确认框，默认 `[cancel]`，仅 `y` 确认） |
| `o` | 导入文件（collection / OpenAPI / curl 脚本，敲路径或从候选文件里挑；输入框里粘贴 `curl ...` 回车即导入） |
| `c` / `y` | 展开请求区 `[+ curl]` 标签看当前请求的 curl 命令 / 把 curl 命令复制到剪贴板 |
| `v` | 编辑环境变量（`KEY=VALUE` 多行，`Ctrl+S` 写回 `workspace.json`） |
| `s` | 设置浮层：改 `timeout_ms` / `connect_timeout_ms` / `max_body_bytes`（`Ctrl+S` 写回 `workspace.json` 的 `settings` 段，当次会话立刻生效） |
| `r` | 切换响应视图（body / headers / raw），`b` / `H` 切请求内容标签 |
| `/` | 过滤请求（`Enter` 保留过滤、`Esc` 清空） |
| `?` | 帮助浮层（分组两列） |
| `q` / `Ctrl+C` / `Esc` | 退出（`Esc` 层级化：只退最内层；编辑模式里 `Esc` 是保存并退出） |

帮助浮层开着时按别的键是先关浮层、再照常执行那一下（不吞键）；终端小于 20 列 × 4 行
（或窄屏下右栏被藏掉）时表单 / 浮层画不出来，`a` / `i` / `o` / `v` / `s` / `d` 只在状态行提示开大窗口。

鼠标（SGR 鼠标跟踪，`?` 帮助里也有一行）：

| 操作 | 动作 |
|---|---|
| 左键点 `[SEND]` / 请求树行 / 请求或响应内容标签 | 发送 / 落光标 / 组内单选展开 `[- 已显示] [+ 未显示]` |
| 左键点请求行 / header 的 key 或 value 格 / 下拉 / `add header` | 落请求区光标 + 焦点到请求区 |
| 左键点响应区行 | 落响应区光标 + 焦点到响应区 |
| 右键点文件夹 / JSON 节点 | 折叠 / 展开（`+` / `-` 标记） |
| `Ctrl` + 左键 / `Ctrl` + 右键 | 切焦点 / 反向切焦点 |
| 滚轮 | 只滚鼠标所在面板，**不抢焦点** |
| 单击（帮助浮层开着时） | 关浮层，不穿透到下面的面板 |

点边框、标题行、状态行不算点中；编辑器 / 过滤输入态 / 模态态下鼠标不穿透。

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
- 不生成 OpenAPI 的断言：响应定义只作 description 备注（语义对不上，硬凑会误报）
- OpenAPI 的外部文件引用（`./other.yaml#/...`）不跟进，当缺省；`oneOf`/`anyOf` 取第一支
- 不做 GraphQL 的订阅 / introspection / 语法校验，也不做 gRPC；
  `graphql` 只当「带固定 JSON 外壳的请求体」（`mode: "graphql"`），传输仍是 HTTP/1.1 明文 + TLS
- SSE（`text/event-stream`）按响应头自动识别，事件逐条增量读；不做自动重连 / `Last-Event-ID` 续传
- WebSocket（`ws://` / `wss://`）按 URL scheme 判定：握手收发 + 消息日志 + 常驻可编辑的发送输入行
  （预设消息在编辑态里存进请求的 `x-mpost-ws`），见 [docs/ws.md](docs/ws.md)；
  不做自动重连 / 压缩扩展 / 二进制发送
- 不跟重定向、不存 cookie（P2 之后按需再加，方案里标的是可选）
- 不做多用户 / 云同步；本地 `.mpost/` 工作区一把梭
- 未定义变量**不静默替换成空串**：保持原样 `{{token}}` 并在 `Resolution.undefined` 里报出来

## 演进方向

工作区（`.mpost/`：向上逐级查找、一请求一文件、导入源快照与缓存引用、`run` 无参跑工作区）
已落地，见 [docs/design.md](docs/design.md) §4.7。往「完整的类 Postman 终端工具」演进，
还计划补齐的方向包括：

- 环境变量文件的**加载与切换**（当前只有工作区 `variables` 一份）、请求历史与响应回放
- 更多导入来源（Insomnia / HAR 等；Postman、OpenAPI / Swagger、curl 已落地）与认证方式
- 逐步扩展断言与脚本能力

以上均为方向，尚未实现；具体取舍以 [docs/design.md](docs/design.md) 为准。

## 许可

本项目 Apache-2.0，见 [LICENSE](LICENSE)。
