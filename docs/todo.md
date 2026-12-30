1. req header 无法直接编辑（没用自定义header时候）
2. req header 是不是应该新增一个 - 的按钮和对应的按键能删除。这个和 env 的编辑可能类似的。底比的对应直接叫 + Add 是不是就行了，不需要写 + add header/+ add variable 
3. 弹窗的页面的按钮没法点击
4. 编辑状态时点击顶部的其他状态时没有反应，应该给一个提示或者有对应的响应
5. 点击存在错位的情况
6. 现在好像没有 req 里面没有 cURL 了
6. req 里面的 Settings 是不是应该居右显示。settings 后面是 curl
7. 现在有颜色了 Send 应该不需要一个白色的光标在 S 字母上面了。给这个按钮置为“绿色或者其他颜色的就行了吧。然后按钮点击应该限制，响应结束前不能再点击（变色处理？）。
8. curl preview [secrets visible] [hide secrets (m)] 两个按钮不是重复了吗？




按这个计划开始执行实际测试吗（例如先跑通现有 tui 测试，再用 Python PTY 驱动真实 mpost + demo_server.py 逐场景验证）？

现在“python server 有“sse 和“ ws 的测试吗？有文件的测试吗？有“ json/xml/graphql 的测试吗？

9. 增加启动动画 ASSI 字符动画？

10. resp 增加历史记录，工作区增加历史记录

11. i8n 国际化支持


2. 安全及边界
2.1 保存的内容是否完整
2.2 对于恶意的 http 服务是否能正常支持，并拦截非法body和长度不对的情况
2.3 超时时间设置
2.4 ...


验收参照的 abc2midi 软件 https://github.com/Milky2018/abc2midi.git


以 abc2midi https://github.com/Milky2018/abc2midi.git 为兼容性基准，整理安全及边界测试用例和通过标准。按照这个标准执行验证。

