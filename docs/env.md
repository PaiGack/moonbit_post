# 环境与变量管理

> 覆盖 `.mpost/env/<name>.json` 环境文件、`workspace.json` 的工作区变量与激活环境，
> 以及 TUI 的 `v` 管理器与结构化变量编辑器。键位见 [keymap.md](keymap.md)。

## 1. 数据模型与优先级

```
<ws>/.mpost/workspace.json   version=2, name, variables[], active_env, settings, sources, tree
<ws>/.mpost/env/<name>.json  { name, values: [Variable], ...未知字段 }
```

- 环境名：小写 `[a-z0-9_-]{1,64}`（避免大小写不敏感文件系统同名冲突，也堵路径穿越）；
  请求 id 规则不同（`[A-Za-z0-9_-]`）。
- `Variable` 保留 `key` / `value` / `type_` / `disabled` / `extra`；标记 Secret 的变量
  `type_ = "secret"`。
- `workspace.json` 只记 `active_env`（可缺省）；环境文件缺失时显示 `[missing]`，损坏
  文件显示 `[error]`，不崩溃。
- 变量解析优先级（高 → 低）：**激活环境变量 > workspace 变量（collection 级） >
  导入源 collection 变量 > 内置动态变量**（`{{$guid}}` / `{{$timestamp}}` /
  `{{$randomInt}}`）。未定义变量保留原样并显式报错；循环引用报 `Circular`。
- 合并保存（baseline 语义）：编辑器打开时记录展示的启用 key 作为 `baseline`；保存时
  已有条目只更新 value 并保留 `type_` / `disabled` / `extra`；基线内有、本次提交没有
  的启用变量删除；磁盘新增/未展示的不删；同名 `disabled` 变量被显式写入时更新并启用。
- 环境类操作通过 `Effect` 串行化（`env_busy`），避免并发写 `workspace.json` 或旧回执
  覆盖新状态；操作完成后只替换 collection 与变量并刷新详情，保留响应缓存、折叠、草稿
  与滚动位置。

## 2. TUI 环境管理器（`v`）

居中分栏浮层：

```text
╭─ Environments ─────────────────────────────────────────────────────╮
│  Environments        │  Variables in "staging"     [show secrets]  │
│    dev      (active) │   BASE_URL   https://staging.api.example    │
│  ▸ staging           │   TOKEN      ****8f2a  (secret)             │
│    prod              │                                             │
│    (none)            │  Workspace Globals                          │
│                      │   ORG_ID     acme-corp                      │
│                      │   BASE_URL   (overridden by env)            │
│                      │  Dynamic Builtins (read-only)               │
│                      │   {{$guid}}  {{$timestamp}}  {{$randomInt}} │
╰──────────────────────┴─────────────────────────────────────────────╯
```

- 左栏：`(none)` 固定第 0 行，activation 指向缺失文件时插入 `MissingEnv` 行，环境文件
  按名称排序；`▸` 表示光标/正在预览的行，`(active)` 表示当前生效环境。
- 右栏：实时预览当前光标环境的变量、Workspace Globals 的覆盖关系（相对正在预览的环境
  计算）与动态内置变量；Secret 默认以 `*` 遮蔽，`m` / `[show secrets]` 切换（关闭浮层
  重置为隐藏）。
- 键位：`↑↓`/`jk` 移动；`Enter`/`Space` 激活选中环境或切回 `(none)`；`e` 编辑选中环境
  （光标在 Globals 时编辑工作区变量）；`a` 新建环境名（小写校验、查重）；`d` 删除确认
  （仅 `y` 确认；删除 active 环境同时清空 `active_env`）；`Tab` 切环境列表/Globals；
  `Esc` 关闭。
- 首次打开先显示缓存并请求 `Effect::ListEnvs` 刷新；未加载完成时显示 loading 且不
  接受激活/编辑。在途操作期间重复提交被忽略并在状态行提示 `env operation in progress`。
- 无工作区或终端过小时拒绝打开并在状态行提示。

## 3. 结构化变量编辑器（`e`）

`Key / Value / [secret]` 表格，编辑目标为某个环境文件或 Workspace Globals：

- 导航：`↑↓`/`jk` 选行（末行 `+ add variable`），`Tab` / `←→` / `h l` 在 Key / Value /
  Secret / 删除列间切换；`Enter` 进入文本单元格或切换/新增；`Space` 切换 Secret,
  焦点在删除列时删除；`a` 新增行；`Ctrl+D` 删行；`Ctrl+S` 保存；`Esc` 取消（单元格内
  先退出编辑）。
- Secret：默认遮蔽显示，`m` 切换明文；保存写回 `type: "secret"`。
- 支持粘贴多行 `KEY=VALUE` 批量导入/更新（单元格编辑态把换行压成空格插入）。
- 文本格式（兼容旧文本解析）：一行 `KEY=VALUE`，空行/`#` 注释/无 `=`/空 key 跳过；
  值以 `"` 开头按双引号转义解析（`\\` `\"` `\n` `\r` `\t`），否则去掉成对单引号；
  `format` 在值含换行/制表/首尾空白/引号开头时输出双引号转义形式，保证往返值不丢；
  不可表示的 key（空、空白首尾、含 `=`/换行、`#` 开头）跳过并保留原条目。
- 保存通过 `Effect::SaveVariableEntries` / `Effect::SaveEnvEntries` 落盘，保留文件顶层
  `extra` 与变量元数据；后端读坏环境文件时把错误抛给上层，不偷偷覆盖。

## 4. 后端与持久化

- `workspace/env.mbt`：`load_env` / `save_env` / `list_env_names` / `remove_env` /
  `save_env_variables` / `save_env_variable_entries`；环境名统一走 `check_env_name`。
- `workspace/workspace.mbt`：`Workspace` 读写 `workspace.json`，保留未知字段 `extra`；
  `with_active_env` 更新 `active_env`。
- `cmd/mpost/backend.mbt`：处理 `ListEnvs` / `ActivateEnv` / `SaveEnv` /
  `SaveEnvEntries` / `DeleteEnv` / `SaveVariables` / `SaveVariableEntries`，成功后重新
  加载 collection 并通过 `EnvOutcome { op, info? }` 带回最新列表；失败走
  `EffectOutcome::env_failed` 清理 busy 状态。
- `mpost run` 无参自动使用持久化的 `active_env` 与 workspace 变量；一次性入口
  （`mpost <file>`）仍只读、不管理环境。
