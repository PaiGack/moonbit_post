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

- 不保存请求头、请求体、认证配置与 Secret 变量值；只保存发送后的方法、URL、环境与响应
  摘要。响应头、URL 与响应体摘录按 §3.2 做脱敏/边界处理。
- 不保存完整响应大文件；正文只保留截断后的摘录（`body_truncated` 标记是否截断）。
- 第一版不改变 `mpost run` 的只读语义：`mpost run` 不写工作区历史；后续如需要，用显式
  `--record-history` 开启（工作区请求按请求 id 落盘）。
- 不做跨设备同步、历史版本合并或加密存储；历史文件是工作区内的普通本地明文 JSON 文件，
  与 `.mpost/cookies.json` 同边界。
- 不做跨进程写锁：多个 `mpost` 进程同时写同一工作区历史时按最后写入者为准（与工作区
  本身无锁的边界一致）；单进程内按请求串行落盘。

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
- 路径拼接统一走 `@path.Path::join`（`workspace/layout.mbt` 增加 `history_dir` /
  `history_path`），拼文件名前先 `check_id`；`ensure_layout` 幂等补建 `history/` 目录，
  不预建空文件。
- 删除请求或文件夹时，同步删除被删除请求对应的 `history/<request_id>.json`，不留下
  无法从界面访问的孤儿历史文件；孤儿历史由 §3.4 的预算扫描/维护入口清理。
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

`entries` 按 `timestamp_ms` 倒序（最新在前），只保留最近 50 条；相同时间戳保持写入顺序。
字段语义：

| 字段 | 类型 | 说明 |
|---|---|---|
| `timestamp_ms` | `Int64` | 记录生成时间（毫秒时间戳）：普通响应为响应完成时刻，流为流结束时刻 |
| `request_name` | `String` | 发送时的请求显示名 |
| `method` | `String` | 请求方法 |
| `url` | `String` | 发送时插值后的最终 URL（脱敏后截断保存，见 §3.2） |
| `environment` | `String?` | 发送时激活的环境名；未激活为 `null` |
| `status` | `Int32?` | HTTP/SSE 响应状态码或 WebSocket 握手状态码；未拿到响应为 `null` |
| `reason` | `String?` | 状态短语（如 `OK`、`Internal Server Error`）；无响应为 `null` |
| `elapsed_ms` | `Int32` | 本次耗时（毫秒） |
| `error` | `String?` | 失败原因；未拿到响应、响应读取失败或流中途失败有值，正常完成或用户主动停止为 `null` |
| `headers` | `Array<{name, value}>` | 响应头（裁剪并脱敏，见 §3.1/§3.2） |
| `body_preview` | `String?` | 响应体或流摘要（UTF-8 文本摘录，截断保存；二进制处理见 §3.1） |
| `body_truncated` | `Bool` | 保存的摘录是否被截断（上游响应被截断或摘录超预算都为 `true`；无正文为 `false`） |
| `stream` | `String?` | 流式类型：`"sse"` / `"ws"`；普通请求为 `null` |
| `event_count` | `Int32?` | 流的累计事件/帧数（仅流式请求，否则 `null`） |
| `ending` | `String?` | 流的结束说明（对端关闭 / 用户停止 / 失败原因）；普通请求为 `null` |

可选字段无值时写 `null`，解码时缺失与 `null` 均视为 `None`；解码接受未知字段并忽略（不写回）。
`version` 只接受 `1`；`version` 缺失/非 `1`、`request_id` 与文件名不一致、缺必需字段、
字段类型不对或 `entries` 不是数组，均按 §3.3 的损坏文件处理，不向界面返回半解析结果。

结果分类由字段派生，供界面显示徽标（`HistoryEntry::outcome()` 纯函数，不写进 JSON），
按以下优先级判定：

- `ERR`：`error != null`（未拿到响应、响应读取失败或流中途失败）；
- `FAIL`：`error == null`，且 `status` 存在且为 4xx/5xx（拿到 HTTP 错误响应）；
- `OK`：`error == null`、`status` 存在且非 4xx/5xx（含 2xx/3xx、SSE 响应与 WebSocket 101）；
- 保守兜底：`status == null` 且 `error == null` 的异常记录归 `ERR`。

徽标只表示请求结果是否出错/HTTP 错误；流是否被用户停止或对端关闭由 `ending` 显示，
用户主动停止的流（`error == null`、`status` 为 2xx/101）仍显示 `OK`，详情明确写“用户停止”。

### 2.3 历史包与依赖

新增根级纯逻辑包 `history/`（只依赖 core，与 `cookie/` 同级）：

- `history/moon.pkg`：包声明与 core 依赖；
- `history/model.mbt`：`HistoryEntry`、`HistoryFile`、结果分类、JSON 编解码与校验；
- `history/limits.mbt`：字段截断、脱敏前后的字段预算与条数/字节裁剪（含序列化后单条上限）；
- `history/format.mbt`：界面详情行与复制所需的纯文本格式化辅助（不含终端 IO）；`tui` 不再
  重复实现同一展示辅助。

依赖方向：

- `workspace` 依赖 `history`，负责 `.mpost/history/<id>.json` 的加载、追加、清理与无备份
  原子写（路径 API 放 `workspace/layout.mbt`，见 §2.1）；
- `tui` 依赖 `history`，持有内存历史缓存与历史浮层状态，不直接做磁盘 IO；
- `cmd/mpost` 依赖 `workspace` + `history` + `tui`，启动时只装配 `RecordHistory` /
  `LoadHistory` 后端（不扫描历史目录），把历史 effect 接到现有 `Backend`。

## 3. 限额与防膨胀

三层同时限制：单条截断、单请求文件裁剪、全局目录预算。只有发送完成时追加写，打开历史
只读，不因查看而增长。

### 3.1 单条记录截断

字段截断按原始 UTF-8 字节计，截断落在 UTF-8 边界：

| 项 | 上限 |
|---|---|
| `body_preview`（普通响应） | ≤ 8 KB；按 UTF-8 文本摘录截断，标 `body_truncated` |
| `body_preview`（SSE / WebSocket 流摘要） | ≤ 2 KB；只存首尾少量内容摘录，标 `body_truncated` |
| `ending`（流结束说明） | ≤ 512 B（超长截断） |
| `headers` | 总字节 ≤ 4 KB 且条数 ≤ 32；按响应头顺序保留能完整放入预算的前缀，不保留半条 |
| `error` | ≤ 2 KB |
| `url` | ≤ 4 KB（先脱敏再截断） |
| `request_name` | ≤ 1 KB |
| `method` | 沿用请求方法校验（≤ 32 字符） |

- 二进制 / 非法 UTF-8 响应不写入原始字节：`body_preview` 改为占位摘要
  `(binary response, N bytes)`（N 为响应体总大小或已读字节数），并置 `body_truncated=true`；
  流式请求同理只保留文本首尾摘要。
- 请求头、请求体、认证配置不进入历史。
- **单条序列化硬上限 64 KB**：字段预算按原始字节计，JSON 转义会放大体积；写入前先按上表
  裁剪，若序列化后仍超过 64 KB（极端控制字符/转义），继续缩短 `body_preview`（其次丢弃
  `headers` 尾部）直到满足。非流式原始字段总额约 ≤ 19 KB、流式约 ≤ 15 KB；JSON 转义后
  仍以 64 KB 硬上限截断。

### 3.2 敏感信息与脱敏

- **响应头**：`set-cookie` / `cookie` / `authorization` / `proxy-authorization` /
  `www-authenticate` / `proxy-authenticate` / `x-api-key`（大小写不敏感）的值统一替换为
  `<REDACTED>`，保留头名参与预算与展示；脱敏后再按 4 KB / 32 条裁剪。
- **URL**：保存插值后的最终 URL，但脱敏 userinfo（`user:pass@` 中的凭据替换为
  `<REDACTED>`）；query 参数名命中敏感名单（包含 `token` / `key` / `secret` /
  `password` / `signature` / `auth` / `session`，大小写不敏感）时其值替换为 `<REDACTED>`。
  原始 URL 与原始头值不写盘。
- **响应体摘录**无法可靠识别业务令牌：按普通本地明文存储处理，与 `.mpost/cookies.json`
  同边界，不导出、不联网；`.mpost/` 已在 `.gitignore`。该边界写入
  [security.md](security.md) 的磁盘侧说明。
- 请求侧的 Header / Body / Auth / Secret 变量值一律不写入历史。

### 3.3 单请求文件裁剪

`.mpost/history/<request_id>.json` 每次写入前：

1. 按 `timestamp_ms` 倒序稳定排序后按条数裁剪：只保留最近 50 条；
2. 逐字段按 §3.1/§3.2 裁剪与脱敏，并满足单条序列化 ≤ 64 KB；
3. 序列化后若超过 1 MB，从最旧记录开始继续删除，直到不超过字节预算为止（至少保留最新
   一条；若单条本身超限则按 §3.1 再截断）。

读取时：

- 文件缺失 → 空历史，不报错；
- 文件超过 2 MB、不是普通文件（含符号链接/目录）、JSON 语法错误、`version`/`request_id`
  不符、缺必需字段或字段类型错误 → 不解析，按损坏文件处理：返回空历史并给 warning，
  不影响工作区启动；下次写入以合法内容覆盖（目标不是普通文件时不覆盖，见 §3.5）；
- 外部文件条目超过 50 条或顺序不对 → 读取时按时间戳倒序排序并只保留最近 50 条，
  下次写入重写为合规大小；坏条目整体按损坏文件处理；
- 读取只读取目标文件，不扫描 `history/` 其它文件。

### 3.4 全局目录预算

- `history/` 目录最多保留 500 个合法历史文件且总大小 ≤ 32 MB；只管理文件名通过
  `check_id` 的 `<request_id>.json` 普通文件，不删除其它文件/目录/符号链接。
- 追加写入后若文件数或总大小超限，扫描目录并按“最新一条记录时间”从旧到新淘汰。目录
  扫描只读取文件名/大小/mtime 来判定超限；需要择旧时读取各文件头部 `entries[0].timestamp_ms`
  （缺失/坏文件按 mtime 兜底），读完即释放，不在内存保留全量历史。
- 预算检查只在超限时执行，不在每次追加或启动时全量扫描；读取历史只读目标文件。
- 删除请求/文件夹时同步删除对应历史文件；全局预算扫描时顺带清理不在 `requests/` 中的
  孤儿历史文件，`mpost recover` 维护入口也可显式调用同一清理函数。启动时不扫描。
- 单进程内待写队列按请求键串行（见 §4.2）；跨进程不做锁，按最后写入者为准。

最终约束：

```text
单条：字段预算见 §3.1，序列化 ≤ 64 KB
单请求：≤ 50 条且序列化 ≤ 1 MB
全局 history/：≤ 500 个文件且 ≤ 32 MB（仅合法历史文件）
```

### 3.5 写入方式

- 读现有文件（容错）→ 追加新记录（保持时间倒序）→ 按 §3.3 裁剪/脱敏 → 校验单条 ≤ 64 KB
  → 序列化 → 按 1 MB 预算再裁剪 → 同目录唯一临时文件 + `rename(replace)` 原子替换；
- 目标路径若存在但不是普通文件（目录/符号链接等），放弃覆盖并报写入错误，不跟随链接、
  不删除目录；普通但超限/损坏的旧文件才允许覆盖为合法内容；
- 历史写入**不使用** `.mpost/backups/` 备份轮转：高频追加不应额外产生 5 份备份副本，
  直接走现有 `write_text_file_atomic(..., backup=false)`；临时文件失败时清理；
- 历史写失败（权限、磁盘满等）折成状态行错误提示，不影响本次请求的发送与响应展示；
- 写 history 的 effect 属于写盘动作，沿用现有 `protect_from_cancel` 保护。

## 4. 采集与数据流

### 4.1 TUI 记录时机

在 `tui/app.mbt` 中维护每个请求「发送中」的元数据（请求键、请求 id、显示名、方法、
插值后的 URL、激活环境），并在一次发送结束时只消费一次、写入一条历史：

- 普通响应完成：`on_stream_update` 的 `StreamUpdate::Completed(outcome)` 主路径记录状态码、
  原因、耗时、响应头与响应体摘录（`on_send_done` 仅测试兼容入口，不作为主挂点）；
- 请求失败：`on_stream_end` 的 `StreamEnd::Failed(text)` 记录 `error` 文本；没有响应时
  `status` / `reason` 为 `null`；流中途失败同时保留已拿到的握手状态并写 `error` 与
  `ending`（分类按 §2.2 为 `ERR`）；
- SSE / WebSocket：在流结束（对端关闭、用户 `x` 停止、失败）时记录一条摘要：握手状态、
  耗时、事件/帧数、结束说明与最近的少量内容摘录；用户停止/对端关闭不写 `error`；
- 同一次发送只记录一条：普通响应在 `Completed` 记录并标记本次发送已处理，随后
  `StreamFinished` 的 `Closed` 不重复写；未走到 `Completed` 的失败在 `StreamEnd::Failed`
  记录；流式请求始终只在 `StreamEnd` 记录摘要。

TUI 内存中保留当前会话的历史缓存（按请求键索引），发送完成后立即追加并可被浮层查看；
仅当该请求属于工作区会话（已挂载 `backend` 且存在持久 `request_id`）时，才排入待写队列并
发出 `Effect::RecordHistory(request_id, entry)` 交给 `cmd/mpost` 后端落盘；一次性只读入口
（即使条目带 id）只更新内存缓存，不发 effect、不生成历史文件。

### 4.2 加载、队列与 effect

- 工作区会话启动时不扫描全部历史文件；第一次打开某个请求的历史浮层时，TUI 若缓存中没有
  该请求历史，发出 `Effect::LoadHistory(request_id)`，由后端读取并返回条目；坏文件/超限
  返回空列表并附 warning（状态行或浮层顶部显示），不阻塞其它操作；一次性只读入口直接读
  内存缓存，没有缓存即空列表，不发 effect。
- 扩展 `EffectOutcome` 增加历史回执结构（与 `envs` 同模式）：
  `HistoryOutcome { op : HistoryOp, request_id : String, entries : Array<HistoryEntry>, warning : String? }`，
  其中 `HistoryOp = RecordOp | LoadOp`，使 TUI 能把回执对应到具体请求队列；回执只带结果
  与 warning，不改动请求树与当前响应。
- `RecordHistory` 后端处理：读取该请求文件、追加、裁剪、脱敏、原子写回；写失败只把错误
  折成状态行提示（同一队列连续失败可合并提示，避免刷屏）。
- 历史写入不阻塞发送任务：发送完成先更新响应界面与内存历史，再异步排队落盘。
- 待写队列归 TUI 的 `AppState` 管理：按请求键维护 `Map<request_id, Array<HistoryEntry>>`
  与在途标记；同一请求同一时间最多一个 `RecordHistory` 在途，收到回执（成功或失败）后
  再发下一条，避免并发流同时结束时互相覆盖或丢记录。不同请求可并行写各自文件。
- 退出时 `run_app` 先等待在途写盘，并把各请求队列中尚未发出的条目按序排空（不新增历史，
  只处理已记录条目；写盘受 `protect_from_cancel` 保护）；写盘持续失败时提示一次后退出，
  不阻塞退出。跨进程并发不保证合并，按最后写入者为准。

### 4.3 一次性入口与 `mpost run`

- `mpost <file>` / `mpost -` 无工作区后端：历史只存在内存 `AppState` 中，按当前请求键查看，
  不落盘；
- `mpost run [file]` 默认只读、不写历史，保持 CI/脚本可重复执行；
- 后续可增加 `mpost run --record-history`：仅当定位到已有工作区且请求有 `req-` id 时，
  复用同一个 `history/<request_id>.json`；无工作区 id 的文件来源仍不落盘；写盘走与 TUI
  相同的脱敏/裁剪/原子写路径。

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
| `y` | 复制当前选中条目的详情文本（沿用现有剪贴板/OSC 52 回落） |
| `Esc` / `q` / `Ctrl+H` | 关闭历史浮层 |

## 6. 实施步骤与影响文件

1. 新增 `history/` 包（`moon.pkg` + `model.mbt` / `limits.mbt` / `format.mbt`）：数据模型、
   JSON 编解码与严格校验、脱敏/截断/条数/字节裁剪、结果分类（含单条序列化 64 KB 上限）；
2. `workspace/layout.mbt` 增加 `history_dir` / `history_path`，`ensure_layout` 幂等补建
   `history/`；新增 `workspace/history.mbt`：`load_history` / `append_history_entry` /
   `remove_history` / `cleanup_orphan_history`，接入 `history/limits.mbt` 与现有
   `write_text_file_atomic(..., backup=false)`，删除请求/文件夹时清理；
3. `tui/effect.mbt` / `tui/model.mbt`：`Effect::LoadHistory`、`Effect::RecordHistory`、
   `HistoryOutcome` 回执字段；历史条目展示辅助统一放 `history/format.mbt`；
4. `tui/app.mbt`：发送元数据、`Completed` / `StreamEnd` 采集、内存缓存、浮层开关、按请求
   待写队列、退出排空与 `LoadHistory` 首次打开加载；
5. `tui/history_view.mbt`（新增）+ `tui/overlay.mbt` / `tui/render.mbt`：历史浮层排版与绘制；
6. `tui/keys.mbt` / `tui/palette.mbt`：`OpenHistory` 动作、浮层按键、命令面板条目；
7. `cmd/mpost/backend.mbt` / `cmd/mpost/main.mbt`：历史 append/load/cleanup 后端与启动装配
   （`mpost run --record-history` 作为后续扩展点，不在第一版实现）；
8. 实现完成后按文档约束同步：把本条从 roadmap「待实现」移入「已经实现」并删除本方案文档
   （或合并入实现文档），更新 [workspace.md](workspace.md) 的目录布局与依赖说明、
   [architecture.md](architecture.md) 的包划分/依赖方向/目录布局与写路径、
   [tui.md](tui.md)、[keymap.md](keymap.md)、[security.md](security.md) 的上限表/明文与
   脱敏边界/无备份原子写例外，以及 [README.md](README.md)。
