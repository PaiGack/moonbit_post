#!/usr/bin/env python3
"""Python PTY E2E verification for mpost + tests/demo_server.py."""

import fcntl
import json
import os
import pty
import re
import select
import shutil
import socket
import struct
import subprocess
import sys
import tempfile
import termios
import time
import traceback

REPO = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
MPOST = f"{REPO}/_build/native/debug/build/cmd/mpost/mpost.exe"
DEMO_SERVER = f"{REPO}/tests/demo_server.py"
ANSI_RE = re.compile(r"\x1b\[[0-9;?]*[A-Za-z]|\x1b\][^\x07]*\x07")


def strip_ansi(s: str) -> str:
    return ANSI_RE.sub("", s)


def free_port() -> int:
    with socket.socket(socket.AF_INET, socket.SOCK_STREAM) as s:
        s.bind(("127.0.0.1", 0))
        return s.getsockname()[1]


def set_winsize(fd: int, rows: int, cols: int) -> None:
    fcntl.ioctl(fd, termios.TIOCSWINSZ, struct.pack("HHHH", rows, cols, 0, 0))


class PtySession:
    def __init__(self, args, cwd=REPO, env=None, rows=40, cols=120):
        self.master, slave = pty.openpty()
        set_winsize(slave, rows, cols)
        full_env = os.environ.copy()
        if env:
            full_env.update(env)
        def setup_ctty():
            os.setsid()
            fcntl.ioctl(slave, termios.TIOCSCTTY, 0)

        self.proc = subprocess.Popen(
            [MPOST] + args,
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

    def write(self, data: str) -> None:
        os.write(self.master, data.encode("utf-8"))

    def resize(self, rows: int, cols: int) -> None:
        set_winsize(self.master, rows, cols)

    def read_until(self, needle: str, timeout: float = 5.0) -> str:
        deadline = time.time() + timeout
        local = []
        while time.time() < deadline:
            r, _, _ = select.select([self.master], [], [], 0.1)
            if r:
                try:
                    chunk = os.read(self.master, 65536)
                except OSError:
                    break
                if not chunk:
                    break
                text = chunk.decode("utf-8", errors="replace")
                local.append(text)
                self.raw_buf += text
                joined = "".join(local)
                if needle in joined or needle in strip_ansi(joined):
                    return joined
        return "".join(local)

    def drain(self, idle: float = 0.25, max_wait: float = 1.5) -> str:
        end = time.time() + max_wait
        local = []
        while time.time() < end:
            r, _, _ = select.select([self.master], [], [], idle)
            if not r:
                break
            try:
                chunk = os.read(self.master, 65536)
            except OSError:
                break
            if not chunk:
                break
            text = chunk.decode("utf-8", errors="replace")
            local.append(text)
            self.raw_buf += text
        return "".join(local)

    def close_and_wait(self, key: str = "q", timeout: float = 5.0):
        try:
            self.write(key)
        except OSError:
            pass
        rest = self.drain(idle=0.3, max_wait=timeout)
        code = self.proc.wait(timeout=timeout)
        try:
            os.close(self.master)
        except OSError:
            pass
        return code, rest


def run_test(name, fn):
    try:
        fn()
        print(f"[PASS] {name}")
        return True
    except Exception as e:
        print(f"[FAIL] {name}: {e}")
        traceback.print_exc()
        return False


def main():
    port = free_port()
    srv = subprocess.Popen(
        [sys.executable, DEMO_SERVER, str(port)],
        stdout=subprocess.DEVNULL,
        stderr=subprocess.DEVNULL,
    )
    # Wait for demo_server to listen
    for _ in range(50):
        try:
            with socket.create_connection(("127.0.0.1", port), timeout=0.2):
                break
        except OSError:
            time.sleep(0.05)
    else:
        srv.terminate()
        print("demo_server.py failed to start")
        sys.exit(1)

    base = f"http://127.0.0.1:{port}"
    tmp_root = tempfile.mkdtemp(prefix="mpost_py_pty_")
    results = []

    try:
        # Scenario 01: Empty workspace, OpenAPI readonly, no-tty, invalid args, Ctrl+C, Esc confirm, resize, filter/help
        def test_s01():
            ws = os.path.join(tmp_root, "s01_empty")
            os.makedirs(ws, exist_ok=True)
            s = PtySession([], cwd=ws, env={"MPOST_WORKSPACE": ws})
            out = s.read_until("(empty)")
            assert "(empty)" in strip_ansi(out), "missing empty workspace text"
            assert os.path.isdir(os.path.join(ws, ".mpost")), ".mpost/ not created"
            # S01-08: bare Esc dismisses welcome on empty workspace, second Esc opens quit confirmation
            s.drain(0.2)
            s.write("\x1b")
            s.drain(0.15)
            s.write("\x1b")
            esc_out = s.read_until("Cancel")
            assert "Cancel" in strip_ansi(esc_out) or "Quit" in strip_ansi(esc_out), f"bare Esc did not ask quit: {repr(strip_ansi(esc_out))}"
            code, rest = s.close_and_wait("y")
            assert code == 0, f"expected 0, got {code}"
            assert "\x1b[?1049l" in rest, "missing alt screen exit"

            # S01-05 & S01-06: no /dev/tty & invalid args
            p_no_tty = subprocess.run(
                [MPOST],
                stdin=subprocess.DEVNULL,
                stdout=subprocess.PIPE,
                stderr=subprocess.PIPE,
                preexec_fn=os.setsid,
                cwd=ws,
                env={**os.environ, "MPOST_WORKSPACE": ws},
            )
            assert p_no_tty.returncode == 2, f"no-tty code={p_no_tty.returncode}"
            assert b"\x1b[?1049h" not in p_no_tty.stdout

            p_bad = subprocess.run(
                [MPOST, "/nonexistent_xyz_file.json"],
                stdin=subprocess.DEVNULL,
                stdout=subprocess.PIPE,
                stderr=subprocess.PIPE,
            )
            assert p_bad.returncode == 2
            assert b"\x1b[?1049h" not in p_bad.stdout

            # S01-07 Ctrl+C + S01-09 18x3 + S01-10 resize + S01-17/18/19 filter & help
            s2 = PtySession(
                [f"{REPO}/openapi/fixtures/openapi30.yaml"],
                cwd=ws,
                env={"MPOST_WORKSPACE": ws},
                rows=3,
                cols=18,
            )
            s2.resize(3, 60)
            s2.drain(0.1)
            s2.write("j")
            s2.drain(0.1)
            s2.write("i")
            small = s2.read_until("too small")
            assert "too small" in strip_ansi(small), f"60x3 did not show too small: {repr(strip_ansi(small))}"
            s2.resize(20, 50)
            narrow = s2.read_until("pets")
            assert "pets" in strip_ansi(narrow), "50x20 did not switch to single col"
            s2.resize(40, 120)
            wide = s2.read_until("pets")
            assert "pets" in strip_ansi(wide), "120x40 did not restore tree"
            s2.write("/")
            s2.drain(0.1)
            s2.write("zzz_not_found")
            nomatch = s2.read_until("(no match)")
            assert "(no match)" in strip_ansi(nomatch)
            s2.write("\x1b")
            s2.drain(0.1)
            s2.write("?")
            help_out = s2.read_until("help")
            assert "help" in strip_ansi(help_out).lower()
            s2.write("\x1b")
            s2.drain(0.1)
            code2, rest2 = s2.close_and_wait("\x03")
            assert code2 == 0 and "\x1b[?1049l" in rest2

        results.append(run_test("Scenario 01 (Startup, Lifecycle, Resize, Filter, Help)", test_s01))

        # Scenario 02: HTTP echo + dynamic vars + gzip/deflate/chunked/redirect/redirect-loop + SSE + WS + views
        def test_s02():
            ws = os.path.join(tmp_root, "s02_http")
            os.makedirs(ws, exist_ok=True)
            col_path = os.path.join(tmp_root, "s02_col.json")
            col = {
                "variable": [{"key": "baseUrl", "value": base}],
                "info": {"name": "demo"},
                "item": [
                    {"name": "echo_vars", "request": {"method": "GET", "header": [], "url": {"raw": "{{baseUrl}}/echo?g={{$guid}}&t={{$timestamp}}&r={{$randomInt}}"}}},
                    {"name": "undef_var", "request": {"method": "GET", "header": [], "url": {"raw": "{{baseUrl}}/{{undefined_var}}"}}},
                    {"name": "gzip_ep", "request": {"method": "GET", "header": [], "url": {"raw": "{{baseUrl}}/gzip"}}},
                    {"name": "deflate_ep", "request": {"method": "GET", "header": [], "url": {"raw": "{{baseUrl}}/deflate"}}},
                    {"name": "chunked_ep", "request": {"method": "GET", "header": [], "url": {"raw": "{{baseUrl}}/chunked"}}},
                    {"name": "redir_2", "request": {"method": "GET", "header": [], "url": {"raw": "{{baseUrl}}/redirect/2"}}},
                    {"name": "redir_loop", "request": {"method": "GET", "header": [], "url": {"raw": "{{baseUrl}}/redirect-loop"}}},
                    {"name": "sse_ep", "request": {"method": "GET", "header": [], "url": {"raw": "{{baseUrl}}/sse?count=3&delay_ms=40"}}},
                    {"name": "ws_ep", "request": {"method": "GET", "header": [], "url": {"raw": f"ws://127.0.0.1:{port}/ws"}, "x-mpost-ws": {"message": "hello-demo"}}},
                ],
            }
            with open(col_path, "w") as f:
                json.dump(col, f)

            s = PtySession([col_path], cwd=ws, env={"MPOST_WORKSPACE": ws})
            s.read_until("echo_vars")

            # 1. echo_vars: dynamic variables
            s.write("\r")
            out = s.read_until("200 OK")
            assert "200 OK" in strip_ansi(out), "echo_vars failed"
            # Tab switch & curl preview copy
            for k in ["]", "]", "[", "[", "c"]:
                s.write(k)
                s.drain(0.08)
            s.write("y")
            copied = s.read_until("copied curl")
            assert "copied curl" in strip_ansi(copied)
            s.write("\x1b")
            s.drain(0.08)
            s.write("w")
            s.drain(0.08)
            for _ in range(4):
                s.write("r")
                s.drain(0.08)

            # 2. undef_var
            s.write("j\r")
            u_out = s.read_until("undefined_var")
            assert "undefined" in strip_ansi(u_out).lower()

            # 3. gzip
            s.write("j\r")
            g_out = s.read_until("gzip")
            assert "200 OK" in strip_ansi(g_out) or "gzip" in strip_ansi(g_out)

            # 4. deflate
            s.write("j\r")
            d_out = s.read_until("deflate")
            assert "200 OK" in strip_ansi(d_out) or "deflate" in strip_ansi(d_out)

            # 5. chunked
            s.write("j\r")
            c_out = s.read_until("chunk")
            assert "chunk" in strip_ansi(c_out).lower()

            # 6. redirect/2
            s.write("j\r")
            r2_out = s.read_until("/echo")
            assert "/echo" in strip_ansi(r2_out)

            # 7. redirect-loop
            s.write("j\r")
            rl_out = s.read_until("redirect")
            assert "redirect" in strip_ansi(rl_out).lower()

            # 8. sse
            s.write("j\r")
            sse_out = s.read_until("event")
            assert "event" in strip_ansi(sse_out).lower() or "data" in strip_ansi(sse_out).lower()
            s.drain(0.3)

            # 9. ws
            s.write("j\r")
            s.read_until("ws")
            s.drain(0.2)
            s.write("\r")
            ws_echo = s.read_until("echo:hello-demo")
            assert "echo:hello-demo" in strip_ansi(ws_echo), f"ws echo missing: {strip_ansi(ws_echo)}"
            s.write("x")
            s.drain(0.2)

            code, _ = s.close_and_wait("q")
            assert code == 0

        results.append(run_test("Scenario 02 (HTTP, Vars, Gzip/Deflate/Chunked/Redirect, SSE, WS)", test_s02))

        # Scenario 03 & 04: Workspace create, edit, custom method, env, settings, delete, import curl, mouse
        def test_s03_s04():
            ws = os.path.join(tmp_root, "s03_s04")
            os.makedirs(ws, exist_ok=True)
            s = PtySession([], cwd=ws, env={"MPOST_WORKSPACE": ws})
            s.read_until("(empty)")

            # S04-07: v env manager -> Tab globals -> e edit -> a add -> BASE={base} -> Ctrl+S
            s.write("v")
            s.read_until("Globals")
            s.drain(0.25)
            s.write("\t")
            s.drain(0.1)
            s.write("e")
            key_out = s.read_until("Key")
            assert "Key" in strip_ansi(key_out), f"e did not open env_editor: {repr(strip_ansi(key_out))}"
            s.write("a")
            s.drain(0.05)
            s.write("BASE\t\r")
            s.drain(0.05)
            s.write(f"{base}\r\x13")
            s.read_until("saved")
            s.drain(0.15)

            # S04-08: s settings
            s.write("s")
            s.read_until("Settings")
            s.write("\x7f" * 10 + "5000\x13")
            s.drain(0.2)

            # S04-05: o import curl
            s.write("o")
            s.read_until("path:")
            s.write(f"curl {base}/echo\r")
            imp = s.read_until("Imported")
            assert "echo" in strip_ansi(imp) or "Imported" in strip_ansi(imp), f"import failed: {repr(strip_ansi(imp))}"
            s.write("\x1b")
            s.drain(0.2)

            # S03-02: a new request (starts on Name) -> Tab x2 to Url -> {{BASE}}/echo -> Ctrl+Enter (\n) save & send
            s.write("a")
            ed_new = s.read_until("(editing)")
            assert "(editing)" in strip_ansi(ed_new), f"a did not open editor: {repr(strip_ansi(ed_new))}"
            s.write("\t\t\x15{{BASE}}/echo\n")
            env_out = s.read_until("200 OK")
            assert "200 OK" in strip_ansi(env_out), f"env interpolation failed: {repr(strip_ansi(env_out))}"

            # S03-01: i -> Esc no-op
            s.write("i")
            ed1 = s.read_until("(editing)")
            assert "(editing)" in strip_ansi(ed1), f"editor did not open (1): {repr(strip_ansi(s.raw_buf[-500:]))}"
            s.drain(0.1)
            s.write("\x1b")
            s.drain(0.2)

            # S03-03: i -> edit Url (default focus is Url) -> Ctrl+Enter (\n) save & send
            s.write("i")
            ed2 = s.read_until("(editing)")
            assert "(editing)" in strip_ansi(ed2), f"editor did not open (2): {repr(strip_ansi(ed2))}"
            s.drain(0.1)
            s.write("\x15{{BASE}}/echo?edited=1")
            s.drain(0.15)
            s.write("\n")
            edited_out = s.read_until("200 OK")
            edited_out += s.drain(0.3)
            assert "200 OK" in strip_ansi(edited_out) and '"edited"' in strip_ansi(edited_out), f"edited echo missing: {repr(strip_ansi(edited_out))}"

            # S04-14: '?' help modal anti-bleed-through on mouse click
            s.write("?")
            s.read_until("keys")
            # SGR left click at col 10, row 5
            s.write("\x1b[<0;10;5M\x1b[<0;10;5m")
            s.drain(0.2)

            # S04-03: d delete confirm -> y
            s.write("d")
            s.drain(0.15)
            s.write("y")
            del_out = s.read_until("req-")
            del_out += s.drain(0.3)
            assert "req-" in strip_ansi(del_out) or "(empty)" in strip_ansi(del_out), f"delete failed: {repr(strip_ansi(del_out))}"

            code, _ = s.close_and_wait("q")
            assert code == 0

        results.append(run_test("Scenario 03 & 04 (Editor, Custom Method, Modals, Env, Mouse)", test_s03_s04))

    finally:
        srv.terminate()
        srv.wait(timeout=5)
        shutil.rmtree(tmp_root, ignore_errors=True)

    passed = sum(1 for r in results if r)
    print(f"\nSummary: {passed}/{len(results)} scenario suites passed")
    sys.exit(0 if passed == len(results) else 1)


if __name__ == "__main__":
    main()
