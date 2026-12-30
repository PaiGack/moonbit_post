# Cookie 支持决策与收益评估

> 本文是对 [cookies.md](cookies.md) 方案稿的**决策补充**：回答「要不要支持 cookie、收益是什么、
> 先做到哪一档」，并对方案稿第八节的待确认项给出建议。实现细节仍以 `cookies.md` 为准。

## 1. 结论

**值得支持，但不要只做「手工 `Cookie` 请求头」或「发送前注入一次 Cookie」**。
推荐按 `cookies.md` 的方案 C（工作区持久 Cookie Jar）为目标，但**先落地 P1 + P2（纯逻辑包 +
`http_client` 内存 jar）**，用最小成本验证登录链与 runner 会话；确认收益后再决定要不要上 P3
持久化与 TUI 管理器。

当前边界（[cookies.md](cookies.md) 第一节）：手工写死 `Cookie` 头可以用，响应里的多条
`Set-Cookie` 也能通过 `headers_all("Set-Cookie")` 看到，但**不会自动保存、自动回传、跨重定向维持**。

## 2. 收益

| 收益 | 说明 | 依赖 |
|---|---|---|
| 打通登录 → 受保护接口 | 典型 `POST /login` 返回 `302 + Set-Cookie` → 跳 `/me`，目前第二跳不带 Cookie，登录态丢失 | P2 |
| runner 批量执行串联会话 | `mpost run` 里「先登录、再跑业务请求」目前每条请求各自独立；共享内存 jar 后回归测试才成立 | P2 + P4 |
| TUI 调试体验对齐 Postman | 不必从响应里复制 `Set-Cookie` 再手工拼头；持久化后重启仍可复用登录态 | P2 + P3 |
| 导入/导出语义不丢 | curl `-c/--cookie-jar`、`-b <文件>` 目前被静默忽略，OpenAPI `in: cookie` 参数被丢弃 | P5 |

## 3. 成本与风险

- **安全面扩大**：`cookies.json` 明文落盘会话凭据、Cookie 注水 / 头长度 / 数量上限、跨源泄漏、
  畸形 `Set-Cookie` 解析；cookie 条目与 header 的脱敏策略也需与现有 `curl/emit.mbt` 保持一致。
- **实现与测试量**：RFC 6265 子集（Domain / Path / Secure / Max-Age / Expires / host-only）、
  解析与匹配 fuzz、`send` 与 `open_stream` 两条链路的回环测试。
- **范围声明冲突**：[项目申报书.md](项目申报书.md) 第 39 行明确写了「不存 cookie」作为相对常见
  方案的边界；若扩展 cookie 能力，需要同步修订该声明，避免文档与实现不一致。

## 4. 关键实现约束

最容易做错的地方是**把 jar 接在 `cmd/mpost` 发请求前，而不是重定向循环内部**。必须落在
`http_client` 的每一跳：

1. 无显式 `Cookie` 头且带 jar → 按当前 URL 合成 `Cookie` 头（复制请求再改，不动调用方对象）；
2. 收到响应头后遍历 `headers_all("Set-Cookie")` 逐条入 jar，不能用合并后的 `header()`
   （`Expires` 含逗号会拆错）；
3. 跟随重定向时基于新 URL **重新计算**，不复制上一跳的头；
4. 显式 `Cookie` 头优先，整个请求链不自动注入，但响应仍更新 jar；跨源继续沿用现有剥离
   `Authorization` / `Cookie` 的边界（[security.md](security.md)）。

两条发送链路都要覆盖：[client.mbt](../http_client/client.mbt) 的 `send` / `redirect_request`
（runner 用）与 [stream.mbt](../http_client/stream.mbt) 的 `open_stream`（TUI / SSE 用）。

## 5. 对方案稿待确认项的建议

| # | 事项 | 建议 | 理由 |
|---|---|---|---|
| 1 | 做到哪一档 | 目标方案 C，先做 P1 + P2 | P2 已解决 302 登录链与 runner 会话，投入产出最高；P3+ 视实际使用再排 |
| 2 | TUI 是否自动持久化 | 默认仅内存，显式启用工作区 jar 才落盘 | 避免隐式写入会话凭据；与「一次性入口不落盘」一致 |
| 3 | 显式 `Cookie` 头与 jar 优先级 | 显式头优先，不注入 jar；响应仍更新 jar | 与现有「显式请求头优先于 auth 生成头」一致，语义无歧义 |
| 4 | `mpost run` 默认行为 | 每次运行独立内存 jar，`--cookie-jar` 显式读写 | CI 可复现，无隐式磁盘副作用 |
| 5 | 管理器键位与 HttpOnly | 键位 `C`；HttpOnly 仅作标记展示，允许查看与编辑 | 客户端不是浏览器，HttpOnly 无脚本隔离语义 |

## 6. 最小验证标准（P1 + P2）

本地回环服务器覆盖以下用例即可判定这一阶段达标：

- `/login` 返回 `302 + Set-Cookie` → 下一跳 `/me` 自动带上 Cookie；
- 跨源重定向不泄漏 Cookie；
- path / secure / 过期 Cookie 不发送；
- 显式 `Cookie` 头存在时不注入 jar；
- 多条 `Set-Cookie`（含 `Expires` 里的逗号）全部正确入 jar；
- `send` 与 `open_stream` 两条链路均覆盖。
