
1. 现在 tui 主页，没有配置文件时 a new o import 出现了两次，分别在 workspace 中和 req 里面。
2. file / formdata 文件路径增加类似 `o` 导入的交互式文件选择器浮层（当前先支持文本路径输入、`{{var}}` 与相对路径）。

3. params/body 没法双击直接编辑，必须要进入编辑模式才能编辑。应该要参考 auth/headers 的实现。

4. auth 进入编辑模式后会 builtin 有两个 > > 指向当前的编辑项，可能其他的也有类似的问题。需要修复，编辑模式只显示一个 >



5. 现在文件选取只能选择文件不能选择目录，不能选择上一级目录。应该要支持目录的切换，和目录的选择。只是最终只能勾选文件。

5.1 现在文件选取在 windows 无法切换磁盘，比如现在在 D: 后面不能选到 C: 盘

5.2 现在文件选取 目录的显示有问题 pick file 应该显示当前的绝对路径。而不是一直显示相对于当前的路径。

* 6. ctrl+enter 实际没有触发发送的逻辑

7. [x] req body 应该需要支持 json/xml 两种格式。现在这两种格式只能编辑 raw 发送。
   - 已落地：body 类型下拉新增 `json` / `xml`；编辑态为节点编辑（增删改 / 改类型 / 折叠），落盘仍为 Postman 兼容的 `raw + options.raw.language`。见 [body-json-xml.md](body-json-xml.md)。

8. [x] 首次进入 光标再 mpost 上面。光标应该在 send/a 上面才对（首次进入应该是 a 字母上面，后续进入应该是 send 上面）。
   - 已落地：每帧画完后把终端光标停在主操作上——空工作区停在请求占位 `[a] new request` 的 `a` 上，有请求时停在命令带 `[SEND]` 的 `S` 上（编辑态 `[edit] [SEND]` 仍对准 `[SEND]`）。

9. 错误处理

比如现在输入 https://12306.cnnnn 这个会报错 <PaiGack/post/http_client.HttpError.Connect: ...>


9. 增加启动动画 ASSI 字符动画？

10. resp 增加历史记录，工作区增加历史记录

11. i8n 国际化支持



1. tui 页面调整

1.1 主页面
空行
mpost 版本
---------- request 请求名（带命名空间 worksapce 名）全
|  | 请求方法 url
|  | 
|  |  [+/- body] [+/- headers]
|  |
|  |------ response ----- 全
...

空行
Keybord: 按键1（带颜色）    操作说明1 按键2（带颜色）    操作说明2  ... 
空行
空行


1.2 现在按住 esc 会退出，需要弹窗确认吗？

退出确认弹窗顶边现在是 "─ >quit ─" 应该是  "─> quit ─" 

quit 页面的确认退出，应该增加 q 的按键。现在只显示一个 quit

1.3 现在底部的按键提示内容，没有 Keybord: 按键1（带颜色）    操作说明1 按键2（带颜色）    操作说明2  ... 

1.4 支持设置 auth 信息
比如支持常见的 auth 方法，自动设置请求头
请求头现在只显示主动设置的，不能显示内置的。比如默认的 mpost 头。以及上面支持的 auth 配置的请求头。

1.5 
现在内容都是直接显示的文本内容，如果是 json/xml 内容应该支持点击节点显示/折叠。同时 json/xml 应该支持自动配置请求头

1.6 [x]
现在只支持发送文本内容，还需要支持发送文件，query参数等

和现有 auth / headers 一致的风格一起落下来：

  1. 请求标签页新增 params（或 query）
      • RequestTab 变为 params / body / auth / headers（显示为 [+ params] / [+ params (n)]），采用和 headers 一样的 k/v 结构化编辑，并与第 1 行的整行 URL ?k=v 双向同步（保存时同步清理/更新 url.query）。
  2. body 标签内部增加模式选择
      • 像 auth 的 [none] 下拉一样，在 body 区域顶部提供模式切换：none / raw / urlencoded / formdata / file。
      • raw：保持多行文本编辑（支持 JSON/XML 自动推断 Content-Type）。
      • urlencoded：k/v 表单编辑，发送时编码为 application/x-www-form-urlencoded。
      • formdata：支持多字段 k/v，每行可选类型 text 或 file（填写文件路径），发送时自动组装 multipart/form-data 和边界。
      • file：填写本地文件路径（支持 {{var}}），发送时读取文件原始字节流作为 body。

TODO（后续增强）：
  - [ ] file / formdata 文件路径增加类似 `o` 导入的交互式文件选择器浮层（当前先支持文本路径输入、`{{var}}` 与相对路径）。


1.7 支持查看/隐藏（默认应该是隐藏的，顶部显示的个数应该是 内置/总数 或者更合适的表示方式）内置请求头，包括内置的 mpost 请求头 和 auth 内置的请求头，以及 req body 类型设置的请求头。


1.8 req body 应该要支持选择类型，比如 json/xml 或者其他


1.7 [x] 支持 curl 导入

1.8 [x] 支持显示对应的 curl 命令





2. 安全及边界
2.1 保存的内容是否完整
2.2 对于恶意的 http 服务是否能正常支持，并拦截非法body和长度不对的情况
2.3 超时时间设置
2.4 ...


3. ws/sse 支持（SSE 已落地，ws 待做）
4. https 自定义证书 
5. grpc 支持
