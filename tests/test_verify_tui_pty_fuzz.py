#!/usr/bin/env python3
"""verify_tui_pty_fuzz.py 的 PTY 驱动单元测试。

覆盖 PTY 驱动在子进程已退出、master fd 已失效时的行为：随机按键可能合法地关闭 TUI，
macOS 上随后写 master 会抛 EIO，驱动必须把它转成「子进程已不在」的返回值，而不是
整个脚本 traceback 退出。

`write` 用「已关闭的 fd」构造失效会话，POSIX 与 Windows 行为一致，两个平台都跑；
`resize` 依赖 fcntl / termios 的 ioctl，仅在 POSIX 上覆盖。
"""

import os
import unittest

import verify_tui_pty_fuzz

HAS_PTY = verify_tui_pty_fuzz.pty is not None


class FuzzSessionDeadPtyTest(unittest.TestCase):
    def _dead_session(self):
        # 取一个已关闭的 fd 冒充失效的 master：对它的写/ioctl 都会抛 OSError。
        fd = os.open(os.devnull, os.O_RDWR)
        os.close(fd)
        session = verify_tui_pty_fuzz.FuzzSession.__new__(
            verify_tui_pty_fuzz.FuzzSession
        )
        session.master = fd
        return session

    def test_write_returns_false_after_master_closed(self):
        self.assertFalse(self._dead_session().write("j"))

    @unittest.skipIf(not HAS_PTY, "resize 依赖 fcntl / termios，仅 POSIX 可用")
    def test_resize_returns_false_after_master_closed(self):
        self.assertFalse(self._dead_session().resize(24, 80))


if __name__ == "__main__":
    unittest.main()
