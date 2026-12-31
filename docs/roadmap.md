# 路线图

> 状态口径固定为三类：**已经实现**、**待实现，已有方案（引用方案文档）**、
> **待实现，无方案**。完成后把条目移入「已经实现」并删除对应方案文档（或归档到实现文档）。

## 已经实现

- **数据模型与集合**：Postman Collection v2.1 解析/写回（未知字段原样保留）、`{{var}}`
  插值（优先级、循环检测、深度/预算上限、未定义变量报错）、内置动态变量
  `{{$guid}}` / `{{$timestamp}}` / `{{$randomInt}}`、声明式断言脚本子集（含常见
  `pm.*` 写法，语法见 [assertions.md](assertions.md)）。
- **工作区 `.mpost/`**：向上查找、`$MPOST_WORKSPACE` 覆盖、一请求一文件、请求/环境/
  文件夹 id 安全校验；显式节点树（稳定 `dir-` 文件夹 id、请求节点引用请求 id），文件夹
  新建/重命名/移动（环检测）/删除，TUI 折叠/详情/草稿/新建继承按节点 id 定位；导入源
  原文快照、`source_key` 绑定与 sha256 对账（重导保留 id 与用户位置，消失项转本地，
  tombstone 防复活，外部源跳过自动对账）；严格字段
  校验与限额、临时文件 + rename 原子写、备份轮转、外部修改冲突检测与 `mpost recover`
  恢复入口；空工作区自动创建；`mpost <file>` / `mpost -` 只读入口；工作区变量与环境文件
  （`v` 环境管理器、结构化 `Key/Value/[secret]` 编辑器、baseline 合并保存、active env
  即时生效）。
- **请求与工作区配置**：单请求 `x-mpost-settings`（就地 Settings 标签编辑）与 workspace
  `settings` 浮层；优先级 `单请求 > CLI > 环境变量 > workspace > 默认`；
  `Path Display` 模式（auto/cwd/home/abs）。
- **导入与导出**：Postman Collection v2.1；OpenAPI / Swagger 2.0 / 3.0 / 3.1（JSON 与
  YAML，事件流式 YAML → Json，`$ref` 环/深度保护，按 tag 分组，schema 示例生成，认证折算）；
  curl 命令导入/导出（文件、stdin、TUI 粘贴、多条命令、常见 flag、往返保留变量）；导入
  摘要浮层与 warning；删除/导入/重建的导入源对账。
- **Cookie Jar**：`cookie/` 纯逻辑（Set-Cookie 解析、domain/path/secure/过期/限额、JSON 与
  Netscape 转换）；`http_client` 每跳注入/吸收并逐跳重算，显式 `Cookie` 头整链优先；
  工作区 `.mpost/cookies.json` 持久化；TUI Cookie 管理器（`b`）；`mpost run` 默认内存 jar 与
  `--cookie-jar` / `--cookie` / `--no-cookies` / `--workspace-cookies`；OpenAPI `in: cookie`
  与 `apiKey in: cookie`；curl `-b <文件>` Netscape cookies.txt。
- **HTTP/1.1 传输层**：自研 URL 解析与编码、请求组装、TCP + TLS、超时/取消、重定向规则、
  chunked、gzip/deflate、响应头上限/正文上限与截断；header/multipart 注入防护；
  精确的 `HttpError` 分类。
- **流式能力**：SSE 自动识别与增量事件解析（BOM/CRLF/多行 data/注释/上限/空闲超时）；
  WebSocket `ws://` / `wss://`（文本/二进制接收、文本发送、预设消息、消息日志、断连、
  timeline）；多请求后台流独立管理。
- **全屏 TUI**：响应式三面板布局（连续宽度/高度降级、单栏/极限保护）；请求树折展/搜索；
  三焦点发送；就地请求编辑（Name/Method/Url/Params/Headers/Body/Auth/WS/Settings）；
  8 种 Body 模式（含 JSON/XML 语法树节点编辑、GraphQL、file/formdata 文件选择器）；
  4 种 Auth（none/bearer/basic/apikey）；自定义 HTTP 方法可输入下拉；响应四视图、
  JSON/XML 折叠、二进制 hex、大响应 64KB 分段加载、软折行/水平滚动、响应搜索；
  cURL 预览与默认脱敏复制；命令面板（模糊搜索、主题切换、无障碍光标、重命名/复制/跳转）；
  Workspace Settings、环境管理器、导入选择器/摘要、帮助/确认框；SGR 鼠标；Kitty 键盘
  协议与 Windows win32-input-mode（`Ctrl+Enter` 等）；`--version`、`--accessible`、
  `NO_COLOR`、主题。
- **Runner 与断言**：`mpost run [file|-]`（集合/工作区/stdin/curl 文件）、text / JSON
  报告、`--show-body` 响应体输出、认不出的脚本行判失败、逐请求应用设置、单条失败不中断、
  退出码 0/1/2。
- **安全、边界与质量**：输入校验与限额、终端控制字符清洗、授权/Secret 遮蔽、固定种子
  模糊测试、单元/白盒/PTY 端到端测试与 CI（check/build/fmt/test/release）。
- **请求历史记录**：每条工作区请求按 `request_id` 持久化发送历史（`.mpost/history/<id>.json`），
  记录普通响应、HTTP 错误、请求失败与 SSE/WebSocket 摘要；TUI 提供 `e` 当前请求
  历史浮层、顶栏 `[History]` 全部历史入口与 Response 标签行 `History ▾` 按钮（共用同一
  历史浮层组件），
  按时间倒序回看、滚动详情与复制；单条 64 KB / 单请求 50 条且 1 MB / 全局 500 文件且 32 MB 限额，
  删除请求同步清理历史并支持 `mpost recover --cleanup-history` 孤儿维护入口。
- **文档体系**：README、架构设计、TUI、键位、导入、断言、请求体、认证、环境、WebSocket、
  工作区、安全、路线图。

## 待实现，已有方案

| 方向 | 方案文档 | 简介 |
|---|---|---|
| **内置服务模板与服务识别** | [templates.md](templates.md) | `templates/` 包内置 Elasticsearch / Milvus / StarRocks 模板，CLI/TUI 一键导入；响应指纹与请求特征识别服务并提示套用模板（不自动改写请求） |

## 待实现，无方案

- 更多导入来源：Insomnia、HAR 等（沿用「适配器只依赖 collection」的路子）。
- 断言与脚本能力扩展（在声明式子集之外，保持不内嵌完整 JS 沙箱的边界）。
- 更多认证方式：JWT Bearer、OAuth 1.0、OAuth 2.0 授权流、AWS SigV4、NTLM、父级认证继承
  （当前仅原样保留字段，不支持发送；见 [auth.md](auth.md)）。
- **gRPC 与 HTTP/2**：当前只有 HTTP/1.1 传输层；需补 HTTP/2（帧、HPACK、多路复用、流控、
  TLS ALPN）以及 gRPC（protobuf 编解码、`.proto` 与服务器反射导入、Unary 及 Server /
  Client / Bidirectional Streaming、metadata/trailer、状态码映射）与 gRPC-Web。
- **其它传输与协议能力**：HTTP/3（QUIC）、HTTP 代理（HTTP/SOCKS）、客户端证书 / mTLS、
  证书固定；GraphQL 订阅（当前 GraphQL 只支持请求体，不支持订阅与 introspection）。
- CLI 环境覆盖（如 `mpost run --env <name>` 或临时变量覆盖）。
- 国际化（i18n）与启动 ASCII 动画。
