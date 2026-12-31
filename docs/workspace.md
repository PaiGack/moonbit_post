# 工作区（Workspace）设计

> 本文描述 `.mpost/` 工作区的完整设计：目录布局、数据模型、
> 导入与对账、显式节点树、TUI/后端交互、限额、容错与恢复。
> 概览见 [architecture.md](architecture.md) 第 5 节；变量与环境见 [env.md](env.md)；
> 安全上限见 [security.md](security.md)。

## 1. 定位与边界

工作区是本地唯一持久化入口：`<ws>/.mpost/` 目录保存请求、导入源缓存、环境变量与
设置，`workspace` 包负责这些文件的布局与读写，不识别文档格式。

- `workspace` 只依赖 `collection` / `cookie` / `history`；JSON / YAML / OpenAPI / curl 的解析由入口层
  （`cmd/mpost`）注入 `ImportParser`。
- `tui` 不直接做磁盘 IO：编辑动作编码成 `Effect`，由 `cmd/mpost` 的 `Backend` 落盘并把
  新的 `Collection` 带回界面。
- 不提供多用户、锁、云同步与历史版本；目录内文件都是普通 JSON，可手工查看与 diff。
- 单文件入口（`mpost <file>` / `mpost -`）只读打开文档，不创建、不写入工作区。

## 2. 目录布局与定位

`<ws>` 指含 `.mpost/` 的那一层目录（`find_root` 的返回值）。

```text
<ws>/.mpost/workspace.json         name, variables, sources, tree,
                                   active_env, settings, 未知字段 extra
<ws>/.mpost/requests/<id>.json     一条请求一个文件
<ws>/.mpost/imports/<hash>.json    导入源原文快照 + 规范化 collection
<ws>/.mpost/env/<name>.json        环境文件
<ws>/.mpost/backups/<name>.<n>     覆盖前轮转备份（最多保留 5 份）
<ws>/.mpost/cookies.json           工作区 Cookie Jar（首次有 Cookie 时创建）
<ws>/.mpost/history/<id>.json      单请求发送历史（首次写入时创建）
```

路径拼接统一走 `@path.Path::join`（`workspace/layout.mbt`），不手拼分隔符。

### 2.1 定位规则

1. `$MPOST_WORKSPACE` 有值 → 直接使用（trim 后为空视为未设置；相对路径取绝对）。
2. 否则从当前目录逐级向上找 `.mpost/` 目录（同 git 语义，先相对路径归一化/绝对化，
   最多走 1024 层，命中第一个返回其父目录作为 `<ws>`）。
3. 无参启动 `mpost` 一路到根都没找到 → 在当前目录就地新建空工作区（`ensure_workspace`
   建出 `.mpost/` 与子目录）。
4. `mpost run` 无参只接受**已存在**的工作区，找不到报错退 `2`，不新建 `.mpost/`；
   只读打开，不跑启动对账、不写盘。
5. `mpost recover --from-backup | --salvage | --reset | --cleanup-history` 提供损坏恢复与历史维护入口。
6. 当前目录不可用时返回一句话错误，退出码 `2`。

### 2.2 目录结构与读写入口

| 文件 | 读写 API（`workspace` 包） | 说明 |
|---|---|---|
| `.mpost/workspace.json` | `load_workspace` / `save_workspace` / `ensure_workspace` | 未知字段进 `extra` 原样保留 |
| `.mpost/requests/<id>.json` | `save_request` / `load_request` / `list_request_ids` / `remove_request` | 文件名即权威 id；`request_path` 先 `check_id` |
| `.mpost/imports/<hash>.json` | `save_snapshot` / `load_snapshot` | `hash` 同样过 `check_id`；坏快照当没有 |
| `.mpost/env/<name>.json` | `load_env` / `load_env_opt` / `save_env` / `list_env_names` / `remove_env` | 文件名即权威环境名；非法名一律拒绝 |
| `.mpost/backups/` | `list_backups` / `latest_workspace_backup` / `load_backup_workspace` | 轮转备份与恢复依据 |
| `.mpost/history/<id>.json` | `load_history` / `append_history_entry` / `remove_history` / `cleanup_orphan_history` | 文件名即请求 id（`check_id`）；读取容错，写入 `backup=false` 原子替换 |

`ensure_layout` 幂等创建 `.mpost/`、`requests/`、`imports/`、`env/`、`backups/`、`history/` 六个目录。
`ensure_workspace` 有 `workspace.json` 就直接读，否则创建空 `Workspace` 并写盘。

## 3. 数据模型

### 3.1 `workspace.json`

```json
{
  "name": "my workspace",
  "variables": [{ "key": "baseUrl", "value": "http://localhost:8080" }],
  "sources": [
    {
      "source": "api/postman_collection.json",
      "hash": "…sha256…",
      "imported_at": 1766000000000,
      "bindings": [{ "key": "id:item-1", "node_id": "req-…" }],
      "removed": ["id:item-2"]
    }
  ],
  "tree": [
    {
      "kind": "folder",
      "id": "dir-…",
      "name": "auth",
      "children": [{ "kind": "request", "request_id": "req-…" }]
    }
  ],
  "active_env": "dev",
  "settings": { "timeout_ms": 30000 }
}
```

`Workspace` 字段（`workspace/workspace.mbt`）：

| 字段 | 类型 | 语义 |
|---|---|---|
| `name` | `String` | 空串算匿名工作区；树标题空时回退 `<ws>` 目录名；UTF-8 ≤ 1024 字节 |
| `variables` | `Array<Variable>` | 工作区级变量，与 `collection.Variable` 同构 |
| `sources` | `Array<SourceRef>` | 导入源引用与绑定，顺序即导入顺序；最多 1000 条 |
| `tree` | `Array<WorkspaceNode>` | **工作区权威树**，`children`/数组顺序即显示顺序；深度 ≤ 64、节点数 ≤ 20000 |
| `active_env` | `String?` | 激活环境名；读到非法名字当作没有环境；缺省不写 |
| `settings` | `WorkspaceSettings` | 请求默认限制，全字段可选；空对象不写 |
| `extra` | `Map<String, Json>` | 顶层未知字段，写回时按键名排序补回，不覆盖已知字段 |

`workspace.json` 写出固定字段顺序，2 空格缩进 + 末尾换行，便于 diff。解码严格校验
已知字段类型：类型不对、缺 `tree`、坏变量项、重复节点 id、非法文件夹 id 都报
`InvalidJson` / `InvalidId`，不静默默认化；未知字段进 `extra`。

### 3.2 工作区节点树（`WorkspaceNode`）

- 文件夹节点：`{ "kind": "folder", "id": "dir-<16 位十六进制>", "name": "…",
  "children": [...] }`。`id` 为稳定文件夹 id，`name` 是不透明字符串（可含 `/`、`\`、
  `#2`），按原样保存。
- 请求节点：`{ "kind": "request", "request_id": "req-…" }`。请求名/内容以
  `requests/<id>.json` 为准，树节点只引用请求 id。
- 节点可带未知字段进 `extra` 原样写回；同树内节点 id 唯一且互不复用。
- 树操作（`workspace/tree_ops.mbt`）：`create_folder(parent_id, name)`、
  `rename_folder(id, name)`、`move_node(id, new_parent_id)`（含环检测：不能移入自身或
  后代）、`remove_node(id)`（删除子树并返回被删请求 id）、`insert_request(id, parent_id)`；
  `validate_tree` 校验深度 / 节点数 / id 唯一性。
- 删除节点时，所有落在伪子树内的源绑定被摘除并记入 `SourceRef.removed` tombstone，
  重导不会复活用户删除的请求/文件夹。

### 3.3 `SourceRef` 与源绑定

- `source`：源路径（工作区内保存相对路径，工作区外保存绝对路径；导入时规范化）。
- `hash`：原文 byte 的 sha256，原文是否变化的判据。
- `imported_at`：导入时间（毫秒时间戳）。
- `bindings`：`Array<{key, node_id}>`，把来源项稳定键映射到工作区树节点 id（文件夹
  对应 `dir-` id，请求对应请求 id）。
- `removed`：用户删除项的 tombstone 键列表（`Array<String>`）。
- `extra`：`SourceRef` 级未知字段。

### 3.4 `requests/<id>.json`（`NativeRequest`）

```json
{
  "id": "req-3f2a9c1b7d40a1b2",
  "name": "login",
  "request": { "method": "POST", "url": { "raw": "{{baseUrl}}/login" } },
  "assertions": ["status == 200"],
  "source": "api/postman_collection.json",
  "source_key": "id:item-1"
}
```

- `request` 是 `collection.Request` 的 JSON 形态；缺失或非法则整条请求文件解析失败。
- `assertions` 是 `collection.parse_script` 认的原始脚本行（为空不输出）；语法见
  [assertions.md](assertions.md)。
- `source` / `source_key` 只归导入请求所有；原生新建为 `None`。`source_key` 是来源项的
  稳定键，用于重导时找回同一请求节点。
- 请求层级由 `workspace.json.tree` 决定，请求文件不保存 `folder`。
- 顶层未知字段进 `extra` 原样写回；已知字段严格校验类型（名字 ≤ 1024 字节）。
- `load_request` 以文件名为权威 id（覆盖文件内 `id`）；`list_request_ids` 只返回合法 id
  的 `.json`，目录不存在返回空数组；`remove_request` 幂等。

### 3.5 `imports/<hash>.json`（`ImportSnapshot`）

```json
{
  "source": "api/postman_collection.json",
  "hash": "…sha256…",
  "imported_at": 1766000000000,
  "text": "原始文档全文",
  "collection": { "…规范化 Collection JSON…" }
}
```

- `ImportSnapshot::new` 现算原文 sha256，`collection` 存 `Collection::to_json()` 的规范化
  结果（可读、可 diff，与解析往返一致）。
- 缺 `hash` 或缺 `text` 视为坏快照；`snapshot_opt` 把不存在/坏 json/结构不对统一当没有
  （触发重导）；`snapshot_variables` 读取其中的 `collection.variable` 供变量作用域使用，
  读不到给空数组，不拖垮工作区。
- 快照文件读取前检查普通文件与 ≤ 64 MB。

### 3.6 `env/<name>.json`（`EnvFile`）

```json
{ "name": "dev", "values": [{ "key": "baseUrl", "value": "http://localhost:3000" }] }
```

- 文件名即权威环境名；`load_env` 严格解码：根必须是对象、`values` 必须是数组、每项必须
  能解成变量（否则 `InvalidJson`，不静默丢弃/写回空变量）；payload 里的非空 `name`
  优先，否则用文件名；变量逐项走 `collection.variable_from_json`（保留 `type_` /
  `disabled` / `extra`），顶层未知字段进 `extra`。读取前检查普通文件与 ≤ 4 MB。
- 作用域优先级：**激活环境 > workspace 变量 > 导入源 collection 变量 > 内置动态变量**。
- 写回按 key 基线与磁盘合并：编辑器删除行才删除，磁盘新增/未展示的变量保留，元数据保留。
- 激活环境文件被删或损坏时回退空环境变量（`load_env_opt`），工作区仍可用。

### 3.7 `settings` 段

`WorkspaceSettings` 字段均为可选：`timeout_ms` / `connect_timeout_ms` /
`max_body_bytes`（必须为正整数，小数、NaN、Inf、越界或其它类型按缺省处理）；
`verify_tls` / `follow_redirects`（只认布尔值，其它类型按缺省）。未知字段进 `extra`。
工作区文件解码时已知字段类型/取值非法直接报 `InvalidJson`；`from_json` 宽容入口保留给
单请求设置与兼容调用。限制优先级：**单请求 `x-mpost-settings` > CLI flag > 环境变量 >
workspace `settings` > 默认值**；非法 CLI/环境变量报错退 `2`。workspace `settings` 在
workspace TUI 与 `mpost run [file]`（能定位到已有工作区时只读应用）生效；单文件 TUI
入口不挂工作区，不应用该层。

### 3.8 `history/<request_id>.json`（请求历史）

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
      "headers": [{ "name": "content-type", "value": "application/json" }],
      "body_preview": "{\"message\":\"upstream unavailable\"}",
      "body_truncated": false,
      "stream": null,
      "event_count": null,
      "ending": null
    }
  ]
}
```

- 纯逻辑模型与编解码在 `history/` 包（`model.mbt` / `limits.mbt` / `format.mbt`）；文件 IO 在
  `workspace/history.mbt`。`entries` 按 `timestamp_ms` 倒序（最新在前），同时间戳写入时
  后写入在前，读取外部文件时同时间戳保持文件原有顺序；只保留最近 50 条。
- `version` 只接受 1；`request_id` 必须与文件名一致；缺必需字段/类型不对/`entries` 非数组/
  超过 2 MB / 非普通文件/JSON 语法错误都按损坏文件处理：读取返回空历史 + warning，
  不影响工作区启动；下次写入（目标为普通文件时）以合法内容覆盖。
- 结果分类由字段派生：`error != null` → `ERR`；否则 `status` 为 4xx/5xx → `FAIL`；其余有
  响应状态 → `OK`；`status == null && error == null` 保守归 `ERR`。
- 字段预算：普通响应正文 ≤8 KB、流摘要 ≤2 KB（首尾入站内容摘录）、响应头 ≤32 条且 ≤4 KB、
  `error` ≤2 KB、`url` ≤4 KB（先脱敏）、`ending` / `reason` ≤512 B、请求名/环境 ≤1 KB；
  单条 JSON 序列化 ≤64 KB；单请求文件序列化 ≤1 MB（至少保留最新一条）。
- 脱敏：敏感响应头（`set-cookie` / `cookie` / `authorization` / `proxy-authorization` /
  `www-authenticate` / `proxy-authenticate` / `x-api-key`）的值写 `<REDACTED>`；URL 先去
  userinfo、敏感 query 参数名（`token`/`key`/`secret`/`password`/`signature`/`auth`/`session`）
  与 Secret 插值结果并截断；auth 注入的 query 参数值无论参数名一律 `<REDACTED>`；失败文本
  同样遮蔽 Secret 变量值与其中 URL 的敏感部分。请求头/请求体/认证配置不写入历史，
  响应体摘录按普通明文本地文件边界保存（详见 [security.md](security.md)）。
- 写前校验目标路径：不存在可写；存在且为普通文件（不跟随符号链接）才原子覆盖，目录/
  符号链接/其它类型放弃覆盖并报写入错误。写入不使用 `.mpost/backups/` 轮转，直接走
  `write_text_file_atomic(..., backup=false)`；写完成后做一次轻量目录元数据扫描，清理孤儿
  历史并按全局预算淘汰最旧文件（≤500 个合法历史文件且总大小 ≤32 MB；按各文件最新一条
  记录时间排序，坏文件/缺失按 mtime 兜底）。
- 删除请求或文件夹时同步删除对应 `<request_id>.json`；`mpost recover --cleanup-history`
  只清理历史目录（孤儿与全局预算），不改动 `workspace.json`。

## 4. 标识、校验与命名

| 对象 | 规则 | 校验入口 |
|---|---|---|
| 请求 id | `[A-Za-z0-9_-]{1,64}`，`req-` + 16 位十六进制随机生成；内容无关、改内容 id 不变 | `is_valid_id` / `check_id`（拼路径前必过） |
| 文件夹节点 id | 同字符集，`dir-` + 16 位十六进制随机生成 | `is_valid_id` / `is_dir_id` / `check_id` |
| 导入快照 hash | 同上字符集（sha256 十六进制 64 位） | `check_id(snap.hash)` |
| 环境名 | 小写 `[a-z0-9_-]{1,64}`，比请求 id 更严，避免大小写不敏感文件系统冲突 | `is_valid_env_name` / `check_env_name` |
| 请求 / 文件夹名 | 不透明字符串（UTF-8 ≤ 1024 字节），原样保存；**不参与文件路径** | 解析/保存时检查字节长度 |
| `source_key` | `id:<文档 id>` 或 `path:<段>@<序号>/…`，同一源内唯一，≤ 512 字节 | `check_source_key_limit` |

请求文件与环境文件都按 id / 环境名落地，名字永远不拼文件路径，因此名字里出现 `/`、`\`、
`..` 不会造成路径穿越。显示路径只用于展示/过滤，不作为 TUI 查找键（见 6.4）。

## 5. 导入、快照、重导与对账

### 5.1 `source_key` 生成

- 文档自带 id 优先：`id:<Item.id>`。Postman 取 item `id`；OpenAPI 取 `operationId`，
  没有 `operationId` 时入口层写成 `METHOD <path>` 作为稳定操作标识；curl 无 id。
- 无 id 回退路径键：`path:<段>@<同层序号>/...`，段按 `%`/`/`/`#`/`@` 等转义，序号从 1
  起，按原文档同层顺序；重复键追加 `@2`、`@3`；超过 512 字节时用 sha256 短键
  （`idh:` / `ph:`）保证稳定且不用于文件名。

### 5.2 首次导入与重导合并（`import_source`）

一次导入落三样东西：`imports/<hash>.json` 快照、`requests/<id>.json` 请求、`workspace.json`
里 `sources[]` 绑定与树节点。

1. `ensure_workspace(root)` 读/建工作区；规范化源路径（工作区内→相对，工作区外→绝对）；
   计算 `hash = sha256(text)`。
2. **幂等短路**：已有同 `source` 且同 `hash` 且快照可用 → 不写盘，返回当前 `Workspace`。
3. 写快照 `save_snapshot`。
4. 预计算整份 collection 的 `(index_path, source_key)`，按原层级遍历：
   - 键在 `removed` tombstone 中 → 跳过整棵子树，不复活。
   - 文件夹：已有绑定且节点仍是文件夹 → 复用（保留节点 id、用户移动后的位置与改名）；
     否则新建 `dir-` 节点追加到父节点/顶层，记录绑定。
   - 请求：已有绑定且节点仍是请求 → 保留请求 id 与树位置，刷新源字段
     （name / request / assertions），保留请求级 `extra`（如 `x-mpost-settings`）与
     `NativeRequest.extra`；否则生成新 `req-` id 并挂到父文件夹/顶层。
5. 源里消失的旧绑定：解除绑定；导入请求清空 `source`/`source_key` 转为本地请求，文件夹
   保留为本地节点，不删除请求文件、不删除空文件夹。
6. 写回 `sources[]` 新绑定与 hash（保留 `removed` 与 `extra`）后保存 `workspace.json`。
7. 重导不再批量删除旧请求文件：存活请求保留原 id 文件；用户删除仍由删除动作处理。

### 5.3 启动对账（`sync_sources`）

启动 `open_workspace_at` 时先跑一遍对账，对每个 `ws.sources` 条目：

| 磁盘状态 | 行为 | `SyncReport` 分类 | 是否出声 |
|---|---|---|---|
| 源路径指向工作区外（外部源） | 跳过自动读取，仅显式导入时读取 | `external` | 否 |
| 原文 hash 未变且快照可用 | 跳过解析，直接信快照/既有请求 | `cached` | 否 |
| 原文 hash 变了，或快照坏了/丢了 | 调 `ImportParser` 重新解析 → `import_source` 按 key 合并 | `reimported` | 否 |
| 源文件不存在 | 保留快照与既有请求继续用；快照也不可用记失败 | `missing`（+ 可能 `failed`） | stderr warning |
| 源非普通文件 / 超 32 MB / 解析失败 | 保留旧缓存，不覆盖 | `failed` | stderr warning |

- `ImportParser = (String) -> Result<Collection, String>` 由 `cmd/mpost` 注入。
- 单个源出问题不影响其它源；`WorkspaceError` 只在 `workspace.json` 本身读写失败时抛。
- 源路径解释：相对路径相对 `<ws>`，绝对路径原样（`resolve_source_path`）；自动对账只读
  工作区内普通文件，读取前检查文件类型与 32 MB 上限。
- 用户主动导入（TUI `o` 选择器 / 文件名）读取前有 32 MB 体积上限
  （`cmd/mpost/import.mbt::read_import_file`）；`mpost run` 无参只读打开、不对账写盘。

## 6. 工作区树重建与层级关系

`tui`/`runner` 消费 `collection.Collection`。`cmd/mpost/workspace.mbt::collection_of_workspace`
从 `workspace.json` 的 `tree` 直接重建 Collection：

```text
workspace.json(tree) + requests/*.json
        │
        ▼
collection_of_workspace(root, ws)
        │
        ├─ 按 tree 顺序递归：
        │    ├─ 请求节点：load_request(request_id) → Item(id=请求 id, marker)
        │    │    坏请求文件跳过并 stderr warning，其余照常
        │    └─ 文件夹节点：Item::new_folder(name).with_id(dir-id, marker)
        │         即使没有存活请求也保留空文件夹
        └─ Collection（items + variables + env_variables + raw = ws.to_json()）
```

### 6.1 重建规则

1. 只加载 `tree` 引用的请求文件；坏请求跳过并打印一行 warning，不因一条坏文件打不开
   工作区（`warning: skipped requests/<id>.json: …`）。
2. 树顺序就是 `workspace.json.tree` 的写入顺序，不再按名字合并同名文件夹；不同来源
   的同名文件夹是独立节点、各有稳定 id。
3. 节点标记：工作区树里的请求和文件夹都带 `extra["x-mpost-native"] = true`
   （`collection.native_item_marker`）；一次性文件入口没有该标记。
4. 标题与变量：`Collection.info_name` = `ws.name`（空则 `<ws>` basename）；
   `variables` 先 `ws.variables`（同名认第一个），再按 `sources` 顺序收集快照变量；
   `Collection.raw = ws.to_json()`；`active_env` 存在且环境文件可读时挂到
   `env_variables`，插值优先级更高。
5. 请求身份：请求叶子 `Item.id` = `NativeRequest.id`；文件夹 `Item.id` = 文件夹节点
   `dir-…` id；文件夹名字路径只供展示，不参与 id。

### 6.2 空文件夹与删除语义

- 空文件夹是一等节点，通过 `tree` 持久化；导入源的空文件夹在导入时建节点，源里删光
  请求不会删除已建文件夹节点。
- 删除请求（`Effect::DeleteRequest` / `Workspace::remove_node`）：先从树摘叶子并写
  `workspace.json`（同时把源键记 tombstone），再删 `requests/<id>.json` 与
  `history/<id>.json`。
- 删除文件夹（`Effect::DeleteFolder`）：删除整个子树（连同其中请求文件与对应历史文件），
  子树内源键进入 tombstone；没有隐式“上移子项”，要保留子项需先显式移动。
- 前端删除确认框：请求与文件夹都走 `d` 二次确认（默认 `Cancel`，仅 `y` 确认）。

### 6.3 重导语义

- 同源同 hash 且快照可用：幂等，不重写任何文件。
- 重导保留请求 id 与用户移动后的树位置，刷新源字段；保留请求级 `extra` 与顶层
  `NativeRequest.extra`；新增项挂在已绑定源文件夹节点下（或顶层新节点）。
- 源里消失项转本地、不删除；用户删除项通过 tombstone 防止重导复活；重复键/重排按
  `source_key` 稳定匹配，不依赖显示名。
- 源文件丢失、非法或解析失败：保留旧快照与旧请求，只记 warning。

### 6.4 TUI 侧：稳定节点 id 与显示路径

`tui/list_view.mbt::ListView::from_collection` 把 Collection 拍平成 `Row`：

| `Row` 字段 | 语义 |
|---|---|
| `path` | 仅展示/过滤用显示路径：父路径与名字用 `/` 拼接，重名追加 `#2` 等 |
| `name` | 显示名 |
| `depth` | 缩进层级（顶层为 1） |
| `is_folder` | 是否文件夹 |
| `http_method` | 请求方法（文件夹为空串） |
| `item_id` | 请求 id（仅请求叶子；文件夹/非工作区项为 `None`） |
| `node_id` | 稳定节点 id（工作区文件夹 `dir-…` / 请求 id；非工作区为 `None`） |
| `parent_key` | 父节点稳定键（顶层 `None`） |
| `folder` | 文件夹名字数组（仅展示/旧接口） |
| `is_native` | 是否属于当前工作区树 |

- 行稳定键 `Row::stable_key()` = `node_id` 否则显示路径。`ListView.collapsed`、
  `ws_paths`、光标保持、过滤祖先链、折叠隐藏全部按节点键（父子关系用 `parent_key`），
  不按显示路径截 `/`，名字含 `/` 不会混淆；一次性文件入口无 id 时退回显示路径。
- 详情 `DetailSource.id` 仅请求 id（文件夹为 `None`）；编辑器/草稿/禁用内置头缓存用
  `detail_key = id ?? path` 作键，`raw_request_of_key` 先按节点 id 找回 Item，再退回
  显示路径（兼容旧调用）。
- App 的响应缓存键 `row_request_key` = `id:<请求 id>` 否则 `path:<显示路径>`；活动流
  徽标用同一请求键。
- `/` 搜索过滤匹配 `name` / 显示 `path` / 方法，同时保留命中行的祖先节点键。
- 命令面板提供 **New Folder / Rename Folder / Move Folder / Request**（单行输入显示在状态
  行，`Enter` 提交、`Esc` 取消；移动到目标文件夹路径或留空回顶层）。

### 6.5 新建、复制与目录继承

- `a` 新建：只在有工作区、非只读、编辑面板放得下时允许；新请求直接挂到当前文件夹
  节点：光标在文件夹行用该文件夹 `node_id`，在请求行用其 `parent_key`，顶层为 `None`。
- Name 框是不透明字符串，不再按 `/` 拆目录；空名从 URL 末段派生。
- 保存草稿 `RequestDraft.parent_id` 指向目标文件夹节点；后端校验文件夹存在后写请求文件、
  再 `Workspace::insert_request` 并把节点追加到目标文件夹末尾，最后写 `workspace.json`。
- 编辑已有请求：保存沿用原 id，树位置不变；`NativeRequest::updated` 保留 `assertions` /
  `source` / `source_key` / 顶层 `extra`，只覆盖编辑器负责的请求字段。
- 复制请求：在当前请求所在目录（`parent_key`）下创建，名字 `"<name> copy"` 作为不透明
  字符串进入新建编辑器。
- 删除：`d` 二次确认后按请求 id 或文件夹节点 id 删除。

### 6.6 已知边界

- 一次显示中的同名兄弟节点仍会通过 `#2` 区分显示路径；显示路径只用于展示，不影响
  节点查找/折叠/编辑；但依赖显示路径的旧接口（`raw_request_of(collection, path)`）在
  名字含 `/` 或 `#2` 字面量时仍可能歧义，新代码用 `raw_request_of_key`。
- 文本输入不提供名字内 `/` 的转义路径语法；目录只能通过文件夹操作或先建文件夹再挂入。
- 导入源文件夹首次绑定后，用户改名/移动保留本地结果；源侧后续改名不会同步覆盖。
- 尚无跨设备同步/多用户锁；单进程编辑假设仍成立。

## 7. TUI、后端与 CLI 的衔接

### 7.1 写路径（Effect → Backend）

`tui/effect.mbt` 定义工作区副作用，`cmd/mpost/backend.mbt::handle_effect` 落盘并把新
`Collection` 带回归还（失败折成 `EffectOutcome::failed(message)`，状态行显示，不 panic、
不改退出码）：

| Effect | 落盘动作 | 回执 |
|---|---|---|
| `SaveRequest(draft)` | `id` 有值：加载原请求、`build_request(base)` 合并编辑器字段、`updated(name, request)` 保留元数据后写回；`id` 为空：校验 `parent_id` 文件夹存在 → 新 id 写请求文件 → `insert_request` → 保存 workspace | 新 Collection、`focus_id`、状态消息 |
| `DeleteRequest(id)` | `remove_node` 写 workspace（tombstone）→ 删除请求文件与对应历史文件 | 新 Collection |
| `CreateFolder(parent_id, name)` / `RenameFolder(id, name)` / `MoveNode(id, parent_id)` | 对应树操作写 `workspace.json` | 新 Collection + 状态消息 |
| `DeleteFolder(id)` | `remove_node` 写 workspace（tombstone）→ 删除子树请求文件与对应历史文件 | 新 Collection |
| `ImportFile(path)` | 读文件（≤32 MB）→ `import_text` 分发解析 → `import_source` 按 key 合并 | 新 Collection + `ImportSummary` |
| `ImportCurl(text)` | 解析 curl 命令文本，逐条新 id 写请求文件并插入树顶层（不写快照与 `sources[]`） | 新 Collection |
| `SaveVariables` / `SaveVariableEntries` | 按 key 基线合并 `workspace.variables`，保留旧变量元数据 | 新 Collection |
| `ListEnvs` / `ActivateEnv` / `SaveEnv` / `SaveEnvEntries` / `DeleteEnv` | 环境列表、切换 `active_env`、合并保存/删除环境文件 | `EnvOutcome` + 新 Collection |
| `SaveSettings(draft)` | 只替换 `settings` 已知字段（未知字段保留），写 `workspace.json` | 状态消息 |
| `ListFiles` / `ListBodyFiles` | 文件选择器候选（导入候选最多 50 条，含已有源路径） | 候选列表/目录 |
| `CopyText` | 由 `run_app` 就地消费（剪贴板 / OSC 52），不落后端 | — |
| `LoadHistory(id)` | `load_history` 读取单个 `history/<id>.json`（缺失空、坏文件空 + warning，不扫其它文件） | `HistoryOutcome { op: LoadOp, ok, entries, warning }` |
| `LoadAllHistory` | `load_all_history` 扫描 `history/` 下全部合法历史文件并合并为按时间倒序（坏文件逐文件 warning） | `HistoryOutcome { op: LoadAllOp, request_id: "", ok, entries, warning }` |
| `RecordHistory(id, entry)` | `append_history_entry`：读现有文件（容错）→ 追加/脱敏/裁剪/稳定倒序 → 原子写 `backup=false` → 全局预算/孤儿清理；写前拒绝非普通文件 | `HistoryOutcome { op: RecordOp, ok }`；失败走 `history_failed` |

写盘动作在退出时受 `protect_from_cancel` 保护，避免保存后马上退出被取消。

### 7.2 打开与刷新

- 无参启动 `mpost`：`resolve_workspace_root` → `open_workspace_at(root)`：
  `sync_imports(root)`（`sync_sources` 并打印 warning）→ `ensure_workspace` →
  `collection_of_workspace` 得到 TUI 数据源；失败打印错误并退 `2`。
- 每次写盘动作（保存/删除/文件夹/导入/切环境/变量/设置）后端都 `reload_collection`：
  `ensure_workspace` + `collection_of_workspace`，不重新跑 `sync_sources`。
- `mpost <file>` / `mpost -`：只读打开文件，不创建/不写工作区；TUI 置只读，写盘键被拒绝。
- `mpost run` 无参：`existing_workspace_root` 必须找到已有 `.mpost/`；用
  `open_workspace_readonly`（不跑对账、不写盘；树为空且源未绑定/未 tombstone 时只读
  解析源文件兜底）重建树；`runner` 逐请求应用 `x-mpost-settings`；无法定位 / 工作区
  读不了退 `2`。`mpost run <file>` 直接解析文档，同时只读应用当前可定位工作区的
  `settings` 层（不创建/不修改工作区）。
- `mpost recover --from-backup | --salvage | --reset | --cleanup-history`：恢复损坏工作区或
  只清理历史目录（见 8.3）。

## 8. 错误处理、原子写与恢复

### 8.1 错误与校验

- 所有工作区失败收敛为 `WorkspaceError`：`ReadFailed` / `WriteFailed` / `InvalidJson` /
  `InvalidId` / `InvalidTree` / `TooDeep` / `LimitExceeded` / `Conflict`，`error_text`
  统一成一句话（含路径/字段）供 CLI 展示；`workspace` 层不 panic。
- 坏请求文件：跳过 + stderr warning，其余照常打开；坏环境文件（非激活）在列表里标
  `load_error`，激活时拒绝；坏快照当不存在（触发重导）；源缺失/非法/解析失败保留旧缓存。
- `workspace.json` 本身坏 json / 缺字段：`open_workspace_at` 直接抛错，CLI 打印
  一句话退 `2`，可用 `mpost recover` 恢复；已有 `.mpost/` 但缺 `workspace.json` 时
  无参 TUI 由 `ensure_workspace` 新建空工作区（`mpost run` 只读按空工作区处理）。
- 读取前检查：普通文件（不跟随符号链接）、体积上限、JSON 解析嵌套深度 ≤ 128；
  已知字段严格类型校验，未知字段始终进 `extra` 保留。

### 8.2 限额

| 项 | 上限 |
|---|---|
| workspace 树深度 | ≤ 64 层 |
| 树节点总数 | ≤ 20 000 |
| 导入源数量 | ≤ 1000 |
| 节点 / 请求 / 环境 / 源路径名字 | ≤ 1024 字节 |
| `source_key` | ≤ 512 字节 |
| `workspace.json` | ≤ 16 MB |
| 请求 / 环境文件 | ≤ 4 MB |
| `cookies.json` | ≤ 16 MB |
| 导入快照 | ≤ 64 MB |
| 覆盖前备份读取的旧文件 | ≤ 64 MB（且为普通文件） |
| 自动对账源文件 | 32 MB |
| 请求历史单条记录 | 字段预算见 §3.8；序列化 ≤ 64 KB |
| 单请求历史文件 | ≤ 50 条；写出 ≤ 1 MB；读取 ≤ 2 MB |
| 全局 `history/` 目录 | ≤ 500 个合法历史文件且总大小 ≤ 32 MB |
| JSON 解析嵌套深度 | ≤ 128 |

超限或结构错误返回结构化 `TooDeep` / `LimitExceeded` / `InvalidJson`（带路径），不截断、
不部分加载。

### 8.3 原子写、备份与冲突

- 写盘统一走同目录临时文件 + `rename(replace)` 原子替换（不保证 fsync）；目录按需创建；
  覆盖前校验现有文件为普通文件且 ≤ 64 MB，再备份到 `.mpost/backups/<name>.1` 并轮转为
  `.1..5`（保留最近 5 份）。空 `cookies.json` 删除文件前同样先备份。
- 加载 `workspace.json` 时记录文件 sha256（放在不序列化的 `sync_state`）；保存前比对
  磁盘 hash，不一致返回 `Conflict`，不覆盖外部修改；非交互命令遇到冲突/损坏只报错。
- 历史文件写入是唯一不使用备份轮转的路径：高频追加直接走 `write_text_file_atomic`
  的 `backup=false` 原子替换；写前校验目标为普通文件（目录/符号链接/其它类型拒绝覆盖），
  读现有文件容错（坏文件/超 2 MB 当空历史后重写为合法内容）。
- 多文件写入顺序：导入先写快照与请求文件再写 `workspace.json`；新建请求先写请求文件
  再插树保存；删除先保存去掉节点的 `workspace.json`（含 tombstone）再删请求文件。
  崩溃后可能留下未引用请求文件（隐藏孤儿，不丢数据）或由备份恢复。
- 恢复入口：`mpost recover --from-backup` 扫描 `.1..5` 取最新一份**能完整解析**的有效
  备份并直接原子覆盖 `workspace.json`（不把当前损坏文件轮转进备份链）；`--salvage` 从
  `requests/*.json` 抢救重建（有效请求全部保留为顶层节点，层级与空文件夹丢失视为降级
  恢复，源绑定按 `source`/`source_key` 还原且 hash 占位触发下次重导按 key 合并）；
  `--reset` 备份当前文件后重置 `workspace.json`（请求文件保留为隐藏孤儿，可用 `--salvage`
  找回）；`--cleanup-history` 只清理 `history/`（孤儿文件与全局预算），不改动
  `workspace.json`。单条坏请求保持跳过 + warning 且不删除。

## 9. 未知字段与可选字段

- 未知字段通过 `extra`（`Workspace` / `WorkspaceNode` / `SourceRef` / `NativeRequest` /
  `EnvFile` / `WorkspaceSettings`）原样保留。
- 请求文件缺 `source_key` 视为普通导入请求（可被重导按路径键兜底匹配/新建）；缺 `source`
  视为原生请求；缺少可选项按缺省读取。

## 10. 测试覆盖

| 范围 | 文件 | 主要用例 |
|---|---|---|
| 布局/定位/序列化/设置 | `workspace/workspace_test.mbt` | 向上查找、最近优先、相对路径、workspace.json 未知字段往返、坏 json、缺 tree、缺文件、settings 类型容错 |
| 节点树/重导/恢复 | `workspace/tree_test.mbt` | 节点往返、严格解码、限额、原子写/备份/冲突、source_key 重导/tombstone、文件夹操作、恢复 |
| 导入/快照/对账 | `workspace/import_test.mbt` | 快照往返、同源同 hash 幂等、重导保留 id、sync 三态与解析失败保留旧缓存、多级目录与空文件夹、绑定与 tombstone |
| 请求文件/ID | `workspace/request_test.mbt`、`workspace/fuzz_test.mbt` | 请求往返与未知字段、坏文件报错、id 校验防路径穿越与随机 fuzz、source_key 往返、编辑字段保留元数据 |
| 树重建/文件夹/TUI 数据源 | `cmd/mpost/workspace_wbtest.mbt` | 公共 Postman 样例多级目录与空文件夹、多源独立节点、删除请求保留目录、create_folder/save_draft parent_id、复制/继承目录 |
| 后端落盘 | `cmd/mpost/backend_wbtest.mbt` | 保存/删除/导入/环境/变量/设置的真实落盘与回执 |
| PTY 端到端 | `tests/workspace_cli_test.mbt`、`tests/runner_cli_test.mbt`、`tests/demo_server_e2e_test.mbt` | 无参启动建工作区、子目录命中上层、`$MPOST_WORKSPACE`、只读文件入口、新建/编辑/删除/导入/环境/设置、`mpost run` 无参跑工作区、恢复命令 |

## 11. 安全与限额现状

已有的边界：

- 请求 id / 文件夹 id / 环境名 / 快照 hash 的字符集与长度校验堵住文件名路径穿越；
  `active_env` 非法名字视为无环境；未知字段保留。
- 导入文件与自动对账源读取前检查普通文件与 32 MB 上限；collection 嵌套 ≤ 64 层；
  工作区树深度/节点数/源数/名字/文件体积/JSON 嵌套深度均有上限（见 8.2）。
- 自动对账只读工作区内源；工作区外源标记外部跳过，只在显式导入时读取。
- TUI 画布与 runner 报告对 C0/C1/DEL 控制字符统一清洗（`sanitize_cluster` /
  `sanitize_report_text`），导入名字进终端不会触发转义注入。
- 单条坏请求文件、坏快照、坏环境文件、坏历史文件都被局部隔离，不拖垮整个工作区。
- 历史文件只保存发送后的脱敏 URL/响应摘要与失败原因（详见 §3.8 与 [security.md](security.md)）。
- 写盘临时文件 + rename 原子替换、覆盖前轮转备份（历史追加不备份）、外部修改冲突检测、
  损坏恢复入口。

## 12. 相关文档

- [architecture.md](architecture.md)：整体架构与包依赖
- [import.md](import.md)：Postman / OpenAPI / curl 导入与 curl 导出
- [env.md](env.md)：环境文件、工作区变量与 TUI 环境管理器
- [security.md](security.md)：安全边界与限额总表
- [tui.md](tui.md)：TUI 页面、交互与请求树浏览
- [keymap.md](keymap.md)：键位与鼠标操作全表
