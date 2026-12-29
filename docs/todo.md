
需要我现在按这个计划开始执行实际测试吗（例如先跑通现有 tui 测试，再用 Python PTY 驱动真实 mpost + demo_server.py 逐场景验证）？

现在“python server 有“sse 和“ ws 的测试吗？有文件的测试吗？有“ json/xml/graphql 的测试吗？


9. 增加启动动画 ASSI 字符动画？

10. resp 增加历史记录，工作区增加历史记录

11. i8n 国际化支持


2. 安全及边界
2.1 保存的内容是否完整
2.2 对于恶意的 http 服务是否能正常支持，并拦截非法body和长度不对的情况
2.3 超时时间设置
2.4 ...


3. [x] ws/sse 支持
   - SSE（`text/event-stream`）：响应头自动识别，事件逐条增量读。见 [design.md](design.md) §2.2。
   - WS（`ws://` / `wss://`）：scheme 判定 + 握手收发 + 消息日志 + 常驻可编辑的发送输入行
     （预设消息在编辑态里存），见 [ws.md](ws.md)。
4. https 自定义证书 
5. grpc 支持
6. [x] graphql 请求体（`mode: "graphql"`：query + variables，发出去是 `application/json` 的
   `{"query":…,"variables":{…}}`；query 内支持 `{{var}}` 插值，variables 非合法 JSON 拦下不发）。
   见 [graphql-body.md](graphql-body.md)。


验收参照的 abc2midi 软件 https://github.com/Milky2018/abc2midi.git 的 readme 重新编写 readme
