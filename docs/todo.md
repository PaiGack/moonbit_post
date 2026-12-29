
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


验收参照的 abc2midi 软件 https://github.com/Milky2018/abc2midi.git 的 readme 重新编写 readme


gitthub ci windows fail
https://github.com/PaiGack/moonbit_post/actions/runs/52552133597/job/162596946908

watch_windows.c
   Creating library D:\a\moonbit_post\moonbit_post\_build\curl_cli\native\debug\build\cmd\mpost\mpost.lib and object D:\a\moonbit_post\moonbit_post\_build\curl_cli\native\debug\build\cmd\mpost\mpost.exp
Finished. moon: ran 96 tasks, now up to date
Finished. moon: no work to do
Finished. moon: no work to do
[PaiGack/post] test tests/pty_tui_test.mbt:437 ("pty: p3 keys drive help, view switch, filter and edit") failed: tests/pty_tui_test.mbt:506:11-506:57@PaiGack/post FAILED: enter after edit did not send:                      Length: 5       ncion: close     ✓ draft saved in memory only (not a workspace request) Tip: /filter:healthescclear?keys25h2026h2026l2026h2026l2026h2026l2026h2026l25l● 200 OK1ms       5 B[+ headers (3)] [+ raw]  [- timeline]* Setting validate_certificates=true* Setting redirects=true* Setting timeout=30000ms* Setting connect_timeout=10000ms* Setting max_body_bytes=4194304> GET /edited> Host: 127.0.0.1:54075> Connection: close> Accept: */*> Accept-Encoding: gzip, deflate> User-Agent: mpost* Sending request to server< HTTP/1.1 200 OK< Content-Type: text/plain< Content-Length: 5< Connection: close* [5 B received]Tip: / filter: health  esc clear  ? keys                                25h
[PaiGack/post] test tests/pty_tui_test.mbt:543 ("pty: 1 and 2 switch panel focus and the key scope follows") failed: tests/pty_tui_test.mbt:582:11-582:63@PaiGack/post FAILED: 3 did not focus the response pane: 2026h2026l25l:> - {↑↓ move ←→ fold  r view  ↵/spce send 1 tree1520025h2026h2026l2026h2026l2026h2026l25l● 200 OK2ms       20 B (3)] [+ raw] [+ tmline]- {  >   - "alpha":{"beta":1}}[2/5]  [200]25h
[PaiGack/post] test workspace/workspace_test.mbt:56 ("find_root: 最近的 .mpost/ 优先") failed: workspace/workspace_test.mbt:64:3-64:53@PaiGack/post FAILED: `Some("C:\\Users\\RUNNER~1\\AppData\\Local\\Temp\\wnear.5368.be0da36a\\sub") != Some("C:\\Users\\RUNNER~1\\AppData\\Local\\Temp\\wnear.5368.be0da36a/sub")`
diff:
Some(
  -"C:\\Users\\RUNNER~1\\AppData\\Local\\Temp\\wnear.5368.be0da36a\\sub"
  +"C:\\Users\\RUNNER~1\\AppData\\Local\\Temp\\wnear.5368.be0da36a/sub",
)
[PaiGack/post] test workspace/workspace_test.mbt:209 ("find_root: 相对路径也能命中上层 .mpost/") failed: workspace/workspace_test.mbt:217:7-217:45@PaiGack/post FAILED: `false` is not true
Total tests: 683, passed: 679, failed: 4. [native]
Error: Process completed with exit code 1.

