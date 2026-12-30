# 文档索引

| 文档 | 内容 |
|---|---|
| [design.md](design.md) | 整体方案（Issue [#2](https://cnb.cool/nrzhangsan/moonbit_tmp2/-/issues/2)）：约束、包划分、核心设计、里程碑、风险 |
| [import.md](import.md) | 导入（Issue [#25](https://cnb.cool/nrzhangsan/moonbit_post/-/issues/25)）：OpenAPI / Swagger 三版本转换、YAML 载入、底层数据抽象 |
| [curl-import.md](curl-import.md) | curl 导入方案（[todo.md](todo.md) 1.7）：`curl/` 词法与参数映射、文件/stdin/TUI 粘贴三入口接入 |
| [security.md](security.md) | 安全与边界：默认值 / 上限 / 报错文案对照表 |
| [security-boundary-test-plan.md](security-boundary-test-plan.md) | 安全及边界测试用例与通过标准（abc2midi 兼容性基准）：P1–P6 判定、用例→测试映射、执行方式与验证记录 |
| [keymap.md](keymap.md) | 键位与鼠标操作全表 |
| [tui-redesign.md](tui-redesign.md) | TUI 页面重设计方案（取代旧稿 `tui-ergonomics.md`，已落地） |
| [ctrl-enter-spec.md](ctrl-enter-spec.md) | `Ctrl+Enter` 保存并发送输入链路修复 Spec（[todo.md](todo.md) 6）：协议协商、行为契约、测试验收 |
| [custom-http-method.md](custom-http-method.md) | 自定义 HTTP 方法方案（Issue [#92](https://cnb.cool/nrzhangsan/moonbit_post/-/issues/92)）：现状链路、TUI 卡点、可输入下拉改造、校验与测试 |
| [ws.md](ws.md) | WebSocket 支持（Issue [#66](https://cnb.cool/nrzhangsan/moonbit_post/-/issues/66)）：scheme 判定、`http_client/ws.mbt`、常驻可编辑的发送输入行与预设消息、消息日志与键位 |
| [env-files.md](env-files.md) | 环境文件（env）支持方案：加载/作用域现状、TUI 环境管理器（`V`）、环境文件增删改与激活切换、后端 effect 与测试计划 |
| [cookies.md](cookies.md) | Cookie 支持方案（方案稿）：现状缺口、候选方案对比、推荐的工作区持久 Cookie Jar（解析/匹配、http_client 重定向集成、TUI 管理器、runner CLI、curl/OpenAPI）与分阶段测试计划 |
| [cookie-decision.md](cookie-decision.md) | Cookie 支持决策与收益评估：收益/成本对照、关键实现约束、方案稿待确认项建议与 P1+P2 最小验证标准 |
