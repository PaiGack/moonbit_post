# Cookie 支持方案

> 状态：**待实现，已有方案**（见 [roadmap.md](roadmap.md)）。
>
> 当前 `mpost` 只有「手工带 Cookie」的入口：不会自动解析/保存 `Set-Cookie`，也不会在
> 后续请求、重定向或 `mpost run` 批量执行时自动回传。本文给出推荐方案（工作区持久
> Cookie Jar）的模块边界、数据格式、交互与分阶段实施计划。

## 1. 现状与目标

已具备：

- 手工 `Cookie` 请求头（TUI 请求头编辑、collection 模型、发送原样带上）；
- curl `-b` / `-H 'Cookie: ...'` 导入时合并成一条 `Cookie` 请求头；
- 响应多条 `Set-Cookie` 逐条保留（`headers_all("Set-Cookie")`）；
- 跨源重定向剥离 `Authorization` / `Cookie` / `Proxy-Authorization`。

缺口：`Set-Cookie` 不解析不生效；重定向链路不感知 Cookie（登录 302 后第二跳丢失登录态）；
无 TUI Cookie 管理；无工作区持久化；`mpost run` 无会话 jar；curl `-c/--cookie-jar`、
`-b <文件>` 与 OpenAPI `in: cookie` 被忽略/丢弃。

目标：

1. **自动收**：普通响应、3xx 重定向、SSE 建连响应的所有 `Set-Cookie` 写入 jar；
2. **自动回**：按请求 URL 的 scheme/host/path 匹配生成 `Cookie` 头，**重定向每一跳都基于
   新 URL 重新计算**；
3. **规则正确（RFC 6265 子集）**：host-only / Domain 后缀匹配、Path 默认值与最长路径优先、
   Secure 仅 https/wss、Max-Age 优先于 Expires、过期清理；
4. **可控持久化**：TUI 工作区会话可读写 `.mpost/cookies.json`；`mpost <file>` 一次性入口
   只用内存 jar；runner 默认本次运行独立内存 jar；
5. **可管理**：TUI Cookie 管理器（查看/新增/编辑/删除/清空）；
6. **入口补齐**：OpenAPI `in: cookie`、curl cookie 文件（Netscape 格式）；
7. **安全边界**：显式 `Cookie` 头优先；不跨源泄漏；限制大小/数量；拒绝控制字符。

非目标：不实现浏览器级完整语义（SameSite 发送时机、HttpOnly 脚本隔离、Public Suffix
List 完整校验）；不把 Cookie 写进 Postman Collection/请求文件，也不默认导出到 curl 命令；
不做代理、证书等已有边界之外的能力。

## 2. 推荐设计：工作区持久 Cookie Jar（方案 C）

### 2.1 新增纯逻辑包 `cookie/`

只依赖 core、不碰 IO：

```text
cookie/
  cookie.mbt      Cookie 类型、属性解析、序列化
  jar.mbt         CookieJar：store / match / prune / remove / clear
  json.mbt        cookies.json 读写（带 version）
  netscape.mbt    （可选）Netscape cookies.txt 导入/导出
```

数据模型：

```moonbit
struct Cookie {
  name : String
  value : String
  domain : String
  path : String
  expires_at : Int64?   // None = session cookie
  secure : Bool
  http_only : Bool
  same_site : String?   // 仅保存展示
  host_only : Bool      // 无 Domain 属性时为 true
  created_at : Int64
}
```

核心接口：`parse_set_cookie(header, request_url, now)`、`CookieJar::store`、
`cookies_for(url)`、`header_value(url)`、`remove` / `clear` / `prune_expired`。

匹配规则摘要：

- **Domain**：无 `Domain` 属性为 host-only；有 `Domain` 时必须是请求 host 的后缀（去掉
  前导点比较）；拒绝裸 TLD/无法匹配域；不引入完整 PSL。
- **Path**：按 RFC 默认路径算法，发送时最长路径优先。
- **Secure**：仅在 `https` / `wss` 发送（`localhost` 不放宽）。
- **过期**：`Max-Age` 优先 `Expires`；解析失败按 session cookie；读取/发送前清理。
- **值**：兼容引号值；拒绝 CR/LF/控制字符；未知属性忽略。
- **限额**：单 Cookie ≤4KB、单域数量上限、jar 总数上限（如 3000）、单条 `Cookie` 头长度
  上限；实施时定死并写入 `security.md`。
- **多条 `Set-Cookie`**：必须遍历 `headers_all("Set-Cookie")` 逐条解析（`Expires` 含逗号，
  不能先合并）。

### 2.2 接入 `http_client`

**jar 必须在重定向循环内部生效**（`client.mbt::send` 与 `stream.mbt::open_stream` 两条
链路都要覆盖）：

- `RequestOptions` 增加可选共享可变 `cookie_jar : @cookie.CookieJar?`；
- 每一跳固定顺序：
  1. 当前请求无显式 `Cookie` 头且 jar 非空 → 按当前 URL 生成 `Cookie` 头（复制请求再改，
     不修改调用方请求）；
  2. 收到响应头后遍历 `Set-Cookie` 写入 jar；
  3. 跟随重定向时基于新 URL **重新计算**下一跳 `Cookie` 头；
- 显式 `Cookie` 头优先：整个请求链不自动注入 jar，但响应仍更新 jar；
- timeline 记录实际发出的请求头；WS 握手响应头当前拿不到 `Set-Cookie`，列为后续可选。

### 2.3 持久化：`.mpost/cookies.json`

```json
{
  "version": 1,
  "cookies": [
    {
      "name": "sid",
      "value": "...",
      "domain": "127.0.0.1",
      "path": "/",
      "expires_at": 1766000000000,
      "secure": false,
      "http_only": true,
      "same_site": "Lax",
      "host_only": true,
      "created_at": 1765000000000
    }
  ]
}
```

- 独立 `version`，不碰 `workspace.json` 的 `version_current`；首次有 Cookie 时创建，
  空 jar 不落盘；
- 明文落盘（同 curl/Postman），在 `security.md` 明确说明；写盘沿用退出时
  `protect_from_cancel`；
- `workspace/layout.mbt` 增加 `cookies_path(root)`，`ensure_layout` 不必预建空文件；
- 一次 `mpost <file>` 只用内存 jar、不碰磁盘；
- `tui` 不碰 IO，沿用 `Effect`/`Backend`：新增 `ListCookies` / `SaveCookies` /
  `DeleteCookie` / `ClearCookies`，`cmd/mpost` 持单一共享 `CookieJar`（sender 与 backend
  操作同一实例，写盘串行化）。

### 2.4 TUI Cookie 管理器

- 新增全局浮层（候选键 `C`，当前空闲；实施时按当时键位表确定）：按 domain 分组列出
  `name=value`，附 `Path` / `Secure` / `HttpOnly` / 过期时间；
- `↑↓` 选择，`a` 新增，`e`/`Enter` 编辑，`d` 删除（确认），`X` 清空全部（确认），`Esc`
  关闭；打开时 `Effect::ListCookies` 拉取快照，保存走 `Effect::SaveCookies`；
- 发送后若响应带 `Set-Cookie`，状态行提示 `stored N cookie(s)`；
- `HttpOnly` 仅作标记展示（客户端不是浏览器，允许查看与编辑）。

### 2.5 Runner / CLI / curl / OpenAPI

- `runner.RunOptions` 增加可选 `cookie_jar`，`run_collection` 跨请求共享；`mpost run`
  默认创建本次运行独立内存 jar（CI 可复现，不隐式写盘）；提供 `--cookie-jar <file>`
  （存在则加载，结束保存）、`--cookie <name=value|file>` 种子、`--no-cookies`；
  可选 `--workspace-cookies` 显式复用工作区 jar（不默认启用）；
- curl 导入：`-b` 与 `-H Cookie` 维持现状；`-b <文件>` 与 `-c/--cookie-jar <file>` 不再
  静默丢弃，后续支持 Netscape cookies.txt 与 jar 互操作；`curl_of` 继续输出 `-H Cookie`；
- OpenAPI 导入：`in: cookie` 参数不再被丢弃，按 `example/default/schema` 取占位值或
  `{{name}}`，多个 cookie 参数合并为一条 `Cookie` 请求头（必填启用、可选 disabled）；
- Postman Collection 不写 Cookie 字段。

## 3. 分阶段实施

| 阶段 | 内容 | 完成标志 |
|---|---|---|
| **P1 核心包** | `cookie/`：Cookie 类型、`parse_set_cookie`、`CookieJar`、JSON/可选 Netscape 读写、限额 | 解析/匹配/过期/畸形输入/往返行为稳定，不改现有行为 |
| **P2 HTTP 集成** | `RequestOptions.cookie_jar`；`send` 与 `open_stream` 每跳附带/吸收/重算；跨源隔离 | 回环 302 登录链自动带 Cookie；path/secure/过期/显式头优先/多 `Set-Cookie` 符合规则 |
| **P3 工作区与 TUI** | `.mpost/cookies.json` 读写、`Effect`/`Backend`、TUI Cookie 管理器、状态提示、无工作区不落盘 | 管理器增删改清空、持久化往返、重启复用登录态 |
| **P4 Runner / CLI** | `RunOptions` 共享 jar；`mpost run` 默认内存 jar + 文件参数 | 登录 → 受保护接口的批量执行成立；jar 往返正确 |
| **P5 入口补齐** | OpenAPI `in: cookie`；curl cookie 文件互操作；同步 `security.md` / `keymap.md` / README | 导入导入口径与实现一致 |

## 4. 风险与边界

| 风险/边界 | 应对 |
|---|---|
| 明文存储会话凭据 | 文档明确说明；管理器可一键清空；一次性入口不落盘；后续可收紧权限 |
| 无 Public Suffix List | Domain 只做后缀匹配 + 拒绝裸 TLD，不承诺浏览器级跨站隔离 |
| 重定向中途 `Set-Cookie` | jar 接入 `http_client` 重定向循环内部逐跳处理 |
| 显式 `Cookie` 头冲突 | 显式头优先不自动注入；响应仍更新 jar |
| 多条 `Set-Cookie` 被逗号误合并 | 用 `headers_all("Set-Cookie")` 逐条解析 |
| Cookie 注水/畸形值 | 大小/数量/头长度限额；拒绝控制字符；解析失败忽略并记 timeline warning |
| TUI/后端双写 jar | `cmd/mpost` 持单一共享 `CookieJar`，写盘串行化 |
| WebSocket 握手 Cookie | 当前握手头只进 timeline，列为后续项，不在 P1–P4 承诺 |
| 持久化版本兼容 | `cookies.json` 独立 `version`，不碰 `workspace.json` |
