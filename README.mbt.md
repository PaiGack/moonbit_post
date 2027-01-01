# mpost

用 [MoonBit](https://www.moonbitlang.com) 编写的终端 HTTP 客户端：全屏 TUI 用于调试 HTTP/1.1、SSE 与 WebSocket 请求，`mpost run` 用于批量执行与断言。传输层、协议解析、导入与 Runner 全部由 MoonBit 实现，不依赖 `curl` 子进程或 JS 运行时。

## 特性

- **全屏 TUI**：请求树、就地编辑、响应查看，SSE 事件流与 WebSocket 消息收发。
- **多格式导入导出**：Postman Collection v2.1、OpenAPI / Swagger（JSON 与 YAML）、`curl` 命令。
- **调试能力**：变量插值与环境管理、Cookie Jar、4 种 Auth、8 种 Body 模式（含 JSON/XML 树编辑）。
- **本地工作区**：`.mpost/` 一请求一文件，支持单请求与工作区设置、导入源对账。
- **批量 Runner**：`mpost run` 执行集合或工作区，支持断言与文本 / `--json` 报告，`--show-body` 附带响应体，适合 CI。

## 安装

### 让 AI 助手安装

仓库自带 [`skills/mpost-install/SKILL.md`](skills/mpost-install/SKILL.md)，支持自动加载项目级 skills 的 AI 助手（如 CNB 的 NPC）在仓库内可以直接读取它并完成安装；其它助手把下面这段话复制给它：

> 请先读取并按照这个安装 skill 完成 mpost 的安装：https://github.com/PaiGack/moonbit_post/blob/main/skills/mpost-install/SKILL.md 。

AI 无法访问网页时，把该文件的内容直接发给它。装好后让它代为发请求、跑断言，用 [`skills/mpost-use/SKILL.md`](skills/mpost-use/SKILL.md)。

### 手动安装

需要 MoonBit 工具链（`moonc >= 1.0.0-rc3`，用 `moon version --all` 查看），安装或更新：

```bash
# Linux / macOS
curl -fsSL https://cli.moonbitlang.com/install/unix.sh | bash
# Windows PowerShell
Set-ExecutionPolicy RemoteSigned -Scope CurrentUser; irm https://cli.moonbitlang.com/install/powershell.ps1 | iex
```

安装 mpost 并验证（升级时重新执行 `moon install`）：

```bash
moon install https://github.com/PaiGack/moonbit_post.git cmd/mpost
mpost --version
```

在源码仓库中也可以不安装直接运行：`moon run cmd/mpost -- [参数]`。

## 快速开始

```bash
# 打开当前工作区（自动向上查找 .mpost/，找不到则在当前目录创建）
mpost

# 只读打开 Postman / OpenAPI 文档或 stdin 中的 curl 命令
mpost collection/fixtures/postman_collection.json
mpost openapi/fixtures/openapi30.yaml
cat request.curl | mpost -

# 批量执行集合并打印断言报告
mpost run runner/fixtures/runner_collection.json

# 需要查看每个请求的响应体时加 --show-body（也可与 --json 组合）
mpost run runner/fixtures/runner_collection.json --show-body
```

TUI 常用操作：`Enter` 发送、`i` 编辑、`/` 搜索、`?` 帮助、`q` 退出；完整键位见 [docs/keymap.md](docs/keymap.md)，界面说明见 [docs/tui.md](docs/tui.md)。仓库内置演示服务与集合说明见 [runner/fixtures/README.md](runner/fixtures/README.md)。

## 文档

- [架构设计](docs/architecture.md)
- [断言与测试脚本](docs/assertions.md)
- [TUI 设计](docs/tui.md) · [键位与鼠标](docs/keymap.md)
- [路线图](docs/roadmap.md)
- 完整索引见 [docs/README.md](docs/README.md)

## 开发

```bash
moon check --deny-warn
moon test --target all
moon fmt
```

## 许可证

Apache-2.0，见 [LICENSE](LICENSE)。TUI 底座源自 [PaiGack/moonbit_dive](https://github.com/PaiGack/moonbit_dive)（同为 Apache-2.0），原许可见 [LICENSE.dive](LICENSE.dive)，第三方依赖归属见 [NOTICE](NOTICE)。
