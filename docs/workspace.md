# 工作区（Workspace）设计

> 本文描述 `.mpost/` 工作区的完整设计（`workspace.json` 版本 `1`）：目录布局、数据模型、
> 导入与对账、树重建、TUI/后端交互、边界与演进方向。
> 概览见 [architecture.md](architecture.md) 第 5 节；变量与环境见 [env.md](env.md)；
> 安全上限见 [security.md](security.md)。

## 1. 定位与边界

工作区是本地唯一持久化入口：`<ws>/.mpost/` 目录保存请求、导入源缓存、环境变量、
设置与 Cookie Jar，`workspace` 包负责这些文件的布局与读写，不识别文档格式。

- `workspace` 只依赖 `collection` + `cookie`；JSON / YAML / OpenAPI / curl 的解析由入口层
  （`cmd/mpost`）注入 `ImportParser`。
- `tui` 不直接做磁盘 IO：编辑动作编码成 `Effect`，由 `cmd/mpost` 的 `Backend` 落盘并把
  新的 `Collection` 带回界面。
- 不提供多用户、锁、云同步与历史版本；目录内文件都是普通 JSON，可手工查看与 diff。
- 单文件入口（`mpost <file>` / `mpost -`）只读打开文档，不创建、不写入工作区。

## 2. 目录布局与定位

`<ws>` 指含 `.mpost/` 的那一层目录（`find_root` 的返回值）。

```text
<ws>/.mpost/workspace.json       version=1, name, variables, sources,
                                 active_env, settings, 未知字段 extra
<ws>/.mpost/requests/<id>.json   一条请求一个文件
<ws>/.mpost/imports/<hash>.json  导入源原文快照 + 规范化 collection
<ws>/.mpost/env/<name>.json      环境文件
<ws>/.mpost/cookies.json         Cookie Jar（首次有 Cookie 时创建，独立 version=1）
```

路径拼接统一走 `@path.Path::join`（`workspace/layout.mbt`），不手拼分隔符。

### 2.1 定位规则

1. `$MPOST_WORKSPACE` 有值 → 直接使用（trim 后为空视为未设置；相对路径取绝对）。
2. 否则从当前目录逐级向上找 `.mpost/` 目录（同 git 语义，先相对路径归一化/绝对化，
   最多走 1024 层，命中第一个返回其父目录作为 `<ws>`）。
3. 无参启动 `mpost` 一路到根都没找到 → 在当前目录就地新建空工作区（`ensure_workspace`
   建出 `.mpost/` 与三个子目录）。
4. `mpost run` 无参只接受**已存在**的工作区，找不到报错退 `2`，不新建 `.mpost/`。
5. 当前目录不可用时返回一句话错误，退出码 `2`。

### 2.2 目录结构与读写入口

| 文件 | 读写 API（`workspace` 包） | 说明 |
|---|---|---|
| `.mpost/workspace.json` | `load_workspace` / `save_workspace` / `ensure_workspace` | 版本是硬门槛；未知字段进 `extra` 原样保留 |
| `.mpost/requests/<id>.json` | `save_request` / `load_request` / `list_request_ids` / `remove_request` | 文件名即权威 id；`request_path` 先 `check_id` |
| `.mpost/imports/<hash>.json` | `save_snapshot` / `load_snapshot` | `hash` 同样过 `check_id`；坏快照当没有 |
| `.mpost/env/<name>.json` | `load_env` / `load_env_opt` / `save_env` / `list_env_names` / `remove_env` | 文件名即权威环境名；非法名一律拒绝 |
| `.mpost/cookies.json` | `load_cookie_jar` / `save_cookie_jar` / `cookies_path` | 独立 version=1；损坏/坏条目容错；空 jar 删除文件；不预建 |

`ensure_layout` 幂等创建 `.mpost/`、`requests/`、`imports/`、`env/` 四个目录，不预建
`cookies.json`。`ensure_workspace` 有 `workspace.json` 就直接读，否则创建空 `Workspace` 并写盘。

## 3. 数据模型

### 3.1 `workspace.json`（version = 1）

```json
{
  "version": 1,
  "name": "my workspace",
  "variables": [{ "key": "baseUrl", "value": "http://localhost:8080" }],
  "sources": [
    {
      "source": "api/postman_collection.json",
      "hash": "…sha256…",
      "imported_at": 1766000000000,
      "ids": ["req-…"],
      "tree": [
        { "name": "F1", "items": [{ "name": "F1.R1", "request_id": "req-…" }] },
        { "name": "F4", "items": [] }
      ]
    }
  ],
  "active_env": "dev",
  "settings": { "timeout_ms": 30000 }
}
```

`Workspace` 字段（`workspace/workspace.mbt`）：

| 字段 | 类型 | 语义 |
|---|---|---|
| `version` | `Int32` | 必须存在且等于 `version_current = 1`：缺 `version` 报 `InvalidJson`，不等于 1 报 `UnsupportedVersion`，不猜结构 |
| `name` | `String` | 空串算匿名工作区；树标题空时回退 `<ws>` 目录名 |
| `variables` | `Array<Variable>` | 工作区级变量，与 `collection.Variable` 同构 |
| `sources` | `Array<SourceRef>` | 导入源引用与缓存索引，顺序即导入/显示顺序 |
| `active_env` | `String?` | 激活环境名；读到非法名字当作没有环境；缺省不写 |
| `settings` | `WorkspaceSettings` | 请求默认限制，全字段可选；空对象不写 |
| `extra` | `Map<String, Json>` | 顶层未知字段，写回时按键名排序补回，不覆盖已知字段 |

`workspace.json` 写出固定字段顺序，2 空格缩进 + 末尾换行，便于 diff。

### 3.2 `SourceRef` 与 `SourceTreeNode`

`SourceRef` 记录一次导入源：

- `source`：源路径（导入时的输入路径，相对工作区根或绝对路径）。
- `hash`：原文 byte 的 sha256，**原文是否变化、要不要重导的唯一判据**。
- `imported_at`：导入时间（毫秒时间戳）。
- `ids`：该源产生的原生请求 id 列表（扁平，保留导入顺序）。
- `tree`：导入时保存的目录树（`Array<SourceTreeNode>`），用于还原侧栏层级、保留空文件夹。
- `extra`：`SourceRef` 级未知字段。

`SourceTreeNode`：文件夹（`request_id == None`，`items` 为子节点）或请求叶子
（`request_id == Some(id)`，`items` 为空）。空文件夹用 `items: []` 的文件夹节点表示。
JSON 往返时 `request_id` / `items` 为空则省略；解析容错：节点不是对象返回 `None` 跳过，
字段类型不对退回默认值。

### 3.3 `requests/<id>.json`（`NativeRequest`）

```json
{
  "id": "req-3f2a9c1b7d40a1b2",
  "name": "login",
  "request": { "method": "POST", "url": { "raw": "{{baseUrl}}/login" } },
  "assertions": ["status == 200"],
  "source": "api/postman_collection.json",
  "folder": ["auth", "admin"]
}
```

- `request` 就是 `collection.Request` 的 JSON 形态；缺失或非法则整条请求文件解析失败
  （`NativeRequest::from_json` 返回 `None`）。
- `assertions` 是 `collection.parse_script` 认的原始脚本行（写入时为空不输出）。
- `source` 指向导入源（原生新建 / curl 粘贴为 `None`）。
- `folder` 是**原生请求在侧栏里的文件夹名字路径**（`Array<String>`，空/缺省为顶层）。
  这是原生请求层级的唯一持久化表示；没有独立文件夹对象。
- 顶层未知字段进 `extra` 原样写回。
- `load_request` 以文件名为权威 id（覆盖文件内 `id`）；`list_request_ids` 只返回合法 id
  的 `.json`，目录不存在返回空数组；`remove_request` 幂等。

### 3.4 `imports/<hash>.json`（`ImportSnapshot`）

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

### 3.5 `env/<name>.json`（`EnvFile`）

```json
{ "name": "dev", "values": [{ "key": "baseUrl", "value": "http://localhost:3000" }] }
```

- 文件名即权威环境名；`EnvFile::from_json` 要求对象，payload 里的非空 `name` 优先，否则
  用文件名；`values` 逐项走 `collection.variable_from_json`（保留 `type_` / `disabled` /
  `extra`），顶层未知字段进 `extra`。
- 作用域优先级：**激活环境 > workspace 变量 > 导入源 collection 变量 > 内置动态变量**。
- 写回按 key 基线与磁盘合并：编辑器删除行才删除，磁盘新增/未展示的变量保留，元数据保留。
- 激活环境文件被删或损坏时回退空环境变量（`load_env_opt`），工作区仍可用。

### 3.6 `settings` 段

`WorkspaceSettings` 字段均为可选：`timeout_ms` / `connect_timeout_ms` /
`max_body_bytes`（必须为正整数，小数、NaN、Inf、越界或其它类型按缺省处理）；
`verify_tls` / `follow_redirects`（只认布尔值，其它类型按缺省）。未知字段进 `extra`。
限制优先级：**单请求 `x-mpost-settings` > CLI flag > 环境变量 > workspace `settings` >
默认值**；非法 CLI/环境变量报错退 `2`，磁盘上的非法值按缺省。

### 3.7 Cookie Jar（`cookies.json`）

- 独立 `version: 1`，不参与 `workspace.json` 的 `version_current`；内容为
  `cookies: Cookie[]`（name / value / domain / path / expires_at / secure / http_only /
  same_site / host_only / created_at），毫秒时间戳，`expires_at: null` 为 session。
- 工作区 jar 有意保留 session cookie（重启后继续作为 session cookie 发送，用于复用登录态）；
  明文落盘（同 curl/Postman），`.mpost/` 已在 `.gitignore`。
- 缺失文件 = 空 jar 无 warning；JSON 损坏/未知版本/单条畸形 = 丢弃并返回 warning，不阻止
  工作区启动；空 jar 保存时删除 `cookies.json`。
- TUI 会话启动时 `cmd/mpost` 加载到共享内存 `CookieJar`（TUI 管理器与发送器同一实例），
  退出时在 `protect_from_cancel` 内写回；一次性 `mpost <file>` 只用内存 jar，不落盘。
  `mpost run` 默认内存 jar，`--cookie-jar` / `--cookie` / `--workspace-cookies` 显式持久化。

## 4. 标识、校验与命名

| 对象 | 规则 | 校验入口 |
|---|---|---|
| 请求 id | `[A-Za-z0-9_-]{1,64}`，`req-` + 16 位十六进制随机生成；内容无关、改内容 id 不变 | `is_valid_id` / `check_id`（拼路径前必过） |
| 导入快照 hash | 同上字符集（sha256 十六进制 64 位） | `check_id(snap.hash)` |
| 环境名 | 小写 `[a-z0-9_-]{1,64}`，比请求 id 更严，避免大小写不敏感文件系统冲突 | `is_valid_env_name` / `check_env_name` |
| 请求 / 文件夹名 | 任意字符串，原样保存在请求文件 / `SourceTreeNode`；**不参与文件路径** | 解析层不做字符白名单 |

请求文件与环境文件都按 id / 环境名落地，名字永远不拼文件路径，因此名字里出现 `/`、`\`、
`..` 不会造成路径穿越。但名字在 UI 层会被拼成显示路径（见 6.4 与 11.2）。

## 5. 导入、快照与对账

### 5.1 导入落盘（`import_source`）

一次导入落三样东西：`imports/<hash>.json` 快照、`requests/<id>.json` 请求、`workspace.json`
里 `sources[]` 的引用。

1. `ensure_workspace(root)` 读/建工作区；对原文算 `hash = sha256(text)`。
2. **幂等短路**：已有 `source` 相同且 `hash` 相同，且对应快照可用 → 什么都不写，直接返回
   当前 `Workspace`。
3. 写快照 `save_snapshot`。
4. 递归遍历 `collection.items`（`import_collection_items`），按原层级落盘：
   - 请求叶子：`new_id()` 生成新 id，建 `NativeRequest::new(id, item.name, request)`
     `.with_assertions(test_script_lines(item.extra))` `.with_source(source)`，`save_request`，
     同时记录 `ids.push(id)` 和 `tree.push(SourceTreeNode::request(name, id))`。
   - 文件夹：递归子节点，`tree.push(SourceTreeNode::folder(name, children))`；空文件夹
     也会保留节点。
5. 构造新的 `SourceRef`（带 `tree`）；把 `ws.sources` 中所有同 `source` 的旧引用替换为
   新引用（只保留第一份，重复项移除），旧引用的全部 id 收集为 `stale`；若不存在则追加。
6. `save_workspace` 先落新引用，再逐个 `remove_request` 删除旧 id 文件（删除失败忽略），
   即**先写新、后删旧**，中途失败不至于整组丢。
7. 返回更新后的 `Workspace`（调用方如需 `Collection` 会再 `reload_collection`）。

注意：重导会为所有请求生成新 id 并删除旧请求文件；对导入请求做过的本地编辑在源变化
触发重导后会丢失（当前设计如此，演进见第 12 节）。

### 5.2 启动对账（`sync_sources`）

启动 `open_workspace_at` 时先跑一遍对账，对每个 `ws.sources` 条目：

| 磁盘状态 | 行为 | `SyncReport` 分类 | 是否出声 |
|---|---|---|---|
| 原文 hash 未变且快照可用 | 跳过解析，直接信快照/既有请求 | `cached` | 否 |
| 原文 hash 变了，或快照坏了/丢了 | 调 `ImportParser` 重新解析 → `import_source` 换快照、重建 requests 与引用 | `reimported` | 否 |
| 源文件不存在 | 保留快照与既有请求继续用；若快照也不可用记失败 | `missing`（+ 可能 `failed`） | stderr warning |
| 源文件在但解析失败 | 保留旧缓存，不覆盖 | `failed` | stderr warning |

- `ImportParser = (String) -> Result<Collection, String>` 由 `cmd/mpost` 注入
  （`import_text`，支持 Postman Collection / OpenAPI / Swagger / curl）。
- 单个源出问题不影响其它源；`WorkspaceError` 只在 `workspace.json` 本身读写失败时抛。
- 源路径解释：相对路径相对 `<ws>`，绝对路径原样（`resolve_source_path`）。
- 用户主动导入（TUI `o` 选择器 / 文件名）读取前有 32 MB 体积上限
  （`cmd/mpost/import.mbt::read_import_file`）；启动对账目前直接读路径全文。

## 6. 工作区树重建与层级关系

`tui`/`runner` 消费的是 `collection.Collection`。工作区不直接持有这棵树，而是在每次
打开/落盘动作之后由 `cmd/mpost/workspace.mbt::collection_of_workspace` 从磁盘重建：

```text
workspace.json + requests/*.json + imports/*
        │
        ▼
collection_of_workspace(root, ws)
        │
        ├─ 原生请求（source=None）按 folder 名字路径插入（同名目录复用）
        ├─ 各导入源按 ws.sources 顺序：SourceRef.tree 还原目录树（活请求）
        │    ├─ SourceRef.ids 顺序平铺兜底（老工作区无 tree）
        │    ├─ 请求文件 source 字段仍指向该源的孤儿兜底
        │    └─ 源没有任何存活请求 → 整个源跳过
        └─ 所有顶层节点按名字递归合并同名文件夹 → 唯一一棵树
        ▼
collection.Collection（items + variables + env_variables + raw）
```

### 6.1 重建规则（当前实现）

1. **列出并读取全部请求**：`list_request_ids` → 逐个 `load_request_quietly`。坏请求文件
   跳过并在 stderr 留一行 warning（`warning: skipped requests/<id>.json: …`），不因一条
   坏文件打不开工作区。
2. **原生请求排最前**：`source is None` 的请求按 `native.folder` 数组调用
   `insert_native_item` 建临时 `NativeTreeNode` 树：路径里缺少的文件夹按出现顺序建出，
   同层同名文件夹复用，同一目录下的请求叶子按读到的顺序追加；再 `native_nodes_to_items`
   转成 `Item` 树。原生请求之间也按名字合并目录。
3. **导入源按 `ws.sources` 顺序合并进同一棵树**：
   - 源列表 = `ws.sources` 去重后的 source 顺序 + 请求文件里出现但 sources 没记的 source；
   - 对每个源先建自己的 `children`：
     a. `SourceRef.tree` 非空 → `source_tree_items` 还原：叶子按 `request_id` 找回最新
        的 `NativeRequest`（被删或已 `seen` 的跳过），文件夹递归还原（即使子项全空也保留
        该文件夹）；
     b. 兜底老工作区没有 `tree`：按 `SourceRef.ids` 的原导入顺序平铺请求；
     c. 兜底手工拷进来的请求文件：`native.source == source` 但没在 tree/ids 里出现过的
        请求按顺序追加到源顶层；
   - 该源没有任何存活请求（`live_requests == 0`）→ 整个源跳过（包括它的空文件夹）；
   - 否则把 `children` 逐个 `merge_workspace_item` 合并进全局树：**同层同名文件夹递归
     合并**（原生目录与导入目录之间、多个导入源之间都一样），请求叶子按出现顺序追加，
     重名请求作为并列兄弟节点保留，不合并。
4. **唯一根**：不画「工作区」根节点，也不给导入源套文件名文件夹；多个源与原生的顶层
   节点共享同一个根。合并只发生在文件夹层，同名文件夹不能作为两个独立目录存在。
5. **节点标记**：工作区树里的请求和文件夹都带 `extra["x-mpost-native"] = true`
   （`collection.native_item_marker`）；一次性文件入口的 collection 没有该标记，TUI 据此
   决定新建请求能否继承当前目录。
6. **标题与变量**：`Collection.info_name` = `ws.name`（空则 `<ws>` 的 basename）；
   `variables` 先收集 `ws.variables`（同名认第一个），再按 `ws.sources` 顺序收集各快照
   里的 `collection.variable`（同名认第一个）；`Collection.raw = ws.to_json()`；
   `active_env` 存在且环境文件可读时挂到 `env_variables`，插值时优先级更高。
7. **请求身份**：只有请求叶子有稳定 id（`Item.id` 来自 `NativeRequest.id`），TUI 靠它在
   树行和 `requests/<id>.json` 之间映射；文件夹节点没有 id，身份是它的名字路径。

### 6.2 空文件夹与删除语义

- **导入源**：空文件夹通过 `SourceTreeNode` 持久化；`SourceTreeNode::without_request_id`
  删除请求叶子时不删被删空的文件夹节点。显示上，只要该源还有至少一条存活请求，空文件夹
  就保留；源的所有请求都没了则整源不显示。
- **原生请求**：文件夹只由请求的 `folder` 路径派生，没有持久化载体；没有请求引用的
  原生空文件夹不存在，也无法保留。
- **删除请求**（`Workspace::without_request_id`）：删除 `requests/<id>.json`，同时从所有
  `SourceRef.ids` 与 `SourceRef.tree` 摘掉该叶子（树里被删空的文件夹节点保留）。导入请求
  与原生请求都能删；文件夹行没有 id，删除会被拒绝。

### 6.3 导入重导语义

- 同源同 hash 且快照可用：幂等，不重写任何文件。
- hash 变化/快照缺失：`import_source` 重新遍历 collection，**全部重新生成请求 id**，
  写新请求文件，替换 `SourceRef`，再删旧 id 文件。导入请求的本地编辑（保存在旧
  `requests/<id>.json` 里）随之丢失；对源内容的手工修改在重导后按新源覆盖。
- 源文件丢失或解析失败：保留旧快照与旧请求，只记 warning。

### 6.4 TUI 侧：拍平、路径与查找

`tui/list_view.mbt::ListView::from_collection` 把 `Collection.items` 递归拍平成 `Row`：

| `Row` 字段 | 语义 |
|---|---|
| `path` | 显示/交互路径：顶层项 depth=1，父路径与 `item.name` 用 `/` 拼接；同路径已存在时追加 `#2` / `#3`（全局查重） |
| `name` | 显示名 |
| `depth` | 缩进层级（顶层为 1） |
| `is_folder` | 是否有折叠概念 |
| `http_method` | 请求方法（文件夹为空串） |
| `item_id` | 请求的稳定工作区 id（文件夹 / 非工作区项为 `None`） |
| `folder` | 真实文件夹名字数组：文件夹行含自身，请求行是父目录数组 |
| `is_native` | 是否属于当前工作区树（带 `x-mpost-native` 标记） |

- `collapsed` 是 `Map<String, Unit>`，键为被收起文件夹的 `path`；`refresh` 按祖先路径
  （字符串按 `/` 截取）过滤隐藏行；`toggle` / `toggle_collapse_all` 改该集合。
- `/` 搜索过滤匹配 `name` / `path` / 方法，同时保留命中行的所有祖先路径。
- 详情/编辑用 `find_item(collection.items, row.path)` 按同一套名字拼接与 `#2` 规则重算
  路径找回 `Item`（`find_item_under` 每层兄弟局部查重，`path.has_prefix(candidate + "/")`
  下钻）。`raw_request_of` 与 `detail_source_of` 都走这条路径。
- `AppState` 的部分缓存也以 `details.path` 为键（如 `disabled_builtins_by_path`、
  请求折叠 `folds`），活动流/WS 徽标同样按路径记录。

### 6.5 新建、复制与目录继承

- `a` 新建：只在有工作区、非只读、编辑面板放得下时允许；若当前光标在带工作区标记的行，
  用 `row.folder.join("/")` 作为 `name_prefix` 预填 `prefix + "/"` 到 Name 框。
- Name 框支持 `folder/sub/name` 语法：`split_new_request_path` 按 `/` 切段、trim、丢弃
  空段；末尾带 `/` 表示只指定目录（请求名从 URL 末段派生）；保存草稿带 `folder` 数组，
  后端 `NativeRequest::new(...).with_folder(draft.folder)` 落盘。
- 编辑已有请求：保存沿用原 `id`，`NativeRequest::updated` 保留 `folder` / `source` /
  `assertions` / 顶层 `extra`，只覆盖编辑器负责的请求字段。
- 复制请求：取当前请求，按当前行目录前缀拼 `"<目录>/<名字> copy"` 作为新名字进入新建
  编辑器（`id=None`），保存时按名字路径语法重新分目录。
- 删除：`d` 二次确认后按请求 id 删除；文件夹行没有 id，只在状态行提示。

### 6.6 已知层级边界

当前“名字路径即身份”的设计带来以下已知问题（演进方案见第 12 节）：

- **文件夹无独立身份**：不能重命名、移动、单独删除或新建原生空文件夹；同名目录总是
  合并，跨来源同名目录无法保持独立；原生请求与导入目录的归属只靠名字相同。
- **名字分隔符歧义**：导入的请求名可能本身带 `/`（curl 导入的 `GET /echo`、OpenAPI
  未提供 summary/operationId 时的 `GET /pets/{id}`），文件夹名也可能来自 tag。`Row.path`
  用 `/` 拼接且全局 `#2` 去重，而 `find_item_under` 是每层兄弟局部去重，跨层路径碰撞
  （例如根级请求名 `a/b` 与文件夹 `a` 的子请求 `b`）会让部分行解析不到或解析到错误项；
  名字里含 `#2` 字面量时也可能碰撞。
- **折叠/过滤按字符串前缀**：`parent_of` 按 `/` 截断，名字带 `/` 的文件夹可能与别的
  路径片段混淆（例如收起根目录 `a` 会隐藏同层文件夹 `a/b` 及其后代）。
- **新建/复制的路径语法**：`open_new_editor` 预填 `row.folder.join("/")` 后再由
  `split_new_request_path` 按 `/` 切分，当前文件夹名或请求名本身含 `/` 时会被拆成更多
  层级；`\` 目前不参与任何层级切分，按普通字符原样保留，但也没有转义约定。
- **重导丢编辑**：hash 变化重导时全部请求 id 重新生成，旧请求文件删除，导入请求的本地
  修改不保留。
- **无显式层级/规模上限**：collection 导入有 64 层上限（`collection/parse.mbt`），但
  `SourceTreeNode::from_json`、`source_tree_items`、`merge_workspace_item`、
  `insert_native_item`、`walk_items`、`find_item_under` 等递归没有独立深度/节点数限制；
  `NativeRequest.folder` 数组长度也不限；`seen.contains` / `has_row_path` 为线性查重。

## 7. TUI、后端与 CLI 的衔接

### 7.1 写路径（Effect → Backend）

`tui/effect.mbt` 定义全部工作区副作用，`cmd/mpost/backend.mbt::handle_effect` 落盘并把
新 `Collection` 带回归还（失败折成 `EffectOutcome::failed(message)`，状态行显示，不
panic、不改退出码）：

| Effect | 落盘动作 | 回执 |
|---|---|---|
| `SaveRequest(draft)` | `id` 有值：加载原请求，`build_request(base)` 合并编辑器字段，`updated(name, request)` 保留元数据后写回；`id` 为空：新 id + `with_folder(draft.folder)` 新建 | 新 `Collection`、`focus_id`、状态消息 |
| `DeleteRequest(id)` | `remove_request` + `workspace.without_request_id(id)` 写回 `workspace.json` | 新 `Collection` |
| `ImportFile(path)` | 读文件（≤32 MB）→ `import_text` 分发解析 → `import_source` 落缓存 | 新 `Collection` + `ImportSummary` |
| `ImportCurl(text)` | 解析 curl 命令文本，逐条新 id 写 `NativeRequest`（不写快照与 `sources[]`） | 新 `Collection` |
| `SaveVariables` / `SaveVariableEntries` | 按 key 基线合并 `workspace.variables`，保留旧变量元数据 | 新 `Collection` |
| `ListEnvs` / `ActivateEnv` / `SaveEnv` / `SaveEnvEntries` / `DeleteEnv` | 环境列表、切换 `active_env`（激活前校验文件可读）、合并保存环境文件、删除环境文件（删 active 时清空 `active_env`） | `EnvOutcome` + 新 `Collection` |
| `SaveSettings(draft)` | 只替换 `settings` 已知字段（未知字段保留），写 `workspace.json` | 状态消息 |
| `ListFiles` / `ListBodyFiles` | 文件选择器候选（导入候选最多 50 条，含已有源路径） | 候选列表/目录 |
| `CopyText` | 由 `run_app` 就地消费（剪贴板 / OSC 52），不落后端 | — |

写盘动作在退出时受 `protect_from_cancel` 保护，避免保存后马上退出被取消。

### 7.2 打开与刷新

- 无参启动 `mpost`：`resolve_workspace_root` → `open_workspace_at(root)`：
  `sync_imports(root)`（跑 `sync_sources` 并打印 warning）→ `ensure_workspace` →
  `collection_of_workspace` 得到 TUI 数据源；失败打印错误并退 `2`。
- 每次写盘动作（保存/删除/导入/切环境/变量/设置）后端都 `reload_collection`：
  `ensure_workspace` + `collection_of_workspace`，不重新跑 `sync_sources`。
- `mpost <file>` / `mpost -`：只读打开文件，不创建/不写工作区；TUI 置只读，写盘键被拒绝。
- `mpost run` 无参：`existing_workspace_root` 必须找到已有 `.mpost/`；复用
  `open_workspace_at` 的对账与树重建，`runner` 逐请求应用 `x-mpost-settings`；无法定位 /
  工作区读不了退 `2`。`mpost run <file>` 直接解析文档，不接触工作区。

## 8. 错误处理与故障边界

- 所有工作区失败收敛为 `WorkspaceError`：`ReadFailed` / `WriteFailed` / `InvalidJson` /
  `UnsupportedVersion` / `InvalidId`，`error_text` 统一成一句话（含路径）供 CLI 展示；
  `workspace` 层不 panic。
- 坏请求文件：跳过 + stderr warning，其余照常打开；坏环境文件（非激活）在列表里标
  `load_error`，激活时拒绝；坏快照当不存在（触发重导）；源缺失/解析失败保留旧缓存。
- `workspace.json` 本身坏 json / 缺 version / 版本不支持 / 缺文件：`open_workspace_at`
  直接抛错，CLI 打印一句话退 `2`；目前没有恢复/降级入口。
- 已知容错倾向：`Workspace::from_json` 对已知字段类型不对会退回默认值（例如 `sources`
  里非对象项变成空 `SourceRef`、`active_env` 非法当没有），下次保存会把默认值写回；
  未知字段则始终进 `extra` 保留。
- 写盘为直接 `@fs.write_file` 覆盖（无临时文件 + rename、无备份、无 mtime/hash 冲突
  检测）；`workspace.json` 写到一半中断会留下半截 JSON。
- 启动对账会读取 `workspace.json` 里记录的任意 `source` 路径（含绝对路径与 `../`），
  没有工作区根限制或体积检查；解析由入口层 `import_text` 完成。

## 9. 版本与兼容

- `workspace.json` 的 `version` 是硬门槛：只接受 `version_current = 1`；读到更大的未来
  版本直接 `UnsupportedVersion`，不尝试部分读取。
- 未知字段通过 `extra`（`Workspace` / `SourceRef` / `NativeRequest` / `EnvFile` /
  `WorkspaceSettings`）原样保留，实现前向兼容。
- 老工作区 `SourceRef` 没有 `tree`：`collection_of_workspace` 退回按 `ids` 顺序平铺；
  新工作区写盘时总会带上 `tree`（非空才写）。
- 请求文件缺 `folder` 视为顶层；缺 `source` 视为原生请求；缺少可选项按缺省读取。
- 结构性变更（例如引入显式节点 id 的 v2 树）必须升版本并提供 v1 迁移路径，不能悄悄
  改变 v1 语义。

## 10. 测试覆盖

| 范围 | 文件 | 主要用例 |
|---|---|---|
| 布局/定位/序列化/设置 | `workspace/workspace_test.mbt` | 向上查找、最近优先、相对路径、workspace.json 未知字段往返、坏 json、版本不支持、缺文件、settings 类型容错 |
| 导入/重导/对账 | `workspace/import_test.mbt` | 快照往返、同源同 hash 幂等、换内容重导删旧请求、sync 三态（cached/reimported/missing）与解析失败保留旧缓存、多级目录树保留 |
| 请求文件/ID | `workspace/request_test.mbt`、`workspace/fuzz_test.mbt` | 请求往返与未知字段、坏文件报错、id 校验防路径穿越与随机 fuzz、folder 路径往返、编辑字段保留元数据 |
| 树重建/层级合并/TUI 数据源 | `cmd/mpost/workspace_wbtest.mbt` | 公共 Postman 样例多级目录与空文件夹、多源同名文件夹合并/重名请求 `#2`、删除导入请求保留目录、`save_draft` 按 folder 落盘与还原、新建继承目录 |
| 后端落盘 | `cmd/mpost/backend_wbtest.mbt` | 保存/删除/导入/环境/变量/设置的真实落盘与回执 |
| PTY 端到端 | `tests/workspace_cli_test.mbt`、`tests/runner_cli_test.mbt` | 无参启动建工作区、子目录命中上层、`$MPOST_WORKSPACE`、只读文件入口、新建/编辑/删除/导入/环境/设置、`mpost run` 无参跑工作区 |

## 11. 安全与限额现状

已有的边界：

- 请求 id / 环境名 / 快照 hash 的字符集与长度校验堵住文件名路径穿越；`active_env` 非法
  名字视为无环境；`workspace.json` 版本硬门槛；未知字段保留。
- 导入文件读取前检查 32 MB 上限（`cmd/mpost/import.mbt::read_import_file`）；
  collection 嵌套 ≤ 64 层（`collection/parse.mbt`）。
- TUI 画布与 runner 报告对 C0/C1/DEL 控制字符统一清洗（`sanitize_cluster` /
  `sanitize_report_text`），导入名字进终端不会触发转义注入。
- 单条坏请求文件、坏快照、坏环境文件都被局部隔离，不拖垮整个工作区。

待补的边界（见第 12 节）：

- `workspace.json` 的 `SourceTreeNode` / 请求 `folder` 路径 / 重建树遍历没有独立深度与
  节点数上限，可绕开 collection 的 64 层限制；大配置下线性查重为 O(n²)。
- 启动对账读取 `source` 路径未限制在工作区内、未检查普通文件与体积上限。
- 写盘非原子、无备份、无外部修改冲突检测；`workspace.json` 损坏后无恢复入口。
- 已知字段类型错误被静默默认化并在下次保存覆盖原内容。

## 12. 演进方向（未实现）

以下为规划中的 v2 目标设计，尚未落地；实现前保持 v1 行为不变。

### 12.1 显式节点树与稳定 ID

- 在 `workspace.json` 增加工作区级权威树：文件夹节点有稳定 id（如 `dir-…`）和 `name`，
  请求节点直接引用请求 id；`children` 数组顺序即显示顺序；去掉 `NativeRequest.folder`
  名字路径作为层级事实。
- 文件夹支持重命名、移动（含环检测）、新建空文件夹、删除（连同子项或上移子项需显式
  语义）；`collapsed`、详情选择、新建继承、复制都按节点 id，不再按路径字符串重算。
- 导入源改为在工作区树上的绑定：`sources[]` 记录来源项到节点 id 的映射，重导按稳定
  `source_key`（文档自带 id 优先，其次原路径名 + 同层序号）就地更新，保留请求 id 与
  用户调整过的目录位置；源里消失的项保留为本地或标 orphan，不无条件删除重建。
- 名字（含 `/`、`\`、`#2`）一律视为不透明字符串；显示路径只用于展示和过滤，不作为
  查找键；新建请求直接挂到当前文件夹节点，或通过带明确转义的路径输入解析。
- v1 → v2 迁移：保留 v1 解码器，读入时按当前合并算法物化节点并分配文件夹 id，保留
  既有请求 id；首次写回前备份，旧程序读 v2 按 `UnsupportedVersion` 拒绝。

### 12.2 限额与稳健性

- 为 workspace 树 / `SourceTreeNode` / `folder` 路径统一设深度上限（与 collection 的
  64 层对齐或单独定义），以及节点总数、源数量、名字字节长度、文件体积上限；所有
  `from_json` 与树遍历带 depth 参数或改显式栈；JSON 解析前限制字节数与嵌套深度。
- 线性查重改 `Map`/`Set`；超限返回结构化 `TooDeep` / `LimitExceeded`（带 JSON 位置），
  不截断、不部分加载。
- 严格校验已知字段（类型错即报错，不默认化），未知字段继续保留；`source` 路径规范
  化并限制在工作区内自动对账（外部源仅显式导入时读取），读取前校验普通文件与大小。
- 写盘改为临时文件 + rename 原子替换；覆盖前备份上一份有效文件到 `.mpost/backups/`
  并轮转；加载时记录文件 hash/mtime，保存前检测外部修改并提示冲突；非交互命令遇冲突
  或损坏只报错不写盘。
- 损坏恢复：`workspace.json` 坏时进入只读恢复入口（加载备份 / 从 `requests/*.json` 与
  `imports/*.json` 抢救重建 / 确认后重置），单条坏请求保持跳过 + warning 且不删除。

### 12.3 推进顺序与前置条件

12.1 与 12.2 可独立交付，按风险与依赖分两步推进：

1. **先落 12.2 中不改身份模型的部分**：临时文件 + rename 原子写、备份轮转、深度/节点数/
   体积上限、线性查重改 `Map`/`Set`、结构化 `TooDeep` / `LimitExceeded`、`source` 路径
   边界。此阶段保持 `workspace.json` 的 `version = 1` 与现有合并语义不变，测试策略与限额
   也在此阶段定型。
2. **再落 12.1 的身份模型**：先定文件夹节点 id 与 `collection.Item` 的桥接（文件夹 id 不
   复用请求 id 的 Postman 语义，区分节点类型）以及文件夹类 `Effect`；再为各导入器补稳定
   `source_key`（Postman item id、OpenAPI `operationId` 或 method+path、curl 序号，含
   去重与字符集校验）；然后实现 v2 schema、v1 → v2 内存迁移、显式树操作与 TUI 按节点/
   请求 id 定位；最后接恢复入口。

开工前需要把以下语义定死：

- **重导合并**：用户本地编辑的保留/覆盖规则、用户删除项的 tombstone、源内移动或消失项的
  orphan / 转本地规则与界面出口，避免重导丢编辑或复活已删项。
- **恢复边界**：若要求从 `requests/*.json` + `imports/*.json` 重建层级与源绑定，v2 需在
  请求文件中冗余节点 id、`source_key` 与原层级，否则恢复入口只提供降级（平铺）恢复。
- **只读入口**：`mpost run` 与只读打开不写盘；v1 → v2 迁移在只读路径只做内存物化，首次
  写回前备份；v1 宽容解码产生的默认值不得静默写进 v2。
- **外部源**：存量工作区里指向工作区外的 `source` 路径（TUI 导入记录的是绝对路径）需标为
  外部源，不再自动对账，或给出迁移提示。
- **多文件写盘**：workspace 与请求、快照、环境文件之间的写入/删除顺序与崩溃后启动对账。

## 13. 相关文档

- [architecture.md](architecture.md)：整体架构与包依赖
- [import.md](import.md)：Postman / OpenAPI / curl 导入与 curl 导出
- [env.md](env.md)：环境文件、工作区变量与 TUI 环境管理器
- [security.md](security.md)：安全边界与限额总表
- [tui.md](tui.md)：TUI 页面、交互与请求树浏览
- [keymap.md](keymap.md)：键位与鼠标操作全表
