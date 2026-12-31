# mpost

用 [MoonBit](https://www.moonbitlang.com) 编写的终端 HTTP 客户端（类 Postman 的 TUI + CLI Runner）：在终端中浏览、编辑、发送 HTTP/1.1 请求（明文或 TLS），实时查看 SSE 事件流与 WebSocket 消息，并支持集合批量测试与断言。

## 项目目标

在无图形界面、无浏览器插件的终端环境（服务器、SSH、CI）里，用纯 MoonBit 完成 HTTP 接口调试与回归：请求/响应协议层、Postman Collection v2.1 与 OpenAPI 导入、变量插值、全屏 TUI、批量 Runner 与断言全部由 MoonBit 实现，不内嵌 JS 运行时、不调用 `curl` 子进程、不依赖外部服务即可本地复现。

## 安装

要求 MoonBit 工具链（`moonc >= 1.0.0-rc3`，可通过 `moon version --all` 查看）。

### 安装 CLI（`mpost`）

```bash
# 从源码仓库直接安装到 ~/.moon/bin/
moon install https://github.com/PaiGack/moonbit_post.git cmd/mpost

# 或克隆后本地安装
git clone https://github.com/PaiGack/moonbit_post.git
cd moonbit_post
moon install ./cmd/mpost
```

也可以不安装直接运行：

```bash
moon run cmd/mpost -- [参数]
```

### 作为库引入

模块已发布到 mooncakes.io（`0.2.0`）：

```bash
moon add PaiGack/post
```

## 核心功能

- **全屏 TUI 与工作区**：支持键盘与鼠标操作；本地 `.mpost/` 目录一请求一文件管理，支持工作区变量与环境文件管理（`v` 环境与全局变量管理器、结构化 Secret 编辑、激活环境即时覆盖插值）、就地请求编辑（JSON/XML 语法树节点编辑、8 种 Body 模式、自定义 HTTP 方法、4 种 Auth）与导入源对账；req 页 `Settings` 标签内联编辑单请求超时、TLS 校验与重定向设置（随请求文件落盘），顶栏 `[Settings]` / `s` 配置整个 workspace 的默认值与路径显示；提供 `Ctrl+P` 命令面板、主题切换、无障碍光标、cURL 预览与默认脱敏复制、导入摘要浮层。
- **多格式导入与导出**：支持 Postman Collection v2.1、OpenAPI / Swagger（2.0 / 3.0 / 3.1，JSON 与 YAML）以及 `curl` 命令导入；任意请求可单向导出为 `curl`。
- **变量插值**：支持 `{{var}}` 展开（环境 > 集合 > 内置动态变量 `{{$guid}}` / `{{$timestamp}}` / `{{$randomInt}}`），未定义变量保留原样并显式报错。
- **Cookie Jar**：按 RFC 6265 子集自动解析/回传 `Set-Cookie`（重定向逐跳重算、显式 `Cookie` 头整链优先、domain/path/Secure/过期/限额）；工作区 `.mpost/cookies.json` 持久化；TUI Cookie 管理器（`b`）；`mpost run` 共享内存 jar 与 `--cookie-jar` / `--cookie` / `--no-cookies` / `--workspace-cookies`；OpenAPI `in: cookie` 与 curl `-b <文件>`。
- **纯 MoonBit 传输层**：基于 `@socket.Tcp` 与 `@tls.Tls` 自研 HTTP/1.1 客户端，支持 chunked、gzip/deflate 解压、重定向跟随、SSE 增量流与 `ws://` / `wss://` WebSocket 收发。
- **CLI Runner 与断言**：`mpost run` 按顺序批量执行集合或工作区，支持声明式断言与常见 `pm.*` 写法，输出文本或 `--json` 报告，可直接接入 CI。

## 快速上手

### 1. 交互式 TUI

```bash
# 打开当前工作区（自动向上查找或创建 .mpost/）
mpost

# 只读打开 Postman / OpenAPI / curl 文档
mpost collection/fixtures/postman_collection.json
mpost openapi/fixtures/openapi30.yaml
cat request.curl | mpost -
```

常用操作：`↑↓`/`j k` 移动、`Enter` 发送、`/` 搜索、`i`/`a`/`d` 编辑/新建/删除、`o` 导入、`b` Cookie 管理器、`v` 环境与全局变量管理器、`s` Workspace Settings、`r`/`c`/`y` 切换响应视图/预览或复制 curl、`ctrl+p` 命令面板、`?` 帮助、`q` 退出（完整键位见 [docs/keymap.md](docs/keymap.md)，界面说明见 [docs/tui.md](docs/tui.md)）。

### 2. 最小可运行示例（CLI Runner）

仓库内置了一个本地演示服务端与测试集合，可直接复现「发送 → 断言 → 报告」流程：

终端 A 启动演示服务（默认监听 `http://127.0.0.1:8080`）：

```bash
python3 scripts/demo_server.py
```

终端 B 运行集合：

```bash
moon run cmd/mpost -- run runner/fixtures/runner_collection.json
```

预期输出（1 通过 / 1 断言失败 / 1 变量未定义，退出码 `1`）：

```text
runner demo — 1 passed, 1 failed, 1 errored (3 total)

PASS   POST http://127.0.0.1:8080/auth/login  200  0ms
FAIL   GET http://127.0.0.1:8080/users  200  0ms
       json_path $.token: not found
ERROR  GET {{baseUrl}}/users/{{missingUserId}}  -  0ms
       variable error: undefined variable: missingUserId
```

### 3. 作为库使用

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
    assert_true(assertion.evaluate(facts) is Pass)
  }
}
```

## 测试与构建

```bash
moon check --deny-warn
moon build --target all
moon test --target all
moon test --target all --release
moon fmt
```

CI 配置见 [.github/workflows/stable_check.yml](.github/workflows/stable_check.yml)（Ubuntu / macOS / Windows）与 [.cnb.yml](.cnb.yml)。更多文档见 [docs/README.md](docs/README.md)：[架构设计](docs/architecture.md)、[TUI 设计](docs/tui.md)、[键位表](docs/keymap.md)、[路线图](docs/roadmap.md)，以及[安全限制](docs/security.md)。

## 开源许可

本项目以 Apache-2.0 协议发布，见 [LICENSE](LICENSE)。

TUI 底座部分沿用自 [PaiGack/dive](https://github.com/PaiGack/moonbit_dive)（同为 Apache-2.0），原许可见 [LICENSE.dive](LICENSE.dive)。
