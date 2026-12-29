# 文件选择器目录导航与目录选择方案

对应 [todo.md](todo.md) 第 5 条：

> 现在文件选取只能选择文件不能选择目录，不能选择上一级目录。应该要支持目录的切换，和目录的选择。只是最终只能勾选文件。

本方案覆盖两个共用的文件选择浮层：

- 编辑态 `file` / `formdata [file]` 的文件路径选择器（`FilePickerState`，`tui/file_picker.mbt`）
- `o` 导入文件选择器（`ImportState`，`tui/importer.mbt`）

两者共用 `tui/overlay.mbt` 的 `draw_file_selector_popup`，但候选来源不同：
文件路径选择器列普通文件；导入选择器只列可导入的文档后缀（`.json` / `.yaml` / `.yml` / `.curl` / `.sh` / `.txt`），并在工作区根目录追加已导入源。

---

## 1. 目标与非目标

### 目标

1. 候选列表同时展示**当前目录下的子目录**与**文件**，并提供**上一级目录**入口。
2. 目录行可被 `↑↓` 选中，按 `Enter` **进入该目录并刷新候选列表**；文件行按 `Enter` 才作为最终选择。
3. 目录只是导航入口，**不能作为最终勾选结果**写回 `body_file` / `formdata` 值或触发导入。
4. 当前所在目录在浮层标题中可见，例如 `pick file · src/`、`import file · docs/`。
5. 从子目录选择一个文件时，回填的路径带当前目录前缀，例如 `src/payload.json`。
6. 保持现有能力不变：直接手输路径、`{{var}}` 模板、相对路径、导入选择器粘贴 `curl` 命令。

### 非目标

- 不把选择器改成图形化文件管理器：不新增新建目录、重命名、删除、排序切换、搜索过滤等操作。
- 不改变文件框最终的值语义（仍是请求发送时使用的路径字符串，可含变量模板）。
- 不改变导入选择器的后缀过滤规则与 curl 粘贴模式。
- 不做目录树展开，只做单层列表 + 进入 / 返回。

---

## 2. 交互设计

列表顺序：

```
pick file · src/
path: _
> ../
  models/
  payload.json
  avatar.png
```

| 按键 / 操作 | 选中目录行（含 `../`） | 选中文件行 |
|---|---|---|
| `↑` / `↓` | 移动高亮，允许停留在目录行 | 移动高亮 |
| `Enter` | 切换目录并请求新列表；浮层保持打开 | 确认文件：文件选择器写回字段，导入选择器触发导入 |
| `Esc` | 关闭浮层，不做修改 | 关闭浮层，不做修改 |
| 手输文本后 `Enter` | 仍按“手输路径优先”的既有规则确认文本，不将其当作目录导航 | 同左 |

规则细节：

- 目录行用末尾 `/` 标识，例如 `models/`、`src/`；父目录固定显示为 `../`。
- 目录行和文件行一视同仁地参与 `↑↓` 高亮；但确认路径时，`../` 与 `*/` 只触发目录切换，**不会**被 `resolved_path()` / `confirm_import()` 接受为最终结果。
- 列表为空或只有 `../` 时仍可返回上级；没有可确认文件且输入框为空时按 `Enter`，沿用原提示：`type a path or pick a file below`。
- 进入目录后清空输入框、候选与光标，把 `files` 置空并挂起目录列举 effect；新列表返回后光标回到第 0 行（`../`）。若用户原本手输过内容，进入目录会清掉手输内容，避免旧路径与当前目录混用。
- 手输路径优先的口径保持现状：
  - `FilePickerState`：`prefer_selected` 为真时取列表选中项，否则输入框非空取输入文本，输入框为空再取选中项。
  - `ImportState`：输入框非空时始终按输入处理（包括 `curl ...` 识别）；输入框为空才使用列表选中项。

### 2.1 视觉与提示

- 标题加入当前目录：
  - 根目录（base）保持原样：`pick file` / `import file`。
  - 子目录：`pick file · src/` / `import file · docs/`。
  - 进入过 base 的上级：`pick file · ../`。
- 候选行继续使用 `> ` 高亮选中行；目录行直接显示带 `/` 的名称，不再额外加图标。
- 底部提示补充目录语义：
  - 文件选择器：`↑↓ pick  enter open dir/select file  esc cancel  (supports relative path & {{var}})`
  - 导入选择器：`↑↓ pick  enter open/import  esc cancel  (paste a curl command to import it)`

---

## 3. 数据结构与 effect 接口

### 3.1 `Effect` 携带目录参数

目录列举从“固定列当前目录”改为“由 TUI 指定相对目录”：

```mbt
pub(all) enum Effect {
  /// 列可导入的候选文件/子目录；参数为相对工作区根的目录（"" = 根）
  ListFiles(String)
  /// 列可用于 file / formdata 的候选文件/子目录；参数为相对进程 cwd 的目录（"" = cwd）
  ListBodyFiles(String)
  // 其余 effect 不变
}
```

- 空字符串 `""` 表示选择器初始 base 目录：导入选择器为工作区根（`root`），文件选择器为进程当前目录 `.`。
- 目录字符串统一使用 `/` 分隔、不带末尾 `/`，允许以 `..` 开头（例如 `".."`、`"../docs"`）。后端用 `@path.Path::join` / `normalize` 转换成本机路径，Windows 下同样成立。
- `EffectOutcome::listing(files)` 结构不变，`files` 是**当前目录的条目名**（只返回名字，不返回完整前缀）：
  - `"../"`：上一级目录
  - `"<name>/"`：子目录
  - `"<name>"`：文件
- 这样现有 `EffectOutcome::listing(["a.bin", "payload.json"])` 的测试与回执路径保持兼容；目录条目通过末尾 `/` 区分。

### 3.2 选择器状态

`FilePickerState` 与 `ImportState` 各增加：

```mbt
mut dir : String
```

初始值均为 `""`。

新增/调整的纯状态方法（放在 `tui/file_picker.mbt` 与 `tui/importer.mbt`，共用路径小工具可放在同包内）：

| 方法 | 作用 |
|---|---|
| `is_dir_entry(entry)` | 判断条目是否为目录：`entry == ".."`、`entry == "../"` 或以 `/` 结尾 |
| `parent_dir(dir)` | 计算上一级目录：`"" -> ".."`，`".." -> "../.."`，`"src" -> ""`，`"../foo" -> ".."`，`"src/sub" -> "src"` |
| `navigate_dir(dir, entry)` | 目录行 -> 新 `dir`：`../` 走 `parent_dir(dir)`，其余去掉末尾 `/` 后与 `dir` 拼接 |
| `join_path(dir, name)` | 把当前目录与文件名/子目录名拼成相对路径（`dir == ""` 时直接用 `name`） |
| `selected_path()` | 把当前高亮条目解析为最终相对路径；目录条目返回 `""`（不能被确认） |
| `enter_dir(new_dir)` | 设置 `dir`、清空 `query` / `files` / `cursor` / `offset` / `error`，等待新的 `listing` 回执 |

`FilePickerState::resolved_path()` 调整为：

1. `prefer_selected` 为真且 `selected_path()` 非空 -> 返回 `selected_path()`；
2. 否则输入框 `trim()` 非空 -> 返回手输文本（原样，不拼 `dir`）；
3. 否则返回 `selected_path()`（目录条目会得到 `""`，从而走空路径错误提示）。

`ImportState` 类似：输入框非空优先按输入 / curl 处理；输入框为空时用 `selected_path()`。

### 3.3 确认/导入入口的目录分支

`AppState::confirm_file_picker()`：

```
guard picker 存在
若 (输入框为空 或 picker.prefer_selected) 且高亮条目 is_dir_entry:
    新目录 = navigate_dir(picker.dir, entry)
    picker.enter_dir(新目录)
    若 backend 存在: pending_effect = Some(Effect::ListBodyFiles(新目录))
    返回（不关闭浮层）
否则：沿用既有 resolved_path 写回字段
```

`AppState::confirm_import()`：

```
guard importer 存在
若 输入框为空 且高亮条目 is_dir_entry:
    新目录 = navigate_dir(importer.dir, entry)
    importer.enter_dir(新目录)
    pending_effect = Some(Effect::ListFiles(新目录))
    返回（不关闭浮层）
否则：沿用既有逻辑（curl 判断 / path 非空检查 / ImportFile）
```

打开选择器的初始 effect 改为 `Effect::ListFiles("")` / `Effect::ListBodyFiles("")`。

`AppState::apply_effect_outcome()` 的候选回填逻辑不变：非空 `outcome.files` 时写入当前打开的 importer / file_picker。目录切换时 `enter_dir` 先清空列表，正常回执（至少含 `../`）会重新填满；若后端返回错误回执，则列表保持为空、状态行显示错误，可继续 `Esc` 退出。

---

## 4. 后端目录列举规则

### 4.1 `list_body_candidates(dir)`

- 目标目录：`@path.Path::join(@path.Path("."), @path.Path(dir))`（`dir == ""` 时就是 `.`）。
- 输出顺序：
  1. `"../"`
  2. 子目录：`name + "/"`，按名称排序（沿用 `readdir(..., sort=true)`）
  3. 普通文件：`name`，按名称排序
- 跳过隐藏条目（`name.has_prefix(".")`）与 `_build`；跳过非常规文件（symlink / special 等维持原口径，`Directory` 与 `Regular` 才入列）。
- 最多 `max_import_candidates`（50）条，含 `../` 与目录项。
- 目标目录读不了（不存在 / 无权限）时不抛错：返回只含 `../` 的列表，保持选择器可操作。

### 4.2 `list_import_candidates(root, dir)`

- 目标目录：`@path.Path::join(@path.Path(root), @path.Path(dir))`。
- 与 `list_body_candidates` 相同的目录条目、隐藏项跳过与排序规则；文件仍按既有后缀过滤（`.json` / `.yaml` / `.yml` / `.curl` / `.sh` / `.txt`，大小写不敏感）。
- 仅在 `dir == ""` 时按原逻辑追加工作区 `sources` 里尚未出现的源路径（避免在子目录里重复展示根相对路径）。
- 读目录失败时同样返回只含 `../` 的列表（后续仍执行 `ensure_workspace` + 已导入源追加，与原行为兼容）。

### 4.3 路径边界

- 允许从 base 继续向上：`dir == ""` 的上一级是 `".."`，列表可继续展示 `../`，最终回填路径可能是 `../foo.json`。后端通过 `@path.Path` 归一化，不手工拼分隔符。
- 到达文件系统根目录后，`../` 仍显示并重新列出根目录（不会死循环或越界 panic）。
- 选择器里统一使用 `/` 作为显示分隔符；`join_path` 不做磁盘检查，只做字符串拼接。确认后的路径交给后续读取逻辑（`resolve_input_path` / 文件发送读取）按现有规则解析。

---

## 5. 渲染改动（`tui/overlay.mbt`）

- `draw_file_selector_popup` 保持接收 `files / cursor / offset`，无需理解目录语义；目录/文件区分由条目字符串完成。
- `draw_file_picker` 与 `draw_importer` 计算标题：

```mbt
fn picker_title(base : String, dir : String) -> String {
  if dir == "" { base } else { base + " · " + dir + "/" }
}
```

- `popup_pane`、`ensure_visible` 与 `draw_file_selector_popup` 使用同一标题，确保可用高度计算一致。
- 空候选提示仍为 `(no candidate files: type a path)`；但在正常导航下空目录至少显示 `../`。

---

## 6. 边界与回归保护

| 场景 | 预期 |
|---|---|
| 目录为空 | 列表只有 `../`，可返回；按 `Enter` 不会写回目录路径 |
| 高亮目录后按 `Enter` | 切换目录、挂起 `List*` effect、浮层保持打开、不关闭也不修改字段 |
| 高亮文件后按 `Enter` | 文件选择器写回 `dir/name`；导入选择器挂 `ImportFile(dir/name)` |
| 高亮 `../` 后按 `Enter` | 返回上一级并请求新列表；从 base 返回时进入 `".."` |
| 进入子目录再选文件 | 回填 `src/payload.json` 这类带目录前缀的相对路径 |
| 打开选择器时带初始路径 | 输入框保留原值，`dir == ""`；`Enter` 仍优先确认手输值，不因光标默认停在 `../` 而误导航 |
| 手输 `{{var}}/rel.bin` | 与原来一致直接确认，不经过目录拼接 |
| 导入选择器粘贴 `curl ...` | 与原来一致识别为 curl 并走 `ImportCurl` |
| 无 backend 会话（`mpost <file>`） | 文件选择器仍可手输路径；目录切换因没有后端不挂 effect（列表本为空） |
| 目录列举失败 / 无权限 | 返回仅含 `../` 的列表，不 panic，不退出浮层 |
| Windows 路径 | 选择器内部 `/` 相对路径，后端 `@path.Path` 负责本机化 |

---

## 7. 涉及文件

| 文件 | 改动 |
|---|---|
| `tui/effect.mbt` | `ListFiles(String)` / `ListBodyFiles(String)`；更新注释 |
| `tui/file_picker.mbt` | `dir` 字段、目录判断/父目录/拼接/`selected_path`/`enter_dir`、`resolved_path` 适配 |
| `tui/importer.mbt` | `dir` 字段与同样的目录路径方法 |
| `tui/app.mbt` | 打开选择器传 `""`；`confirm_file_picker` / `confirm_import` 增加目录分支；回填逻辑沿用 |
| `tui/overlay.mbt` | 标题显示当前目录；提示文案更新 |
| `tui/keys.mbt` | `Enter` 仍调用现有确认入口（目录分支在 `AppState` 内统一处理）；无需新增键位 |
| `cmd/mpost/backend.mbt` | `list_body_candidates(dir)` / `list_import_candidates(root, dir)` 列子目录与 `../`，保留既有过滤与上限 |
| `tui/editor_test.mbt` | 文件选择器目录切换、文件回填、`../` 返回、目录不可确认、手输路径回归 |
| `tui/workspace_edit_test.mbt` | 导入选择器目录切换、子目录文件导入、curl/手输回归；既有 effect 断言补参数 |
| `docs/keymap.md` | 模态态说明补充选择器目录导航 |

---

## 8. 测试与验收

1. **状态机单测（`tui/editor_test.mbt`）**
   - 候选 `["../", "docs/", "payload.json"]`：`↓` 到 `docs/` 回车 -> `pending_effect is Some(Effect::ListBodyFiles("docs"))`、浮层仍在、`dir == "docs"`、字段未改。
   - 回执 `["../", "inner.json"]`：`↓` 到 `inner.json` 回车 -> `body_file == "docs/inner.json"`，浮层关闭。
   - `../` 回车回到 `""` / 再向上进入 `".."`；目录条目不进入 `resolved_path()` 结果。
   - 手输 `{{dir}}/rel.bin`、初始路径预填、Esc 取消行为保持原测试通过。
2. **状态机单测（`tui/workspace_edit_test.mbt`）**
   - 导入选择器打开挂 `ListFiles("")`；进入子目录挂 `ListFiles("docs")`；文件回车挂 `ImportFile("docs/api.yaml")`；目录回车不触发 `ImportFile`。
   - 手输路径优先、curl 粘贴识别、空列表提示测试保持通过。
3. **渲染测试（`tui/render_test.mbt` / `editor_test.mbt`）**
   - 浮层标题包含当前目录（`pick file · src/`）；列表画出 `../` 与 `docs/`。
4. **后端验证**
   - 在临时目录建 `docs/api.yaml`、`payload.json` 等，验证 `list_body_candidates("")` / `list_body_candidates("docs")` 的 entries 含 `../`、`docs/`、文件名且顺序稳定；导入候选在子目录仍按后缀过滤。
5. **命令验证**
   - `moon check --deny-warn`
   - `moon test`
   - `moon info && moon fmt`，确认 `.mbti` 中 `Effect` / 状态结构字段变更符合预期。

---

## 9. 实施顺序

1. 增加 `dir` 状态与纯路径工具，补状态机测试（先红后绿）。
2. 改 `Effect` 参数与后端目录列举，补后端/集成验证。
3. 接入 `AppState` 目录分支与 `overlay` 标题/提示。
4. 更新 `docs/keymap.md`、旧测试断言，跑 `moon info && moon fmt` 与完整 `moon test`。
