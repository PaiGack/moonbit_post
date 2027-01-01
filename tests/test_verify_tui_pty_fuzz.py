#!/usr/bin/env python3
"""verify_tui_pty_fuzz.py 的 PTY 驱动单元测试。

覆盖 PTY 驱动在子进程已退出、master fd 已失效时的行为：随机按键可能合法地关闭 TUI，
macOS 上随后写 master 会抛 EIO，驱动必须把它转成「子进程已不在」的返回值，而不是
整个脚本 traceback 退出。

PTY 只在 POSIX 平台可用（pty 模块依赖 termios），Windows 上整个用例跳过。
"""

import os
import unittest

try:
    import pty
except ImportError:  # Windows 没有 pty / termios
    pty = None

if pty is not None:
    import verify_tui_pty_fuzz


@unittest.skipIf(pty is None, "PTY 仅在 POSIX 平台可用")
class FuzzSessionDeadPtyTest(unittest.TestCase):
    def _dead_session(self):
        master, slave = pty.openpty()
        os.close(slave)
        os.close(master)
        session = verify_tui_pty_fuzz.FuzzSession.__new__(
            verify_tui_pty_fuzz.FuzzSession
        )
        session.master = master
        return session

    def test_write_returns_false_after_master_closed(self):
        self.assertFalse(self._dead_session().write("j"))

    def test_resize_returns_false_after_master_closed(self):
        self.assertFalse(self._dead_session().resize(24, 80))


if __name__ == "__main__":
    unittest.main()
