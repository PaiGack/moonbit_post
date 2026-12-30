# 安全及边界测试用例与通过标准（abc2midi 兼容性基准）

对应 [todo.md](todo.md) 第 2 节「安全及边界」与第 31 行任务；行为对照表见
[security.md](security.md)。本文把验收参照软件
[abc2midi](https://github.com/Milky2018/abc2midi)（MoonBit 实现，验收约 70 分水平）
的健壮性做法映射为本项目可执行的通过标准，并给出「用例 → 自动化证据 → 判定」清单。

## 一、基准怎么取

abc2midi 仓库（`abc2midi_test.mbt`，31 个合并测试；CI `.github/workflows/stable_check.yml`）
与安全/边界直接相关的做法：

| abc2midi 的做法 | 证据（测试名 / 文件） |
|---|---|
| 畸形输入必须抛**结构化错误**：带行号、消息含关键词；「该报错却没报」直接判失败 | `error reporting on malformed ABC and invalid MIDI binary`（`ParseError(line=2, "Unclosed chord")`、`InvalidMidiError` 含 `MThd`） |
| **固定种子模糊测试**：LCG 种子 `0x1234ABCD`，32 轮 × 48 个随机 wild token；不变量 = 零 panic + 输出结构自洽（NoteOn/NoteOff 平衡、ticks ≥ 0） | `property & fuzz invariants: zero panics and balanced NoteOn/NoteOff on randomized/wild ABC inputs` |
| **往返稳定性**：SMF `to_bytes`/`from_bytes` 往返、零时长事件、EOT 后 padding 容忍 | `… SMF binary round-trip`、`zero-duration NoteOn/NoteOff SMF round-trip stability and post-EOT chunk padding tolerance` |
| **编码容忍**：UTF-8 BOM / CRLF 正常吃下 | `UTF-8 BOM/CRLF, K:Hp …` |
| **容错恢复**：`--permissive` / `strict=false` 带警告恢复，linter 给出行列定位 | `pure MoonBit WAV synthesis, bar-length linter, and permissive warning recovery`、`source-located linter …` |
| **工程门槛**：`moon check --deny-warn` → `moon fmt` + `git diff --exit-code` → `moon test --target all`（debug + release），三 OS 矩阵 | `stable_check.yml` |

## 二、通过标准（P1–P6）

- **P1 结构化错误**：非法 / 恶意 / 畸形输入一律不 panic；按声明的错误类型拒绝
  （`BadResponse` / `BadChunked` / `Io` / `InvalidMethod` / `InvalidId` / `UnsupportedVersion` …），
  消息非空且含关键信息（限额值、差额、非法值）。**「该拒绝却没拒绝」判失败**（对齐 abc2midi
  的 `noraise => fail`）。
- **P2 模糊不变量**：固定种子、失败可复现（打出种子与迭代号）；随机字节 / wild 结构零 panic；
  成功结果满足安全不变量（body ≤ 限额、头值 / 状态短语无控制符、头名为 token、URL 往返稳定）。
- **P3 往返 / 保存完整性**：写→读、编辑→合并→保存不丢字段（description / extra / 禁用项 /
  未知字段 / 不支持的 auth / body mode），JSON 往返不漂移（对齐 SMF round-trip）。
- **P4 资源有界**：头 / body / chunk / trailer / SSE / 嵌套深度 / 变量展开均有上限，超限要么
  截断并标 `truncated`、要么显式报错；总超时与连接超时确定性命中且可区分（对齐 permissive
  恢复 + 输出自洽）。
- **P5 编码与输出容忍**：CRLF / BOM / chunk 扩展/ trailer 正确容忍；TUI 画布与文本报告输出
  不含 C0/C1/DEL 注入（对齐 BOM/CRLF 容忍）。
- **P6 工程门槛**：`moon check --deny-warn` 零警告；`moon test` 全绿（native debug + release）；
  `moon fmt` 不引入新 diff；`moon info` 无 `.mbti` 漂移；CI 覆盖 check / build / test
  （本仓库 `.cnb.yml` 已含 check / build / fmt / test / test --release）。

## 三、用例清单与判定

每行：场景 → 通过标准（断言级）→ 自动化证据（包内测试名）。
运行方式见第四节；全部用例进 `moon test`，无外部脚本依赖（live 公网用例除外）。

### 3.1 保存完整性（验收 2.1，P3）

| 编号 | 场景 | 通过标准 | 自动化证据 |
|---|---|---|---|
| SB-101 | 编辑已有请求保存 | description / 请求级 extra / url 其它字段 / header·query·urlencoded·formdata 禁用项与元数据 / 同 mode body extra / 不支持的 auth（oauth2 等）原样保留；老禁用项补回末尾 | `cmd/mpost/backend_wbtest.mbt`「save_draft: 编辑保存后所有字段完整保留」；`collection/persist_test.mbt`「persist: with_editor_fields …」系列 |
| SB-102 | 请求写→读往返 | 未知字段与来源一个不少 | `workspace/request_test.mbt`「request: 写→读往返（含未知字段与来源）」「request: 读 → 改编辑器字段 → 写 → 读…」 |
| SB-103 | 坏 JSON / 结构不对的请求或 workspace.json | 报 `InvalidJson` 等明确错误，不 panic、不把工作区打死 | `workspace/request_test.mbt`「request: 坏 json 与结构不对都报错不 panic」；`workspace/workspace_test.mbt`「workspace.json: 坏 json 报 InvalidJson 不 panic」 |
| SB-104 | workspace.json 版本不符 / 缺 version | `UnsupportedVersion` / `InvalidJson`，不猜结构 | `workspace/workspace_test.mbt`「版本不支持报 UnsupportedVersion」「缺 version 报 InvalidJson」 |
| SB-105 | 环境变量合并保存 | 按 key 合并保留旧变量 type / disabled / extra；baseline 删除、磁盘新增不误伤；不覆盖坏文件 | `workspace/env_test.mbt`「env: save_env_variables …」；`collection/persist_test.mbt`「persist: merge_variables …」系列 |
| SB-106 | workspace settings 保存 | 只换已知字段（含 verify_tls / follow_redirects），未知字段照旧；非正数 / 非布尔当缺省 | `cmd/mpost/backend_wbtest.mbt`「save_settings writes verify_tls and follow_redirects, keeping unknown fields」；`workspace/settings` 相关「settings: 小数或超大数值按缺省处理…」 |
| SB-107 | 单请求 x-mpost-settings 写回 | 随 SaveRequest 落盘，请求其它字段 / 嵌套未知字段不动 | `cmd/mpost/backend_wbtest.mbt`「save_draft writes request x-mpost-settings and preserves other fields」；`collection/request_settings_test.mbt` |
| SB-108 | 随机旧请求 × 随机编辑合并（60 轮，固定种子） | 不丢禁用项 / 元数据 / auth / extra，JSON 往返不漂移 | `cmd/mpost/fuzz_wbtest.mbt`「fuzz: 编辑保存字段完整性随机合并…」 |
| SB-109 | 导入快照幂等 / 重导 / 源解析失败 | 同源同 hash 幂等；换内容重导并删旧请求；解析失败保留旧缓存只记 warning | `workspace/import_test.mbt`「import_source / sync_sources …」系列 |

### 3.2 恶意 HTTP 服务端（验收 2.2，P1/P2/P4）

| 编号 | 场景 | 通过标准 | 自动化证据 |
|---|---|---|---|
| SB-201 | 无限发响应头 | 到 `max_head_bytes`（64KB）即断，`BadResponse("response head too large")`；小头大 body 同包不误报 | `http_client/response_test.mbt`「响应头超 max_head_bytes…」「找不到头结束且已超上限…」；`client_test.mbt`「服务端只发头不收尾…」「小响应头与大 body 同包到达…」 |
| SB-202 | Content-Length 撒谎（提前关） | 网络路径 `Io("body ended early: got x of y")` 点明差额；纯字节入口只标 truncated | `client_test.mbt`「Content-Length 撒谎（对端提前关）报 Io 并点明差额」；`response_test.mbt`「Content-Length 比实际数据多时标记截断」 |
| SB-203 | 重复 / 冲突 Content-Length | 唯一一致才收；冲突 `BadResponse("conflicting content-length: …")` | `response_test.mbt`「重复且不等的 Content-Length…」「相同值的重复 Content-Length 照收」；`client_test.mbt`「冲突的 Content-Length…」 |
| SB-204 | 负 / 非数字 / 越界 Content-Length | 一律 `BadResponse("bad content-length: …")`；Int32 近上限不绕回 | `response_test.mbt`「负 / 非数字 / 越界的 Content-Length…」「chunked size 很大（Int32 近上限）不绕回」 |
| SB-205 | CL 与 Transfer-Encoding 并存 | 按 RFC 7230 §3.3.3 以 TE 为准，timeline 留 warning | `response_test.mbt`「Content-Length 与 Transfer-Encoding 并存以 TE 为准并留告警」 |
| SB-206 | chunked size 行注水 / 非法 | 行长 > 1024B 或非法 hex（正号 / 非 hex / 缺 CRLF）→ `BadChunked`；网络路径 1KB 级立即拦截 | `response_test.mbt`「chunked size 行超长…」「chunk size 带正号或非十六进制…」「chunk 数据后缺 CRLF…」；`client_test.mbt`「chunked 服务端注水无 CRLF 时在 1KB 级立即拦截」 |
| SB-207 | chunked 流中途断 | `Io("chunked body ended early: …")`，不当正常响应 | `client_test.mbt`「chunked 流中途断开报 Io」；`stream_test.mbt`「chunked SSE 中途断流报 Io」 |
| SB-208 | chunked trailer 注水 | > 8KB → `BadChunked("chunked trailer too large")` | `response_test.mbt`「chunked trailer 注水报 BadChunked」 |
| SB-209 | 超大块 / 超大 CL 声明后停住 | 已到数据填满 `max_body_bytes` 立即截断返回（`truncated=true`），不拖到 Timeout | `client_test.mbt`「chunked 超大块发满 max_body_bytes 后暂停…」「Content-Length 超大且发满 max_body_bytes 后暂停…」 |
| SB-210 | 大量 1 字节小块（块头开销） | 只按未消费原始字节限流，不误报 `BadChunked("chunked body too large")` | `client_test.mbt`「chunked 大量 1 字节小块不因块头开销被 cap 误杀」 |
| SB-211 | 状态行 / 头值控制字符、非 token 头名、裸 LF、非三位状态码 | 除 HTAB 外 C0/C1/DEL 拒绝；`BadResponse` 带具体原因 | `response_test.mbt`「状态行与头值里的控制字符、非 token 头名被拒绝」「响应头含裸 LF 或缺冒号…」「非三位状态码…」；`client_test.mbt`「响应头含非法头行报 BadResponse 并带出具体原因」 |
| SB-212 | 请求头 CRLF / ESC 注入 | 发送前拦截 `Io`，不产出字节流 | `client_test.mbt`「请求头含 CRLF 注入被拦截报 Io」「请求头值含 ESC 等控制字符被拦截报 Io」 |
| SB-213 | 方法名注入 / 超长 | 1..=32 tchar 校验，非法 `InvalidMethod`，不产出字节流 | `client_test.mbt`「请求方法含空格被拦截…」「超长方法名被拦截…（32 位上限）」 |
| SB-214 | gzip / deflate bomb | 解压到 `max_body_bytes` 截断，`Decompress` 点明限额；坏 gzip 报 Decompress | `response_test.mbt`「gzip 解压超 max_body_bytes 报 Decompress 并点明限额」「坏的 gzip 报 Decompress」 |
| SB-215 | 重定向安全 | 非 http(s) scheme 拒绝（`UnsupportedScheme`）；超 10 跳 `BadResponse`；跨源剥 Authorization/Cookie/Proxy-Authorization；301/302/303 降级 GET、307/308 保留 | `client_test.mbt`「重定向到非 http scheme…」「超过 max_redirects…」「跨源重定向剥掉 Authorization 与 Cookie」「…剥掉 Proxy-Authorization…」「POST 遇 302 转 GET 丢 body，遇 307 保留…」 |
| SB-216 | SSE 注水 / 单事件膨胀 / 断流 | 单行 256KB、单事件 4MB 上限 `BadResponse`；定长 / chunked SSE 断流 `Io`；CL:0 立即返回 | `sse_test.mbt`「单事件 data 超限…」「大量空 data: 行计入换行预算…」；`stream_test.mbt`「定长 Content-Length SSE 中途断流报 Io」「Content-Length: 0 的 SSE 响应立即返回 None」 |
| SB-217 | 随机 / 畸形响应走真实网络路径（40 轮） | 有界返回、错误文案非空、零 panic | `http_client/fuzz_test.mbt`「fuzz: 本地服务器随机/畸形响应经网络路径有界返回不 panic」 |
| SB-218 | 随机字节喂响应 / chunked / SSE 解析（2000/1500/800 轮） | 零 panic；成功结果 body ≤ 限额、无控制符、头名 token；截断边界精确 | `http_client/fuzz_test.mbt`「fuzz: 响应解析…」「fuzz: chunked 解码…」「fuzz: SSE 解析…」 |

### 3.3 超时与限制配置（验收 2.3，P1/P4）

| 编号 | 场景 | 通过标准 | 自动化证据 |
|---|---|---|---|
| SB-301 | 慢 drip 响应 | 命中总超时 `Timeout(ms)`（而非 ConnectTimeout） | `client_test.mbt`「慢 drip 响应命中总超时（Timeout 而非 ConnectTimeout）」 |
| SB-302 | 连接 / TLS 握手卡住 | 连接段单独 `ConnectTimeout(ms)` | `client_test.mbt`「TLS 握手卡住命中 connect_timeout_ms 报 ConnectTimeout」；`ws_test.mbt`「wss TLS 握手卡住…」 |
| SB-303 | 连不上的端口 | `Connect` 错误，不 hang | `client_test.mbt`「连不上的端口报 Connect」 |
| SB-304 | 限制优先级与非法值 | 单请求 > CLI > env > settings > 默认；CLI/env 非法值报错退出码 2 不静默回退；磁盘非正值当缺省 | `cmd/mpost/backend_wbtest.mbt`「resolve_limits: CLI > 环境变量 > workspace settings > 默认值」「parse_positive_int rejects sign, underscore, zero and overflow」「parse_bool_value…」 |
| SB-305 | 随机 timeout_ms 快/慢边界（6 轮）+ 限制字符串 / 优先级 / settings 容错（400/200/150 轮） | 慢必 Timeout、快必正常；解析与优先级不变量成立 | `http_client/fuzz_test.mbt`「fuzz: 随机 timeout_ms…」；`cmd/mpost/fuzz_wbtest.mbt`「fuzz: 限制值解析与优先级随机化（2.3 超时设置边界）」 |
| SB-306 | SSE 空闲超时 | 抛 `Timeout`，不无限等 | `stream_test.mbt`「空闲超时抛 Timeout」 |

### 3.4 其他边界（验收 2.4，P1/P2/P4/P5）

| 编号 | 场景 | 通过标准 | 自动化证据 |
|---|---|---|---|
| SB-401 | 文件 id / 路径穿越（1000 轮随机） | `[A-Za-z0-9_-]{1,64}` 之外一律 `InvalidId`；`..` / 分隔符 / 控制符 / 超长拒绝 | `workspace/fuzz_test.mbt`「fuzz: id 校验…」；`workspace/request_test.mbt`「id: 非法 id 一律拒绝（禁路径穿越）」；`env_test.mbt`「env: 文件名走 id 校验…」 |
| SB-402 | URL 边界（1500 轮随机 + 确定性） | CR/LF/NUL 拒绝；端口 0/65536/负/非数字报错；IPv6 未闭合报错；`%XX` 不二次编码、`parse(to_string())` 幂等；userinfo 不泄漏；成功结果仅可见 ASCII | `http_client/url_test.mbt`「端口边界…」「IPv6 未闭合…」「路径里的合法 %XX 不二次编码…」「userinfo is decoded and not leaked…」；`fuzz_test.mbt`「fuzz: URL 解析…」 |
| SB-403 | 变量插值循环 / 深度 / 膨胀（800 轮随机） | 循环与深度 > 32 报 `Circular`；展开结果 ≤ 4MB 预算拦截；undefined 不静默成空串 | `collection/variable_test.mbt`「超过最大展开深度报 Circular 防栈溢出」「指数级膨胀被输出预算拦截报 Circular」；`collection/fuzz_test.mbt`「fuzz: 变量插值…」 |
| SB-404 | 解析器深度 / 膨胀 | JSON 树 ≤128、YAML ≤128 且节点 ≤200k、collection ≤64、$ref ≤32；0..400 层嵌套返回错误或结果，不栈溢出 | `tui/fuzz_test.mbt`「fuzz: JSON/XML 嵌套深度随机边界不栈溢出」；`openapi/fuzz_test.mbt`「fuzz: OpenAPI/YAML 解析…」 |
| SB-405 | 终端转义注入（500 轮画布随机写入） | TUI 画布与 runner 文本报告输出不含 C0（TAB 转空格）/C1/DEL | `tui/fuzz_test.mbt`「fuzz: 画布写入随机控制字符/宽字符后输出不含终端控制符」；`runner/report_test.mbt`「report: text 形态清洗服务端返回的 ANSI 转义与控制字符」 |
| SB-406 | 文件体积上限 | 请求体文件读前查 8MB（含 formdata 多文件累计）；导入文件读前查 32MB；超限报错点明限额，不读进内存 | `http_client/request_test.mbt`「file body 超过 8MB 上限报错，不读进内存」「formdata …多文件累计超 8MB 拦截」；`cmd/mpost/backend_wbtest.mbt`「read_import_file rejects oversized files before reading」（本次补齐） |
| SB-407 | multipart 头注入 | formdata name/filename 的 CR/LF/引号/控制符被清洗 | `http_client/request_test.mbt`「formdata 字段名里的 CR/LF/引号被清洗…」 |
| SB-408 | WebSocket 恶意服务端 | 超 `max_body_bytes` 消息 `Io`；握手头 CRLF 注入 `Io`；未升级 `BadResponse`；握手卡住 `ConnectTimeout` | `http_client/ws_test.mbt`「服务端发送超 max_body_bytes 的消息被拦截报 Io」「握手头含 CRLF 注入被拦截报 Io」「服务端没升级（返回 200）报 BadResponse」 |
| SB-409 | auth 凭据遮蔽 | token/password/API Key 默认 `*`，显式切换才明文；`y` 复制仍为真实 curl | `tui` 测试「auth basic and apikey secret fields are masked until revealed」「curl preview and y copy mask auth credentials while explicit export keeps real command」等 |
| SB-410 | 大响应预览 | 初始 64KB 截断并提示，按 `m` 增量 +64KB | `tui/detail_view_test.mbt`「large response is truncated at 64KB with a notice」 |
| SB-411 | 编码容忍 | SSE 首行 BOM 剥掉、CRLF 与跨块 CRLF 正常；未知 Content-Encoding 原样返回不报错 | `http_client/sse_test.mbt`「首行前的 BOM 剥掉」「CRLF 与跨块的 CRLF 都能吃」；`response_test.mbt`「未知 Content-Encoding 原样返回」 |

### 3.5 工程门槛（P6）

| 编号 | 检查 | 通过标准 |
|---|---|---|
| SB-601 | `moon check --deny-warn` | 零警告零错误 |
| SB-602 | `moon test --target native` | 全部通过（含 16 个固定种子 fuzz 用例与 PTY 端到端） |
| SB-603 | `moon test --target native --release` | release 下同样全绿（对齐 abc2midi debug+release 双跑） |
| SB-604 | `moon fmt` | 不引入新的格式 diff（与执行前工作区状态对比） |
| SB-605 | `moon info` | `.mbti` 无漂移（纯测试 / 文档改动不应改变公开接口） |
| SB-606 | CI 覆盖 | `.cnb.yml` 含 check / build / fmt diff / test / test --release（已具备） |

环境依赖说明：`http_client/live_test.mbt`（httpbin 公网）与外部网络连通性相关，
失败时先复跑区分「产品缺陷」与「环境限制」，不计入 P1–P5 判定。

## 四、执行方式

```bash
moon check --deny-warn
moon test --target native                 # 全量（含 fuzz 与 PTY 端到端）
moon test --target native --release       # release 复跑
moon test --target native --filter "*fuzz*"   # 单跑模糊回归
moon info && moon fmt                     # 接口与格式，检查 .mbti / 格式 diff
```

## 五、验证记录

- 日期：2026-12-30；工具链：`moon 0.1.20261218 (6ec65ea 2026-12-18)`；target：native（preferred）。
- 缺口补齐：`cmd/mpost/backend_wbtest.mbt` 新增「read_import_file rejects oversized files
  before reading」，覆盖导入文件 32MB 读前查大小分支（此前只测了合法文件与缺失文件）。

| 门槛 | 命令 | 结果 |
|---|---|---|
| SB-601 | `moon check --deny-warn` | 通过，零警告 |
| SB-602 | `moon test --target native` | 801 测试，782 过，19 败（全部为 PTY TUI 交互用例，见下） |
| SB-603 | `moon test --target native --release` | 801 测试，782 过，19 败，失败清单与 debug 完全一致（确定性失败，非计时抖动） |
| SB-604 | `moon fmt` | 不引入新 diff（fmt 后工作树干净） |
| SB-605 | `moon info` | 无 `.mbti` 漂移（no work to do） |
| SB-606 | CI 覆盖 | `.cnb.yml` 已含 check / build / fmt diff / test / test --release |
| 模糊回归 | `moon test --target native --filter "*fuzz*"` | 16/16 通过 |
| 导入限额 | `moon test --target native --filter "*read_import_file*"` | 2/2 通过（含新增 32MB 用例） |

**安全/边界判定（P1–P5）：全部通过。** SB-101…SB-411 对应的自动化证据
（http_client / collection / workspace / cmd/mpost / tui / openapi / runner 各包）全绿，
含 16 个固定种子 fuzz 用例与 httpbin 公网 live 用例。

**未决项（不影响 P1–P5，阻塞 P6 全绿门槛）：** 19 个失败全部集中在 PTY 驱动的 TUI
交互层——`tests/workspace_cli_test.mbt` 10 个、`tests/pty_tui_test.mbt` 4 个、
`tests/pty_tui_plan_test.mbt` 5 个。失败原因是交互期望（提示文案 / 编辑态标记 / 浮层打开 /
窄屏布局 / 鼠标折叠），不是数据丢失或限额失效；其中涉及保存 / 设置落盘的 PTY 用例，
其底层持久化完整性已由 SB-101…SB-109 后端用例验证通过。前两个文件含对新版 TUI 行为
（`y` 确认退出、`(editing)` 标记、`Ctrl+S`、Tab 切焦点）的适配改动，已随 `87355ef` 提交；
失败在 debug / release 下确定性复现，属 TUI 交互回归（todo 第 1–7 项范畴），需另行修复。