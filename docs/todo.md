1. 浮动窗口内的按键提示和下方按键提示信息重复了
2. req headers 的 builtin 出现了两个 >
3. 现在点击切换req的tab不跟手，点击的a光标定位的却是b
4. req 编辑名称时会出现 editing) nnamed) * (editing) --- 这种残留的阴影
5. workspace settings 现在不支持点击切换编辑内容，点开好像也不能切换 env 或者新建 env
6. Workspace 中的条目右侧会显示方法类型，而右边的 req 的内容的第一行就是 方法。两个是不是重复了？
7. req 的 Headers 的 builtin 是小写的字母开头的这合理吗？而且下面的 custom 也是小写的。并且 builtin 没有括号 custom 有括号。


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

