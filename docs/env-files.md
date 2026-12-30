# 环境文件（env）支持方案

## 0. 目标与范围

**目标**：把 `.mpost/env/<name>.json` 的完整生命周期接入应用，包括：

- 列出工作区下已有环境文件
- 新建 / 编辑 / 删除环境文件
- 切换 `workspace.json` 的 `active_env`（以及切回“无激活环境”）
- 切换或保存后立刻刷新 `Collection.env_variables` 和 `VarScope`，请求里的 `{{var}}` 立即按新环境插值
- 修改持久化到磁盘，`mpost run` 无参继续通过现有 `open_workspace_at` 自动使用 `active_env`

**保留现有 `v` 行为不变**：`v` 继续编辑 `workspace.json` 的工作区变量；新增 `V` 打开**环境管理器**，避免破坏现有键位、文档和测试。

**本次不做**：

- CLI `mpost run --env <name>` / 临时环境变量覆盖（现有 `mpost run` 已自动使用持久化的 `active_env`，可留作后续）
- 环境文件重命名、导入导出
- 变量 `type` / `secret` 等元数据编辑（编辑文本仍是 `KEY=VALUE`，但保存时保留这些字段）
- 一次性文件入口（`mpost <file>`，无工作区）的环境管理（仍只提示 no workspace）

**实现中的硬规则**：

- **环境名小写**：`[a-z0-9_-]`，长度 `1..64`；避免 Windows / macOS 大小写不敏感文件系统上 `dev` 与 `Dev` 指向同一文件。
- **基线合并**：编辑器保存携带打开时实际展示的启用变量 key（`baseline`）；只有“基线里有、本次提交里没有”的启用变量才删除；磁盘新增但未展示的变量保留。
- **环境 effect 串行**：同一时刻只允许一个环境类 effect 在途（`env_busy`）；回执带 `EnvOutcome { op, info? }`，失败也能清 busy。
- **切换环境不清请求状态**：激活 / 保存 / 删除环境只换 `collection` 与 `vars` 并刷新详情，不重置响应缓存、折叠、草稿和滚动位置。

---

## 1. 交互设计（TUI）

### 1.1 `V` 环境管理器浮层

按 `V` 打开（复用 `popup_pane` 铺满主体区域），打开时发 `Effect::ListEnvs` 刷新列表：

- `env_info.loaded == false`（首次打开）：浮层显示 `loading environments…`，除 `Esc` / `Ctrl+C` 外不响应任何键；`ListEnvs` 回执到达后进入可浏览态。
- `env_info.loaded == true`（已有缓存）：先用缓存展示列表，同时发 `ListEnvs` 刷新；刷新期间 `env_busy = true`，允许 `↑↓` 移动和 `Esc` 关闭，但 `Enter` / `e` / `a` / `d` 不生效（状态行提示 `env operation in progress`），回执到达后恢复（底部提示由 `working…` 恢复为键位提示）。

列表结构（行模型见 §3.2 `EnvRow`）：

```
┌─ env ────────────────────────────────────┐
│ > (none)                                 │
│   dev                          [active]  │
│   old                [active] [missing]  │
│   prod                                   │
│                                          │
│ ↑↓ pick  enter activate  e edit  a new   │
│ d delete  esc close                      │
└──────────────────────────────────────────┘
```

行规则：

- 第 0 行固定为 `(none)`，表示不激活任何环境（`active_env = None`）
- 若 `active_env` 指向不存在的文件：在 `(none)` 之后固定插入一行该名字，标 `[active] [missing]`，不崩溃；可用 `(none)` 清除，或按 `d` 删除该引用
- 其余行按名字排序的环境文件；当前 `active_env` 行显示 `[active]` 标记
- 读不出来的环境文件（坏 JSON / 读失败）仍列出，标 `[error]`；`e` 进入会报错，`d` 可删除重建
- 环境很多时列表只画光标附近的一窗（`visible_start(height)` 计算偏移），光标始终留在可视区内

**光标落点**：

- 打开时若缓存已经 `loaded`，光标直接落在 active 行（含 `[missing]`）；否则等首次 `ListEnvs` 回执（`loaded: false → true`）落到 active 行，没有 active 则留在 `(none)`。
- 后续刷新 `apply_info` 按“行身份”保留光标（同一 `EnvRow` 仍存在就停在那里，否则夹紧），不再把光标挪回 active 行，也不改当前 `mode`。

**Browse 模式键位**（仅在 `loaded == true` 时可浏览）：

| 键 | 动作 |
|---|---|
| `↑↓` / `j k` | 移动光标（夹在 `0 ..= rows.length() - 1`） |
| `Enter` / `Space` | 激活选中项：`NoEnv` 发 `Effect::ActivateEnv(None)`；`Env(name)` 发 `Effect::ActivateEnv(Some(name))`；`MissingEnv(name)` 只在状态行报 `env <name> is missing; choose (none) to clear`，不挂 effect；成功后关闭管理器并等回执 |
| `e` | 仅 `Env(name)` 且 `load_error == None` 时可用：关闭管理器，打开 `EnvEditorState`，标题 `env / <name>`，带 `baseline = entry.values 的 key 列表`；`MissingEnv` / 有 `load_error` 时只在状态行报错，管理器不关 |
| `a` | 进入新建名字输入：底部 `name: _`；`Enter` 校验后关闭管理器并打开编辑浮层（空内容，`baseline = []`）；`Esc` 返回列表 |
| `d` | 进入删除确认：`delete env <name>? y delete / esc cancel`；仅 `y` 发 `Effect::DeleteEnv(name)` 并回到 Browse。`MissingEnv` 行也允许 `d`（后端清掉指向缺失文件的 `active_env`，删文件本身是 no-op） |
| `Esc` | 关闭管理器（在途 effect 继续，回执回来后只更新缓存，不再动已关闭的管理器） |

**新建名字校验（TUI 先校验，后端 `check_env_name` 再兜底）**：

- 非空，长度 `1..64`
- 只允许小写 `[a-z0-9_-]`
- 不能与 `entries` 里已有环境重名（大小写不敏感；`MissingEnv` 的名字不在 `entries` 中，允许同名重新创建）
- 错误留在输入行下方红字，不关闭浮层、不挂 effect

**环境类 effect 串行**：

- `ListEnvs` / `ActivateEnv` / `SaveEnv` / `DeleteEnv` 任一在途时 `env_busy = true`；期间 `V` 不再打开管理器（状态行提示 `env operation in progress`），管理器和编辑器的提交动作都被忽略并提示，只允许 `Esc` 关闭浮层和 `↑↓` 浏览已有列表。
- 这样不会出现旧的 `ListEnvs` 回执覆盖新激活状态，也不会两个 `ActivateEnv` 并发写 `workspace.json`。

### 1.2 环境编辑浮层

复用 `EnvEditorState`，带 `target` 与 `baseline`：

- 工作区变量：标题 `env / workspace variables`，`Ctrl+S` 发 `Effect::SaveVariables(pairs, baseline)`
- 某个环境文件：标题 `env / <name>`，`Ctrl+S` 发 `Effect::SaveEnv(name, pairs, baseline)`
- 新建环境在编辑浮层按 `Esc` 取消时不落盘、不创建文件
- 其他键位不变：`Enter` 换行、方向/Home/End/Backspace/Delete、字符输入、`Esc` 取消、`Ctrl+S` 保存

**编辑器文本格式（保证往返不丢值）**：

- 一行 `KEY=VALUE`；空行与 `#` 开头的行跳过；没有 `=` 或 key 为空的行跳过；key 去首尾空白
- value 解析：以 `"` 开头的按双引号字符串解析，支持 `\\` / `\"` / `\n` / `\r` / `\t`（未闭合引号按普通文本处理）；否则先 trim 再去掉成对 `'...'`；值里的 `=` 原样保留；同 key 多行只认最后一次
- `format_env_lines` 写出：key 必须可表示（非空、不含 `=` / `\n` / `\r`、首尾无空白、不以 `#` 开头），不可表示的 pair 跳过；value 含 `\n` / `\r` / `\t`、首尾空白、或以 `"` / `'` 开头时写成双引号并转义 `\\` / `\"` / `\n` / `\r` / `\t`；其他原样输出（空值就是 `key=`）。保证 `parse_env_lines(format_env_lines(pairs)) == pairs`（对可表示的 key）
- 打开编辑器时 `baseline` 只包含实际展示在文本里的启用变量 key：不可表示的 key 与 `disabled` 变量不展示、也不进 baseline，保存时由合并规则原样保留

### 1.3 状态行消息

- 激活成功：`active env: <name>` / `env: none`
- 保存环境：`saved env <name> (<n> variables)`（`n` = 保存后启用的变量数）
- 删除环境：`deleted env <name>`
- 环境操作在途时的忽略提示：`env operation in progress`
- 缺失环境行按 `Enter`：`env <name> is missing; choose (none) to clear`
- 后端失败：`EffectOutcome::env_failed(op, message)` / `failed(message)`，状态行标红
- 无工作区 / 终端太小：沿用 `refuse_no_workspace("env")` / `refuse_small_terminal("env")`

---

## 2. 数据与 Workspace 层

### 2.1 `workspace/env.mbt`

新增高层保存方法，避免 cmd 层自己拼 JSON：

```moonbit
pub async fn save_env_variables(
  root : String,
  name : String,
  pairs : Array[(String, String)],
  baseline~ : Array[String] = [],
) -> EnvFile raise WorkspaceError
```

行为：

1. `check_env_name(name)`
2. 文件已存在 → `load_env(root, name)`（坏文件直接把错误抛给上层，不偷偷覆盖）；不存在 → `EnvFile::new(name, [])`
3. 用 `@collection.merge_variables(existing.values, pairs, baseline~)` 合并变量，保留原有 `type_` / `disabled` / `extra`（删除语义见 §2.2；`baseline` 默认空数组 = 不做删除）
4. 保留 `existing.extra`（环境文件顶层未知字段）
5. `save_env(root, EnvFile{ name, values: merged, extra: existing.extra })`（同包可直接构造）
6. 返回保存后的 `EnvFile`

说明：

- 新建环境时 `baseline` 传 `[]`，`pairs` 里的 key 全部按“新 key”追加
- 编辑器保存必须把打开时的启用 key 列表作为 `baseline` 传进来；磁盘在编辑器打开后新增的变量（不在 baseline）不会被当成用户删除
- `save_variables`（`cmd/mpost/backend.mbt`）同样把 baseline 传给 `merge_variables`，让 `v` 编辑器删掉的行真的删除；`baseline` 不传的旧调用保持“不删除”的兼容行为
- 已知限制（保持现状）：`v` 编辑器里来自导入源快照的变量不在 `ws.variables` 中，删掉对应行不会删除快照变量

### 2.2 `merge_variables` 合并语义修正（`collection/build.mbt`）

当前 `merge_variables` 会保留所有未出现的旧变量，导致在编辑器里删掉一行后变量仍然存在。已改为带基线的合并：

```moonbit
pub fn merge_variables(
  existing : Array[Variable],
  pairs : Array[(String, String)],
  baseline~ : Array[String] = [],
) -> Array[Variable]
```

规则：

| 旧变量状态 | key 在 `pairs` 中 | key 不在 `pairs` 中 |
|---|---|---|
| `disabled` | 更新 value 并置 `disabled = false`（显式写回即启用），保留 `type_` / `extra` | 原样保留（编辑器不展示） |
| 启用 | 更新 value，保留 `type_` / `disabled` / `extra` | 若 key 在 `baseline` 中 → 删除（用户删了这行）；若不在 `baseline` 中 → 原样保留（磁盘新增 / 未展示，避免误删） |

- `pairs` 里出现 `existing` 没有的 key：追加到末尾 `Variable::new(key, value)`；`pairs` 内同 key 重复时后者胜（`parse_env_lines` 已去重，函数本身也取最后一次）
- 新增 `pub fn Variable::with_disabled(self : Variable, disabled : Bool) -> Variable` 用于重新启用且保留其余字段
- `baseline` 默认 `[]` 时不会删除任何旧变量：现有 `collection/persist_test.mbt` 两次不传 baseline 的断言继续成立；删除语义由新测试显式传 `baseline` 覆盖
- 同步更新了 `collection/build.mbt` 注释、`cmd/mpost/backend.mbt` 的 `save_variables` 调用与 `collection/persist_test.mbt`

### 2.3 环境名规则与错误文案

`workspace/env.mbt` 新增：

```moonbit
pub fn is_valid_env_name(name : String) -> Bool
// 长度 1..64，仅 [a-z0-9_-]

pub fn check_env_name(name : String) -> Unit raise WorkspaceError
// 不合法抛 InvalidId(id~)
```

使用范围：

- `save_env` / `load_env` / `remove_env` / `save_env_variables` 用 `check_env_name`
- `list_env_names` 只列 `.json` 且 stem 通过 `is_valid_env_name` 的文件（排序）；并标记为 `noraise`
- `load_env_opt` 先检查 `is_valid_env_name`，不合法返回 `None`
- `Workspace::from_json` 读 `active_env` 改用 `is_valid_env_name`，非法名字照旧当 `None`
- 请求 id 的 `check_id` 规则不变（`[A-Za-z0-9_-]`）
- TUI 的 `valid_env_name` 用同一套小写规则（tui 不依赖 workspace 包）

`workspace/error.mbt`：`InvalidId` 文案改为中性的 `invalid id: "..."`（测试只匹配变体）。

---

## 3. TUI 包改动

### 3.1 `tui/env_editor.mbt`

```moonbit
#derive(Eq, Debug)
pub(all) enum EnvTarget {
  Workspace
  EnvFile(String)
}

#derive(Eq, Debug)
pub(all) struct EnvEditorState {
  target : EnvTarget
  /// 打开编辑器时实际展示的启用变量 key（保存时作为删除基线）
  baseline : Array[String]
  buf : TextBuffer
}
```

- `EnvEditorState::from_variables(variables)`：`target = Workspace`，`baseline` = 可表示且启用的 key，文本 `format_env_lines`
- `EnvEditorState::from_env_pairs(name, pairs)`：`target = EnvFile(name)`，`baseline = pairs 的 key`，文本由 `format_env_lines(pairs)` 生成
- `pub fn valid_env_name(name : String) -> Bool`（小写规则）
- `parse_env_lines` / `format_env_lines` 按 §1.2 的引号与转义规则实现（`format_env_lines` 跳过不可表示的 key）

### 3.2 新增 `tui/env_manager.mbt`

所有类型派生 `Eq, Debug`（满足 `Frame` 的 `#derive(Debug)`；`EnvEntry` 存展示用键值对而不是没有 `Debug` 的 `@collection.Variable`）：

```moonbit
#derive(Eq, Debug)
pub(all) enum EnvRow {
  NoEnv
  Env(String)
  MissingEnv(String)
}

#derive(Eq, Debug)
pub(all) struct EnvEntry {
  name : String
  values : Array[(String, String)]
  load_error : String?
}

#derive(Eq, Debug)
pub(all) struct EnvInfo {
  active : String?
  entries : Array[EnvEntry]
  loaded : Bool
}

#derive(Eq, Debug)
pub(all) enum EnvManagerMode {
  Browse
  NewName(TextBuffer)
  ConfirmDelete(String)
}

#derive(Eq, Debug)
pub(all) struct EnvManagerState {
  mut envs : EnvInfo
  mut cursor : Int32
  mut mode : EnvManagerMode
  mut error : String?
}
```

方法：

- `EnvInfo::empty()`：`{ active: None, entries: [], loaded: false }`
- `EnvInfo::new(active, entries, loaded~ = true)` / `EnvInfo::entry_for(name)`
- `EnvManagerState::from_info(info)`：按 `info` 建行；若 `info.loaded`，初始光标就放到 active 对应行（含 `MissingEnv`）
- `rows()`：`NoEnv` 固定第 0 行；若 active 非空且 entries 里没有同名项，第 1 行插 `MissingEnv(active)`；其后是 `Env(name)`
- `selected_row()` 直接返回 `EnvRow`
- `move_by(delta)`：夹在 `0 ..= rows.length() - 1`
- `apply_info(info)`：更新 `envs`；首次 `loaded: false → true` 光标落到 active 行，否则按当前行身份保留、找不到再夹紧；**不修改 `mode`**
- `visible_start(height)`：长列表可见窗口起点（渲染直接用）
- `begin_new()` / `begin_delete(name)` / `cancel_mode()`
- `env_name_error(name)`：校验新建名字（空 / 超长 / 非小写字符集 / 与已有重名，大小写不敏感）
- 文本模式输入用 `TextBuffer` 完成

### 3.3 `tui/effect.mbt`

新增 / 修改 `Effect` 分支：

```moonbit
ListEnvs
ActivateEnv(String?)                                       // None = 清 active_env
SaveEnv(String, Array[(String, String)], Array[String])    // name, pairs, baseline
DeleteEnv(String)
SaveVariables(Array[(String, String)], Array[String])      // 新增 baseline
```

环境回执类型：

```moonbit
#derive(Eq, Debug)
pub(all) enum EnvOp {
  ListOp
  ActivateOp
  SaveOp
  DeleteOp(String)
}

#derive(Eq, Debug)
pub(all) struct EnvOutcome {
  op : EnvOp
  info : EnvInfo?   // 成功最新列表；失败 None 沿用旧缓存
}
```

修改 `EffectOutcome`：

```moonbit
pub(all) struct EffectOutcome {
  collection : @collection.Collection?
  files : Array[String]
  directory : String
  message : String
  error : String?
  focus_id : String?
  envs : EnvOutcome?   // 新增；None = 非环境 effect
}
```

- `EffectOutcome::done` 增加 `envs~ : EnvOutcome? = None`
- `failed` / `listing` / `listing_in` 填 `envs: None`
- 新增 `EffectOutcome::env_failed(op, message)`：`error = Some(message)` 且 `envs = Some({ op, info: None })`，失败也能清 `env_busy`
- `is_write_effect`：`ActivateEnv` / `SaveEnv` / `DeleteEnv` / `SaveVariables` 为写盘 effect；`ListEnvs` 否

### 3.4 `tui/app.mbt`

**AppState 新增字段**：

```moonbit
mut env_manager : EnvManagerState?
mut env_info : EnvInfo
mut env_busy : Bool
```

`AppState::new` 初始化为 `None` / `EnvInfo::empty()` / `false`。

**新增/修改方法**：

- `open_env_manager()`（`V`）：检查 `has_workspace` / `modal_fits`；`env_busy` 为真则状态行提示并返回；`env_manager = from_info(env_info)`；`env_busy = true`；`pending_effect = ListEnvs`
- `open_env_editor()`（`v`，target = Workspace）
- `open_named_env_editor(name)`：按 `EnvRow::Env(name)` 找 entry；`load_error` 非空状态行报错并留在管理器；否则关闭管理器并打开 `from_env_pairs(name, entry.values)`
- `new_env_editor(name)`：关闭管理器，打开 `from_env_pairs(name, [])`
- `activate_env_selected()`：按 `selected_row()` 分派 `ActivateEnv(None)` / `ActivateEnv(Some(name))` / `MissingEnv` 报错；成功后关闭管理器、置 `env_busy`
- `confirm_env_delete(name)`：清 mode 回 Browse、置 `env_busy`、挂 `DeleteEnv(name)`
- `confirm_env()`：`Workspace` → `SaveVariables(pairs, baseline)`；`EnvFile(name)` → `SaveEnv(name, pairs, baseline)` 并置 `env_busy`
- `apply_effect_outcome`：
  - `outcome.envs is Some(result)` → `env_busy = false`；成功 `info` 更新缓存并 `manager.apply_info(info)`；`ListOp` 首次加载失败时关闭管理器
  - `outcome.envs` 带 collection（激活 / 保存 / 删除环境）→ `replace_env_collection(collection)`（只换 collection / vars 并 `refresh_details()`，保留 view / responses / 折叠 / 草稿 / 滚动）；其他走原 `replace_collection`
- `handle_paste`：`env_manager` 为 `NewName` 时滤掉换行插入；其他模式直接 return 吞掉，不落到 curl 粘贴分支
- `handle_mouse`：`env_manager is Some(_)` 时拦截

### 3.5 `tui/keys.mbt`

- `Action::ManageEnvs`；`Char('V') => Action::ManageEnvs`；`apply_action` 调 `open_env_manager()`
- `handle_text_mode` 顺序：`confirm_quit` → 请求 `confirm_delete` → **`env_manager`** → `env_editor` → 其他模态
  - `ConfirmDelete(name)`：`y`（无 ctrl）且 `!env_busy` 时 `confirm_env_delete`；其他键取消回 Browse
  - `NewName(buf)`：文本编辑键 + `Enter` 校验（`env_name_error` 非空留红字；合法开空编辑器）；`Esc` 回 Browse；Ctrl 组合键忽略
  - `Browse`：`↑↓/jk` 移动（`loaded == false` 忽略）；`Enter/Space` 激活；`e` 编辑（`MissingEnv` / 坏行报错）；`a` 新建；`d` 删除确认；`Esc` 关闭；提交动作在 `env_busy` 时提示忽略
- `env_editor` 分支 `Ctrl+S` 调 `confirm_env()`

### 3.6 `tui/render.mbt` / `tui/overlay.mbt`

- `Frame` 新增 `env_manager : EnvManagerState?` 与 `env_busy : Bool`
- `draw` 画 `draw_env_manager`（与 env_editor 模态互斥）
- `draw_env_editor` 标题按 target：`Workspace` → `env / workspace variables`；`EnvFile(name)` → `env / <name>`
- `draw_env_manager`：标题 `env`；loading 状态；按 `rows()` / `visible_start` 画可见行与 `[active]` / `[missing]` / `[error]`；`NewName` 显示 `name: <buf>_` 与红字；`ConfirmDelete` 显示确认文案；底部提示按模式切换，`env_busy` 时显示 `working…`
- `status_hint_spans` 增加 env manager 提示；`draw_help` 的 work 行加入 `V envs`；`cursor_cell_for` 的 `overlay_open` 加上 `frame.env_manager is Some(_)`
- 测试里所有手工 `Frame` 字面量补了 `env_manager` / `env_busy`

---

## 4. `cmd/mpost/backend.mbt` 后端实现

### 4.1 效果处理分支

| Effect | 行为 |
|---|---|
| `ListEnvs` | `list_envs(root)`：`env_info(root)` 取 active + 每个环境文件；每个名字 `try load_env`，成功取启用变量转成 `(key, value)` pairs，失败填 `load_error = Some(error_text)`；`loaded = true`；返回 `done(envs=Some({ op: ListOp, info: Some(info) }))` |
| `ActivateEnv(None)` | `ws.with_active_env(None)` + `save_workspace` → `reload_collection` → `env_info` → `done(collection, envs={ op: ActivateOp, info: Some(info) }, message="env: none")` |
| `ActivateEnv(Some(name))` | `load_env(root, name)` 校验合法且可读；写 `workspace.json.active_env`；`reload_collection`；`env_info`；`done(..., message="active env: <name>")` |
| `SaveEnv(name, pairs, baseline)` | `@workspace.save_env_variables(root, name, pairs, baseline~)` → `reload_collection` → `env_info` → `done(..., op: SaveOp, message="saved env <name> (<N> variables)")`（`N` = 保存结果启用变量数） |
| `DeleteEnv(name)` | 先 `remove_env(root, name)`；若 `ws.active_env == Some(name)` 再 `save_workspace(root, ws.with_active_env(None))`；`reload_collection`；`env_info`；`done(..., op: DeleteOp(name), message="deleted env <name>")` |

错误处理：环境类 effect 用 `EffectOutcome::env_failed(op, @workspace.error_text(err))`（带 `EnvOutcome { op, info: None }`）；其他仍用 `failed(...)`。

`save_variables(root, pairs, baseline)` 同样调用 `merge_variables(ws.variables, pairs, baseline~)`。

### 4.2 辅助函数

```moonbit
async fn env_info(root : String) -> @tui.EnvInfo raise @workspace.WorkspaceError
fn enabled_pairs(values : Array[@collection.Variable]) -> Array[(String, String)]
```

- `ws = ensure_workspace(root)`；`names = list_env_names(root)`
- 每个 name 用 `try load_env(root, name)`（不用 `load_env_opt`，后者吞错误拿不到 `load_error` 文案）：成功收集启用 pairs，失败填 `load_error`
- 返回 `{ active: ws.active_env, entries, loaded: true }`
- TUI 不碰磁盘的分层保持不变

---

## 5. 测试计划（已补充）

### 5.1 workspace / collection 单测

- `collection/persist_test.mbt`：现有不传 baseline 的合并测试继续通过；新增 baseline 删除、`disabled` 重新启用保留元数据、磁盘新增保留、disabled 未提交保留、pairs 同 key 后者胜
- `workspace/env_test.mbt`：新增 `save_env_variables` 新建/编辑保留 `extra` 与变量元数据、baseline 删除与磁盘新增保留、不传 baseline 不删除、坏 JSON 不覆盖、disabled 同名写入启用、环境名小写规则与 `list_env_names` / `active_env` 校验

### 5.2 TUI 单测（新增 `tui/env_manager_test.mbt`）

- `V` 打开管理器发 `ListEnvs`；首次加载显示 loading 且忽略 `Enter/e`；回执后光标落 active 行
- 行模型含 `(none)` / `MissingEnv` / 最后一行边界；缺失行 Enter/e 报错、d + y 发 `DeleteEnv`
- 激活 / 切回 `(none)`；在途时重复提交被忽略并提示；成功回执清 busy、更新提示消息
- `e` 打开 `EnvFile` target 与 baseline，`Ctrl+S` 发 `SaveEnv`；坏文件行报错不关管理器
- `a` 校验非法大写 / 重名 / 合法新建空编辑器
- `d` 确认只有 `y` 提交、取消；刷新回执不改确认模式
- 失败回执（`env_failed`）清 busy、保留旧缓存；首次 ListEnvs 失败关闭管理器
- 粘贴/鼠标：Browse 吞粘贴不触发 curl 导入；NewName 去换行；鼠标不穿透
- 环境回执带 collection 只更新 collection/vars 并刷新详情（断言详情 URL 插值变化），保留折叠状态
- `parse_env_lines` / `format_env_lines` 往返（空格 / 引号 / 换行 / 制表 / 反斜杠 / `=` / 空值、不可表示 key 跳过）
- `v` 工作区变量携带 baseline 发 `SaveVariables(pairs, baseline)`
- render：loading、列表、`[active]` / `[error]` / `[missing]`、新建输入、删除确认、`env / dev` 编辑标题
- `tui/app_wbtest.mbt` 新增 `is_write_effect` 对 `ListEnvs` / `ActivateEnv` / `SaveEnv` / `DeleteEnv` / `SaveVariables` 的分类断言

### 5.3 后端单测（新增 `cmd/mpost/env_backend_wbtest.mbt`）

- `ListEnvs` 返回 `loaded`、active、启用 pairs、`disabled` 不展示、坏文件带 `load_error` 文案
- `ActivateEnv` 写 `active_env`、collection `env_variables` 更新、`None` 清除、缺失/非法/坏文件失败且带 `ActivateOp`
- `SaveEnv` 基线删除/元数据保留/磁盘新增保留/新建/坏文件不覆盖/非法名字；active 保存立刻反映到 collection
- `DeleteEnv` 删非 active 不影响 active；删 active 清 `active_env`；缺失不报错
- `SaveVariables` 带 baseline 删除并正确启用 disabled 项

### 5.4 pty 端到端（`tests/workspace_cli_test.mbt`）

新增用例 `ws: V 环境管理器 新建/激活/切换/删除 端到端`：

- 初始工作区变量插值 → `V` 打开管理器 → `a` 新建 `dev` 写入 `baseUrl=http://127.0.0.1:4321`
- 激活 dev 写 `workspace.json.active_env`；切回 `(none)` 清 `active_env`
- 再激活 dev，新建 `prod`，`d` + `y` 删除非 active 的 prod
- 删除 active 的 dev 后文件消失且 `active_env` 被清空
- 现有 `v` 工作区变量编辑用例与 `active_env` 启动插值用例保持通过

---

## 6. 文档与接口生成

- `docs/keymap.md`：`v` 明确为工作区变量；新增 `V` 环境管理器键位与模态说明
- `docs/design.md`：§4.7 补充环境名小写规则、baseline 合并语义、环境管理器 / effect 串行 / 删除 active 处理；§5.1 从“尚未实现”移除环境变量文件（保留请求历史）
- `README.mbt.md`：核心功能与常用操作补充 `V` 环境管理器
- `tui/render.mbt` 帮助浮层文案同步（`V envs`）
- 生成接口已更新：`collection.merge_variables` 带 `baseline~`、`Variable::with_disabled`；`workspace.is_valid_env_name` / `check_env_name` / `save_env_variables`；`tui.EnvTarget` / `EnvRow` / `EnvEntry` / `EnvInfo` / `EnvManagerMode` / `EnvManagerState` / `EnvOp` / `EnvOutcome` / `Effect` / `EffectOutcome` 等

---

## 7. 验收与验证

1. `moon check --deny-warn` 通过
2. 受影响包单测：`collection` / `workspace` / `tui` / `cmd/mpost`
3. pty 端到端：`tests/workspace_cli_test.mbt` 新增 env 用例 + 现有用例
4. `moon fmt` 已执行
5. 完整 `moon test --target native` 按 README 执行

**验收标准**：

- `V` 能完成新建 / 编辑 / 激活 / 切换 `(none)` / 删除环境文件；首次打开加载完成前不会误发 `ActivateEnv(None)`
- 环境类 effect 串行，在途时重复操作被安全忽略；失败也能恢复可操作状态
- 切换或编辑当前环境后无需重启，请求里的 `{{var}}` 立即使用新值；已收响应、折叠状态不因切换环境丢失
- 保存按 baseline 删除：编辑器里删掉的启用变量会删除，`disabled` 变量保留，磁盘新增未展示变量不丢；同名 `disabled` 写入时更新并启用
- `.mpost/env/<name>.json` 的未知字段、变量 `type_` / `disabled` / `extra` 不丢
- 编辑器文本含空格 / 引号 / 换行 / 反斜杠时保存往返值不丢
- 环境名只接受小写 `[a-z0-9_-]`；`missing` active 环境显示 `[missing]` 且可清除或删除引用
- `workspace.json.active_env` 与文件系统一致；删除 active 环境会清空它
- `mpost run` 无参继续自动使用 `active_env`
- 现有 `v` 工作区变量编辑（含基线删除）、导入、请求编辑等行为不回退
- 所有测试通过、`moon check --deny-warn` 无告警

---

## 8. 已确认的规则

1. **键位**：保留 `v` 编辑工作区变量，新增 `V` 管理环境文件。
2. **删除语义**：采用 baseline 合并：编辑器只删除“基线里有、pairs 里没有”的启用变量；`disabled` 未见保留、同名在 pairs 里则更新并启用；`baseline` 不传保持旧语义（不删除）。
3. **环境名**：统一小写 `[a-z0-9_-]`，新建与后端保存都校验，读取 `active_env` 用同一规则；TUI 查重按小写比较。
4. **切换环境不重置请求状态**：`replace_env_collection` 只换 `collection` / `vars` 并刷新详情，保留响应缓存、折叠、草稿和滚动位置。
5. **环境 effect 串行与回执标识**：`env_busy` 保证同时只一个环境类 effect 在途；`EffectOutcome.envs` 带 `EnvOp` 与可选 `EnvInfo`，失败走 `env_failed` 也能清 busy、保留旧缓存。
