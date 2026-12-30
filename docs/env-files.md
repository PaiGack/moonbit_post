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

---

## 1. 交互设计（TUI）

### 1.1 `V` 环境管理器浮层

按 `V` 打开（复用 `popup_pane` 铺满主体区域），打开时发 `Effect::ListEnvs` 刷新列表，先用缓存展示、回来后更新。

列表结构：

```
┌─ env ────────────────────────────────────┐
│ > (none)                                 │
│   dev                          [active]  │
│   prod                                   │
│                                          │
│ ↑↓ pick  enter activate  e edit  a new   │
│ d delete  esc close                      │
└──────────────────────────────────────────┘
```

- 第 0 行固定为 `(none)`，表示不激活任何环境（`active_env = None`）
- 后续行按名字排序的环境文件
- 当前 `active_env` 行显示 `[active]` 标记
- 如果 `active_env` 指向不存在的文件：不崩溃，列表里保留该名字并标 `[missing]`，提示可用 `(none)` 清除；进入编辑时显示错误

**Browse 模式键位**：

| 键 | 动作 |
|---|---|
| `↑↓` / `j k` | 移动光标 |
| `Enter` / `Space` | 激活选中项：`(none)` 发 `Effect::ActivateEnv(None)`；环境行发 `Effect::ActivateEnv(Some(name))`；关闭管理器并等回执 |
| `e` | 编辑选中的环境文件：关闭管理器，打开 `EnvEditorState`，标题 `env / <name>`；变量不可读时只在状态行报错 |
| `a` | 进入新建名字输入：底部 `name: _`；`Enter` 校验后关闭管理器并打开编辑浮层（空内容）；`Esc` 返回列表 |
| `d` | 进入删除确认：`delete env <name>? y delete / esc cancel`；仅 `y` 发 `Effect::DeleteEnv(name)` |
| `Esc` | 关闭管理器 |

**新建名字校验（TUI 先校验，后端 `check_id` 再兜底）**：

- 非空，长度 `1..64`
- 只允许 `[A-Za-z0-9_-]`
- 不能与已有环境重名
- 错误留在输入行下方红字，不关闭浮层、不挂 effect

### 1.2 环境编辑浮层

复用现有 `EnvEditorState`，增加 `target`：

- 工作区变量：标题保持 `env / workspace variables`，`Ctrl+S` 仍发 `Effect::SaveVariables`
- 某个环境文件：标题 `env / <name>`，`Ctrl+S` 发 `Effect::SaveEnv(name, pairs)`

其他键位不变：`Enter` 换行、方向/Home/End/Backspace/Delete、字符输入、`Esc` 取消、`Ctrl+S` 保存。新建环境在编辑浮层按 `Esc` 取消时不落盘、不创建文件。

### 1.3 状态行消息

- 激活成功：`active env: <name>` / `env: none`
- 保存环境：`saved env <name> (<n> variables)`
- 删除环境：`deleted env <name>`
- 后端失败：`EffectOutcome::failed(message)`，状态行标红
- 无工作区 / 终端太小：沿用 `refuse_no_workspace("env")` / `refuse_small_terminal("env")`

---

## 2. 数据与 Workspace 层

### 2.1 `workspace/env.mbt`

新增一个高层保存方法，避免 cmd 层自己拼 JSON：

```moonbit
pub async fn save_env_variables(
  root : String,
  name : String,
  pairs : Array[(String, String)],
) -> EnvFile raise WorkspaceError
```

行为：

1. `check_id(name)`
2. 文件已存在 → `load_env(root, name)`（坏文件直接把错误抛给上层，不偷偷覆盖）；不存在 → `EnvFile::new(name, [])`
3. 用 `@collection.merge_variables(existing.values, pairs)` 合并变量，保留原有 `type_` / `disabled` / `extra`
4. 保留 `existing.extra`（环境文件顶层未知字段）
5. `save_env(root, EnvFile{ name, values: merged, extra: existing.extra })`
6. 返回保存后的 `EnvFile`

如果外部包不能直接构造 `EnvFile`，同文件补 `EnvFile::with_values` / `with_extra` 构造器。

### 2.2 `merge_variables` 删除语义修正

当前 `merge_variables` 会保留所有未出现的旧变量，导致在编辑器里删掉一行后变量仍然存在。

调整为：

- 旧变量是 `disabled`：编辑器不展示 → 原样保留
- 旧变量启用且出现在新 pairs 中：只换 value，保留元数据
- 旧变量启用且不在 pairs 中：视为用户删除了这一行 → 删除
- 新 key：追加末尾

同步更新 `collection/persist_test.mbt` 和 `collection/build.mbt` 注释。现有测试仍应通过，因为其中未出现的是 `disabled: true` 的变量。

### 2.3 `workspace/error.mbt`

`InvalidId` 的错误文案 `invalid request id` 对 env 名字有点误导，可改成中性的 `invalid id: "..."`（现有测试只匹配变体，不依赖文案）。如果不想改文案也可以让 TUI 先拦住。

---

## 3. TUI 包改动

### 3.1 `tui/env_editor.mbt`

新增：

```moonbit
#derive(Eq, Debug)
pub(all) enum EnvTarget {
  Workspace
  EnvFile(String)
}

pub(all) struct EnvEditorState {
  target : EnvTarget
  buf : TextBuffer
}
```

- 保留 `EnvEditorState::from_variables(variables)`，默认 `target = Workspace`（现有调用和测试不用改）
- 新增 `EnvEditorState::from_env_variables(name, variables)`，生成 `EnvFile(name)` target
- 新增 `valid_env_name(name : String) -> Bool`，与 workspace `is_valid_id` 同一套规则（tui 不依赖 workspace 包）
- `parse_env_lines` / `format_env_lines` 不变

### 3.2 新增 `tui/env_manager.mbt`

定义：

```moonbit
pub(all) struct EnvEntry {
  name : String
  values : Array[@collection.Variable]
  load_error : String?
}

pub(all) struct EnvInfo {
  active : String?
  entries : Array[EnvEntry]
}

pub(all) enum EnvManagerMode {
  Browse
  NewName(TextBuffer)
  ConfirmDelete(String)
}

pub(all) struct EnvManagerState {
  envs : EnvInfo
  mut cursor : Int32
  mut mode : EnvManagerMode
  mut error : String?
}
```

方法：

- `EnvInfo::empty()`
- `EnvManagerState::from_info(info)`：光标默认放到 active 行；active 不存在时放到 `(none)`
- `move(delta)`：在 `0..entries.length()` 间移动
- `selected_name() -> String?`：row 0 返回 `Some("")` 或单独 `SelectedEnv::None / Name`；建议用小的 enum 避免空串歧义
- `begin_new()` / `begin_delete()` / `cancel_mode()`
- `apply_info(info)`：刷新列表并夹紧光标，保留当前模式（用于删除回执刷新）
- 文本模式辅助：插入/退格/光标移动

### 3.3 `tui/effect.mbt`

新增 `Effect` 分支：

```moonbit
ListEnvs
ActivateEnv(String?)            // None = 清除 active_env
SaveEnv(String, Array[(String, String)])
DeleteEnv(String)
```

新增 `EnvInfo` 相关传回字段，修改 `EffectOutcome`：

```moonbit
pub(all) struct EffectOutcome {
  collection : @collection.Collection?
  files : Array[String]
  directory : String
  message : String
  error : String?
  focus_id : String?
  envs : EnvInfo?               // 新增；None = 不改环境缓存
}
```

- `EffectOutcome::done` 增加 `envs~ : EnvInfo? = None` 参数
- `failed` / `listing` / `listing_in` 填 `envs: None`
- `is_write_effect`：`ActivateEnv` / `SaveEnv` / `DeleteEnv` 为写盘 effect（受取消保护），`ListEnvs` 否

### 3.4 `tui/app.mbt`

**AppState 新增字段**：

```moonbit
mut env_manager : EnvManagerState?
mut env_info : EnvInfo          // 缓存，用于打开管理器时立即展示
```

`AppState::new` 初始化 `env_manager: None`、`env_info: EnvInfo::empty()`。

**新增/修改方法**：

- `open_env_manager()`（`V` 触发）
  - 检查 `has_workspace` / `modal_fits`
  - `env_manager = Some(EnvManagerState::from_info(self.env_info))`
  - `pending_effect = Some(Effect::ListEnvs)`
- `open_env_editor()`（`v` 保持原样，target = Workspace）
- `open_named_env_editor(name)`：从 `env_manager` 当前 entries 找对应 `values`，打开 `EnvEditorState::from_env_variables(name, values)`；找不到或 `load_error` 非空则状态行报错
- `confirm_env()`：
  - 取 editor target
  - `Workspace` → `Effect::SaveVariables(pairs)`（原逻辑）
  - `EnvFile(name)` → `Effect::SaveEnv(name, pairs)`
  - 关闭 `env_editor`，状态行 `saving env...`
- `apply_effect_outcome`：
  - 若 `outcome.envs is Some(info)`：
    - `self.env_info = info`
    - 若 `env_manager is Some(manager)` 则 `manager.apply_info(info)`，如果是删除确认回执回到 Browse
  - collection 替换逻辑保持：`replace_collection` 会重建 `vars`，所以激活环境 / 保存激活环境后插值立即变化
- `handle_paste`：环境管理器新建名字输入时把粘贴文本滤掉换行后插入；其他 mode 忽略；env_editor 分支保留现有行为
- `handle_mouse`：`env_manager is Some(_)` 时拦截鼠标，不穿透

### 3.5 `tui/keys.mbt`

- `Action` 新增 `ManageEnvs`，`action_of_key` 中 `Char('V') => Action::ManageEnvs`
- `apply_action` 中 `Action::ManageEnvs => state.open_env_manager()`
- `handle_text_mode` 在 `env_editor` 之前处理 `state.env_manager`：
  - `ConfirmDelete(name)`：仅 `y` 确认并挂 `Effect::DeleteEnv(name)`、回到 Browse；其他键取消
  - `NewName(buf)`：文本编辑键 + `Enter` 校验（非法/重名 → `manager.error = Some(...)`）；合法 → 关闭 manager，打开新的命名环境编辑器；`Esc` 回 Browse
  - `Browse`：`↑↓/jk`、`Enter/Space` 激活、`e` 编辑、`a` 新建、`d` 删除、`Esc` 关闭
  - Ctrl+C 仍按现有文本态逻辑直接退出
- `env_editor` 分支：`Ctrl+S` 调 `confirm_env()`，其余不变

### 3.6 `tui/render.mbt` / `tui/overlay.mbt`

- `Frame` 新增 `env_manager : EnvManagerState?`
- `draw` 在 `env_editor` 附近画 `draw_env_manager`（顺序保证不重叠：一次只开一个模态）
- `draw_env_editor`：
  - 标题按 target：`Workspace` → `env / workspace variables`；`EnvFile(name)` → `env / <name>`
  - 其余排版不变
- 新增 `draw_env_manager`：
  - 标题 `env`
  - 行：`> (none)` / `  dev  [active]` / `  prod`
  - `NewName` 模式：显示 `name: <buf>_` 和错误红字
  - `ConfirmDelete` 模式：显示确认文案
  - 底部提示按模式切换
- `status_hint_spans`：新增 env manager 提示
- `draw_help`：`work` 行加入 `V envs`
- `cursor_cell_for`：`overlay_open` 加上 `frame.env_manager is Some(_)`
- 更新所有测试里手工构造的 `Frame` 字面量，补 `env_manager: None`

---

## 4. `cmd/mpost/backend.mbt` 后端实现

### 4.1 新增 effect 处理分支

| Effect | 行为 |
|---|---|
| `ListEnvs` | `list_envs(root)`：`ensure_workspace` → `ws.active_env` + `list_env_names(root)`；每个名字尝试 `load_env_opt`，成功收集 `values`，失败记录 `load_error`；返回 `EffectOutcome::done(envs=Some(info))` |
| `ActivateEnv(None)` | `ws.with_active_env(None)` + `save_workspace` → `reload_collection` → `env_info` → `done(collection, envs, message="env: none")` |
| `ActivateEnv(Some(name))` | 校验 `name` 合法并 `load_env(root, name)` 确认可读（缺失/坏文件返回 failed）；写 `workspace.json` 的 `active_env`；`reload_collection`；返回 `envs` 和 `message="active env: name"` |
| `SaveEnv(name, pairs)` | `@workspace.save_env_variables(root, name, pairs)` → `reload_collection`（激活环境立刻生效；非激活环境也刷新无害）→ `env_info` → `done(collection, envs, message="saved env name (N variables)")` |
| `DeleteEnv(name)` | 若 `ws.active_env == Some(name)` 先清 `active_env` 并 `save_workspace`；`remove_env(root, name)`；`reload_collection`；返回 `envs` 和 `message="deleted env name"` |

所有错误统一 `catch { err => EffectOutcome::failed(@workspace.error_text(err)) }`。

### 4.2 辅助函数

```moonbit
async fn env_info(root : String) -> @tui.EnvInfo raise @workspace.WorkspaceError
```

- `ws = ensure_workspace(root)`
- `names = @workspace.list_env_names(root)`
- 每个 name：`try load_env` 成功填 `values`，失败填 `load_error=Some(@workspace.error_text(err))`
- `active = ws.active_env`
- 返回 `EnvInfo`

注意 TUI 包不碰磁盘的分层保持不变；所有读写仍只在 `cmd/mpost` 后端。

---

## 5. 测试计划

### 5.1 workspace / collection 单测

- `workspace/env_test.mbt`：
  - `save_env_variables` 新建文件
  - 编辑已有文件保留 `extra`、变量 `type_` / `disabled` / `extra`
  - 删除已启用变量行会真正删除；disabled 变量保留
  - 坏 JSON 已存在文件 → 报错不覆盖
  - 非法名字 → `InvalidId`
- `collection/persist_test.mbt`：
  - 更新/新增 `merge_variables` 删除语义测试

### 5.2 TUI 单测（新增 `tui/env_manager_test.mbt`）

- `V` 打开管理器并挂 `Effect::ListEnvs`
- `apply_effect_outcome(envs=...)` 后列表出现环境名和 `[active]`
- `↑↓` 移动；`Enter` 在环境行挂 `Effect::ActivateEnv(Some("dev"))`，在 `(none)` 挂 `ActivateEnv(None)`
- `e` 打开 `EnvEditorState`（target 文件 env），`Ctrl+S` 挂 `Effect::SaveEnv("dev", pairs)`
- `a` 进入名字输入：非法名字 / 重名留错误、不关闭；合法名字打开空编辑器
- `d` 进入删除确认，只有 `y` 挂 `Effect::DeleteEnv("dev")`，其他键取消
- `Esc` 关闭管理器、不挂 effect
- `v` 仍然打开工作区变量编辑器并挂 `SaveVariables`（回归）
- render 测试：管理器标题、列表、active 标记、新建输入、删除确认、环境编辑标题 `env / dev`
- 小终端 / 无工作区：拒绝打开
- 模态态下鼠标不穿透

### 5.3 后端单测（`cmd/mpost/backend_wbtest.mbt` 或新 `env_backend_wbtest.mbt`）

在临时工作区根上直接调 `handle_effect`：

- `ListEnvs` 返回 active + 各环境变量 values；坏文件带 `load_error`
- `ActivateEnv(Some("dev"))` 写 `workspace.json.active_env`，返回的 collection 里 `env_variables` 正确；`None` 清除
- 激活不存在 / 损坏的环境 → `failed`
- `SaveEnv` 新建与编辑文件；保留字段；active 环境保存后 collection 立即反映新值
- `DeleteEnv` 删除文件；删除 active 环境时 `active_env` 被清空；非 active 不影响 active；缺失文件不报错
- `ListEnvs` / 写盘 effect 的 `is_write_effect` 口径（在 tui 单测也可覆盖）

### 5.4 pty 端到端（`tests/workspace_cli_test.mbt`）

新增用例：

- 启动空工作区 → 按 `V` → 看到 `(none)` 和提示
- 按 `a` 输入 `dev` 回车 → 编辑器标题 `env / dev` → 输入 `baseUrl=http://127.0.0.1:9` → `Ctrl+S`
- 验证 `.mpost/env/dev.json` 存在且 `values` 正确
- 再次 `V` → 选中 `dev` → `Enter` 激活 → 验证 `workspace.json` 的 `active_env == "dev"`
- 请求详情里的 `{{baseUrl}}` 插值变成 `http://127.0.0.1:9`（可复用现有 pty 断言方式）
- 再 `V` 选 `(none)` 激活 → 恢复工作区变量
- `d` + `y` 删除 `prod` 环境 → 文件消失；删除当前 active 环境 → `active_env` 被清掉
- 现有 `v` 工作区变量编辑用例保持通过
- `runner_cli_test` 现有 active_env 用例继续通过（`mpost run` 无参复用 `open_workspace_at`，不需要额外改逻辑；可选加一条“TUI 切换后 run 生效”的联动测试）

---

## 6. 文档与接口生成

- `docs/keymap.md`：
  - `v` 明确为“工作区变量（`workspace.json`）”
  - 新增 `V` 环境管理器键位与模态说明
- `docs/design.md`：
  - §4.7 环境变量文件：补充管理器效果、保存/切换/删除流程、删除 active 环境处理、合并语义
  - §5.1 从“尚未实现”里移除“加载/切换环境文件”（请求历史仍保留）
- `README.mbt.md`：常用操作补充 `V` 环境
- `tui/render.mbt` 帮助浮层文案同步
- 运行 `moon info` 更新 `tui/pkg.generated.mbti`、`workspace/pkg.generated.mbti` 等，检查公开 API diff 是否符合预期
- `moon fmt` 格式化

---

## 7. 验收与验证

按顺序执行：

1. `moon check --deny-warn`
2. 针对受影响包单测：`workspace`、`collection`、`tui`、`cmd/mpost`
3. pty 端到端：`tests/workspace_cli_test.mbt` 新增 env 用例 + 现有用例
4. `moon info && moon fmt`
5. `moon test --target native`（至少跑完整 native 测试；pty 用例需要 native）
6. 如时间允许按 README 跑 `moon build --target all` / 全量 `moon test --target all`

**验收标准**：

- `V` 能完成新建 / 编辑 / 激活 / 切换 `(none)` / 删除环境文件
- 切换或编辑当前环境后，无需重启，请求中的 `{{var}}` 立即使用新值
- `.mpost/env/<name>.json` 的未知字段、变量 `type_` / `disabled` / `extra` 不丢
- `workspace.json.active_env` 与文件系统状态一致；删除 active 环境会清空它
- `mpost run` 无参继续自动使用 `active_env`
- 现有 `v` 工作区变量编辑、导入、请求编辑等行为不回退
- 所有测试通过、`moon check --deny-warn` 无告警

---

## 8. 待确认决策

1. **键位**：计划保留 `v` 编辑工作区变量，新增 `V` 管理环境文件。若希望 `v` 直接改成环境管理器、把工作区变量编辑移到管理器里的 `w`，也可以，但会改动现有文档和若干测试。
2. **删除语义**：计划顺手修正 `merge_variables`，让“删掉某一行”真的删除该启用变量（`disabled` 变量仍保留）。如果希望严格保持现有“旧变量永不删除”的兼容行为，也可以只对环境文件单独设计删除逻辑。
