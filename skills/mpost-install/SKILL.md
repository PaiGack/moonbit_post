---
name: mpost-install
description: 安装、构建或升级 mpost（MoonBit 终端 HTTP 客户端，源码仓库 PaiGack/moonbit_post）。当 mpost --version 不可用、需要安装 MoonBit 工具链、用 moon install / moon build 从源码构建、确认构建产物路径或验证安装成功时使用。只负责安装与构建；发请求、工作区与断言用法见 mpost-use skill。
---

# 安装 / 构建 mpost

先判断是否真的需要本 skill：

| 情况 | 做法 |
|---|---|
| `mpost --version` 能打印版本 | 已装好，不要重装；发请求用 `mpost-use` skill |
| 只在源码仓库里临时用 | 不用安装，`moon run cmd/mpost -- <args>` |
| 以上都不是 | 按下文安装 |

## 1. 检查 MoonBit 工具链

```bash
moon version --all
```

需要 `moonc >= 1.0.0-rc3`。找不到 `moon` 或版本过旧时安装 / 更新：

**Linux / macOS**

```bash
curl -fsSL https://cli.moonbitlang.com/install/unix.sh | bash
```

**Windows（PowerShell）**

```powershell
Set-ExecutionPolicy RemoteSigned -Scope CurrentUser; irm https://cli.moonbitlang.com/install/powershell.ps1 | iex
```

- 工具链装在 `$HOME/.moon`，安装脚本会把 `$HOME/.moon/bin` 写进 PATH；装完仍找不到 `moon` 时重新打开终端，或手动把该目录加入 PATH。
- 更新工具链就是重新执行上面的安装命令。
- 安装脚本被拦截或网络不可用时：停下，向用户说明需要先安装 MoonBit 工具链（`https://www.moonbitlang.com`），不要跳过工具链去装 mpost。

## 2. 安装 mpost

```bash
moon install https://github.com/PaiGack/moonbit_post.git cmd/mpost
```

升级：重新执行同一条命令。

验证（只看版本，不要无参数运行 `mpost`，那会启动全屏 TUI）：

```bash
mpost --version
```

- 只支持 native 后端，不要加 `--target js` / `wasm`。
- 不依赖 Node.js/npm，也不依赖 curl 可执行文件。
- 装完 `mpost` 不在 PATH：先找 MoonBit 的 bin 目录（通常 `~/.moon/bin`）；仍不行就退回源码仓库用 `moon run cmd/mpost -- <args>`。

## 3. 在源码仓库中直接运行

在仓库根目录：

```bash
moon run cmd/mpost -- --version      # -- 之后的参数原样传给 mpost
moon run cmd/mpost -- run <file> --json
```

需要产物文件时：

```bash
moon build cmd/mpost --target native
# 产物：_build/native/debug/build/cmd/mpost/mpost（Windows 为 mpost.exe）
```

改了 mpost 源码后的校验：

```bash
moon check --deny-warn
moon test --target all
moon fmt
```

## 4. 常见问题

| 现象 | 处理 |
|---|---|
| `moonc` 版本过旧 / 参数不识别 | 重新执行工具链安装命令，再 `moon version --all` 确认 |
| 构建报目标平台错误 | 只支持 native，显式写 `--target native` |
| 装完找不到 `mpost` | PATH 没含 `~/.moon/bin`；或改用 `moon run cmd/mpost -- ...` / 产物路径 |
| `moon install` 网络失败 | 先解决网络（GitHub 可达），不要换成其它来源 |

装好后，发请求、断言、工作区等操作见 `mpost-use` skill。
