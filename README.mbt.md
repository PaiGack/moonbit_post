# mpost

用 [MoonBit](https://www.moonbitlang.com) 写的**终端 HTTP 客户端**——一个跑在终端里的「类 Postman」调试器：
在全屏 TUI 里浏览、编辑、发送 HTTP/1.1 请求（明文或 TLS），查看状态码 / header / 响应体 / 耗时，
逐条接收 SSE 事件，也能收发 WebSocket 消息（带常驻发送输入行与预设），批量执行集合并做断言，直接接进 CI。

它支持三种导入格式：**Postman Collection v2.1**、**OpenAPI / Swagger**（2.0 / 3.0 / 3.1，JSON 与 YAML），
以及 **`curl` 命令**；再加上本地 `.mpost/` 工作区，用来保存自己编写的请求。
所有格式都汇入同一个内部 `Collection` 模型，因此编辑器、发送器、Runner 与 curl 导出对任何来源的请求都一致。

- **仓库**：[PaiGack/moonbit_post](https://github.com/PaiGack/moonbit_post.git)
- **包仓库**：[mooncakes.io 上的 PaiGack/post](https://mooncakes.io/docs/PaiGack/post)
- **文档**：[文档索引](docs/README.md) · [完整键位表](docs/keymap.md) · [安全与上限](docs/security.md)

## 安装

要求 MoonBit 工具链，`moonc` 不低于 `1.0.0-rc3`（`moon version --all` 查看）。

安装独立 CLI（二进制名 `mpost`，落在 `~/.moon/bin/`，记得把该目录加入 `PATH`）：

```bash
moon install --path ./cmd/mpost
```

或者从源码构建 release 二进制：

```bash
git clone https://github.com/PaiGack/moonbit_post.git
cd moonbit_post
moon build --target native --release cmd/mpost
# 产物：_build/native/release/build/cmd/mpost/mpost.exe
```

或者作为库引入已有 MoonBit 模块：

```bash
moon add PaiGack/post
```

`collection` / `openapi` / `curl` / `http_client` / `runner` / `workspace` / `tui` 各包均对外公开。

> mooncakes.io 上的 `0.1.0` 是较早的快照（没有 `openapi` / `curl` / `workspace` / `tui` 的新内容，入口包那时还叫 `cmd/main`）。要拿最新功能请用上面的本地安装命令。

## 界面预览

`mpost` 是终端应用：无参启动进入 alternate screen，左栏是请求树，右栏是请求区与响应区（窄屏退化为单栏三视图）。几个上手前值得知道的点：

- 键盘与鼠标都顺手：SGR 鼠标跟踪支持点树行、点 header / JSON / XML 树节点、点 `[SEND]`、按面板独立滚轮、`Ctrl`+点击切焦点。
- 响应区展示状态码、耗时、大小，JSON / XML 语法着色与折叠，`body / headers / raw` 标签，以及请求时间线（重定向、压缩、截断、SSE 事件）；WS 连接时是消息日志（`↓` 收 / `↑` 发 / `*` 系统行）。
- 拿不到 `/dev/tty`（CI、管道、无终端容器）时不切屏，只打印一行错误并以退出码 2 退出，不会卡住或弄乱终端。

## 功能矩阵

| 类别 | 能力 |
| :--- | :--- |
| **工作区与编辑** | 本地 `.mpost/` 工作区，向上逐级查找（同 git 语义）：一请求一文件 `requests/<id>.json`，`workspace.json` 存集合级变量与请求限制，导入源按 SHA-256 快照存进 `imports/<sha256>.json` 并在启动时对账。就地编辑器（`i` / `a`）可改名称、任意 HTTP 方法（下拉或自定义输入）、URL、结构化 header、认证（`none / bearer / basic / apiKey`）与请求体；`Esc` / `Ctrl+S` 保存落盘，`Ctrl+Enter` 保存并立刻发送。`d` 二次确认删除、`v` 改环境变量、`s` 改限制、`o` 导入。 |
| **请求体** | `none` / `raw` / `json` / `xml` / `urlencoded` / `formdata`（文本或文件）/ `file` / `graphql`（query + variables）。JSON 与 XML 按**语法树节点编辑**：增删改节点、改键名与类型、改属性，缩进 / 引号 / 逗号 / 转义由序列化器生成，也支持退回文本编辑。GraphQL 自动组装 `{"query": ..., "variables": ...}`，发送前校验 variables 是合法 JSON。 |
| **导入与互通** | 按内容而非后缀判别格式：Postman Collection v2.1（JSON）、OpenAPI / Swagger 2.0 / 3.0 / 3.1（JSON 或 YAML，自研事件流 YAML 载入器，数字键如 `responses: { 200: ... }` 可正常解析）、`curl` 命令（文件 / stdin / TUI 直接粘贴）。OpenAPI 转换解析本地 `$ref`（带环检测）、从 schema 生成示例值、把 `servers` 与路径参数映射为变量、由 `security` 推导认证、按 `tags[0]` 分组。未知字段原样保留进 `extra`；任意请求都能单向导出 curl 命令（`c` / `y`）。 |
| **变量与插值** | `{{var}}` 展开，优先级 **环境 > collection > 内置动态变量**；内置 `{{$guid}}` / `{{$timestamp}}` / `{{$randomInt}}`；递归展开与循环检测。未定义变量**不静默替换成空串**，保持 `{{name}}` 原样并在 `Resolution.undefined` / Runner 报错里列出。 |
| **HTTP 传输** | 纯 MoonBit 自研 HTTP/1.1 客户端（`@socket.Tcp` + `@tls.Tls`，不引 `moonfetch`，不调 `curl` 子进程）：URL 组件级百分号编码，`Host` / `Content-Length` / `Transfer-Encoding: chunked` / `Accept-Encoding` 请求头拼装，`Content-Length` / chunked / 读到 EOF 三种响应分帧，gzip + deflate 解压，跟随重定向（最多 10 跳，跨源剥离凭据），TLS 证书校验，超时与响应体上限可配。响应头为 `text/event-stream` 时自动识别 SSE，事件逐条增量送到 TUI。 |
| **WebSocket** | `ws://` / `wss://` 按 URL scheme 判定（握手收发 + 消息日志 + 常驻可编辑的发送输入行）：`Enter` 建连或发一帧、`x` 断连、`W` 展开 `ws` 标签；发送内容与预设消息存进请求的 `x-mpost-ws`，见 [docs/ws.md](docs/ws.md)。不做自动重连 / 压缩扩展 / 二进制发送。 |
| **Runner 与断言** | `mpost run` 按集合顺序批量执行集合或当前工作区，汇总 Pass / Fail / Error，输出 `text` 或 `--json` 报告；单条出错不中断后续请求。声明式断言子集：`status`、`header`、`json_path`（`$.a.b` / `$.a[0]` / `$['a b']`）、`response_time`，外加常见 `pm.*` 写法糖（`pm.test`、`pm.response.to.have.status`、`pm.expect(...).to.eql(...)`）。认不出的行记 warning 跳过，不让整次跑挂掉。 |
| **限制与安全** | 代码内默认值与硬上限：总超时 30 s、连接超时 10 s、响应体 4 MB、响应头 64 KB、请求体文件 8 MB、chunked size 行 1024 B、trailer 8 KB。配置优先级 **CLI flag > 环境变量（`MPOST_TIMEOUT_MS` / `MPOST_CONNECT_TIMEOUT_MS` / `MPOST_MAX_BODY_BYTES`）> `workspace.json` 的 `settings` 段 > 默认值**；非法值一行报错退 2。工作区 id 限制为 `[A-Za-z0-9_-]{1,64}`，堵住路径穿越。详见 [docs/security.md](docs/security.md)。 |

## 作为库使用

```mbt check
///|
test "解析 Postman 集合、插值变量、求值断言" {
  let doc =
    #|{
    #|  "info": { "name": "demo", "schema": "https://schema.getpostman.com/json/collection/v2.1.0/collection.json" },
    #|  "variable": [{ "key": "baseUrl", "value": "http://127.0.0.1:8080" }],
    #|  "item": [{
    #|    "name": "health",
    #|    "request": { "method": "GET", "url": { "raw": "{{baseUrl}}/health" } }
    #|  }]
    #|}
  let collection = @collection.parse_collection_json(doc[:])
  assert_eq(collection.info_name, "demo")
  assert_eq(collection.request_items().length(), 1)

  let scope = @collection.VarScope::from_collection(collection)
  assert_eq(
    @collection.interpolate_strict("{{baseUrl}}/health", scope),
    "http://127.0.0.1:8080/health",
  )

  let facts = @collection.ResponseFacts::new(
    200,
    [("Content-Type", "application/json")],
    "{\"ok\": true}",
    12L,
  )
  let parsed = @collection.parse_script([
    "status == 200", "json_path $.ok == true",
  ])
  assert_eq(parsed.assertions.length(), 2)
  for assertion in parsed.assertions {
    assert_true(assertion.evaluate(facts) is @collection.Verdict::Pass)
  }
}
```

## 命令行用法

```bash
# 进当前工作区全屏 TUI（.mpost/ 向上逐级查找，找不到就在当前目录建一个）
mpost

# 只读打开一份文档进 TUI（Postman / OpenAPI / curl，JSON 或 YAML）
mpost collection/fixtures/postman_collection.json
mpost openapi/fixtures/openapi30.yaml
cat request.curl | mpost -

# 不带文件 run：跑当前 .mpost/ 工作区的全部请求
mpost run

# 带文件 run：跑一份 collection / OpenAPI 文档，输出 text 或 JSON 报告
mpost run runner/fixtures/runner_collection.json
mpost run openapi/fixtures/swagger2.yaml --json --timeout 5000 --connect-timeout 2000 --max-body 1048576
```

不安装 CLI 时，在每个命令前加 `moon run cmd/mpost --`，例如 `moon run cmd/mpost -- run`。

常用键位（完整说明见 [docs/keymap.md](docs/keymap.md)）：

| 键 | 动作 |
| :--- | :--- |
| `↑↓ j k` / `←→ h l` | 移动光标 / 折叠展开树与 JSON 节点 |
| `Enter` / `Space` | 发送当前选中请求 |
| `i` / `a` / `d` | 编辑 / 新建 / 删除请求（`Esc` 保存退出，`Ctrl+Enter` 保存并发送） |
| `o` / `v` / `s` | 导入文件或粘贴 `curl` / 改环境变量 / 改请求限制 |
| `1` / `2` / `3`、`Tab` | 焦点直达请求树 / 请求区 / 响应区，轮转面板 |
| `r` / `c` / `y` | 切响应视图 `body → headers → raw` / 显示 curl / 复制 curl（OSC 52） |
| `x` / `m` | 停掉当前 SSE 流或断开 WS 连接 / 加载下一段 64 KB 大响应 |
| `W` | 展开 / 收起 `ws` 标签（只有 `ws://` / `wss://` 请求才有） |
| `/` / `?` / `q` | 过滤请求 / 帮助浮层 / 退出（`Esc` 只退最内层） |

### 最小可运行示例（端到端，可复现）

`runner/fixtures/runner_collection.json` 配一个 30 行的本地演示服务端，就能看到
「发送 → 断言 → 报告」整条链路。终端 A：

```bash
python3 examples/demo_server.py        # 默认监听 http://127.0.0.1:8080
```

终端 B：

```bash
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

加 `--json` 换成机器可读报告。想看交互界面：`moon run cmd/mpost --`。

## 测试与 CI

```bash
moon check --deny-warn
moon test --target all
moon test --target all --release
moon fmt
```

65 个测试文件覆盖解析、变量插值、OpenAPI 转换、curl 导入导出、HTTP 分帧
（chunked / gzip / deflate / SSE / 重定向）、WebSocket 握手收发、断言、Runner 报告、工作区持久化以及
pty 驱动的 TUI 交互。CI 在 GitHub Actions（`.github/workflows/stable_check.yml`，
Ubuntu / macOS / Windows）与 CNB（`.cnb.yml`）上跑类型检查、格式检查、debug 与 release 两套测试。

## 当前边界与演进方向

当前不做：

- 完整 Postman JS 沙箱（`pm.*` 只支持声明式断言子集，不做变量回写与 `pm.sendRequest`）
- 由 OpenAPI 响应定义生成断言（语义对不上，只写进 description 备注），以及外部文件 `$ref` 跟进
- 自定义 CA 证书、gRPC、请求历史与响应回放
- WebSocket 的自动重连 / 压缩扩展 / 二进制发送（`ws://` / `wss://` 握手收发与消息日志已支持，见 [docs/ws.md](docs/ws.md)）

计划补齐：环境变量文件的加载与切换、请求历史与响应回放、更多导入来源（Insomnia / HAR）、
更丰富的认证与断言脚本能力。详见 [docs/design.md](docs/design.md) 与 [docs/todo.md](docs/todo.md)。

## 许可

本项目以 Apache-2.0 发布，见 [LICENSE](LICENSE)。

TUI 底座部分沿用自 [PaiGack/dive](https://github.com/PaiGack/moonbit_dive)，同为 Apache-2.0；
原许可见 [LICENSE.dive](LICENSE.dive)（上游 [LICENSE](https://github.com/PaiGack/moonbit_dive/blob/main/LICENSE) 的原样拷贝）。
