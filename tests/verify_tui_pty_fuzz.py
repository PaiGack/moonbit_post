#!/usr/bin/env python3
"""Fuzz testing for mpost's full-screen TUI over a real PTY.

Drives the compiled native `mpost.exe` together with `tests/demo_server.py`
using seeded, reproducible sequences of:

  * ordinary and control keys (navigation, editing, modals, send, stop-stream)
  * Kitty keyboard protocol sequences (`CSI 13;5u` = Ctrl+Enter)
  * SGR mouse press/release events (left / middle / right / wheel / modifier)
  * bracketed pastes (curl commands and arbitrary binary-ish text)
  * dynamic terminal resizes (with forced `SIGWINCH` so the TUI always notices)

Each round verifies the general TUI baseline: no panic / abnormal exit, no deadlock,
clean alternate-screen and mouse/paste teardown, and no corrupt workspace JSON.

Usage:
    python3 tests/verify_tui_pty_fuzz.py [--rounds 15] [--steps 60] [--seed 1000] \
        [--binary /path/to/mpost.exe] [--server /path/to/demo_server.py]
"""

import argparse
import json
import os
import random
import re
import select
import shutil
import socket
import struct
import subprocess
import sys
import tempfile
import time

# PTY 只在 POSIX 可用；Windows 下模块仍可导入（供 tests/test_verify_tui_pty_fuzz.py 使用）。
try:
    import fcntl
    import pty
    import termios
except ImportError:
    fcntl = pty = termios = None

REPO = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
DEFAULT_BINARY = f"{REPO}/_build/native/debug/build/cmd/mpost/mpost.exe"
DEFAULT_SERVER = f"{REPO}/tests/demo_server.py"

ANSI_RE = re.compile(r"\x1b\[[0-9;?=>]*[A-Za-z]|\x1b\][^\x07]*\x07")


def strip_ansi(s: str) -> str:
    return ANSI_RE.sub("", s)


def free_port() -> int:
    with socket.socket(socket.AF_INET, socket.SOCK_STREAM) as s:
        s.bind(("127.0.0.1", 0))
        return s.getsockname()[1]


def set_winsize(fd: int, rows: int, cols: int) -> None:
    fcntl.ioctl(fd, termios.TIOCSWINSZ, struct.pack("HHHH", rows, cols, 0, 0))


class FuzzSession:
    """A PTY session that keeps the complete raw output for teardown checks."""

    def __init__(self, args, cwd, env=None, rows=40, cols=120, binary=DEFAULT_BINARY):
        self.master, slave = pty.openpty()
        set_winsize(slave, rows, cols)
        full_env = os.environ.copy()
        if env:
            full_env.update(env)

        def setup_ctty():
            os.setsid()
            fcntl.ioctl(slave, termios.TIOCSCTTY, 0)

        self.proc = subprocess.Popen(
            [binary] + args,
            stdin=slave,
            stdout=slave,
            stderr=slave,
            cwd=cwd,
            env=full_env,
            preexec_fn=setup_ctty,
            close_fds=True,
        )
        os.close(slave)
        self.raw_buf = ""

    def write(self, data: str) -> bool:
        """Write to the PTY. Returns False when the child is already gone.

        A fuzz key sequence may legitimately quit the TUI; once the slave is
        closed macOS fails the master write with EIO, so the driver must stop
        feeding input instead of crashing with a traceback.
        """
        try:
            os.write(self.master, data.encode("utf-8"))
        except OSError:
            return False
        return True

    def resize(self, rows: int, cols: int) -> bool:
        """Resize the PTY window. Returns False when the child is already gone."""
        try:
            set_winsize(self.master, rows, cols)
            # TIOCSWINSZ with the same dimensions does not re-deliver SIGWINCH;
            # a transient 0x0 then target size forces the TUI to re-read its size.
            set_winsize(self.master, 0, 0)
            set_winsize(self.master, rows, cols)
        except OSError:
            return False
        return True

    def _read_chunk(self, timeout: float) -> str:
        r, _, _ = select.select([self.master], [], [], timeout)
        if not r:
            return ""
        try:
            chunk = os.read(self.master, 65536)
        except OSError:
            return ""
        if not chunk:
            return ""
        text = chunk.decode("utf-8", errors="replace")
        self.raw_buf += text
        return text

    def read_until(self, needle: str, timeout: float = 3.0) -> str:
        deadline = time.time() + timeout
        local = []
        while time.time() < deadline:
            text = self._read_chunk(0.1)
            if not text:
                break
            local.append(text)
            joined = "".join(local)
            if needle in joined or needle in strip_ansi(joined):
                return joined
        return "".join(local)

    def drain(self, idle: float = 0.015, max_wait: float = 0.08) -> str:
        end = time.time() + max_wait
        local = []
        while time.time() < end:
            text = self._read_chunk(idle)
            if not text:
                break
            local.append(text)
        return "".join(local)

    def quit(self, timeout: float = 5.0):
        """Send escalating quit keys; return (exit_code, None) or (None, reason)."""
        for key in ("\x1b", "\x1b", "q", "\x03"):
            if self.proc.poll() is not None:
                break
            if not self.write(key):
                break
            self.drain(idle=0.05, max_wait=0.25)
        if self.proc.poll() is None:
            try:
                self.proc.wait(timeout=min(timeout, 2.0))
            except subprocess.TimeoutExpired:
                self.proc.kill()
                self.proc.wait()
                return None, "deadlock: process did not exit after Esc/q/Ctrl+C"
        self.drain(idle=0.05, max_wait=0.25)
        return self.proc.returncode, None

    def close(self) -> None:
        try:
            os.close(self.master)
        except OSError:
            pass


def write_collection(path: str, base: str, port: int) -> None:
    """A collection exercising HTTP, SSE, WebSocket, folders and variables."""
    col = {
        "variable": [{"key": "baseUrl", "value": base}],
        "info": {"name": "fuzz"},
        "item": [
            {
                "name": "alpha",
                "request": {
                    "method": "GET",
                    "header": [],
                    "url": {"raw": "{{baseUrl}}/echo?g={{$guid}}&r={{$randomInt}}"},
                },
            },
            {
                "name": "beta",
                "request": {
                    "method": "POST",
                    "header": [{"key": "X-A", "value": "1"}],
                    "url": {"raw": "{{baseUrl}}/echo"},
                },
            },
            {
                "name": "sse",
                "request": {
                    "method": "GET",
                    "header": [],
                    "url": {"raw": "{{baseUrl}}/sse?count=3&delay_ms=60"},
                },
            },
            {
                "name": "ws",
                "request": {
                    "method": "GET",
                    "header": [],
                    "url": {"raw": f"ws://127.0.0.1:{port}/ws"},
                    "x-mpost-ws": {"message": "ping"},
                },
            },
            {
                "name": "folder",
                "item": [
                    {
                        "name": "nested",
                        "request": {
                            "method": "GET",
                            "header": [],
                            "url": {"raw": "{{baseUrl}}/status/404"},
                        },
                    }
                ],
            },
        ],
    }
    with open(path, "w") as f:
        json.dump(col, f)


def check_teardown(raw_buf: str, code: int) -> list:
    problems = []
    if code != 0:
        problems.append(f"exit code {code}")
    for name, seq in (
        ("alt screen exit", "\x1b[?1049l"),
        ("SGR mouse disable", "\x1b[?1006l"),
        ("bracketed paste disable", "\x1b[?2004l"),
        ("cursor show", "\x1b[?25h"),
    ):
        if seq not in raw_buf:
            problems.append(f"missing {name} ({seq!r})")
    plain = strip_ansi(raw_buf).lower()
    for marker in (
        "panic",
        "moonbit_panic",
        "out of bounds",
        "index out of range",
        "cannot run the interactive browser",
    ):
        if marker in plain:
            problems.append(f"panic marker {marker!r} in output")
    return problems


def check_workspace_json(ws: str) -> list:
    problems = []
    for root, _, files in os.walk(ws):
        for fn in files:
            if fn.endswith(".json"):
                try:
                    with open(os.path.join(root, fn)) as f:
                        json.load(f)
                except Exception as e:
                    problems.append(f"corrupt JSON {fn}: {e}")
    return problems


def fuzz_round(seed: int, steps: int, base: str, port: int, tmp: str, binary: str):
    """Run one seeded fuzz round. Returns a list of problem strings."""
    rng = random.Random(seed)
    ws = os.path.join(tmp, f"ws_{seed}")
    os.makedirs(ws, exist_ok=True)
    col_path = os.path.join(tmp, f"col_{seed}.json")
    write_collection(col_path, base, port)

    s = FuzzSession(
        [col_path],
        cwd=ws,
        env={"MPOST_WORKSPACE": ws, "MPOST_TIMEOUT_MS": "1500"},
        binary=binary,
    )
    init = s.read_until("alpha", timeout=3)
    if "alpha" not in strip_ansi(init):
        s.close()
        return [f"startup failed: {strip_ansi(init)[:200]!r}"]

    keys = list("jkhlgGzZ123pbAHBcWyrwxvdos?/i a") + [
        "\r", " ", "\x1b", "\t", "\x1b[Z",
        "\x1b[A", "\x1b[B", "\x1b[C", "\x1b[D", "\x1b[5~", "\x1b[6~",
        "\x13", "\x03", "\x15", "\x0b", "\x01", "\x05", "\x17", "\x04",
        "\x1b[13;5u", "\x1b[200~curl http://x/foo\r\n\x1b[201~",
    ]
    printable = "abcXYZ0139/:-_{}\"'\\ <>?&=%\t"
    trace = []
    problems = []

    for step in range(steps):
        if s.proc.poll() is not None:
            break
        r = rng.random()
        if r < 0.55:
            # A burst of 1..5 key events (possibly interleaved with text).
            chunk = "".join(
                rng.choice(keys)
                + (rng.choice(printable) if rng.random() < 0.25 else "")
                for _ in range(rng.randint(1, 5))
            )
            if not s.write(chunk):
                trace.append(f"keys:{chunk!r} (child gone)")
                break
            trace.append(f"keys:{chunk!r}")
        elif r < 0.75:
            btn = rng.choice([0, 1, 2, 64, 65])
            col = rng.randint(1, 130)
            row = rng.randint(1, 45)
            seq = f"\x1b[<{btn};{col};{row}M\x1b[<{btn};{col};{row}m"
            if not s.write(seq):
                trace.append(f"mouse:{btn},{col},{row} (child gone)")
                break
            trace.append(f"mouse:{btn},{col},{row}")
        elif r < 0.90:
            rows = rng.choice([2, 3, 4, 10, 20, 24, 40, 60])
            cols = rng.choice([10, 18, 30, 50, 57, 80, 120, 160])
            if not s.resize(rows, cols):
                trace.append(f"resize:{rows}x{cols} (child gone)")
                break
            trace.append(f"resize:{rows}x{cols}")
        else:
            text = "".join(
                rng.choice(printable + "\r\n") for _ in range(rng.randint(1, 60))
            )
            if not s.write(f"\x1b[200~{text}\x1b[201~"):
                trace.append(f"paste:{text!r} (child gone)")
                break
            trace.append(f"paste:{text!r}")

        out = s.drain()
        plain = strip_ansi(out).lower()
        if any(m in plain for m in ("panic", "moonbit_panic", "out of bounds", "index out of range")):
            problems.append(f"panic at step {step}: {strip_ansi(out)[:300]!r}")
            break

    if s.proc.poll() is None:
        code, reason = s.quit()
        if reason:
            problems.append(f"{reason}; trace tail={trace[-15:]}")
    else:
        s.drain(idle=0.05, max_wait=0.25)
        code = s.proc.returncode

    if code is not None:
        problems.extend(check_teardown(s.raw_buf, code))
    problems.extend(check_workspace_json(ws))
    s.close()
    return problems


def wait_for_server(port: int, proc: subprocess.Popen) -> bool:
    for _ in range(60):
        if proc.poll() is not None:
            return False
        try:
            with socket.create_connection(("127.0.0.1", port), timeout=0.2):
                return True
        except OSError:
            time.sleep(0.05)
    return False


def main() -> int:
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--rounds", type=int, default=15)
    parser.add_argument("--steps", type=int, default=60)
    parser.add_argument("--seed", type=int, default=1000)
    parser.add_argument("--binary", default=DEFAULT_BINARY)
    parser.add_argument("--server", default=DEFAULT_SERVER)
    args = parser.parse_args()

    if pty is None:
        print("PTY is only available on POSIX platforms")
        return 2

    if not os.path.isfile(args.binary):
        print(f"binary not found: {args.binary}; run `moon build cmd/mpost --target native`")
        return 2

    port = free_port()
    srv = subprocess.Popen(
        [sys.executable, args.server, str(port)],
        stdout=subprocess.DEVNULL,
        stderr=subprocess.DEVNULL,
    )
    if not wait_for_server(port, srv):
        srv.terminate()
        print("demo_server.py failed to start")
        return 2

    base = f"http://127.0.0.1:{port}"
    tmp = tempfile.mkdtemp(prefix="mpost_fuzz_")
    failures = []
    try:
        for i in range(args.rounds):
            seed = args.seed + i
            problems = fuzz_round(seed, args.steps, base, port, tmp, args.binary)
            if problems:
                failures.append((seed, problems))
                print(f"[FAIL] seed={seed}: {problems}")
            else:
                print(f"[PASS] seed={seed} ({args.steps} random events)")
    finally:
        srv.terminate()
        srv.wait(timeout=5)
        shutil.rmtree(tmp, ignore_errors=True)

    print(f"\nFuzz summary: {args.rounds - len(failures)}/{args.rounds} rounds passed")
    for seed, problems in failures:
        print(f"  seed {seed}: {problems}")
    return 0 if not failures else 1


if __name__ == "__main__":
    sys.exit(main())
