#!/usr/bin/env bash
set -euo pipefail

ROOT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
cd "$ROOT_DIR"

find_python() {
  if command -v python3 >/dev/null 2>&1; then
    echo "python3"
  elif command -v python >/dev/null 2>&1; then
    echo "python"
  else
    echo "Error: python3 or python not found in PATH" >&2
    exit 1
  fi
}

is_windows() {
  case "$(uname -s)" in
    MINGW*|MSYS*|CYGWIN*|Windows_NT*) return 0 ;;
    *) return 1 ;;
  esac
}

run_version() {
  moon version --all
}

run_update() {
  moon update
}

run_check() {
  moon check --deny-warn
}

run_build() {
  moon build --target all
}

run_fmt() {
  moon fmt
  git diff --exit-code
}

run_moon_test() {
  moon test --target all
}

run_moon_test_release() {
  moon test --target all --release
}

run_python_test() {
  local py
  py="$(find_python)"

  echo "==> Python unittest (tests/)"
  (cd "$ROOT_DIR/tests" && PYTHONUTF8=1 "$py" -m unittest discover -v)

  if is_windows; then
    echo "==> Skipping Unix-only PTY Python tests on Windows ($(uname -s))"
    return 0
  fi

  local mpost_bin="$ROOT_DIR/_build/native/debug/build/cmd/mpost/mpost.exe"
  if [[ ! -x "$mpost_bin" ]]; then
    echo "==> Building native mpost binary for PTY tests"
    moon build --target native
  fi

  echo "==> Python PTY E2E (tests/verify_tui_pty.py)"
  "$py" "$ROOT_DIR/tests/verify_tui_pty.py"

  echo "==> Python PTY Fuzz Baseline (tests/verify_tui_pty_fuzz.py)"
  "$py" "$ROOT_DIR/tests/verify_tui_pty_fuzz.py" --rounds 5 --steps 30 --seed 1000

  echo "==> Python PTY Scenario Fuzz (tests/fuzz_tui_pty.py)"
  "$py" "$ROOT_DIR/tests/fuzz_tui_pty.py" --seed 1000 --iters 5
}

usage() {
  cat <<EOF
Usage: $0 [stage]

Stages:
  version             Run 'moon version --all'
  update              Run 'moon update'
  check               Run 'moon check --deny-warn'
  build               Run 'moon build --target all'
  fmt                 Run 'moon fmt' and 'git diff --exit-code'
  moon-test           Run 'moon test --target all'
  moon-test-release   Run 'moon test --target all --release'
  python-test         Run Python unittest + Unix PTY/Fuzz tests
  all                 Run all stages in order (default)
EOF
}

STAGE="${1:-all}"

case "$STAGE" in
  version) run_version ;;
  update) run_update ;;
  check) run_check ;;
  build) run_build ;;
  fmt) run_fmt ;;
  moon-test) run_moon_test ;;
  moon-test-release) run_moon_test_release ;;
  python-test) run_python_test ;;
  all)
    run_version
    run_update
    run_check
    run_build
    run_fmt
    run_moon_test
    run_moon_test_release
    run_python_test
    ;;
  -h|--help|help)
    usage
    ;;
  *)
    echo "Unknown stage: $STAGE" >&2
    usage >&2
    exit 2
    ;;
esac
