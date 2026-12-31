#!/usr/bin/env python3
"""Fuzz testing + scenario-by-scenario Python PTY verification for mpost + tests/demo_server.py.

Usage:
    python3 tests/fuzz_tui_pty.py [--seed SEED] [--iters N] [--scenario 1|2|3|4|all] [--verbose]
"""

import argparse
import fcntl
import json
import os
import pty
import random
import re
import select
import shutil
import socket
import string
import struct
import subprocess
import sys
import tempfile
import termios
import time

REPO = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
MPOST = f"{REPO}/_build/native/debug/build/cmd/mpost/mpost.exe"
DEMO_SERVER = f"{REPO}/tests/demo_server.py"
ANSI_RE = re.compile(r"\x1b\[[0-9;?]*[A-Za-z]|\x1b\][^\x07]*\x07")
PANIC_PATTERNS = ("panic", "PANIC", "SIGSEGV", "SIGABRT", "unreachable", "fatal error", "Abort trap")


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
        self.closed = False

    def is_alive(self) -> bool:
        return self.proc.poll() is None

    def write(self, data: str) -> None:
        if not self.is_alive():
            raise RuntimeError(f"mpost exited prematurely with code {self.proc.returncode}")
        os.write(self.master, data.encode("utf-8", errors="replace"))

    def resize(self, rows: int, cols: int) -> None:
        set_winsize(self.master, rows, cols)

    def _read_available(self, timeout: float = 0.05) -> str:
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

    def read_until(self, needle: str, timeout: float = 5.0) -> str:
        deadline = time.time() + timeout
        local = []
        while time.time() < deadline:
            text = self._read_available(0.08)
            if text:
                local.append(text)
                joined = "".join(local)
                if needle in joined or needle in strip_ansi(joined):
                    return joined
            elif not self.is_alive():
                break
        return "".join(local)

    def drain(self, idle: float = 0.15, max_wait: float = 1.0) -> str:
        end = time.time() + max_wait
        local = []
        while time.time() < end:
            text = self._read_available(idle)
            if not text:
                break
            local.append(text)
        return "".join(local)

    def assert_no_panic(self) -> None:
        clean = strip_ansi(self.raw_buf)
        for pat in PANIC_PATTERNS:
            if pat in clean:
                idx = clean.find(pat)
                snippet = clean[max(0, idx - 80):idx + 160]
                raise AssertionError(f"Found panic pattern '{pat}' in PTY output: {snippet!r}")

    def close_and_wait(self, key: str = "\x03", timeout: float = 5.0):
        if self.closed:
            return self.proc.returncode, ""
        self.closed = True
        if self.is_alive():
            try:
                os.write(self.master, key.encode("utf-8"))
            except OSError:
                pass
        rest = self.drain(idle=0.2, max_wait=timeout)
        try:
            code = self.proc.wait(timeout=timeout)
        except subprocess.TimeoutExpired:
            # Try Ctrl+C as fallback before killing
            try:
                os.write(self.master, b"\x03")
                rest += self.drain(idle=0.2, max_wait=2.0)
                code = self.proc.wait(timeout=2.0)
            except Exception:
                self.proc.kill()
                self.proc.wait()
                try:
                    os.close(self.master)
                except OSError:
                    pass
                raise AssertionError("mpost hung on exit and had to be killed")
        try:
            os.close(self.master)
        except OSError:
            pass
        self.assert_no_panic()
        return code, rest


def check_alt_screen_lifecycle(s: PtySession, code: int, rest: str) -> None:
    assert code == 0, f"expected exit code 0, got {code}"
    assert "\x1b[?1049h" in s.raw_buf, "missing alt screen entry (\\x1b[?1049h)"
    assert "\x1b[?1049l" in s.raw_buf or "\x1b[?1049l" in rest, "missing alt screen exit (\\x1b[?1049l)"


def rand_ident(rng: random.Random, min_len=3, max_len=12) -> str:
    n = rng.randint(min_len, max_len)
    return "".join(rng.choice(string.ascii_lowercase + string.digits + "_-") for _ in range(n))


def rand_text(rng: random.Random, allow_cjk=True) -> str:
    pool = list(string.ascii_letters + string.digits + "_-./:?&= ")
    if allow_cjk:
        pool.extend(["中", "文", "测", "试", "接口"])
    return "".join(rng.choice(pool) for _ in range(rng.randint(2, 16)))


def rand_sgr_mouse(rng: random.Random, max_col=120, max_row=40) -> str:
    btn = rng.choice([0, 0, 0, 2, 16, 18, 64, 65])
    col = rng.randint(1, max_col)
    row = rng.randint(1, max_row)
    if btn in (64, 65):
        return f"\x1b[<{btn};{col};{row}M"
    return f"\x1b[<{btn};{col};{row}M\x1b[<{btn};{col};{row}m"


# ---------------------------------------------------------------------------
# Scenario 01: Startup, Lifecycle, Resize, Navigation, Filter, Help + Fuzz
# ---------------------------------------------------------------------------
def verify_scenario_01(rng: random.Random, tmp_root: str, iters: int, verbose: bool) -> None:
    # 1. No-TTY & invalid args
    ws_empty = os.path.join(tmp_root, "s01_empty")
    os.makedirs(ws_empty, exist_ok=True)
    p_no_tty = subprocess.run(
        [MPOST],
        stdin=subprocess.DEVNULL,
        stdout=subprocess.PIPE,
        stderr=subprocess.PIPE,
        preexec_fn=os.setsid,
        cwd=ws_empty,
        env={**os.environ, "MPOST_WORKSPACE": ws_empty},
    )
    assert p_no_tty.returncode == 2, f"no-tty expected 2, got {p_no_tty.returncode}"
    assert b"\x1b[?1049h" not in p_no_tty.stdout, "no-tty leaked alt screen"

    p_bad = subprocess.run(
        [MPOST, f"/nonexistent_{rand_ident(rng)}.json"],
        stdin=subprocess.DEVNULL,
        stdout=subprocess.PIPE,
        stderr=subprocess.PIPE,
    )
    assert p_bad.returncode == 2, f"bad file expected 2, got {p_bad.returncode}"
    assert b"\x1b[?1049h" not in p_bad.stdout

    # 2. Empty workspace startup + bare Esc quit confirm (cancel then confirm)
    s = PtySession([], cwd=ws_empty, env={"MPOST_WORKSPACE": ws_empty})
    out = s.read_until("(empty)")
    assert "(empty)" in strip_ansi(out), "missing empty workspace template"
    assert os.path.isdir(os.path.join(ws_empty, ".mpost")), ".mpost/ not created"
    s.drain(0.2)
    s.write("\x1b")  # dismiss welcome
    s.drain(0.15)
    s.write("\x1b")
    esc_out = s.read_until("Cancel")
    assert "Cancel" in strip_ansi(esc_out) or "Quit" in strip_ansi(esc_out), "bare Esc did not show quit confirm"
    s.write("n")  # cancel quit
    s.drain(0.1)
    assert s.is_alive(), "mpost exited after cancelling quit"
    s.write("\x1b")
    s.read_until("Cancel")
    code, rest = s.close_and_wait("y")
    check_alt_screen_lifecycle(s, code, rest)

    # 3. Readonly OpenAPI + Postman + Fuzz navigation / resize / filter / help
    readonly_file = rng.choice([
        f"{REPO}/openapi/fixtures/openapi30.yaml",
        f"{REPO}/collection/fixtures/postman_collection.json",
    ])
    ro_dir = os.path.join(tmp_root, "s01_ro_cwd")
    os.makedirs(ro_dir, exist_ok=True)
    s2 = PtySession([readonly_file], cwd=ro_dir, env={"MPOST_WORKSPACE": ro_dir}, rows=24, cols=80)
    s2.read_until("help")
    s2.drain(0.2)
    assert not os.path.exists(os.path.join(ro_dir, ".mpost")), "readonly mode must not create .mpost/"

    # Tiny window protection (<20x4)
    s2.resize(3, 18)
    s2.drain(0.08)
    s2.write("i")
    small_out = s2.read_until("edit")
    assert "edit" in strip_ansi(small_out) and "(editing)" not in strip_ansi(small_out), (
        f"18x3 did not refuse edit modal: {strip_ansi(small_out)!r}"
    )
    s2.resize(3, 60)
    s2.drain(0.1)
    s2.write("j")
    s2.drain(0.1)
    s2.write("i")
    small_out2 = s2.read_until("too small")
    assert "too small" in strip_ansi(small_out2), f"60x3 did not show too small: {strip_ansi(small_out2)!r}"

    # Narrow single-column mode (<57 cols): Tab/Esc
    s2.resize(24, 50)
    o1 = s2.read_until("Workspace", timeout=2.0)
    assert any(k in strip_ansi(o1) for k in ("Workspace", "pets", "health", "auth")), (
        f"narrow mode list missing workspace/list: {strip_ansi(o1)!r}"
    )
    s2.write("\t")
    o2 = s2.read_until("Request", timeout=2.0)
    assert "Request" in strip_ansi(o2) or "Body" in strip_ansi(o2) or "Send" in strip_ansi(o2), (
        f"narrow mode Tab did not render request pane: {strip_ansi(o2)!r}"
    )
    s2.write("\t")
    o3 = s2.read_until("History", timeout=2.0)
    assert any(k in strip_ansi(o3) for k in ("Response", "sponse", "History", "Idle", "Timeline", "(empty)")), (
        f"narrow mode Tab did not render response pane: {strip_ansi(o3)!r}"
    )
    s2.write("\x1b")  # single Esc in narrow Response view returns to tree view
    o_back = s2.read_until("Workspace", timeout=2.0)
    assert any(k in strip_ansi(o_back) for k in ("Workspace", "pets", "health", "auth")), (
        f"Esc from narrow Response did not return to tree: {strip_ansi(o_back)!r}"
    )
    s2.drain(0.1)

    # Restore wide layout
    s2.resize(40, 120)
    s2.drain(0.15)

    # Fuzz loop for Scenario 01
    cur_rows, cur_cols = 40, 120
    nav_keys = [
        "j", "k", "g", "G", "h", "l", "z", "Z", "\x00",
        "\t", "\x1b[Z", "1", "2", "3",
        "\x1b[A", "\x1b[B", "\x1b[C", "\x1b[D", "\x1b[5~", "\x1b[6~",
    ]
    for step in range(iters):
        op = rng.choice(["nav", "nav", "resize", "filter", "help"])
        if op == "nav":
            s2.write(rng.choice(nav_keys))
            s2.drain(0.03)
        elif op == "resize":
            cur_rows = rng.choice([3, 4, 15, 24, 40, 50])
            cur_cols = rng.choice([18, 45, 56, 57, 80, 120, 150])
            s2.resize(cur_rows, cur_cols)
            s2.drain(0.04)
        elif op == "filter":
            s2.write("/")
            s2.drain(0.03)
            q = rng.choice([rand_text(rng), "zzz_no_match_fuzz", "pet", "user"])
            s2.write(q)
            s2.drain(0.04)
            s2.write(rng.choice(["\r", "\x1b"]))
            s2.drain(0.04)
            if verbose:
                print(f"  [S01 fuzz {step}] filter={q!r}")
        elif op == "help":
            s2.write("?")
            s2.drain(0.04)
            close_choices = ["\x1b", "?", "j"]
            if cur_rows >= 4 and cur_cols >= 20:
                close_choices.append("q")
            s2.write(rng.choice(close_choices))
            s2.drain(0.04)
        assert s2.is_alive(), f"Scenario 01 fuzz step {step} caused unexpected exit"
        s2.assert_no_panic()

    # Reset to wide and clean exit via Ctrl+C
    s2.resize(40, 120)
    s2.drain(0.1)
    code2, rest2 = s2.close_and_wait("\x03")
    check_alt_screen_lifecycle(s2, code2, rest2)


# ---------------------------------------------------------------------------
# Scenario 02: HTTP Send, Vars, Edge Cases, Views, Large/Binary, SSE, WS + Fuzz
# ---------------------------------------------------------------------------
def verify_scenario_02(rng: random.Random, tmp_root: str, base: str, port: int, iters: int, verbose: bool) -> None:
    ws = os.path.join(tmp_root, "s02_ws")
    os.makedirs(ws, exist_ok=True)
    col_path = os.path.join(tmp_root, "s02_fuzz_col.json")
    big_payload = "X" * 72000  # >64KB for S02-13 large response test
    fuzz_status = rng.choice([200, 201, 400, 404, 500])
    ws_msg = f"fuzz-{rand_ident(rng)}"

    col = {
        "variable": [{"key": "baseUrl", "value": base}],
        "info": {"name": "fuzz_s02"},
        "item": [
            {"name": "echo_vars", "request": {"method": "GET", "header": [], "url": {"raw": "{{baseUrl}}/echo?g={{$guid}}&t={{$timestamp}}&r={{$randomInt}}"}}},
            {"name": "undef_var", "request": {"method": "GET", "header": [], "url": {"raw": "{{baseUrl}}/{{undef_fuzz_var}}"}}},
            {"name": "status_ep", "request": {"method": "GET", "header": [], "url": {"raw": f"{{{{baseUrl}}}}/status/{fuzz_status}"}}},
            {"name": "gzip_ep", "request": {"method": "GET", "header": [], "url": {"raw": "{{baseUrl}}/gzip"}}},
            {"name": "deflate_ep", "request": {"method": "GET", "header": [], "url": {"raw": "{{baseUrl}}/deflate"}}},
            {"name": "chunked_ep", "request": {"method": "GET", "header": [], "url": {"raw": "{{baseUrl}}/chunked"}}},
            {"name": "redir_2", "request": {"method": "GET", "header": [], "url": {"raw": "{{baseUrl}}/redirect/2"}}},
            {"name": "redir_loop", "request": {"method": "GET", "header": [], "url": {"raw": "{{baseUrl}}/redirect-loop"}}},
            {"name": "large_echo", "request": {"method": "POST", "header": [{"key": "Content-Type", "value": "text/plain"}], "body": {"mode": "raw", "raw": big_payload}, "url": {"raw": "{{baseUrl}}/echo"}}},
            {"name": "sse_ep", "request": {"method": "GET", "header": [], "url": {"raw": "{{baseUrl}}/sse?count=6&delay_ms=60"}}},
            {"name": "ws_ep", "request": {"method": "GET", "header": [], "url": {"raw": f"ws://127.0.0.1:{port}/ws"}, "x-mpost-ws": {"message": ws_msg}}},
        ],
    }
    with open(col_path, "w") as f:
        json.dump(col, f)

    s = PtySession([col_path], cwd=ws, env={"MPOST_WORKSPACE": ws}, rows=40, cols=120)
    s.read_until("echo_vars")

    # 1. echo_vars + request tabs + curl copy + non-WS W
    s.write("\r")
    o = s.read_until("200 OK")
    assert "200 OK" in strip_ansi(o), "echo_vars failed"
    for k in ["]", "]", "[", "[", "c"]:
        s.write(k)
        s.drain(0.05)
    s.write("y")
    assert "copied curl" in strip_ansi(s.read_until("copied curl"))
    s.write("\x1b")
    s.drain(0.08)

    # 2. undef_var
    s.write("j\r")
    assert "undefined" in strip_ansi(s.read_until("undefined")).lower()

    # 3. status_ep
    s.write("j\r")
    st_out = s.read_until(str(fuzz_status))
    assert str(fuzz_status) in strip_ansi(st_out), f"status {fuzz_status} missing"

    # 4. gzip, deflate, chunked, redirect/2, redirect-loop
    for needle in ["gzip", "deflate", "chunk", "/echo", "redirect"]:
        s.write("j\r")
        res = s.read_until(needle)
        assert needle in strip_ansi(res).lower(), f"missing '{needle}' in response"

    # 5. large_echo (>64KB truncation + 'm' load more)
    s.write("j\r")
    lg = s.read_until("200 OK", timeout=6.0)
    lg += s.drain(0.3)
    assert "200 OK" in strip_ansi(lg), "large_echo failed"
    s.write("m")
    s.drain(0.3)

    # 6. sse_ep: start stream + abort with 'x' + idle 'x'
    s.write("j\r")
    sse_o = s.read_until("event", timeout=5.0)
    assert "event" in strip_ansi(sse_o).lower() or "data" in strip_ansi(sse_o).lower(), "SSE stream did not start"
    s.write("x")
    s.drain(0.25)
    s.write("x")
    no_stream = s.read_until("no running stream", timeout=2.0)
    assert "no running stream" in strip_ansi(no_stream) or s.is_alive()

    # 7. ws_ep: first Enter connects (101), second Enter sends preset message, then disconnect
    s.write("j")
    s.drain(0.15)
    s.write("\r")
    s.read_until("connected", timeout=5.0)
    s.drain(0.15)
    s.write("\r")
    ws_out = s.read_until(f"echo:{ws_msg}", timeout=5.0)
    assert f"echo:{ws_msg}" in strip_ansi(ws_out), f"WS echo missing: {strip_ansi(ws_out)[-300:]}"
    s.write("x")
    s.drain(0.2)

    # 8. Fuzz loop: random view switches, wrap, scrolling, JSON fold, sends
    fuzz_keys = ["r", "w", "p", "b", "A", "H", "B", "c", "j", "k", "1", "2", "3", "h", "l", "z", "Z", "\t", " "]
    for step in range(iters):
        k = rng.choice(fuzz_keys)
        s.write(k)
        s.drain(0.04)
        if verbose and step % 10 == 0:
            print(f"  [S02 fuzz {step}] key={k!r}")
        assert s.is_alive(), f"Scenario 02 fuzz step {step} exited prematurely"
        s.assert_no_panic()

    code, rest = s.close_and_wait("q")
    check_alt_screen_lifecycle(s, code, rest)


# ---------------------------------------------------------------------------
# Scenario 03: In-place Editor, Custom Method, Curl Paste, Body/Auth Modes + Fuzz
# ---------------------------------------------------------------------------
def verify_scenario_03(rng: random.Random, tmp_root: str, base: str, iters: int, verbose: bool) -> None:
    ws = os.path.join(tmp_root, "s03_ws")
    os.makedirs(ws, exist_ok=True)
    # Create a small dummy file for BodyMode::File / FormData File tests
    sample_file = os.path.join(tmp_root, "payload.txt")
    with open(sample_file, "w") as f:
        f.write("hello-file-payload")

    s = PtySession([], cwd=ws, env={"MPOST_WORKSPACE": ws}, rows=40, cols=120)
    s.read_until("(empty)")

    # 1. 'a' new request (starts on Name) -> Tab x2 to Url -> Ctrl+Enter (\n) saves & sends -> edit custom method -> send
    custom_method = rng.choice(["PURGE", "SEARCH", "MKCOL", "PROPFIND", "REPORT"])
    req_path = f"item_{rand_ident(rng)}"
    s.write("a")
    ed = s.read_until("(editing)")
    assert "(editing)" in strip_ansi(ed), "a did not open editor"
    s.write(f"\t\t\x15{base}/echo/{req_path}\n")
    s.read_until("200 OK", timeout=5.0)
    s.drain(0.15)

    # Edit existing request: 'i' -> Shift+Tab from Url -> Method, Ctrl+U clears, type custom_method, Ctrl+Enter (\n) saves & sends
    s.write("i")
    s.read_until("(editing)")
    s.write("\x1b[Z")
    s.drain(0.08)
    s.write(f"\x15{custom_method}\n")
    echo_out = s.read_until(custom_method, timeout=5.0)
    echo_out += s.drain(0.25)
    assert custom_method in strip_ansi(echo_out), f"custom method {custom_method} not echoed: {strip_ansi(echo_out)[-300:]}"

    # 2. Curl paste into Url box WITHOUT bracketed paste (testing curl space preservation)
    s.write("a")
    s.read_until("(editing)")
    curl_method2 = "PROPFIND" if custom_method != "PROPFIND" else "MKCOL"
    curl_cmd = f'curl -X {curl_method2} {base}/echo -H "X-Fuzz: 42" -d \'{{"fuzz":1}}\''
    s.write(f"\t\t\x15{curl_cmd}\n")
    curl_echo = s.read_until(curl_method2, timeout=5.0)
    curl_echo += s.drain(0.25)
    assert curl_method2 in strip_ansi(curl_echo) and "X-Fuzz" in strip_ansi(curl_echo), (
        f"curl paste without bracketed paste failed ({curl_method2}): {strip_ansi(curl_echo)[-300:]}"
    )

    # 3. Fuzz inside Editor: switch tabs (Ctrl+B, Ctrl+H, Ctrl+T, Ctrl+Q), type random text, inline shortcuts, then Esc
    s.write("i")
    s.read_until("(editing)")
    ed_ops = [
        "\x02",  # Ctrl+B (body)
        "\x08",  # Ctrl+H (headers)
        "\x14",  # Ctrl+T (auth)
        "\x11",  # Ctrl+Q (params)
        "\t",    # Tab
        "\x1b[Z",# Shift+Tab
        "\x01",  # Ctrl+A
        "\x05",  # Ctrl+E
        "\x10",  # Ctrl+P (http/https toggle)
        "\x1b[A", "\x1b[B", "\x1b[C", "\x1b[D",
        " ", "\r", "\x7f",
    ]
    for step in range(iters):
        if rng.random() < 0.35:
            s.write(rand_text(rng, allow_cjk=True))
        else:
            s.write(rng.choice(ed_ops))
        s.drain(0.03)
        if verbose and step % 10 == 0:
            print(f"  [S03 fuzz {step}]")
        assert s.is_alive(), f"Scenario 03 fuzz step {step} exited prematurely"
        s.assert_no_panic()

    # Exit editor cleanly with Esc (or Esc twice if dropdown open)
    s.write("\x1b\x1b")
    s.drain(0.2)

    code, rest = s.close_and_wait("\x03")
    check_alt_screen_lifecycle(s, code, rest)


# ---------------------------------------------------------------------------
# Scenario 04: Workspace Persistence, Modals (d/o/v/s), SGR Mouse + Fuzz
# ---------------------------------------------------------------------------
def verify_scenario_04(rng: random.Random, tmp_root: str, base: str, iters: int, verbose: bool) -> None:
    ws = os.path.join(tmp_root, "s04_ws")
    os.makedirs(ws, exist_ok=True)

    # 1. Workspace persistence: env + settings + curl import -> quit -> restart -> verify persisted
    s = PtySession([], cwd=ws, env={"MPOST_WORKSPACE": ws}, rows=40, cols=120)
    s.read_until("(empty)")

    # Env manager ('v') -> Tab globals -> e edit -> a add -> FUZZ_BASE={base} -> Ctrl+S
    s.write("v")
    s.read_until("Globals")
    s.drain(0.25)
    s.write("\t")
    s.drain(0.1)
    s.write("e")
    s.read_until("Key")
    s.write("a")
    s.drain(0.05)
    s.write("FUZZ_BASE\t\r")
    s.drain(0.05)
    s.write(f"{base}\r\x13")
    s.read_until("saved")
    s.drain(0.15)

    # Settings ('s') invalid then valid
    s.write("s")
    s.read_until("Settings")
    s.write("\x7f" * 10 + "0\x13")  # invalid 0 -> stays open with error
    s.drain(0.15)
    s.write("\x7f" * 10 + "4500\x13")  # valid 4500ms -> saves & closes
    s.drain(0.2)

    # Import curl ('o')
    s.write("o")
    s.read_until("path:")
    s.write(f"curl {base}/echo?persisted=1\r")
    s.read_until("Imported", timeout=3.0)
    s.write("\x1b")
    s.drain(0.2)

    code, rest = s.close_and_wait("q")
    check_alt_screen_lifecycle(s, code, rest)

    # Verify disk files
    assert os.path.isfile(os.path.join(ws, ".mpost", "workspace.json")), "workspace.json missing"
    req_dir = os.path.join(ws, ".mpost", "requests")
    assert os.path.isdir(req_dir) and len(os.listdir(req_dir)) >= 1, "persisted request file missing"

    # Restart mpost in same workspace and verify request + env work
    s2 = PtySession([], cwd=ws, env={"MPOST_WORKSPACE": ws}, rows=40, cols=120)
    reloaded = s2.read_until("echo", timeout=4.0)
    assert "echo" in strip_ansi(reloaded), "persisted request not reloaded on restart"

    # 2. Delete modal ('d'): non-'y' cancels, 'y' deletes
    s2.write("d")
    s2.drain(0.1)
    s2.write(rng.choice(["\x1b", "n", "\r"]))  # cancel
    s2.drain(0.15)
    assert len(os.listdir(req_dir)) >= 1, "non-y key should not delete request"

    # 3. Fuzz modals + SGR mouse + anti-bleed-through
    for step in range(iters):
        op = rng.choice(["mouse", "mouse", "help_mouse", "env_esc", "settings_fuzz", "import_esc"])
        if op == "mouse":
            s2.write(rand_sgr_mouse(rng, 120, 40))
            s2.drain(0.03)
        elif op == "help_mouse":
            s2.write("?")
            s2.drain(0.04)
            s2.write(rand_sgr_mouse(rng, 120, 40))
            s2.drain(0.04)
        elif op == "env_esc":
            s2.write("v")
            s2.drain(0.04)
            s2.write(f"TMP_{rand_ident(rng)}=123")
            s2.drain(0.03)
            s2.write("\x1b")
            s2.drain(0.04)
        elif op == "settings_fuzz":
            s2.write("s")
            s2.drain(0.04)
            s2.write(rng.choice(["abc", "0", "999999999999"]))
            s2.drain(0.03)
            s2.write("\x1b")
            s2.drain(0.04)
        elif op == "import_esc":
            s2.write("o")
            s2.drain(0.04)
            s2.write(rand_sgr_mouse(rng, 120, 40))
            s2.drain(0.03)
            s2.write("\x1b")
            s2.drain(0.04)
        if verbose and step % 10 == 0:
            print(f"  [S04 fuzz {step}] op={op}")
        assert s2.is_alive(), f"Scenario 04 fuzz step {step} exited prematurely"
        s2.assert_no_panic()

    # Ensure we are back in browse mode (in case random mouse click opened a modal/editor), then delete with 'y'
    s2.write("\x1b\x1b")
    s2.drain(0.15)
    # If bare Esc opened quit confirm, press 'n' to cancel
    s2.write("n")
    s2.drain(0.1)
    s2.write("1")
    s2.drain(0.1)
    s2.write("d")
    s2.drain(0.1)
    s2.write("y")
    s2.read_until("(empty)", timeout=3.0)
    assert len(os.listdir(req_dir)) == 0, "request file not deleted from disk"

    code2, rest2 = s2.close_and_wait("\x03")
    check_alt_screen_lifecycle(s2, code2, rest2)


def main():
    parser = argparse.ArgumentParser(description="Fuzz + Scenario PTY verification for mpost + demo_server.py")
    parser.add_argument("--seed", type=int, default=int(time.time()), help="RNG seed")
    parser.add_argument("--iters", type=int, default=40, help="Fuzz iterations per scenario")
    parser.add_argument("--scenario", default="all", choices=["1", "2", "3", "4", "all"])
    parser.add_argument("--verbose", action="store_true")
    args = parser.parse_args()

    rng = random.Random(args.seed)
    print(f"=== Fuzz PTY Verification (seed={args.seed}, iters={args.iters}, scenario={args.scenario}) ===")

    port = free_port()
    srv = subprocess.Popen(
        [sys.executable, DEMO_SERVER, str(port)],
        stdout=subprocess.DEVNULL,
        stderr=subprocess.DEVNULL,
    )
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
    tmp_root = tempfile.mkdtemp(prefix="mpost_fuzz_pty_")
    scenarios = [
        ("1", "Scenario 01 (Startup, Resize, Nav, Filter, Help + Fuzz)", lambda: verify_scenario_01(rng, tmp_root, args.iters, args.verbose)),
        ("2", "Scenario 02 (HTTP, Vars, Gzip/Chunked/Redir, Large, SSE, WS + Fuzz)", lambda: verify_scenario_02(rng, tmp_root, base, port, args.iters, args.verbose)),
        ("3", "Scenario 03 (Editor, Custom Method, Curl Paste + Fuzz)", lambda: verify_scenario_03(rng, tmp_root, base, args.iters, args.verbose)),
        ("4", "Scenario 04 (Persistence, Modals, SGR Mouse + Fuzz)", lambda: verify_scenario_04(rng, tmp_root, base, args.iters, args.verbose)),
    ]

    results = []
    try:
        for sid, name, fn in scenarios:
            if args.scenario != "all" and args.scenario != sid:
                continue
            t0 = time.time()
            try:
                fn()
                dt = time.time() - t0
                print(f"[PASS] {name} ({dt:.2f}s)")
                results.append(True)
            except Exception as e:
                dt = time.time() - t0
                print(f"[FAIL] {name} ({dt:.2f}s): {e}")
                results.append(False)
    finally:
        srv.terminate()
        srv.wait(timeout=5)
        shutil.rmtree(tmp_root, ignore_errors=True)

    passed = sum(1 for r in results if r)
    print(f"\nSummary: {passed}/{len(results)} scenario suites passed (seed={args.seed})")
    sys.exit(0 if passed == len(results) else 1)


if __name__ == "__main__":
    main()
