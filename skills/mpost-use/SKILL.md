---
name: mpost-use
description: 使用 mpost（MoonBit 终端 HTTP 客户端）发请求与做断言。适用于 mpost run 批量执行 Postman Collection v2.1 / OpenAPI / Swagger / curl 命令或 .mpost 工作区、解析文本/JSON 报告与退出码、创建/修改 .mpost 工作区、请求文件、环境变量、Cookie 与超时配置、mpost recover 恢复，以及人工启动 TUI。假定 mpost 已可用；未安装先看 mpost-install skill。
---

# 使用 mpost

mpost 是 MoonBit 实现的终端 HTTP 客户端，源码仓库 `PaiGack/moonbit_post`。

- **AI / CI 一律用 `mpost run`**：非交互，执行请求、断言，输出报告，用退出码表示结果。
- **全屏 TUI 只给人工用**：`mpost` / `mpost <file>` / `mpost -`，需要真实终端，无 TTY 退 2；AI 不要用它发请求或抓数据。

## 0. 调用形式

| 环境 | 命令 |
|---|---|
| 已安装 | `mpost <args>` |
| 源码仓库内 | `moon run cmd/mpost -- <args>`（`--` 必须保留，其后参数原样传给 mpost） |
| 构建产物 | `_build/native/debug/build/cmd/mpost/mpost(.exe) <args>` |

先 `mpost --version` 确认可用；失败转 `mpost-install` skill。下文命令统一写成 `mpost ...`。

## 1. 入口

| 命令 | 用途 | 需要 TTY |
|---|---|---|
| `mpost run [file] [flags]` | 批量执行 + 断言 + 报告 | 否 |
| `mpost [--accessible] [file]` | 打开 TUI；无参进入当前 / 新建工作区，给文件则只读打开 | 是 |
| `mpost -` | 从 stdin 读文档或 curl 命令，只读进 TUI | 是 |
| `mpost --version` / `-V` | 打印版本 | 否 |
| `mpost recover --from-backup \| --salvage \| --reset \| --cleanup-history` | 损坏工作区恢复与历史维护 | 否 |

- `mpost <file>` 只读，不创建、不修改 `.mpost/`；要把文档存进工作区只能在 TUI 里按 `o` 导入。
- 无参 `mpost` 找不到 `.mpost/` 时在当前目录新建空工作区；`mpost run` 不会新建。

## 1.1 非交互批量执行：`mpost run`

```text
mpost run [file|-] [--json] [--show-body]
  [--timeout ms] [--connect-timeout ms] [--max-body bytes]
  [--verify-tls | --no-verify-tls | --insecure]
  [--follow-redirects | --no-redirect | --no-follow-redirects]
  [--cookie-jar file] [--cookie name=value | --cookie netscape-file]...
  [--no-cookies] [--workspace-cookies]
```

### 最小示例

```bash
# 仓库自带 fixture（需另一终端先启动 python3 tests/demo_server.py，监听 127.0.0.1:8080）
moon run cmd/mpost -- run runner/fixtures/runner_collection.json

# 跑 OpenAPI YAML 并输出 JSON 报告、指定超时
moon run cmd/mpost -- run api/openapi.yaml --json --timeout 10000

# 需要查看每个请求的响应体时加 --show-body（也可与 --json 组合）
mpost run runner/fixtures/runner_collection.json --show-body

# stdin 里的 curl 命令
cat request.curl | moon run cmd/mpost -- run -

# 已安装 mpost 时，跑当前工作区（只读，必须已存在 .mpost/）
mpost run --json

# 用 cookie jar 登录后再跑后续请求
mpost run login.json --cookie-jar jar.txt
mpost run orders.json --cookie-jar jar.txt
```

一次性请求不用建工作区，写一份最小 Postman Collection v2.1 JSON 再 `run`：

```json
{
  "info": { "name": "smoke" },
  "variable": [{ "key": "baseUrl", "value": "http://127.0.0.1:8080" }],
  "item": [
    {
      "name": "login",
      "event": [{ "listen": "test", "script": { "exec": ["status == 200", "json_path $.token exists"] } }],
      "request": {
        "method": "POST",
        "header": [{ "key": "Content-Type", "value": "application/json" }],
        "body": { "mode": "raw", "raw": "{\"user\":\"a\"}" },
        "url": { "raw": "{{baseUrl}}/login" }
      }
    }
  ]
}
```

### 输入、变量与断言

- **输入**（位置参数最多一个，可与 flag 混写；按内容识别，不看扩展名）：
  - Postman Collection v2.1（JSON，根对象含 `info` + `item`）；
  - OpenAPI / Swagger（JSON 或 YAML；Swagger 2.0、OpenAPI 3.0.x、OpenAPI 3.1.x）；
  - `curl` 命令文本（可多条，按换行、`;`、`&&` 切分，每条命令生成一个请求；`-b <文件>` 会读 Netscape cookies 文件）；
  - `-` 表示从 stdin 读同上文本；文件读取上限 32MB。
- **不给文件**：执行当前工作区 `.mpost/` 里的全部请求。必须已有工作区（定位：`$MPOST_WORKSPACE` 非空则直接用，否则从 cwd 向上找 `.mpost/`）；`run` 不新建工作区，且只读（不写 workspace/请求/快照文件）。找不到报错退 2。
- 请求按 collection 顺序或工作区树顺序顺序执行；单条失败不中断后续请求。
- **变量**：`{{var}}` 递归插值（深度上限 32、输出上限 4MB）。优先级：激活环境 > workspace / collection 变量 > 导入源 collection 变量 > 内置 `{{$guid}}` / `{{$timestamp}}` / `{{$randomInt}}`。未定义变量让该请求记 `errored`（不会静默替换成空串）；循环引用报 `Circular`。
  - `run <file>` 只使用文档内的 `variable`（不应用工作区环境变量）。
  - `run` 无参（工作区）额外挂上 `active_env` 对应 `.mpost/env/<name>.json` 的变量。
- **断言**来源：Postman `event[listen=test].script.exec`（数组或整段字符串），或工作区请求文件的 `assertions` 数组。完整语法、支持矩阵与边界见仓库 `docs/assertions.md`。只支持声明式子集：
  ```text
  status == 200 / status > 0
  header Content-Type exists / == ... / contains ... / < 10 / > 0
  json_path $.token exists / $.user.id == 42 / contains foo / > 0 / < 10
  body exists / == ... / contains ... / > 0
  response_time < 500
  ```
  另认这些 `pm.*` 写法：`pm.test("name", function () { ... });`（单行或跨行）、`pm.response.to.have.status(N)` / `.header("X")` / `.body("...")`、`pm.expect(pm.response.code).to.equal/eql(N)`、`pm.expect(pm.response.responseTime).to.be.below(N)`、`pm.expect(pm.response.text()).to.eql/include/contain(...)`、`pm.expect(pm.response.headers.get("X")).to.exist/eql/include/contain`、`pm.expect(pm.response.json().a.b).to.eql/include/contain(...)`。
  规则：运算符只有 `==`、`exists`、`contains`、`<`、`>`；`==` 右值能按 JSON 解析就按 JSON 值比较，否则按字符串；JSON 路径只支持 `$.a.b`、`$.a[0]`、`$['a b']`；断言值不做 `{{var}}` 插值；没有断言的请求算通过。
  - 静默跳过：`pm.collectionVariables.*`、`pm.environment.*`、`pm.variables.*`、`pm.globals.*`、`console.*` 开头的行。
  - 记 warning 并判 FAIL（退 1）：其它认不出的断言行、`.to.not.*`、正则、`pm.sendRequest`、变量 get/set/提取、变量断言。

### Cookie

- 默认不读写 cookie。
- `--cookie-jar <file>`：加载 JSON 或 Netscape cookies 文件（不存在视为空 jar），跑完写回（`.txt` 写 Netscape，其它写 mpost JSON）。
- `--cookie name=value`：作为原始 `Cookie` 请求头附加（可重复）；`--cookie <文件>`（不含 `=`）按 Netscape cookies 文件读入 jar。
- `--workspace-cookies`：使用当前工作区 `.mpost/cookies.json`，结束时写回。
- `--no-cookies`：禁用 Cookie，不能与 `--cookie-jar` / `--cookie` / `--workspace-cookies` 同时使用；`--workspace-cookies` 不能与 `--cookie-jar` 同用。

### 其它 flag 与默认值

- `--json`：stdout 输出机器可读 JSON 报告。
- `--show-body`：把每个请求的响应体文本收进报告（可与 `--json` 组合）。文本报告在 case 下缩进显示 `body`（空为 `body: (empty)`，截断标 `body (truncated)`）；JSON case 增加 `body` 字段。响应体仍受 `max_body_bytes`（默认 4MB）限制；截断标记 `body_truncated` 无论是否开启 `--show-body` 都会保留。
- 限制优先级：单请求 `x-mpost-settings` > CLI flag > 环境变量 > `workspace.json.settings` > 默认值。
- 默认：总超时 30000ms、连接超时 10000ms、响应体上限 4MB（超出截断）、TLS 校验开启、跟随重定向（最多 10 跳）。

### 退出码与报告

- 退出码：`0` 全部通过或没有断言；`1` 有断言失败或请求出错；`2` 参数错误、文件/解析失败、工作区定位失败、写 cookie 文件失败（测试全部通过时）。断言失败优先于 cookie 写失败（退 1）。
- 文本报告：首行 `<name> — X passed, Y failed, Z errored (N total)`；随后每条 `PASS `/`FAIL `/`ERROR` 行，跟方法、URL、状态码（无则 `-`）、耗时；失败原因缩进显示；`--show-body` 时每个 case 追加缩进的 `body`；响应体截断时即使未开 `--show-body` 也追加 `body (truncated at max_body_bytes)` 提示；末尾列出 warnings。
- `--json` 报告结构：
  ```json
  {
    "collection": "name",
    "summary": { "total": 3, "passed": 1, "failed": 1, "errored": 1 },
    "cases": [
      {
        "name": "auth/login",
        "method": "POST",
        "url": "http://127.0.0.1:8080/auth/login",
        "outcome": "passed",
        "status": 200,
        "elapsed_ms": 12,
        "asserts": [{ "assert": "status == 200", "status": "pass" }],
        "body_truncated": false
      }
    ],
    "warnings": []
  }
  ```
  `outcome` 为 `passed` / `failed` / `errored`；`status` 可为 `null`；断言失败带 `message`，请求出错 case 带 `error`；`asserts[].status` 为 `pass` / `fail`；顶层 `warnings` 为 `[{ "name", "message" }]`（未识别断言行等）；case 始终带 `body_truncated`（响应体因 `max_body_bytes` 截断时为 `true`），`--show-body` 时额外带 `body`。stdout 只有报告，cookie warning / 同步错误走 stderr。

## 1.2 工作区 `.mpost/`（持久请求）

要让请求持久化、复用变量和环境，就建工作区。AI 建工作区不用开 TUI，四步：

1. 在 `<ws>/.mpost/` 下写 `workspace.json`（至少含 `tree` 数组）；
2. 在 `<ws>/.mpost/requests/` 下一条请求一个 `<id>.json`；
3. 需要环境就写 `<ws>/.mpost/env/<name>.json`，并在 `workspace.json` 里设 `"active_env"`；
4. 在 `<ws>` 下执行 `mpost run --json`。

目录布局（`<ws>` 为包含 `.mpost/` 的目录）：

```text
<ws>/.mpost/workspace.json          name, variables, sources, tree, active_env, settings
<ws>/.mpost/requests/<id>.json      一条请求一个文件
<ws>/.mpost/history/<id>.json       单条请求发送历史（最多 50 条）
<ws>/.mpost/imports/<hash>.json     导入源快照（由 TUI `o` 导入生成）
<ws>/.mpost/env/<name>.json         环境文件
<ws>/.mpost/backups/<name>.<n>      覆盖前轮转备份（最多 5 份）
<ws>/.mpost/cookies.json            工作区 Cookie Jar
```

- 定位：`$MPOST_WORKSPACE` 非空时直接使用；否则从 cwd 逐级向上找 `.mpost/`（同 git 语义）。
- **不要**在 TUI 同时打开同一工作区时改文件：TUI 保存前按 sha256 检测外部修改并报 `Conflict`。
- `workspace.json` 严格解码：**必须有 `tree` 数组**；`name` / `variables` / `sources` / `active_env` / `settings` 可选；未知字段会保留。限额：树深度 ≤64、节点 ≤20000、`sources` ≤1000、名字 ≤1024 字节。缺/错字段会报错退 2，不会静默修复。
  - 文件夹节点：`{ "kind": "folder", "id": "dir-<...>", "name": "auth", "children": [...] }`；`id` 必须以 `dir-` 开头且是合法 id。
  - 请求节点：`{ "kind": "request", "request_id": "req-<...>" }`。
  - 合法 id：`[A-Za-z0-9_-]{1,64}`（惯用 `req-` / `dir-` + 16 位十六进制）；同一树内唯一。
- `requests/<id>.json`：**文件名是权威 id**（文件内 `id` 会被文件名覆盖）。`request` 字段是 Postman 风格请求对象；示例：
  ```json
  {
    "id": "req-0123456789abcdef",
    "name": "login",
    "request": {
      "method": "POST",
      "url": { "raw": "{{baseUrl}}/login" },
      "header": [{ "key": "Content-Type", "value": "application/json" }],
      "body": {
        "mode": "raw",
        "raw": "{\"user\":\"a\"}",
        "options": { "raw": { "language": "json" } }
      }
    },
    "assertions": ["status == 200", "json_path $.token exists"]
  }
  ```
  - `assertions` 为字符串数组，内容与 `run` 支持的声明式断言语法相同（见 `docs/assertions.md`）。
  - body `mode` 支持 `none` / `raw` / `urlencoded` / `formdata` / `file` / `graphql`。
  - auth 端到端只支持 `noauth` / `basic` / `bearer` / `apikey`，如 `"auth": { "type": "bearer", "bearer": { "token": "{{token}}" } }`、`{ "type": "basic", "basic": { "username": "u", "password": "p" } }`、`{ "type": "apikey", "apikey": { "key": "X-API-Key", "value": "{{apiKey}}", "in": "header" } }`。
  - 单请求覆盖设置放在 `request` 对象内（即 `Request.extra`）：`"request": { ..., "x-mpost-settings": { "timeout_ms": 1500, "verify_tls": false } }`。字段：`timeout_ms` / `connect_timeout_ms` / `max_body_bytes` / `verify_tls` / `follow_redirects`；非法值按缺省处理。
- 环境文件 `.mpost/env/<name>.json`（环境名 `[a-z0-9_-]{1,64}`，文件名权威）：
  ```json
  {
    "name": "dev",
    "values": [
      { "key": "baseUrl", "value": "http://127.0.0.1:8080" },
      { "key": "token", "value": "abc", "type": "secret" }
    ]
  }
  ```
  `workspace.json` 写 `"active_env": "dev"` 激活。变量项形态 `{ "key", "value", "type"?, "disabled"? }`；`type: "secret"` 只影响 UI 遮蔽，发送时仍用明文。`workspace.json.variables` 是 workspace 级变量。
- `workspace.json.settings`（workspace 级默认，`run` 与工作区 TUI 生效）：`timeout_ms` / `connect_timeout_ms` / `max_body_bytes` / `verify_tls` / `follow_redirects`；严格校验类型（数值须正整数、布尔须布尔）。
- 完整最小工作区示例：
  ```json
  // .mpost/workspace.json
  {
    "name": "demo",
    "variables": [{ "key": "baseUrl", "value": "http://127.0.0.1:8080" }],
    "sources": [],
    "tree": [
      {
        "kind": "folder",
        "id": "dir-0123456789abcdef",
        "name": "auth",
        "children": [{ "kind": "request", "request_id": "req-0123456789abcdef" }]
      }
    ],
    "active_env": "dev"
  }
  ```
  再放入上面的 `.mpost/requests/req-0123456789abcdef.json` 与 `.mpost/env/dev.json`，在 `<ws>` 下执行 `mpost run --json`（源码仓库中为 `moon run cmd/mpost -- run --json`）即可。
- 导入落盘只走 TUI 的 `o`（写 `imports/`、`requests/` 并在 `sources` 记绑定；启动时按 sha256 对账）。手写工作区保持 `sources` 为空即可，不涉及对账。
- 损坏恢复（仅已存在工作区，成功退 0，参数/IO 错误退 2）：
  - `mpost recover --from-backup`：用最新一份有效备份原子覆盖 `workspace.json`；
  - `mpost recover --salvage`：从 `requests/*.json` 重建，文件夹层级拍平；
  - `mpost recover --reset`：重置 `workspace.json`，请求文件保留（成为孤儿，可用 `--salvage` 找回）；
  - `mpost recover --cleanup-history`：只清理 `.mpost/history/` 下的孤儿文件与超出全局预算的历史文件，不改动 `workspace.json` 与请求文件。
- 不要手改 `imports/` 与 `backups/`。直接写 JSON 时保持 2 空格缩进并保留未知字段；写盘由 mpost 使用临时文件 + rename 原子替换，覆盖前自动轮转备份。

## 2. 配置与环境变量

| 配置 | CLI flag | 环境变量 | workspace settings | 默认 |
|---|---|---|---|---|
| 总超时 ms | `--timeout` | `MPOST_TIMEOUT_MS` | `timeout_ms` | 30000 |
| 连接超时 ms | `--connect-timeout` | `MPOST_CONNECT_TIMEOUT_MS` | `connect_timeout_ms` | 10000 |
| 响应体上限 bytes | `--max-body` | `MPOST_MAX_BODY_BYTES` | `max_body_bytes` | 4MB |
| TLS 校验 | `--verify-tls` / `--no-verify-tls` | `MPOST_VERIFY_TLS` | `verify_tls` | true |
| 跟随重定向 | `--follow-redirects` / `--no-redirect` | `MPOST_FOLLOW_REDIRECTS` | `follow_redirects` | true |

优先级（高→低）：单请求 `x-mpost-settings` > CLI flag > 环境变量 > workspace `settings` > 默认值。`workspace settings` 在 `run`（无参，或带文件但能定位到已有工作区时，只读）生效；一次性文件 TUI 不挂工作区。非法值（非整数、`<=0`、超 Int32、布尔不是 true/false/1/0/yes/no/on/off）会明确报错退 2，不静默回退（`x-mpost-settings` 内非法值则按缺省）。

其它环境变量：`MPOST_WORKSPACE`（工作区定位旁路）、`MPOST_ACCESSIBLE=1`（TUI 无障碍模式）、`NO_COLOR` 非空（去 ANSI 颜色）。

其它硬上限：导入文件 32MB；本地请求体文件 8MB；响应头 64KB；重定向最多 10 跳；Cookie 单条 4KB / 单域 50 条 / 总计 3000 条；变量插值深度 32 / 输出 4MB；工作区文件体积 workspace.json 16MB、请求/环境文件 4MB。

## 3. TUI（仅人工交互时）

- `mpost`：打开当前工作区；无 `.mpost/` 时在当前目录新建空工作区（`run` 不会）。
- `mpost <file>` / `mpost -`：只读打开一份文档或 stdin 中的 curl 命令，不创建/写工作区（要落盘需在 TUI 内按 `o` 导入）。
- `--accessible` 或 `MPOST_ACCESSIBLE=1`：ASCII 安全符号 + 硬件光标；`NO_COLOR` 去色。
- 常用键：`Enter` 发送；`i` 编辑；`a` 新建请求；`d` 删除；`o` 导入文件/目录或粘贴 curl（唯一落盘导入入口）；`e` 当前请求历史浮层（顶栏 `[History]` 查看全部请求历史）；`v` 环境管理器；`b` Cookie 管理器；`s` 工作区设置浮层；`c` cURL 预览（默认脱敏，`m` 切换明文）；`y` 复制；`/` 过滤/搜索；`Tab` 切焦点；`?` 帮助；`q` 退出；`Ctrl+C` 强制退出。编辑态：`Ctrl+S` 保存并留在编辑态，`Ctrl+Enter` / `Ctrl+J` 保存并发送，`Esc` 逐层退栈，`Ctrl+D` 删行/重置继承设置。完整键位见仓库 `docs/keymap.md`。

## 4. 能力边界

- 只实现 HTTP/1.1 与 TLS；不支持 HTTP/2、gRPC、HTTP 代理、客户端证书或证书固定。
- 无 JS 运行时：Postman 断言只支持 §1.1 列出的声明式子集与 `pm.*` 写法；无法识别的断言行记 warning 并判失败（不会静默跳过），变量读写 / 提取不执行。
- WebSocket / SSE 是 TUI 能力。`mpost run` 走普通 HTTP：`ws://` / `wss://` 请求报 `UnsupportedScheme`（case 记 `errored`），SSE 响应只作为普通响应体读取，不收集事件。
- 认证端到端仅 `noauth` / `basic` / `bearer` / `apikey`；其它 auth 类型（oauth2、awsv4、ntlm 等）原样保留但发送报不支持。OpenAPI 导入时 `oauth2` / `openIdConnect` 折算为 bearer；`apiKey` 支持 header / query / cookie 折算。

## 5. 排错

| 现象 | 处理 |
|---|---|
| `mpost --version` 失败 | 未安装，转 `mpost-install` skill（该 skill 每次都会重新安装） |
| `no workspace found` | `run` 无参需要已有 `.mpost/`；先按 §1.2 建工作区，或改为 `mpost run <file>`（不套用工作区环境变量） |
| 打 usage 并退 2 | 参数错误：未知 flag、`--no-cookies` 与其它 cookie 选项并用、`--timeout` 非正整数、两个位置参数等 |
| case 记 `errored` | 看 `error` 字段：未定义变量、`Circular`、`UnsupportedScheme`、认证不支持、网络 / 超时 |
| 断言 FAIL 且 `warnings` 非空 | 有认不出的断言行，按 §1.1 的语法改写 |

- 报告文本会对响应头 / 体等外部文本做控制字符清洗；机器判断只看 `--json` 的 `outcome` 与 `summary`，不要 grep 人类可读文本。
- 自动化固定流程：`mpost run ... --json` → 检查退出码 → 看 `summary.failed` / `summary.errored` → 单条状态看 `cases[].outcome`。
