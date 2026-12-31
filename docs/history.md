# 请求历史记录（History）方案

> 状态：**待实现，已有方案**（见 [roadmap.md](roadmap.md)）。当前实现只保留每条请求最近
> 一次 Response，新一次发送会覆盖旧结果；本文描述请求历史记录、按请求持久化与 TUI 历史
> 查看的待实现设计。

## 1. 目标与边界

目标：

- 保留每条请求的历次发送结果，包括成功、HTTP 错误与请求失败（连接失败、超时、变量未定义、
  流中断等）；后续再次成功时仍能回看之前失败的原因。
- 工作区会话把历史持久化到 `.mpost/`，重启后仍可查看；一次性只读入口只在进程内保留。
- TUI 提供历史浮层：按时间倒序查看当前请求的历次结果，选中条目查看完整错误文本、
  状态、耗时、响应头与响应体摘录。
- 历史大小有明确上限，长期使用不会无限膨胀；历史文件损坏或超限不影响工作区启动与请求发送。

非目标：

- 不保存完整请求头、请求体、认证配置与 Secret（避免把凭据重复写盘）；只保存发送后的方法、
  URL、环境与响应摘要。
- 不保存完整响应大文件；正文只保留截断后的摘录（`body_truncated` 标记是否截断）。
- 第一版不改变 `mpost run` 的只读语义：`mpost run` 不写工作区历史；后续如需要，用显式
  `--record-history` 开启（工作区请求按请求 id 落盘）。
- 不做跨设备同步、历史版本合并或加密存储；历史文件是工作区内的普通本地 JSON 文件。

## 2. 存储设计

### 2.1 粒度：一个请求一个历史文件

```text
<ws>/.mpost/
  requests/<request_id>.json        现有：请求定义
  history/<request_id>.json         新增：该请求的发送历史
```

- 每个工作区请求对应一个历史文件；文件名就是 `request_id`（与 `requests/<id>.json` 相同，
  复用 `check_id` 校验，防止路径穿越）。
- 不采用「所有请求共用一个 `history.json`」：避免每次发送重写全部历史、单文件损坏丢全部、
  多请求并发写互相覆盖。
- 不采用「每次发送一个文件」：避免文件数爆炸、每次打开历史都要扫描排序与大量小文件开销；
  单请求按条数 + 字节预算裁剪后重写一份小文件成本可控。
- 请求重命名不改变 `request_id`，历史天然跟随请求；导入源重导保留请求 id 时历史也保留。
- 删除请求或文件夹时，同步删除被删除请求对应的 `history/<request_id>.json`，不留下
  无法从界面访问的孤儿历史文件。
- 一次性只读入口 `mpost <file>` / `mpost -` 没有工作区请求 id，历史只保存在内存中，
  不写盘；`mpost run <file>` 同样不写盘。

### 2.2 文件格式

```json
{
  "version": 1,
  "request_id": "req-3f2a9c1b7d40a1b2",
  "entries": [
    {
      "timestamp_ms": 1766000000000,
      "request_name": "login",
      "method": "POST",
      "url": "http://127.0.0.1:8080/auth/login",
      "environment": "dev",
      "status": 500,
      "reason": "Internal Server Error",
      "elapsed_ms": 120,
      "error": null,
      "headers": [
        { "name": "content-type", "value": "application/json" }
      ],
      "body_preview": "{\"message\":\"upstream unavailable\"}",
      "body_truncated": false,
      "stream": "sse",
      "event_count": 12,
      "ending": null
    }
  ]
}
```

`entries` 按时间倒序（最新在前），只保留最近若干条。字段语义：

| 字段 | 类型 | 说明 |
|---|---|---|
| `timestamp_ms` | `Int64` | 发送完成时间（毫秒时间戳） |
| `request_name` | `String` | 发送时的请求显示名 |
| `method` | `String` | 请求方法 |
| `url` | `String` | 发送时插值后的最终 URL（截断保存） |
| `environment` | `String?` | 发送时激活的环境名；未激活为 `null` |
| `status` | `Int32?` | HTTP/SSE/WS 握手状态码；请求未拿到响应为 `null` |
| `reason` | `String` | 状态短语（如 `OK`、`Internal Server Error`） |
| `elapsed_ms` | `Int32` | 本次耗时（毫秒） |
| `error` | `String?` | 请求失败原因；正常拿到响应为 `null` |
| `headers` | `Array<{name, value}>` | 响应头（裁剪） |
| `body_preview` | `String?` | 响应体或流摘要（UTF-8 文本摘录，截断保存） |
| `body_truncated` | `Bool` | 响应体摘录是否被截断 |
| `stream` | `String?` | 流式类型：`"sse"` / `"ws"`；普通请求省略 |
| `event_count` | `Int32?` | 流的累计事件/帧数（仅流式请求） |
| `ending` | `String?` | 流的结束说明（对端关闭 / 用户停止 / 失败原因） |

结果分类由字段派生，供界面显示徽标：

- `OK`：`error == null` 且状态码不是 4xx/5xx；
- `FAIL`：拿到响应但状态码为 4xx/5xx；
- `ERR`：`error != null`（没有拿到响应或流中途失败）。

`history` 包提供 `HistoryEntry::outcome()` 之类的纯函数完成分类，不把派生字段写进 JSON。

### 2.3 历史包与依赖

新增根级纯逻辑包 `history/`（只依赖 core，与 `cookie/` 同级）：

- `history/model.mbt`：`HistoryEntry`、`HistoryFile`、结果分类、JSON 编解码；
- `history/limits.mbt`：字段截断与条数/字节裁剪；
- `history/format.mbt`：界面详情行所需的纯文本格式化辅助（不含终端 IO）。

依赖方向：

- `workspace` 依赖 `history`，负责 `.mpost/history/<id>.json` 的加载、追加与原子写；
- `tui` 依赖 `history`，持有内存历史缓存与历史浮层状态，不直接做磁盘 IO；
- `cmd/mpost` 依赖 `workspace` + `history` + `tui`，启动时加载并把 `RecordHistory` /
  `LoadHistory` effect 接到后端。

## 3. 限额与防膨胀

三层同时限制：单条截断、单请求文件裁剪、全局目录预算。只有发送完成时追加写，打开历史
只读，不因查看而增长。

### 3.1 单条记录截断

| 项 | 上限 |
|---|---|
| `body_preview` | 8 KB（按 UTF-8 字节边界截断，标 `body_truncated`） |
| `headers` | 总字节 ≤ 4 KB 且条数 ≤ 32 |
| `error` | ≤ 2 KB |
| `url` | ≤ 4 KB |
| `request_name` | ≤ 1 KB |
| `method` | 沿用请求方法校验（≤ 32 字符） |
| 流摘要（`body_preview` / `ending`） | ≤ 2 KB，只存首尾摘要 |

请求头、请求体、认证配置不进入历史。单条序列化体量因此被限制在约 16 KB 以内。

### 3.2 单请求文件裁剪

`.mpost/history/<request_id>.json` 每次写入前：

1. 按条数裁剪：只保留最近 50 条；
2. 序列化后若超过 1 MB，从最旧记录开始继续删除，直到不超过字节预算为止（覆盖 JSON 转义、
   异常字段膨胀等只看条数无法约束的情况）。

读取时：

- 文件缺失 → 空历史，不报错；
- 文件超过 2 MB 或不是普通文件 → 不解析，忽略并给 warning，下次写入以新内容覆盖；
- JSON 损坏 → 当作空历史并给 warning，不影响工作区启动，下次写入覆盖为合法文件；
- 外部文件条目超过 50 条 → 读取时只保留最近 50 条，下次写入重写为合规大小。

### 3.3 全局目录预算

- `history/` 目录最多保留 500 个文件且总大小 ≤ 32 MB；
- 追加写入后发现目录超限时，按各文件最新一条记录时间排序，淘汰最旧的文件；
- 删除请求/文件夹时同步删除对应历史文件；工作区维护时清理不在 `requests/` 中的孤儿
  历史文件。

最终约束：

```text
单条 ≤ ~16 KB
单请求 ≤ 50 条且序列化 ≤ 1 MB
全局 history/ ≤ 500 个文件且 ≤ 32 MB
```

### 3.4 写入方式

- 读现有文件（容错）→ 追加新记录 → 按条数裁剪 → 序列化 → 按字节预算裁剪 → 临时文件 +
  `rename` 原子替换；
- 历史写入**不使用** `.mpost/backups/` 备份轮转：高频追加不应额外产生 5 份备份副本，
  直接走无备份的原子写；临时文件失败时清理；
- 历史写失败（权限、磁盘满等）折成状态行错误提示，不影响本次请求的发送与响应展示；
- 写 history 的 effect 属于写盘动作，沿用现有 `protect_from_cancel` 保护。

## 4. 采集与数据流

### 4.1 TUI 记录时机

在 `tui/app.mbt` 中维护每个请求「发送中」的元数据（请求键、请求 id、显示名、方法、
插值后的 URL、激活环境），并在一次发送结束时只消费一次、写入一条历史：

- 普通响应完成：`StreamUpdate::Completed` / `on_send_done` 记录状态码、耗时、响应头与
  响应体摘录；
- 请求失败：`StreamEnd::Failed` / `Failed(text)` 记录 `error` 文本；没有响应时状态码为空；
- SSE / WS：在流结束（对端关闭、用户 `x` 停止、失败）时记录一条摘要：握手状态、耗时、
  事件/帧数、结束说明与最近的少量内容摘录；
- 同一次发送只记录一条，避免普通响应同时经过 `Completed` 与 `StreamFinished` 时重复写入。

TUI 内存中保留当前会话的历史缓存（按请求键索引），发送完成后立即追加并可被浮层查看；
同时发出 `Effect::RecordHistory(request_id, entry)` 交给 `cmd/mpost` 后端落盘。

### 4.2 加载与 effect

- 工作区会话启动时不扫描全部历史文件；第一次打开某个请求的历史浮层时，TUI 若缓存中没有
  该请求历史，发出 `Effect::LoadHistory(request_id)`，由后端读取并返回条目；
- 后端处理 `RecordHistory`：读取该请求文件、追加、裁剪、原子写回；结果回执只带成功/失败
  信息，不改动请求树与当前响应；
- 历史写入不阻塞发送任务：发送完成先更新响应界面与内存历史，再异步排队落盘；
- 待写队列按请求键串行处理，避免并发流同时结束时互相覆盖或丢记录；
- 历史读取失败（坏文件/超限）时返回空列表并附 warning，浮层显示空状态，不阻塞其它操作。

### 4.3 一次性入口与 `mpost run`

- `mpost <file>` / `mpost -` 无工作区后端：历史只存在内存 `AppState` 中，按当前请求键查看，
  不落盘；
- `mpost run [file]` 默认只读、不写历史，保持 CI/脚本可重复执行；
- 后续可增加 `mpost run --record-history`：对工作区请求（有 `req-` id）复用同一个
  `history/<request_id>.json`；对无工作区 id 的文件来源仍不落盘。

## 5. TUI 交互设计

### 5.1 入口

- 浏览态新增 `Ctrl+H` 打开当前请求的历史浮层（编辑态中的 `Ctrl+H` 仍是跳转 Headers 标签，
  不冲突）；
- 命令面板增加 `Request History` 条目；
- Help 浮层与 [keymap.md](keymap.md) 同步补充键位说明（实现后更新）。

浮层只展示当前选中的请求；没有历史时显示 `(no history for this request)`，不生成空文件。

### 5.2 浮层内容

沿用居中浮层的响应式钳位与模态拦截：

- 左侧/上侧列表（按时间倒序）：
  - 本地时间或相对时间、结果徽标 `OK` / `FAIL` / `ERR`、状态码、耗时、`error` 或正文首行摘要；
  - 最新一次在顶部；之前失败的记录在后续成功后仍保留并可选中；
- 右侧/下侧详情：
  - 请求行（方法 + URL）、环境、时间、结果、状态码 + 原因、耗时；
  - 完整 `error`（失败原因）、流结束说明；
  - 响应头列表与响应体摘录（超长可滚动，标明 `(truncated)`）；
  - 所有展示文本在渲染前清洗 C0/C1/DEL 控制字符，防止响应内容注入终端转义。
- 窄终端下退化为单栏：先选条目，再按 `Tab` / `Enter` 查看详情或滚动详情；
- 历史详情是**已存结果查看**：第一版不回填到 Response 面板、不重新发送；重试/重发仍走现有
  `Ctrl+R` / `Enter`。

### 5.3 浮层按键

| 键 | 动作 |
|---|---|
| `↑↓` / `j` `k` | 在历史条目间移动选择 |
| `PgUp` / `PgDn` | 滚动详情内容 |
| `Tab` | 窄屏下切换列表/详情焦点（宽屏可省略） |
| `y`（可选） | 复制当前条目详情文本 |
| `Esc` / `q` / `Ctrl+H` | 关闭历史浮层 |

## 6. 实施步骤与影响文件

1. 新增 `history/` 包：数据模型、JSON 编解码、截断与裁剪、结果分类；
2. `workspace/history.mbt`：`history_path` / `load_history` / `append_history_entry` /
   `remove_history`，接入 `limits.mbt` 与原子写（无备份），删除请求/文件夹时清理；
3. `tui/model.mbt` / `tui/effect.mbt`：历史条目展示辅助、`Effect::LoadHistory`、
   `Effect::RecordHistory` 与回执字段；
4. `tui/app.mbt`：发送元数据、成功/失败/SSE/WS 采集、内存缓存、浮层开关与待写队列；
5. `tui/history_view.mbt`（新增）+ `tui/overlay.mbt` / `tui/render.mbt`：历史浮层排版与绘制；
6. `tui/keys.mbt` / `tui/palette.mbt`：`OpenHistory` 动作、浮层按键、命令面板条目；
7. `cmd/mpost/backend.mbt` / `cmd/mpost/main.mbt`：历史 append/load 后端与启动装配；
8. 实现完成后按文档约束同步：把本条从 roadmap「待实现」移入「已经实现」并删除本方案文档
   （或合并入实现文档），更新 [workspace.md](workspace.md) 的目录布局、[tui.md](tui.md)、
   [keymap.md](keymap.md)、[security.md](security.md) 的上限表与 [README.md](README.md)。
