# 键位与鼠标操作

`mpost` 全屏 TUI 的完整键盘与鼠标操作说明。启动方式见 [README](../README.mbt.md)，整体方案见 [design.md](design.md)，重设计依据见 [tui-redesign.md](tui-redesign.md)。

## 页面骨架（80×24）

```
行 0   mpost v0.1.0  │  workspace: ~/repo/.mpost  │  env: dev
行 1   ┌─ >workspace───────┬ ── request · /auth/login ─────────────────────────────────
行 2   │  - auth            │ [POST] http://127.0.0.1:8080/auth/login     [SEND]
行 3   │>     login     POST│ [- body]  [+ headers (1)]
行 4   │  - users           │ ─────────────────────────────────────────────────────────
行 5   │                    │ { "user": "a" }
...
行 7   │                    │ ── response ──
行 8   │                    │ ● 200 OK        12ms      5 B
行 9   │                    │ [- body]  [+ headers (1)]  [+ raw]
行 10  │                    │ ─────────────────────────────────────────────────────────
行 11  │                    │ - "token": "abc"
...
行 22  └────────────────────└──────────────────────────────────────────────────────────
行 23  ↵/space send  / find  i edit  a new  ? keys                        [3/3]  [POST]
```

- 左栏 22 列（外层，内容 20 列，占 27%），画直角框 `┌ ┬ │ └ ┴ ─`；框标题显示当前工作区名（图中以 `workspace` 为例），工作区本身就是唯一根，树里没有「workspace」根节点，也不给导入源套源文件名节点；右侧主体 57 列（71%），用横线分节，省下双层方框的行高
- 命令带行 0 用 `│` 分成三段：`mpost v0.1.0`、`workspace: <.mpost 目录>`（标签青色）、`env: <激活 env 名称>`（标签蓝色；未激活整段暗色显示 `(none)`）；一次性文件入口只显示版本号；路径显示默认 `auto`：在「相对进程 cwd（仅目标在 cwd 下，不出现 `../..`）/ 相对用户目录 `~/...` / 绝对路径」三种候选中取显示最短的，并列时 cwd 优先；`env` 只显示激活名（去掉 `.json`），不重复 workspace 路径；路径太长时在保住标签的前提下保留尾部
- `[SEND]` 固定在请求 URL 行（`[METHOD] URL`）末尾（可点击；编辑态点击=保存并立刻发送）；编辑态 `[edit]` 仍在命令带右端
- 请求区行数由 `Layout` 固定（80×24 下 6 行，浏览态与编辑态一致），`── response ───` 落在固定行，不随任一区的标签选择或 headers 数量漂移
- 请求区与响应区共用一套 `[- 当前显示] [+ 未显示]` 单选标签语法：`-` = 已显示、`+` = 未显示，点其中一个即显示它、隐藏同组其它项
- `ws://` / `wss://` 请求在请求标签行多一个 `[+ ws (n)]`（`n` = 发送内容字节数，空为 `[+ ws]`）：展开是只读的发送消息与预设列表，点一下直接进编辑态聚焦发送输入行
- WS 连接的响应区 `body` 视图是消息日志：`↓ #1  text  17 B  +2ms`（收到）/ `↑ #2  text  4 B  +304ms`（发出）/ `* peer closed the connection (1000)`（系统行）；`raw` 视图铺 `<< text` / `>> text` 原始报文

## 键盘

| 键 | 动作 |
|---|---|
| `↑↓ j k` | 移动当前聚焦面板的光标（树 / 请求区 / 响应区） |
| `←→ h l` | 树上折/展文件夹；响应区折/展 JSON 节点；请求区不动，**不切焦点** |
| `z` / `Z` | 全折 / 全展（`Ctrl+Space` 保留为备选） |
| `Space` | **发送当前选中请求**（与 `Enter` 等价，三焦点一致） |
| `Enter` | **发送当前选中请求**（三焦点一致；编辑态含义见下表）。WS 连接还活着时是把发送输入行的内容发一帧，SSE 流还活着时是停流 |
| `pgup / pgdn`、`g / G` | 翻页、到顶 / 到底 |
| `1` / `2` / `3` | 焦点直达请求树 / 请求区 / 响应区；单栏下为「树 / 请求 / 全屏响应」三视图 |
| `Tab / Shift+Tab` | 三面板正向 / 反向轮转（编辑态让给请求表单内部） |
| `i` | 进编辑模式（就地表单，顶线 `── request · /<path> ──`，请求行 `[METHOD] > <url>` 同行 + `[- body] [+ headers]` 标签 + headers 结构化 k/v 编辑） |
| `a` | 新建请求（进编辑模式，`Esc` 保存后光标落到新请求上）；名称框支持 `folder/sub/name` 路径语法自动创建 / 复用嵌套文件夹，光标在原生文件夹或请求上时自动预填当前目录 |
| `d` | 删除请求 → 小型居中确认框，默认高亮 `[cancel]`，仅 `y` 才删 |
| `o` | 导入文件（collection / OpenAPI / curl 脚本）：敲路径，或 `↑↓` 挑候选后 `Enter`；候选里的目录行（`../` / `dir/`）回车切换目录，文件行回车导入；输入框里粘贴一段 `curl ...` 回车即按 curl 命令导入 |
| `v` | 编辑工作区变量（`KEY=VALUE` 多行文本，`Ctrl+S` 写回 `workspace.json`） |
| `V` | 环境管理器：新建 / 编辑 / 激活 / 删除 `.mpost/env/<name>.json`，可切回 `(none)` 清除 `active_env`；`↑↓` 选、`Enter` 激活、`e` 编辑、`a` 新建、`d` 删除确认、`Esc` 关闭 |
| `s` | 就地进入当前请求编辑态的 `settings` 标签（也可点 req 页 `[+ settings]` 标签内容行或展开标签后按 `i`）：像 headers 一样直接编辑 `timeout_ms` / `connect_timeout_ms` / `max_body_bytes` / `verify_tls` / `follow_redirects`，`Ctrl+S` / `Esc` 写回该请求文件的 `x-mpost-settings` |
| `S` / 点 workspace 底部 `[settings]` | workspace 默认设置浮层（底部 `[settings]` 上方有横线与请求树分隔）：五项作为整个 workspace 的默认值，`Ctrl+S` 写回 `workspace.json` 的 `settings` 段 |
| `r` | 切响应视图 `body → headers → raw`（全局生效） |
| `x` | 停掉当前这条 SSE 流 / 断开 WS 连接（只影响选中的那条；没有在跑时状态行提示 `no running stream`） |
| `W` | 展开 / 收起 `ws` 标签（只有 `ws://` / `wss://` 请求才有这个标签；非 ws 请求提示 `no ws request selected`） |
| `b` / `H` | 切请求内容标签 `body` / `headers`（浏览态）；`Ctrl+B` / `Ctrl+H` 编辑态直达 |
| `c` | 展开 / 收起请求区末尾的 `[+ curl]` 标签：只读显示当前请求对应的 curl 命令（`{{var}}` 原样保留，可整段复制回去跑） |
| `y` | 把当前请求的 curl 命令写进剪贴板（OSC 52，状态行提示 `copied curl command`） |
| `/` | 过滤请求（`Enter` 保留过滤、`Esc` 清空；非空时左栏顶部显示过滤条） |
| `?` | 帮助浮层（分组两列，`Esc` / `q` 关闭） |
| `P` | 路径浮层：显示 `workspace` / `env` 的完整绝对路径，`←→` / `Tab` 切换命令带路径显示模式（`auto` / `cwd` / `home` / `abs`），`Esc` / `P` 关闭；点击顶部命令带也能打开 |
| `q` / `Ctrl+C` / `Esc` | 退出（`Esc` 层级化：有浮层/确认/过滤/编辑态时只退最内层；编辑态里 `Esc` 是**保存并退出**） |

键位按 vim 的直觉：`i` 进编辑模式（insert）、`Esc` 保存并退出（退出后 `Enter` 就是发送）、`a` 新增、`d` 删除、`o` 导入、`v` 变量。编辑模式里 `Ctrl+S` 与 `Esc` 等价，`Ctrl+Enter` 提交后立刻发一次；`n` 不绑定。

数字键 `1` / `2` / `3` 直达面板：

- 双栏（≥ 57 列）：`1` 请求树、`2` 请求区、`3` 响应区；树上光标不动
- 单栏（< 57 列）：左栏占满，`1` / `2` / `3` 切「树 / 请求 / 全屏响应」三视图，状态行显示 `1 tree  2 req  3 resp`；`Esc` 从全屏响应视图回树
- 模态态（`i` / `a` / `s` 编辑、`o` 导入、`v` 工作区变量、`V` 环境管理器、`S` workspace 设置、`d` 删除确认）里数字键是普通输入字符，不切焦点
- 帮助浮层开着时：先关浮层，再执行这一下（不吞键；`?` / `Esc` / `q` 只关浮层）

`mpost <file>` 一次性入口没有工作区：`a` / `d` / `o` / `v` / `V` 都不落盘，只在状态行说一句。

空工作区（一条请求都没有）时，右侧 `request` 面板仍画出 `── request ──` 模板，下面两行是 `(no request yet)` 与 `a new request  ·  o import file`；左栏给一行 `a new · o import`。过滤零命中时提示换成 `(no match)` + `esc clear filter`。

终端太小时（小于 20 列 × 4 行，或窄屏下右栏被藏掉）浮层/编辑表单画不出来，相应键不进模态态，只在状态行提示把窗口开大。

## 编辑模式（`i` / `a`）

- 顶线显示 `── request · /<path> ──`（请求在工作区树里的路径，带前导 `/`，如 `/auth/login`）；下一行 `method` 与完整 `url` 在同一行：`[POST] > https://api.example.com/auth/login`；`method` 是**可输入的下拉**（直接键入任意方法名如 `PROPFIND`，只收 RFC 7230 tchar、自动转大写、≤32 位；`←→` 在输入框内移光标，`Space` / `Enter` / `↓` 展开 7 项标准方法菜单，当前是自定义方法时菜单项不高亮、回车不改值；`Ctrl+U` 清空方法），`url` 是整行完整 URL 输入（新建默认预填 `https://`，超长围绕光标水平滚动并显示 `‹` / `›` 溢出提示，支持鼠标点击定位光标）；标题行的 `name` 也可编辑：`Tab` 顺序排在标签行之后的第一位（`Tab → name → method → url`），或 `↑` 从请求行回到标题行、点击标题行即可就地改（空名显示 `(unnamed)` 占位，名字清空时保存回退 URL 末段）；新建请求不填名字则仍从 URL 末段派生
- 内容标签 `[- body]  [+ headers (n)]` 与浏览态同位置、同视觉；组内单选展开，隐藏内容不占行且切回时不丢内容
- `headers` 是**结构化 k/v 编辑**：每条 header 的 key 与 value 是各自独立的编辑缓冲，以定宽 key 列 + `:` + value 列对齐呈现；`↑↓` 选 header 行、`Tab` / `Alt+←` / `Alt+→` 在 key 与 value 两格间移动、`Enter` 新增一条空 header、`Ctrl+D` 删除当前 header 行（`d` 与 `Backspace` 在文本字段里都是普通输入/退格，绝不误删）。空表显示一行 `add header` 作为点击入口
- `auth` 的敏感字段（Bearer `token`、Basic `password`、API Key `key` / `value`）**默认以 `*` 遮蔽**（输入框与预览、内置 `Authorization` 头、`curl` 标签都按同一开关）；点 auth 类型行末尾的 `[show secrets]` / `[hide secrets]` 切换显示，遮蔽态仍可正常输入（光标按字符对齐），切换不改变编辑内容也不触发脏标记；切到别的请求或重新进入编辑态时恢复隐藏。`username` 与 API Key 的 `in` 位置不算凭据，保持可见
- `ws` 标签（只有 ws 请求有）：常驻的发送输入行（多行文本，`Enter` 换行）+ 预设消息列表；`↑↓` 选预设行、`Enter` 载入 / 末行 `[+ save as preset]` 存当前消息成预设、`Ctrl+D` 删当前预设。发送内容与预设在编辑态保存时写回请求文件（`x-mpost-ws`），浏览态 `Enter` 建连 / 发一帧
- `settings` 标签：直接铺成五个行内可编辑字段——`timeout_ms` / `connect_timeout_ms` / `max_body_bytes` 是只吃数字的单行输入，`verify_tls` / `follow_redirects` 是 `[true]` / `[false]` 开关（`Space` / `Enter` / `←→` 切换）；`↑↓` / `Tab` 换字段，`Ctrl+S` / `Esc` 保存并写回请求文件的 `x-mpost-settings`（只保存原有覆盖与改动过的字段，未改动的继续继承 workspace 默认值）
- body 类型下拉：`none / raw / json / xml / urlencoded / formdata / file`；`raw` 是多行文本（`Enter` 换行、`Space` 插空格）；`json` / `xml` 是**节点编辑**（见下表树导航键）

| 键 | 动作 |
|---|---|
| `Tab` / `Shift+Tab` / `Alt+←` / `Alt+→` | 在标签行、标题行 `name`、请求行 `method → url`、当前 header 的 `key → value` 间移动焦点（顺序 `Tab → Name → Method → Url`） |
| `←→` | 下拉字段里轮转候选；文本字段（含 `method` / `url`）里移动光标 |
| `Space` | 下拉字段里轮转下一个候选；`method` 字段展开方法菜单；文本字段（`headers` / `body`）里插入空格（`url` 字段忽略空格） |
| 树导航 `↑↓` / `←→` | 选节点 / 属性 / 动作行；同行内切格（JSON：key / type / value，XML：tag / attr name / attr value / text） |
| 树导航 `Enter` | 动作行新增节点；文本格进入内联编辑；type 格开类型菜单；boolean 值格切换 true/false |
| 树导航 `Space` | 容器折叠 / 展开；动作行执行；type 格开类型菜单 |
| 树导航 `t` / `a` / `Ctrl+D` | 开类型菜单切类型（string/number/boolean/null/object/array/var）；新增子节点；删除节点 / 属性（根不可删） |
| 内联编辑 `Enter` / `Esc` / `Tab` | 提交（非法留在格内红字）/ 取消回退 / 校验提交后离开树 |
| `Ctrl+R`（json/xml 文本回退时） | 重新解析正文回到树编辑 |
| `Ctrl+A` / `Ctrl+E` | 文本字段光标跳到行首 / 行尾 |
| `Ctrl+U` / `Ctrl+K` | 文本字段删除光标前 / 光标及之后的内容 |
| `Ctrl+W` | 文本字段向前删除一个词 / URL 路径段（按 `/ ? & = : . - _` 分隔） |
| `Ctrl+P` | `url` 字段快速切换协议前缀（`https://` ↔ `http://`，无协议前缀时补 `https://`） |
| `Enter` | 标签行聚焦时切换当前标签；请求行聚焦时移到标签行；headers k/v 表中新增空 header；body 里换行 |
| `↑↓` | 在标签行 / 请求行 / header 行之间上下移动；body 里上下移动光标行 |
| `Ctrl+B` / `Ctrl+H` | 直接切到 `body` / `headers` 标签 |
| `Ctrl+D` | 删除当前 header 行（空行不落盘） |
| `Esc` / `Ctrl+S` | **保存并退出**编辑模式（没改过不写文件） |
| `Ctrl+Enter` | 保存并立刻发送（`Ctrl+C` 退出程序） |

## 鼠标

采用 SGR 鼠标跟踪：

| 操作 | 动作 |
|---|---|
| 左键点树行 | 落光标 + 焦点回树；文件夹行顺带折叠 / 展开 |
| 左键点请求 URL 行末尾 `[SEND]` | 发送当前选中请求（始终显示且可点击；编辑态点击=保存并立刻发送） |
| 左键点请求内容标签 `[- body]` / `[+ headers (n)]` | 组内单选展开，不抢焦点 |
| 左键点响应标签行 `[- body]` / `[+ headers (n)]` / `[+ raw]` | 组内单选展开，不抢焦点 |
| 左键点请求行 / header 的 key 或 value 格 / 下拉 | 落请求区光标 + 焦点到请求区 |
| 左键点 auth 类型行末尾 `[show secrets]` / `[hide secrets]` | 切换 auth 敏感字段显示（浏览态与编辑态都可用；编辑态不展开 auth 类型下拉、不改变焦点） |
| 左键点 json/xml 树节点 / type 徽标 / 动作行 | 选中该行并切到对应格；点 JSON 的 type 徽标直接开类型菜单（同 auth 类型切换）；点 JSON value 直接进入值编辑（boolean 值格切换 true/false）；双击 key/tag/attr/text 格进入编辑，点动作行新增 |
| 左键点 `add header` | 新增一条空 header 并聚焦其 key 格 |
| 左键点 req 页 `settings` 标签内容行 | 直接进入就地编辑态的 `settings` 标签并聚焦对应字段（不弹浮层） |
| 左键点响应区行 | 落响应区光标 + 焦点到响应区 |
| 右键点文件夹 / JSON 节点 | 折 / 展 |
| 滚轮 | 只滚鼠标所在面板，**不抢焦点**（滚完响应按 `Enter` / `Space` 仍发送） |
| `Ctrl` + 左键 / `Ctrl` + 右键 | 正向 / 反向切焦点 |
| 单击（帮助浮层开着时） | 关浮层，不穿透到下面的面板 |

点边框、标题行、状态行不算点中；编辑态 / 过滤输入态 / 导入选择器 / env 编辑器 / env 管理器 / 删除确认这些模态态下鼠标不穿透。

## 模态态

| 场景 | 键 |
|---|---|
| 请求编辑（`i` / `a`，**就地**在右栏） | 见上表；在 URL 框里粘贴一段 `curl ...` 命令会直接解析成 method / url / headers / body / auth 填进表单（不支持 bracketed paste 的终端在 `Esc` 退出时兜底识别） |
| 导入选择器（`o`） | 直接敲路径（优先于候选）、`↑↓` 挑候选（`../` 与 `dir/` 目录行 `Enter` 进入 / 返回上级，文件行 `Enter` 导入）、`Esc` 取消；标题显示当前目录**绝对路径**；Windows 盘符根列出 `C:/`、`D:/` … 可切盘；粘贴多行 `curl` 命令时提示行变 `curl:`，`Enter` 把它解析成原生请求落盘（不写 `imports/` 快照） |
| 文件选择器（编辑态 `file` / `formdata [file]` 路径格 `Enter`） | 与导入选择器相同：手输路径 / `{{var}}` 优先，列表支持 `↑↓` 选择、目录行 `Enter` 切换目录、`../` 返回上级（盘符根的 `../` 留在本盘）、Windows 盘符根可选 `C:/` / `D:/` 切盘、文件行 `Enter` 写回路径；标题显示当前目录绝对路径；目录本身不能作为最终选择 |
| env 编辑器（`v` / 环境管理器 `e`） | 多行文本（`KEY=VALUE`，值含空格 / 引号 / 换行时自动加引号转义）、`Enter` 换行、`Ctrl+S` 保存、`Esc` 取消；`v` 改工作区变量，从管理器 `e` 打开时标题为 `env / <name>` 并保存到环境文件 |
| env 管理器（`V`） | `↑↓` / `j k` 选行（`(none)`、环境文件、`[missing]` / `[error]` 标记）、`Enter` / `Space` 激活选中项、`e` 编辑环境文件、`a` 新建（名字限小写 `[a-z0-9_-]`）、`d` + `y` 删除环境、`Esc` 关闭；首次加载或环境操作在途时忽略提交并提示，不误清 `active_env` |
| 请求设置（req 页 `settings` 标签；`s` 或点标签/标签下按 `i`） | **就地**在编辑态 `settings` 标签里编辑（不弹浮层）：`↑↓` / `Tab` 换字段；数值字段只吃数字、`Backspace` 删；`verify_tls` / `follow_redirects` 用 `Space` / `Enter` / `←→` 切换 `[true]`/`[false]`；`Ctrl+S` / `Esc` 保存并退出。非法值（空 / 0 / 超 Int32）留在编辑态并在状态行给一行红字，不保存。保存后**当次会话内立刻生效**并写回请求文件的 `x-mpost-settings`（未改动的字段保持缺省，继续继承 workspace 默认值）；优先级：单请求设置 > CLI flag / `MPOST_*` 环境变量 > workspace 设置 > 默认值（30000 / 10000 / 4194304 / verify_tls=true / follow_redirects=true） |
| workspace 设置浮层（`S` / 底部 `[settings]`） | 标题 `workspace settings`；`↑↓` / `Tab` 换字段；数值字段只吃数字，布尔字段 `Space` / `Enter` / `←→` 切换；`Ctrl+S` 保存、`Esc` 取消；保存后写回 `workspace.json` 的 `settings` 段，作为整个 workspace 的默认值，当次会话内立刻生效 |
| 删除确认（`d`） | 小居中确认框，默认高亮 `[cancel]`；`Enter` / `Esc` / 任意非 `y` 键取消，仅 `y` 确认删除 |
