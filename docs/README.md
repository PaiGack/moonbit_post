# 文档索引

编写与维护文档前先阅读 [AGENTS.md](AGENTS.md)（文档约束）。

项目文档按主题单一维护：同一功能只保留一份文档。测试用例写在代码旁
（各包的 `*_test.mbt` / `*_wbtest.mbt`、`tests/` 与 `runner/fixtures/`），通过 `moon test`
执行，不再单独维护测试计划与测试结果记录文档。

文档文件名与标题使用无歧义完整术语：WebSocket 文档为 `websocket.md`（不缩写为 `ws.md`）；
`Workspace` 专指 `.mpost/` 工作区，`WebSocket` 专指 `ws://` / `wss://` 协议，`WS` 仅作为界面
标签/徽标缩写。

| 文档 | 内容 |
|---|---|
| [AGENTS.md](AGENTS.md) | 文档编写与维护约束（维护者/Agent） |
| [architecture.md](architecture.md) | 架构设计：定位、依赖、包划分、核心模块、工作区持久化、错误处理与扩展方式 |
| [tui.md](tui.md) | TUI 设计：画面布局、响应式、请求浏览/编辑、浮层、响应流、终端协议、无障碍与性能 |
| [keymap.md](keymap.md) | 键盘与鼠标操作全表 |
| [roadmap.md](roadmap.md) | 路线图：已经实现 / 待实现，已有方案 / 待实现，无方案 |
| [import.md](import.md) | 导入与导出：Postman Collection v2.1、OpenAPI/Swagger、YAML、curl |
| [assertions.md](assertions.md) | 断言与测试脚本：声明式断言、`pm.*` 写法、支持矩阵、能力边界与报告口径 |
| [body.md](body.md) | 请求体：8 种 Body 模式、JSON/XML 树编辑、GraphQL |
| [auth.md](auth.md) | 认证支持矩阵与各认证模式说明 |
| [env.md](env.md) | 环境文件、工作区变量与 TUI 环境管理器 |
| [websocket.md](websocket.md) | WebSocket 支持：判定、握手、发送输入行/预设、消息日志 |
| [workspace.md](workspace.md) | 工作区（Workspace）设计：目录布局、显式节点树、导入与 source_key 对账、限额、原子写与恢复、TUI/后端交互 |
| [security.md](security.md) | 安全与边界：默认值/上限、配置优先级、恶意服务端应对、磁盘边界 |
| [templates.md](templates.md) | 内置服务模板与服务识别方案（待实现，路线图引用） |
| [history.md](history.md) | 请求历史记录方案：按请求持久化发送记录、TUI 历史浮层、限额与清理（待实现，路线图引用） |
| [项目申报书.md](项目申报书.md) | 项目申报材料 |
| [验收要求.md](验收要求.md) | 验收要求与自检参照 |
