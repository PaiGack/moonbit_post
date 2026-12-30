# Cookie 支持方案

> 状态：**方案稿，尚未实现**。
>
> 当前 `mpost` 只有「手工带 Cookie」的入口，没有 Cookie Jar：不能自动解析并保存
> `Set-Cookie`，也不会在后续请求 / 重定向 / runner 批量执行时自动回传。
> 本文盘点现状缺口，给出候选方案对比，并细化推荐方案（工作区持久 Cookie Jar）的
> 模块边界、数据格式、交互与分阶段实施计划。
>
> 简短结论：**推荐方案 C（工作区持久 Cookie Jar），分阶段落地**——先做纯逻辑
> `cookie/` 包与 `http_client` 集成，再加持久化 / TUI 管理器，最后补 runner、curl 与
> OpenAPI 入口。

## 一、现状盘点

### 已具备

| 能力 | 现状 | 位置 |
|---|---|---|
| 手工 `Cookie` 请求头 | TUI 请求头编辑器与 collection 模型都能写任意 header，发送时原样带上 | `collection/types.mbt`、`http_client/request.mbt` |
| curl `-b` / `-H 'Cookie: ...'` | 导入时多条 Cookie 来源按出现顺序用 `; ` 合并成一条 `Cookie` 请求头 | `curl/parser.mbt` `append_cookie` |
| 响应多条 `Set-Cookie` | 响应头按出现顺序逐条保留，不合并丢失；`headers_all("Set-Cookie")` 可取全部 | `http_client/response.mbt`、`http_client/header.mbt` |
| 跨源重定向剥离 | 跨源重定向时剥掉 `Authorization` / `Cookie` 等头 | `http_client/client.mbt` `redirect_request` |

也就是说：**手工写死一个 Cookie 头可以用，但登录后自动保持会话不行。**

### 缺失

| 缺口 | 影响 |
|---|---|
| 无 `Set-Cookie` 解析与存储（domain / path / expires / secure / httponly 等属性） | 响应里的 Cookie 只展示、不生效 |
| 无自动附带匹配 Cookie | 每次都要复制粘贴 `Cookie` 头，且无法按 URL 作用域筛选 |
| 重定向链路不感知 Cookie | 典型「登录返回 302 + Set-Cookie → 跳转受保护页面」时，第二跳不会带 Cookie，导致登录态丢失 |
| 无 TUI Cookie 管理界面 | 看不到当前存了哪些 Cookie，也无法新增 / 编辑 / 删除 / 清空 |
| 无工作区持久化 | 关闭 TUI 后登录态消失，下次重新登录 |
| `mpost run` 无会话 jar | 批量执行里「先登录再请求」无法串联，每条请求各自独立 |
| curl `-c` / `--cookie-jar` 被忽略、`-b <文件>` 未按 cookie 文件处理 | 从 curl 命令迁移时会丢掉会话持久化意图 |
| OpenAPI `in: cookie` 参数被丢弃 | 文档里的 Cookie 参数不会出现在导入后的请求里 |
| WebSocket 握手响应头只进 timeline，未暴露给上层 | `ws://` 握手返回的 `Set-Cookie` 暂时无法入 jar（可放后续阶段） |

## 二、目标与非目标

### 目标

1. **自动收**：收到响应（包括 3xx 重定向、SSE 建连响应）后解析全部 `Set-Cookie` 并写入 jar。
2. **自动回**：发请求时按请求 URL 的 scheme / host / path 从 jar 选出匹配 Cookie，合成一条
   `Cookie` 头发送；**重定向的每一跳都基于新 URL 重新计算**，不能盲目复制上一跳的 `Cookie` 头。
3. **规则正确（RFC 6265 子集）**：host-only / Domain 后缀匹配、Path 默认值与最长路径优先、
   Secure 仅 https/wss、Max-Age 优先于 Expires、过期清理。
4. **可控持久化**：TUI 工作区会话可保存 / 加载 `.mpost/cookies.json`；`mpost <file>` 一次性入口
   只用内存 jar；runner 默认本次运行独立内存 jar，提供显式文件参数。
5. **可管理**：TUI 提供 Cookie 管理器（查看 / 新增 / 编辑 / 删除 / 清空）。
6. **入口补齐**：OpenAPI `in: cookie`、curl 的 cookie 文件（Netscape 格式）按阶段支持。
7. **安全边界**：显式 `Cookie` 请求头优先；不跨源泄漏；限制大小 / 数量；拒绝控制字符。

### 非目标

- 不做浏览器级完整语义（SameSite 发送时机、HttpOnly 的脚本隔离、Public Suffix List 完整校验）。
  客户端不是浏览器，`HttpOnly` 仅作为元数据保存与展示。
- 不把 Cookie 写进 Postman Collection / 请求文件，也不默认导出到 curl 命令里
  （避免把会话密钥混进可分享的请求资产）。
- 不做 HTTP 代理 / 证书 / 浏览器式第三方 Cookie 隔离等已有边界之外的能力。

## 三、候选方案

### 方案 A：只补入口，不做自动 jar（最小）

- OpenAPI `in: cookie` → 合并成一条 `Cookie` 请求头（`name={{name}}` 占位）。
- curl `-b <文件>` / `-c/--cookie-jar <文件>` 支持导入 / 导出，或明确保留意图。
- 响应 headers 中高亮 `Set-Cookie`。

优点：改动小。缺点：**不解决核心痛点**——登录后自动携带、302 链路、runner 复用会话都没有。

### 方案 B：进程内会话 Cookie Jar（内存）

- 解析 `Set-Cookie` 存进内存 jar；发请求 / 重定向时按规则自动附带。
- TUI 本次会话有效；`mpost run` 在同一批次内共享一个 jar。
- 退出即丢，不落盘。

优点：能完整跑通登录 / 重定向 / session 场景，实现量中等。缺点：重开 TUI 要重新登录。

### 方案 C：工作区持久 Cookie Jar（推荐，Postman 风格）

- 方案 B + 工作区 `.mpost/cookies.json` 持久化 + TUI Cookie 管理器 + CLI / curl 协作。
- `mpost` 在含 `.mpost/` 的工作区启动时加载 jar、写回 jar；一次性文件入口只用内存 jar。
- `mpost run` 默认本次运行独立内存 jar（CI 可复现），通过 `--cookie-jar <file>` 等参数
  显式加载 / 保存；可提供 `--workspace-cookies` 复用工作区 jar。

优点：与 Postman 使用预期一致；TUI 调试一次登录后，后续请求与重启都能复用；runner 也能会话化。
缺点：改动面最大，需要定持久化格式、UI 键位与安全边界。

### 方案 D：纯 curl 风格的显式 jar 文件

- 不维护工作区级状态，只在 CLI / TUI 里显式指定 `--cookie-jar <file>` / `--cookie <file>`。
- 优点：行为透明、CI 友好、无隐式磁盘写入。缺点：TUI 中不够顺手，与「类 Postman」目标不符。

### 方案对比

| 能力 | A 仅入口 | B 会话 jar | C 工作区持久 jar | D 显式文件 |
|---|---|---|---|---|
| 手工 Cookie / `-b` | ✅ 已有 | ✅ | ✅ | ✅ |
| 自动收 `Set-Cookie` 并回放 | ❌ | ✅ | ✅ | ✅ |
| 302 中间 `Set-Cookie` 生效 | ❌ | ✅ | ✅ | ✅ |
| TUI 重启后保留登录态 | ❌ | ❌ | ✅ | 手动 |
| 多条 runner 请求共享会话 | ❌ | ✅ | ✅ | ✅ |
| Cookie 管理 UI | ❌ | 可选只读 | ✅ | 导入导出 |
| 磁盘文件 / 隐私面 | 无 | 无 | 有（明文） | 显式文件 |
| 实现成本 | 低 | 中 | 中高 | 中 |

**建议：选方案 C，但按第五节分阶段落地**——先实现方案 B 的自动 jar 能力，再补持久化 /
管理器 / CLI 入口。

## 四、推荐方案（C）设计

### 1. 新增纯逻辑包 `cookie/`

与 `curl/`、`openapi/` 同级的独立包，只依赖 core，不碰 IO：

```text
cookie/
  cookie.mbt       Cookie 类型、属性解析、序列化
  jar.mbt          CookieJar：store / match / prune / remove / clear
  json.mbt         cookies.json 的读写（带 version）
  netscape.mbt     （可选）Netscape cookies.txt 导入 / 导出
  cookie_test.mbt  解析、匹配、过期、限额单测
  fuzz_test.mbt    随机 Set-Cookie / URL 匹配模糊测试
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
  same_site : String?   // Lax / Strict / None，仅保存展示
  host_only : Bool      // 无 Domain 属性时为 true
  created_at : Int64
}
```

`CookieJar` 主要接口：

- `parse_set_cookie(header : String, request_url : HttpUrl, now : Int64) -> Cookie?`
  （或返回 `Result`，畸形输入记 warning 不崩溃）
- `store(cookie)`：同 `(domain, path, name)` 覆盖旧值；过期时间已过则删除。
- `cookies_for(url) -> Array[Cookie]`：按规则筛选并按 path 长度降序排序。
- `header_value(url) -> String`：拼成 `a=1; b=2`。
- `remove(...)` / `clear()` / `prune_expired(now)`。

#### 匹配与解析规则（RFC 6265 子集）

- **Domain**：无 `Domain` 属性 → host-only，仅回传相同 host；有 `Domain` 时必须是请求 host
  的后缀（去掉前导点后比较）。**不引入完整 Public Suffix List**，但拒绝裸 TLD / 无法匹配的
  域，并在文档中写明边界。
- **Path**：按 RFC 默认路径算法推导；发送时 path 匹配且最长路径优先。
- **Secure**：只在 `https` / `wss` 发送；`http` 请求不发（`localhost` 也不放宽）。
- **过期**：`Max-Age` 优先于 `Expires`；`Expires` 支持 IMF-fixdate 与常见旧格式，解析失败按
  session cookie 处理；读取 / 发送前清理过期项。
- **值**：兼容带引号 cookie-value；拒绝含 CR / LF / 控制字符的 name / value；`Set-Cookie`
  中的未知属性忽略。
- **限额**：单 Cookie ≤ 4 KB、单域数量上限、jar 总数上限（如 3000）、单条 `Cookie` 请求头
  长度上限；超限按最旧 / 最久未使用淘汰或忽略新值（实施时定死并写入 `security.md`）。
- **从响应取多条**：必须遍历 `headers_all("Set-Cookie")` 逐条解析，不能先 `header()` 合并
  （`Expires` 里的逗号会让合并值无法可靠拆分）。

### 2. 接入 `http_client`

**关键：jar 必须在重定向循环内部生效**，不能只在 `cmd/mpost` 发送前手工塞 header——
登录 302 的 `Set-Cookie` 要在跟随下一跳之前写入 jar，否则第二跳不带 Cookie。

重定向逻辑分布在两处：

- `http_client/client.mbt` 的 `send`（runner 用）
- `http_client/stream.mbt` 的 `open_stream`（TUI 用，含 SSE 分支）

建议改动：

- `RequestOptions` 新增可选字段 `cookie_jar : @cookie.CookieJar?`（共享可变引用），提供
  `with_cookie_jar` 构造方法；`http_client/moon.pkg` 增加 `PaiGack/post/cookie` 依赖。
- 每一跳固定顺序：
  1. 若当前请求**没有显式 `Cookie` 头**且 `cookie_jar` 非空，则根据当前 URL 生成
     `Cookie` 头（复制请求再改，不修改调用方传入的原请求）；
  2. 收到响应头（3xx / SSE 建立 / 普通响应）后，遍历 `Set-Cookie` 写入 jar；
  3. 需要跟随重定向时，基于新 URL **重新计算**下一跳的 `Cookie` 头；不要直接复制上一跳
     的 `Cookie` 头（同源换 path 也要重新筛选，跨源则靠域名匹配天然隔离）。
- 显式优先级：请求里已有手工 `Cookie` 头时，整个请求链都不自动注入 jar（与现有「显式
  请求头优先于 auth 生成头」一致）；但响应仍更新 jar。
- timeline 里记录实际发出的 `Cookie` 请求头（现有 `open_once` 已按 `req.headers` 记录）；
  如担心密钥展示，后续可单独做脱敏开关，不在本阶段改变既有行为。
- `ws_connect` 的握手响应头由底层 websocket 库管理，当前拿不到 `Set-Cookie`；WS 握手接入
  jar 列为可选后续项。

### 3. 持久化：`.mpost/cookies.json`

推荐独立文件而不是塞进 `workspace.json`：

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

- `version` 独立硬门槛（不在版本内按空 jar 或报错，实施时定）；未知字段按现有约定保留/忽略。
- 文件首次有 Cookie 时创建，空 jar 不落盘；清空时删除或写空列表。
- **不改 `workspace.json` 的 `version_current`**，旧版 mpost 不会因新字段受影响的兼容问题。
- `workspace/layout.mbt` 增加 `cookies_path(root)`；`ensure_layout` 不必预建空文件。
- 明文落盘（与 curl cookie jar / Postman 一致），在 `docs/security.md` 明确说明；写盘沿用
  退出时的 `protect_from_cancel` 保护。
- `tui` 不碰 IO，沿用 `Effect` / `Backend`：
  - 新增 `Effect::ListCookies` / `SaveCookies` / `DeleteCookie` / `ClearCookies`；
  - `cmd/mpost/backend.mbt` 读写文件并返回最新快照；
  - `cmd/mpost` 持有进程内共享的 `CookieJar`：sender 用它发请求并更新；backend 用它响应
    管理器编辑并写盘（单进程共享引用，避免 sender 与 backend 各持一份）。
  - 无工作区的一次性 `mpost <file>` 只用内存 jar，不读写 `.mpost/cookies.json`。

### 4. TUI Cookie 管理器

- 新增全局浮层（建议键 `C`，当前键位表中大写 `C` 空闲；风格照 `V` 环境管理器）：
  - 按 domain 分组列出 `name=value`，附 `Path` / `Secure` / `HttpOnly` / 过期时间；
  - `↑↓` 选择，`a` 新增，`e` / `Enter` 编辑，`d` 删除（确认），`X` 清空全部（确认），`Esc` 关闭；
  - 打开时通过 `Effect::ListCookies` 拉取快照，编辑保存通过 `Effect::SaveCookies`。
- 发送后若响应带有 `Set-Cookie`，状态行提示 `stored N cookie(s)`；响应 headers 原本已能
  查看 `Set-Cookie` 原文。
- 请求区无需展示 jar 内的 Cookie：它属于发送时合并，实际发出的值在 timeline 的请求头中可见。
- `HttpOnly` 仅作标记展示：客户端不是浏览器，允许查看；编辑时加 `[HttpOnly]` 标记（是否
  禁止编辑列为待确认项）。

### 5. Runner 与 CLI

- `runner.RunOptions` 增加可选 `cookie_jar`；`run_collection` 在所有请求间共享同一个 jar。
- `mpost run`：
  - 默认创建**本次运行有效**的内存 jar：登录请求 → 后续请求可带 Cookie，每次运行干净、无隐式写盘；
  - `--cookie-jar <file>`：开始时加载（存在则读），结束时保存（curl 语义）；
  - `--cookie <name=value>` / `--cookie <file>`：作为初始种子；
  - `--no-cookies`：关闭自动 jar（只保留手工 `Cookie` 头）；
  - 可选 `--workspace-cookies`：显式复用工作区 `.mpost/cookies.json`（不默认启用）。
- `mpost run <file>`（一次性文档）默认不读写工作区 jar。
- `mpost` 交互式 TUI 在存在工作区时读写 `.mpost/cookies.json`；`mpost <file>` 不碰磁盘。

### 6. curl 与 OpenAPI

- curl 导入：
  - `-b 'a=1'` / `-H 'Cookie: ...'` 保持现状 → 普通 `Cookie` 请求头（显式头优先，行为直观）；
  - `-b <文件>`（无 `=`）与 `-c/--cookie-jar <文件>` 不再静默丢弃：至少保留意图 / 给出 warning；
    后续阶段支持读 Netscape cookies.txt 进工作区 jar、导出 jar 为 Netscape 格式；
  - `curl_of` 继续输出 `-H 'Cookie: ...'`，不改。
- OpenAPI 导入：
  - `in: cookie` 参数不再落入 `_ => ()` 被丢弃；
  - 有 `example` / `default` / schema 占位值时使用真实值，否则用 `{{name}}` 占位；
  - 多个 cookie 参数合并为一条 `Cookie` 请求头（必填启用、可选 disabled）。
- Postman Collection 没有标准 cookie 字段，不往请求文件里写 Cookie。

## 五、分阶段实施

| 阶段 | 内容 | 完成标志 / 验收 |
|---|---|---|
| **P1 核心包** | 新建 `cookie/`：Cookie 类型、`parse_set_cookie`、`CookieJar`、JSON / 可选 Netscape 读写、限额 | 单测 + fuzz 覆盖解析 / 匹配 / 过期 / 畸形输入；不改现有行为 |
| **P2 HTTP 集成** | `http_client` `RequestOptions` 接入 jar；`send` 与 `open_stream` 每跳附带 / 吸收 / 重算；跨源隔离 | 本地回环服务器：`/login` 302 + `Set-Cookie` → `/me` 自动带 Cookie；path / secure / expired / 显式头优先用例绿 |
| **P3 工作区与 TUI** | `.mpost/cookies.json` 读写；`Effect` / `Backend`；TUI `C` Cookie 管理器；status 提示；无工作区不落盘 | 编辑器增删改、持久化往返、重启复用登录态；PTY 用例 |
| **P4 Runner / CLI** | `RunOptions` 共享 jar；`mpost run` 默认内存 jar + `--cookie-jar` / `--cookie` / `--no-cookies` | 登录 → 受保护接口的 collection 通过；jar 文件往返用例 |
| **P5 入口补齐** | OpenAPI `in: cookie`；curl `-c` / `-b <file>` 的 Netscape 互操作；文档与 `security.md` / `keymap.md` 更新 | 导入 / 导出用例；文档与实现一致 |

## 六、测试与验收清单

- **`cookie/` 单测**：引号值、`Expires` 多种格式、`Max-Age` 优先、Domain / Path 默认值、
  host-only、Secure、过期清理、大小 / 数量限额、畸形 `Set-Cookie` 不崩溃、JSON 往返、fuzz。
- **`http_client` 回环测试**：
  - 302 登录写 Cookie → 下一跳自动携带；
  - 跨源重定向不泄漏 Cookie；
  - path / secure / 过期 Cookie 不发送；
  - 显式 `Cookie` 头存在时不注入 jar；
  - 多条 `Set-Cookie`（含 `Expires` 逗号）全部正确入 jar；
  - `send` 与 `open_stream` 两条链路都覆盖。
- **`workspace`**：`cookies.json` 读写、空 jar 不落盘、损坏文件兜底、版本门槛。
- **`tui`**：管理器键位、增删改清空、effect 回执、状态行提示、无工作区不落盘。
- **`runner` / CLI**：批量登录链；`--cookie-jar` 往返；`--no-cookies`；`--cookie` 种子。
- **文档**：本文件 + `docs/README.md` 索引；实现后更新 `docs/security.md`（明文落盘、
  限额、跨源）、`docs/keymap.md`（`C` 键）、`docs/curl-import.md`、README 功能列表。
- **收尾检查**：`moon check --deny-warn`、`moon test`、`moon info && moon fmt`，检查 `.mbti` 变更。

## 七、风险与边界

| 风险 / 边界 | 应对 |
|---|---|
| 明文存储会话凭据 | 文档明确说明（同 curl / Postman）；管理器支持一键清空；一次性入口不落盘；可后续加忽略文件 / 权限收紧 |
| 无 Public Suffix List | Domain 属性仅做后缀匹配 + 拒绝裸 TLD，不承诺浏览器级跨站隔离；文档写明 |
| 重定向中途的 `Set-Cookie` | jar 接入 `http_client` 重定向循环内部，逐跳吸收与重算 |
| 显式 `Cookie` 头与 jar 冲突 | 显式头优先，不自动注入；响应仍更新 jar |
| 多条 `Set-Cookie` 被逗号误合并 | 用 `headers_all("Set-Cookie")` 逐条解析，不用 `header()` 合并值 |
| Cookie 注水 / 畸形值 | 大小 / 数量 / 头长度限额；拒绝控制字符；解析失败忽略并记 timeline warning |
| TUI / 后端双写 jar | `cmd/mpost` 持单一共享 `CookieJar`，sender 与 backend 操作同一实例，写盘串行化 |
| WebSocket 握手 Cookie | 当前 handshake 响应头只进 timeline，先列为后续项，不在 P1–P4 承诺 |
| 持久化版本兼容 | `cookies.json` 独立 `version`，不碰 `workspace.json` 的 `version_current` |

## 八、待确认的决策

| # | 事项 | 建议 | 备选 |
|---|---|---|---|
| 1 | 做到哪一档 | **方案 C（工作区持久 jar）**，按 P1–P5 分阶段 | 先 A+B 解决登录链路，再迭代 |
| 2 | TUI 是否自动持久化 | 默认写 `.mpost/cookies.json`（明文），管理器可清空 | 默认仅内存，显式保存 |
| 3 | 显式 `Cookie` 头与 jar 优先级 | 手写 `Cookie` 头时完全手工优先，不注入 jar；响应仍更新 jar | 显式头与 jar 合并（易产生歧义） |
| 4 | `mpost run` 默认行为 | 每次运行独立内存 jar，`--cookie-jar` 显式加载 / 保存 | 默认复用工作区 jar |
| 5 | 管理器键位与 HttpOnly | 键位 `C`；HttpOnly 仅标记，是否允许编辑待定 | 用其它键位；HttpOnly 只读 |

## 九、关键代码位置（现状与计划）

| 位置 | 作用 / 计划 |
|---|---|
| `collection/types.mbt`、`http_client/request.mbt` | 现有手工 `Cookie` 头 / collection header 模型 |
| `http_client/header.mbt`、`http_client/response.mbt` | `headers_named` / `headers_all` 保留多条响应头（含 `Set-Cookie`） |
| `http_client/client.mbt` `redirect_request` | 现状：跨源剥 `Cookie`；计划：每跳按 URL 重算 Cookie |
| `http_client/client.mbt` `send` / `http_client/stream.mbt` `open_stream` | 计划：接入 `RequestOptions.cookie_jar` 的逐跳吸收 / 注入 |
| `curl/parser.mbt` | 现状：`-b` 合并为头、`-c/--cookie-jar` 忽略；计划：cookie 文件互操作 |
| `openapi/to_collection.mbt` | 现状：`in: cookie` 被忽略；计划：生成 `Cookie` 请求头 |
| `workspace/layout.mbt`、`workspace/io.mbt` | 计划：`cookies.json` 路径与读写 |
| `tui/effect.mbt`、`tui/app.mbt`、`cmd/mpost/backend.mbt` | 计划：Cookie 管理器 effect / 浮层 / 共享 jar |
| `runner/runner.mbt`、`cmd/mpost/cli.mbt` | 计划：`RunOptions.cookie_jar` 与 `mpost run` 参数 |
| `cookie/`（新包） | 计划：Cookie 解析、jar、匹配、序列化 |
