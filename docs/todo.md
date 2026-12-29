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


3. ws/sse 支持
4. https 自定义证书 
5. grpc 支持
