---
name: mpost-install
description: 安装、构建或升级 mpost（MoonBit 终端 HTTP 客户端，源码仓库 PaiGack/moonbit_post）。当 mpost --version 不可用、需要用 moon install / moon build 从源码构建、检查 MoonBit 工具链前置条件、确认构建产物路径或验证安装成功时使用。只负责安装与构建；实际发请求、工作区与断言用法见 mpost-use skill。
---

# 安装 / 构建 mpost

只在需要让 mpost 可用时使用本 skill。

- 如果 `mpost --version` 已经能正常打印版本：**不要重装**，改用 `mpost-use` skill。
- 如果目标只是发请求、跑 collection/工作区、看报告或启动 TUI：也改用 `mpost-use` skill。
- 在源码仓库里临时使用，不需要安装，直接 `moon run cmd/mpost -- ...` 即可。

## 1. 前置条件与安装 MoonBit 工具链

先检查 MoonBit 工具链：

```bash
moon version --all
```

需要 `moonc >= 1.0.0-rc3`。如果提示找不到 `moon`，或版本过旧，先安装 / 更新 MoonBit 工具链：

**Linux / macOS：**

```bash
curl -fsSL https://cli.moonbitlang.com/install/unix.sh | bash
```

**Windows（PowerShell）：**

```powershell
Set-ExecutionPolicy RemoteSigned -Scope CurrentUser; irm https://cli.moonbitlang.com/install/powershell.ps1 | iex
```

- 安装脚本会把 MoonBit 装到 `$HOME/.moon` 并写入 PATH；安装后如果仍找不到 `moon`，重新打开终端（或 VS Code），或把 `$HOME/.moon/bin` 加入 PATH 后再运行 `moon version --all` 验证。
- 更新工具链：重新执行上面的安装命令。
- 使用 VS Code 扩展时，也可以执行扩展的 “Install moonbit toolchain” 命令安装（可选）。
- 如果安装脚本不被允许/网络不可用，先向用户说明需要安装 MoonBit 工具链（`https://www.moonbitlang.com`），不要跳过工具链直接安装 mpost。

其它前置条件：

- 本项目只支持 native 后端（`moon.pkg` 中 `supported_targets = "+native"`），不要尝试 `--target js` / `wasm`。
- 不需要 Node.js/npm，也不依赖 curl 子进程；协议栈、导入与 Runner 全部由 MoonBit 实现。

## 2. 方式一：从源码仓库直接运行（不安装）

在仓库根目录：

```bash
moon run cmd/mpost -- --version         # 打印版本，不需要终端
moon run cmd/mpost -- run <file>        # 把 -- 之后的参数交给 mpost
moon build cmd/mpost --target native    # 构建产物
```

- `moon run cmd/mpost -- ...` 中的 `--` 必须保留，其后的参数原样传给 mpost。
- 构建产物路径：`_build/native/debug/build/cmd/mpost/mpost`（Windows 为 `mpost.exe`）。

## 3. 方式二：安装为可执行命令

```bash
moon install https://github.com/PaiGack/moonbit_post.git cmd/mpost
```

验证安装（**只验证版本**）：

```bash
mpost --version
# 或
mpost -V
```

- 不要用无参数的 `mpost` 验证安装：那会启动全屏 TUI，需要真实终端；无 TTY 会直接退 2。
- 升级时重新执行 `moon install`。
- 如果安装后 `mpost` 不在 PATH：检查 MoonBit 的 bin 目录，或改用 `moon run cmd/mpost -- ...`，或直接运行构建产物路径。

## 4. 源码开发校验（修改 mpost 代码时）

```bash
moon check --deny-warn
moon test --target all
moon fmt
```

## 5. 常见问题

- `moonc` 版本过旧 / 命令参数不识别：先升级 MoonBit 工具链，再执行 `moon version --all` 确认版本。
- 目标平台错误：只支持 native，构建时用 `--target native`，不要选 js / wasm。
- 安装后找不到 `mpost`：PATH 未包含 MoonBit bin 目录；可退回 `moon run cmd/mpost -- ...` 或使用 `_build/native/debug/build/cmd/mpost/mpost(.exe)`。
- 安装/构建不需要联网以外的额外服务；若失败先看工具链版本与网络。

安装完成并能 `mpost --version` 后，实际发请求、断言、工作区与配置等操作请使用 `mpost-use` skill。
