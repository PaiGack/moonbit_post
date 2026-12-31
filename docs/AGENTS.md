# docs 文档约束

本目录的文档编写与维护约束。新增、修改、删除文档前先阅读本文件；文档索引见
[README.md](README.md)，项目级说明见 [../AGENTS.md](../AGENTS.md)。

## 1. 单一来源与索引

- **同一功能/主题只维护一份文档**。不要新建「新稿」「修订版」「决策补充」「
  xxx-design-v2」等与已有文档同主题的副本；内容直接更新到对应主文档。
- 固定主文档：
  - 架构设计：[architecture.md](architecture.md)
  - TUI 设计：[tui.md](tui.md)
  - 键位与鼠标：[keymap.md](keymap.md)
  - 路线图：[roadmap.md](roadmap.md)
  - 安全与边界：[security.md](security.md)
  - 其余功能各一份：`import.md`、`body.md`、`auth.md`、`env.md`、`websocket.md`、
    待实现方案 `cookies.md`、`templates.md`。
- 新增文档前先检查 [README.md](README.md) 与已有文档：能并入已有主题就并入，确实需要
  新主题时再建文件，并在 [README.md](README.md) 索引补一行。
- 重命名或删除文档时，同步更新 [README.md](README.md)、其他文档的相对链接、代码与测试
  注释中的文档引用；提交前检查全仓是否还有旧文件名残留。
- 文档内容与当前实现同步，以代码为准（`moon.mod`、`moon.pkg`、`cmd/mpost/`、`tui/` 等）；
  不要保留「现网 / 待改造 / 旧稿」这类阶段性对比，除非是明确标注状态的待实现方案。

## 2. 不维护测试文档

- 不写测试计划、测试用例清单、测试结果/验证记录、验收勾选记录、测试-证据映射表等文档。
- 测试用例直接写在代码旁：各包 `*_test.mbt` / `*_wbtest.mbt`、`tests/` 与
  `runner/fixtures/`，通过 `moon test` 执行。
- 文档只描述行为、设计、约束与用法；不要附测试执行记录、通过数量或临时验证日志。

## 3. 路线图规则

[roadmap.md](roadmap.md) 固定区分三类：

1. **已经实现**
2. **待实现，已有方案**（必须引用对应方案文档）
3. **待实现，无方案**

- 「待实现，已有方案」条目必须链接到独立方案文档（例如 [cookies.md](cookies.md)、
  [templates.md](templates.md)）；方案文档顶部标明状态并回链 [roadmap.md](roadmap.md)。
- 方案文档只描述未实现方向的设计与实施步骤，不冒充已实现文档。
- 功能实现完成后：把条目移入「已经实现」，删除对应方案文档（或把当前口径合并进实现
  文档），并同步更新 [README.md](README.md) 与所有引用。
- 「待实现，无方案」只列方向与现状缺口，不预先写完整方案。

## 4. 命名与术语

- 文档文件名与标题使用完整、无歧义的术语：WebSocket 文档使用 `websocket.md`，不缩写为
  `ws.md`；避免其它容易混淆的缩写文件名。
- `Workspace` 专指 `.mpost/` 工作区；`WebSocket` 专指 `ws://` / `wss://` 协议；`WS`
  仅作为界面标签/徽标缩写（如请求标签 `WS` / `WS (n)`）。
- 统一使用界面/代码中的术语：请求（Request）、响应（Response）、环境（Environment）、
  工作区变量（Workspace Globals）、单请求设置、workspace 设置、Body 模式等；不要中英
  混用造成歧义。
- 正文以中文为主，代码标识符、命令、路径与字段名保持原样。

## 5. 结构与写法

- 任何文档中都不要写「适用版本：...」这类 mpost 版本声明（例如
  `> 适用版本：mpost 0.2.0`）；版本号以 `moon.mod` 与 `--version` 为唯一来源。
- 文档按主题组织，开头可注明状态（已实现/待实现）与关联文档链接；相关细节只链接到
  对应文档，不整段复制。
- 使用相对 Markdown 链接；修改后确认所有链接目标存在。
- 键位/操作类变更同步更新 [keymap.md](keymap.md)；TUI 结构或交互变更同步更新
  [tui.md](tui.md)；架构/包划分/依赖变更同步更新 [architecture.md](architecture.md)；
  安全默认值/上限变更同步更新 [security.md](security.md)。
- 文档中的示例、命令与预期输出必须与当前实现一致，避免保留过时版本号、旧键位或已移除
  的入口。
