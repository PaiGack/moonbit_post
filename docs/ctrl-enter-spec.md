# Ctrl+Enter 保存并发送输入链路修复 Spec

对应 [todo.md](todo.md) 待办 6：「ctrl+enter 实际没有触发发送的逻辑」。
键位口径见 [keymap.md](keymap.md) 与 [design.md](design.md)：请求编辑态里
`Ctrl+Enter` 应「保存并立刻发送」，工作区请求要等落盘回执回来后再发。

---

## 1. 现象

编辑请求时按 `Ctrl+Enter`，实际没有发送，也没有退出编辑态：

- 单元测试里直接构造 `KeyEvent(Enter, ctrl=true)` 调 `handle_text_mode`，
  `commit_editor(then_send=true)` 能正常进入 `SaveRequest` / `send_after_commit`
  流程，所以测试是绿的（见 `tui/editor_test.mbt`）。
- 但在真实终端里，这条 `KeyEvent` 从未产生，编辑态一直停在原地。

问题不在发送状态机，而在**终端按键协议没有协商**，字节到 `KeyEvent` 这一段
把 `Ctrl+Enter` 丢掉了。
（注：自 v0.2.0 起，编辑态还配合分层保存语义：`Ctrl+S` 保存并留在编辑态，脏状态按 `Esc` 弹 `Unsaved Changes` 确认，`Ctrl+Enter` 仍为「保存并立刻发送并退出编辑态」。）

---

## 2. 现状链路与根因

### 2.1 应用侧链路

1. `tui/app.mbt::run_app` 用 `tty.read_event` 读取事件，只开启了鼠标跟踪和
   bracketed paste，**没有请求任何增强键盘协议**。
2. `tui/keys.mbt::handle_text_mode` 只有在
   `event.modifiers.ctrl() && event.code == KeyCode::Enter` 时才会走
   `commit_editor(then_send=true)`。
3. 该分支之前有覆盖层（quit/delete 确认、env、settings、file picker、importer），
   之后主编辑器里的 `Enter` 才是普通回车。

### 2.2 终端字节与解码器行为

`moonbit-community/tty` 的输入解码器（`.mooncakes/.../tty/internal/input/decoder.mbt`）
在 legacy 模式下收到：

| 终端实际发送 | 字节 | 解码出的 `KeyEvent` |
|---|---|---|
| `Enter` | `0x0D` (`\r`) | `Enter`，无修饰键 |
| legacy 模式下的 `Ctrl+Enter` | `0x0D`（多数终端与 `Enter` 相同） | `Enter`，无修饰键 |
| Windows Terminal 稳定版（1.24）的 `Ctrl+Enter` | `0x0A` (`\n`) | `Char('j')` + `Ctrl` |

于是：

- 收到 `\r` 时只能当普通 `Enter`，进不了 `ctrl` 分支；
- 收到 `\n` 时变成 `Ctrl+J`，应用没有绑定，被当成未知键吞掉。

Windows Terminal 稳定版实测其 kitty / modifyOtherKeys 支持不覆盖 `Enter` 键；
它能区分 `Ctrl+Enter` 的方式是 **win32-input-mode**（`CSI ? 9001 h`）。而 kitty、
WezTerm、Ghostty、foot、Windows Terminal Preview 1.25+ 等终端则通过
**kitty keyboard protocol** 的 `disambiguate` 标志把 `Ctrl+Enter` 报成
`CSI 13;5u`。

`tty` 解码器已经支持这两种输入：

- CSI-u：`CSI 13;5u` → `KeyEvent(Enter, modifiers.ctrl=true)`；
- win32-input-mode：`CSI 13;28;13;1;8;1_` 这类记录 → `Enter`，且
  `modifiers.ctrl=true`（具体 `Vk/Sc/Cs` 由主机给出）。

缺的是应用启动时向终端请求协议。

---

## 3. 目标与非目标

### 3.1 目标

- 真实终端在请求编辑态按 `Ctrl+Enter` 能到达现有
  `commit_editor(then_send=true)` 逻辑，完成「保存 + 发送」。
- 覆盖两类主流终端能力：
  1. 支持 kitty keyboard protocol 的终端；
  2. Windows 上的 Windows Terminal / ConPTY 系宿主（win32-input-mode）。
- 不改变普通输入：普通 `Enter`、`Esc`、`Tab`、大写字母、`?` 等符号、
  `Ctrl+S` 等现有键位行为保持不变。
- 退出（含取消、异常路径）时成对撤销协议请求，不污染终端状态。
- 增加可复现该问题的测试，避免以后只测手工构造的 `KeyEvent` 而漏掉真实输入链路。

### 3.2 非目标

- 不修改 `moonbit-community/tty` 依赖，不绕过其解码器自行解析原始字节。
- 不改变 `commit_editor` / `apply_effect_outcome` / `request_send` 的落盘与
  发送状态机语义。
- 不为完全不支持任何增强键盘协议的极老终端发明平台猜测；
  此类终端上 `Ctrl+Enter` 仍不可与 `Enter` 区分，继续使用 `Ctrl+S`（保存后 `Esc` 退出并按 `Enter` 发送）或通过 `Esc` 未保存确认框选 `[ Save ]` 后发送。

---

## 4. 方案规格

### 4.1 生命周期与协议协商位置

在 `tui/app.mbt::run_app` 内、进入 alternate screen 之后、开始读事件之前协商；
与现有鼠标 / bracketed paste 一样用 `defer @async.protect_from_cancel(...)`
保证成对关闭。

进入顺序：

1. `alt.enter(tty)`
2. 推入 kitty keyboard enhancement flags（仅 `disambiguate`）
3. 若运行平台是 Windows：写入 win32-input-mode 开启序列 `CSI ?9001h`
4. enable mouse / enable bracketed paste / 首帧绘制 / 事件循环

退出顺序（与进入相反）：

1. 若 Windows：写入 `CSI ?9001l`
2. 弹出 kitty keyboard enhancement flags
3. 其余 defer（粘贴、鼠标、alt screen 还原）

说明：

- 不调用 `tty.query_kitty_keyboard_support()` 做启动阻塞探测：该查询要等
  终端回包（默认 50ms），且 `push` 序列对不支持的终端会被静默忽略，直接
  push 更简单、无启动延迟。
- flag 只用 `KeyboardEnhancementFlags::disambiguate()`（bit `0b1`），
  发出的序列为 `CSI >1u`，退出为 `CSI <1u`。

### 4.2 为什么不能用 `full()` / `with_kitty_keyboard`

`KeyboardEnhancementFlags::full()` 包含 `report_all_keys_as_escape_codes`、
`report_alternate_keys`、`report_associated_text` 等标志。开启后，带 Shift 的
可打印键会上报为「未移位 code + shifted_code/text」的 CSI-u 事件，例如
`Shift+A` 的 `code=Char('a')`、`shifted_code=Char('A')`。

当前应用文本输入与动作表都直接消费 `event.code`（`Char(ch)`），没有统一改为
读取 `event.text` / `shifted_code`。若直接 `full()`，会导致大写字母、`?` 等
Shift 符号输入或快捷键失配。`disambiguate` 只改变歧义按键（`Ctrl+Enter`、
`Ctrl+Tab`、带修饰的 `Enter/Tab/Backspace/Escape` 等），普通可打印键仍走
legacy 字节，因此不需要改动现有输入语义。

### 4.3 两套协议的职责与优先级

#### 4.3.1 kitty keyboard protocol

- 请求：`CSI >1u`；释放：`CSI <1u`。
- 终端在 `disambiguate` 下会把 `Ctrl+Enter` 发为 `CSI 13;5u`。
- `tty` 解码器解析为 `KeyEvent(Enter, modifiers=Ctrl)`。
- 支持终端示例：kitty、WezTerm、Ghostty、foot、Alacritty、Windows Terminal
  Preview 1.25+ 等；不支持该协议的终端忽略请求序列。

#### 4.3.2 Windows win32-input-mode

- 仅在 `@async.platform is Windows` 时开启，序列：
  - 开启 `CSI ?9001h`（`\u{1b}[?9001h`）
  - 关闭 `CSI ?9001l`（`\u{1b}[?9001l`）
- Windows Terminal 稳定版（1.24 等）不支持 kitty 对 `Enter` 的修饰上报，
  但支持 win32-input-mode：开启后每个按键报为
  `CSI Vk;Sc;Uc;Kd;Cs;Rc _`。
- `Ctrl+Enter` 的记录中 `Vk=VK_RETURN(13)`、`Cs` 含
  `LEFT_CTRL_PRESSED(0x0008)` 或 `RIGHT_CTRL_PRESSED(0x0004)`；
  `tty` 解码器映射为 `KeyEvent(Enter, modifiers.ctrl=true)`。
- 释放事件（`Kd=0`）解码为 `KeyEventKind::Release`，现有
  `action_of_key` / `handle_text_mode` 会忽略 Release，不重复触发。

若终端同时支持两套协议，由终端自行决定优先级；应用只负责成对请求和释放，
两者都不支持时序列被忽略，不影响现有交互。

#### 4.3.3 旧终端兜底（事件层补判）

部分宿主既不支持 kitty，也不兑现 win32-input-mode，仍需尽量让 `Ctrl+Enter`
可用：

- **Windows 下丢掉修饰位的 CR**：终端把 `Ctrl+Enter` 发成与 `Enter` 相同的
  `\r`。`handle_text_mode` 在请求编辑态收到无 `ctrl` 修饰的 `Enter` 时，
  用 Win32 `GetAsyncKeyState(VK_CONTROL)` 补判物理 Ctrl 是否仍按着；按着就按
  `Ctrl+Enter` 走 `commit_editor(then_send=true)`。该兜底只在 `state.editor`
  存在时生效，不影响浏览态 / 浮层里的普通 `Enter`。
- **Windows Terminal 的 LF**：未被 win32-input-mode 覆盖时
  `Ctrl+Enter` 发 `0x0A`，`tty` 解码器把它映射成 `Ctrl+J`
  （`Char('j')` + `ctrl`）。请求编辑态把 `Ctrl+J` 与 `Ctrl+Enter` 同等处理，
  同样执行保存并发送。

### 4.4 应用行为契约

以下行为沿用现有 `handle_text_mode` / `commit_editor`，本次只修输入链路：

| 编辑场景 | 按 `Ctrl+Enter` 后的行为 |
|---|---|
| 工作区请求（有 backend、有 id 或新建）且已改动 | 挂 `Effect::SaveRequest`，`send_after_commit=true`；落盘回执到达后 `request_send()` 发送一次 |
| 工作区请求且未改动 | 刷新详情后立刻 `request_send()` |
| 非工作区 / 无后端的一次性入口 | 有改动先存内存草稿，然后立刻 `request_send()` |
| 没有打开编辑器（浏览态） | 无动作，不发送 |
| 其他浮层（env / settings / file picker / importer / 确认框） | 不触发请求发送，维持各浮层自己的按键语义 |

补充约束：

- 按住 `Ctrl+Enter` 产生的 Repeat 事件不会重复发送：第一次提交后
  `state.editor` 已为 `None`，后续事件不会再次进入编辑器分支。
- 普通 `Enter` 在编辑器内仍按当前字段/层级语义处理（第 3 层进入单元格/切菜单，第 2 层 body 换行或提交单元格，headers 新增行等），不因本修复改变。
- `Ctrl+S` 保存当前修改并留在编辑态（清除 `*` 脏标记），脏状态按 `Esc` 在根级弹出 `Unsaved Changes` 确认框，`Ctrl+C` 仍无条件立即退出程序。

---

## 5. 测试与验收

### 5.1 必须保留的既有测试

- `tui/editor_test.mbt`：
  - `ctrl+enter commits and sends after the save lands`
  - `ctrl+enter without a backend sends right away`
- 所有现有的编辑器、键位、PTY 用例（`moon test`）保持通过。

### 5.2 新增测试

1. **协议请求/释放**
   - Unix PTY 启动 TUI 后，输出包含 `\u{1b}[>1u`；
   - 正常退出后输出包含 `\u{1b}[<1u`；
   - ConPTY 不把输入模式切换序列回吐给宿主，Windows 上的这两条字节断言跳过，
     由应用行为用例覆盖。
2. **真实字节链路触发发送**
   - PTY 中进入编辑态（`i`），发送 `\u{1b}[13;5u`（kitty `Ctrl+Enter`），
     断言编辑器退出、请求被发出（与现有 PTY 发送用例同一套本地 HTTP 监听断言）。
   - Unix PTY 额外发送一条 win32-input-mode 的 Ctrl+Enter 记录
     （`CSI 13;28;13;1;8;1_`，`VK_RETURN` + `LEFT_CTRL_PRESSED`），断言同样发送；
     ConPTY 输入管道不接受手工注入的 win32 记录（那是宿主键盘事件转码后的
     输出方向），Windows 侧由同一用例的 kitty CSI-u 链路覆盖应用行为。
3. **回归与旧终端兜底**
   - 协议协商开启后，输入大写字母、`?`、普通 `Enter` 行为与修复前一致；
   - `KeyEvent` Release 事件不触发发送；
   - 单测覆盖 body 多行字段上的 `Ctrl+Enter` 与 `Ctrl+J` 都走保存并发送，
     不会向 body 插入换行。

### 5.3 验收标准

- [ ] kitty 终端（或 PTY 模拟 `CSI 13;5u`）中编辑态 `Ctrl+Enter` 保存并发送；
- [ ] Windows Terminal 中编辑态 `Ctrl+Enter` 保存并发送（win32-input-mode）；
- [ ] 未改动工作区请求按 `Ctrl+Enter` 立即发送；
- [ ] 一次性入口按 `Ctrl+Enter` 立即发送；
- [ ] 浏览态 / 其他浮层按 `Ctrl+Enter` 不误发请求；
- [ ] 退出后终端不残留 kitty 标志或 win32-input-mode；
- [ ] 现有全部测试通过，且大写/符号/普通 Enter 无回归。

---

## 6. 实施落点

| 文件 | 改动 |
|---|---|
| `tui/app.mbt` | `run_app` 内成对协商 kitty `disambiguate` 与 Windows `CSI ?9001h/l` |
| `tests/pty_tui_test.mbt`（或新增 PTY 用例） | 协议输出与 `CSI 13;5u` / win32 记录触发发送的端到端验证 |
| `tui/editor_test.mbt` | 如有需要补充 Release / Repeat 不重复发送的纯状态测试 |

不改动 `tui/keys.mbt` 的键位语义表，不改动 `tui/editor.mbt` 与落盘状态机。
