# TUI 完整测试计划（mpost）

本文档为 `mpost` 全屏终端用户界面（TUI）的完整测试计划，覆盖当前已实现的全部交互能力、渲染布局、请求/响应链路、就地编辑器、工作区持久化、模态浮层与 SGR 鼠标事件。

## 1. 测试分层与执行方式

| 层级 | 执行方式 | 适用范围 |
|---|---|---|
| **L1：纯函数单测 / 快照测试** | `moon test tui`（以及 `tests/pty_tui_test.mbt`） | 键位映射、鼠标映射、Layout 计算、JSON/XML 树编辑、编辑器状态机、ANSI 渲染快照 |
| **L2：真实 PTY 端到端测试** | Python `pty` 驱动或 `moonbit-community/pty` 运行 `cmd/mpost` 二进制 | 真实终端 Alt Screen、原始模式（raw mode）、Resize、键盘/鼠标 ANSI 序列、真实网络请求（HTTP/SSE/WS）与工作区落盘 |

### 1.1 前置准备

1. **构建被测二进制**：
   ```bash
   moon build cmd/mpost --target native
   ```
2. **启动本地演示服务端**（覆盖 HTTP 方法、status、gzip/deflate、chunked、redirect、delay 等）：
   ```bash
   python3 examples/demo_server.py
   ```
3. **隔离工作区**：测试时通过环境变量 `MPOST_WORKSPACE=/tmp/mpost_test_ws` 指定临时工作区，避免污染仓库根目录。

## 2. 通用验收基线（所有 PTY 用例必须满足）

- **Alt Screen 干净进出**：启动时进入 alternate screen（`\x1b[?1049h`），退出后恢复主屏幕（`\x1b[?1049l`）并关闭鼠标跟踪、恢复终端属性（无回显残余、无卡在 raw mode）。
- **无崩溃与无死锁**：任何合法或边界按键序列下进程不 panic、不退出码异常，退出码符合约定（正常退出 `0`，无 TTY / 参数错误 / 配置错误 `2`）。
- **关键帧无残影**：窗口 Resize、模态框开合、单双栏切换后，旧内容不残留于屏幕缓冲。

## 3. 场景分册与功能覆盖矩阵

| 分册 | 文件 | 覆盖功能模块 |
|---|---|---|
| **场景 01** | [01-startup-layout-navigation.md](01-startup-layout-navigation.md) | 启动入口（工作区/只读文件/stdin/无TTY）、Alt Screen 生命周期、双栏与单栏自适应、Resize、三面板焦点切换、请求树折展/全折全展、`/` 搜索过滤、`?` 帮助浮层、退出确认 |
| **场景 02** | [02-request-send-response.md](02-request-send-response.md) | `Enter`/`Space`/`[SEND]`/`Ctrl+Enter` 发送、请求内容标签（`params`/`body`/`auth`/`headers`/`curl`/`ws`/`B` 内置头）、`y` 复制 curl、变量插值、HTTP 响应 4 视图（`body`/`headers`/`raw`/`timeline`）、JSON/XML 折叠、HEX dump、`w` 软折行、大响应 `m` 加载更多、SSE 流与 `x` 停流、WebSocket 收发与断连 |
| **场景 03** | [03-editor-and-body-modes.md](03-editor-and-body-modes.md) | `i`/`a` 就地编辑与新建、`Name`/`Method`（含自定义方法）/`Url` 行内编辑与协议切换、curl 粘贴自动识别、8 种 `BodyMode`（`none`/`raw`/`json` 树/`xml` 树/`urlencoded`/`formdata`/`file`/`graphql`）、4 种 `AuthType`（`none`/`bearer`/`basic`/`apikey`）、`headers`/`params` k/v 编辑、`ws` 编辑标签与预设消息 |
| **场景 04** | [04-workspace-modals-and-mouse.md](04-workspace-modals-and-mouse.md) | 工作区 `.mpost/` 落盘 vs 只读模式限制、`d` 删除确认、`o` 导入选择器（目录导航/OpenAPI/Postman/curl 粘贴）、编辑态文件选择器、`v` 环境变量编辑器、`s` 设置浮层与限制优先级、SGR 鼠标全量交互与模态防穿透 |
