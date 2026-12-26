#!/usr/bin/env bash
# Live IPC end-to-end test of a packaged Fantasma.app, without Accessibility.
#
# Usage: FANTASMA_E2E_LIVE=1 scripts/e2e-live-ipc.sh /path/to/Fantasma.app
#
# Launches the app's executable in an isolated temporary home and drives it with
# the real CLI. It opens windows and takes focus, so it only runs with
# FANTASMA_E2E_LIVE=1. It kills only the processes it started. It also stages the
# latest published release through the updater, which needs the Swift toolchain.
set -euo pipefail

if [[ "${FANTASMA_E2E_LIVE:-}" != "1" ]]; then
  echo "Refusing to run: this opens windows and takes focus. Set FANTASMA_E2E_LIVE=1." >&2
  exit 2
fi
if [[ $# -ne 1 ]]; then
  echo "Usage: FANTASMA_E2E_LIVE=1 $0 /path/to/Fantasma.app" >&2
  exit 2
fi
[[ "$(uname)" == "Darwin" ]] || { echo "macOS only" >&2; exit 2; }

BIN="$1/Contents/MacOS/Fantasma"
[[ -x "$BIN" ]] || { echo "Executable not found at $BIN" >&2; exit 1; }

[[ "$(dscl . -read "/Users/$(id -un)" UserShell)" == */zsh ]] || \
  { echo "This check needs zsh as your login shell" >&2; exit 2; }

# The app may ask LaunchServices to reopen its own bundle, which could reach
# another running copy. -a: BSD pgrep skips its own ancestors otherwise.
fantasma_pids() { pgrep -a -x -U "$(id -u)" Fantasma 2>/dev/null | tr '\n' ' ' || true; }
running="$(fantasma_pids)"
if [[ -n "$running" ]]; then
  echo "Refusing to run: Fantasma is already running (PID $running). Quit it first." >&2
  exit 2
fi

SCRATCH="${TMPDIR:-$HOME/.cache/fantasma/tmp}"
SCRATCH="${SCRATCH%/}"
mkdir -p "$SCRATCH"
# Short name: the socket path below must fit in sun_path (103 bytes).
WORK="$(mktemp -d "$SCRATCH/f.XXXXXX")"
SOCKET_DIR="$WORK/Library/Application Support/Fantasma"
SOCKET="$SOCKET_DIR/ipc.sock"
CONFIG="$WORK/.config/fantasma/fantasma.conf"
APP_LOG="$WORK/app.log"
APP_PID=""
STARTED_PIDS=" "

track() { STARTED_PIDS="$STARTED_PIDS$1 "; }
untrack() { STARTED_PIDS="${STARTED_PIDS/ $1 / }"; }

cleanup() {
  local pid leftover
  trap '' HUP INT TERM
  for pid in $STARTED_PIDS; do
    kill -KILL "$pid" 2>/dev/null || true
    wait "$pid" 2>/dev/null || true
  done
  # Shells the app spawned may still be writing here while they exit.
  rm -rf "$WORK" 2>/dev/null || { sleep 1; rm -rf "$WORK" || true; }
  leftover="$(fantasma_pids)"
  if [[ -n "$leftover" ]]; then
    echo "WARNING: Fantasma still running, not started directly by this script: $leftover" >&2
  fi
}
trap cleanup EXIT

say_step() { printf '==> %s\n' "$*"; }
say_fail() {
  printf 'FAIL: %s\n' "$*" >&2
  if [[ -s "$APP_LOG" ]]; then
    echo "--- app output ---" >&2
    tail -n 40 "$APP_LOG" >&2
  fi
  if [[ -s "$WORK/Library/Logs/fantasma.log" ]]; then
    echo "--- fantasma.log ---" >&2
    tail -n 40 "$WORK/Library/Logs/fantasma.log" >&2
  fi
  exit 1
}

socket_bytes="$(printf '%s' "$SOCKET" | wc -c | tr -d '[:space:]')"
[[ "$socket_bytes" -le 103 ]] || \
  say_fail "Socket path is $socket_bytes bytes (max 103); set TMPDIR to a shorter directory: $SOCKET"

# Waits up to $1 seconds for PID $2 to exit.
wait_for_exit() {
  local tenths=$(($1 * 10)) pid="$2"
  while kill -0 "$pid" 2>/dev/null; do
    [[ "$tenths" -gt 0 ]] || return 1
    sleep 0.1
    tenths=$((tenths - 1))
  done
}

# Runs a command with a time limit; sets RC, OUT, and ERR.
RC=0 OUT="" ERR=""
run_bounded() {
  local limit="$1" pid
  shift
  "$@" >"$WORK/out" 2>"$WORK/err" </dev/null &
  pid=$!
  track "$pid"
  wait_for_exit "$limit" "$pid" || say_fail "No exit within ${limit}s: $*"
  RC=0
  wait "$pid" || RC=$?
  untrack "$pid"
  OUT="$(cat "$WORK/out")"
  ERR="$(cat "$WORK/err")"
}

in_home() { run_bounded 60 env HOME="$WORK" CFFIXED_USER_HOME="$WORK" "$@"; }
cli() { in_home "$BIN" "$@"; }

expect_cli() {
  local expected="$1"
  shift
  cli "$@"
  [[ "$RC" -eq "$expected" ]] || say_fail "$* exited $RC, expected $expected. stderr: $ERR"
}

app_alive() { kill -0 "$APP_PID" 2>/dev/null; }

launch_app() {
  env HOME="$WORK" CFFIXED_USER_HOME="$WORK" ZDOTDIR="$ZSH_DIR" "$BIN" >>"$APP_LOG" 2>&1 </dev/null &
  APP_PID=$!
  track "$APP_PID"
  local attempt
  for attempt in $(seq 1 60); do
    app_alive || say_fail "App exited during launch"
    if [[ -S "$SOCKET" ]]; then
      cli +reload-config
      [[ "$RC" -ne 0 ]] || return 0
    fi
    sleep 1
  done
  say_fail "App did not answer IPC after $attempt attempts. Last stderr: $ERR"
}

say_step "Updater: the latest published release passes every check"
ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
run_bounded 600 env FANTASMA_E2E_LIVE=1 swift test --package-path "$ROOT" \
  --filter 'UpdateInstallerTests/testLatestPublishedReleaseStages'
[[ "$RC" -eq 0 ]] || say_fail "Staging the latest release failed: $OUT $ERR"
grep -q "testLatestPublishedReleaseStages.* passed" <<< "$OUT$ERR" || say_fail "The staging test did not run: $OUT $ERR"

mkdir -p "${CONFIG%/*}"
# No global hotkey: it could collide with the session's own.
printf 'hotkey =\nfont_size = 37\n' > "$CONFIG"

ZSH_DIR="$WORK/zsh files"
mkdir -p "$ZSH_DIR"
cat > "$ZSH_DIR/.zshrc" <<ZSHEOF
print -rl -- "\$ZDOTDIR" "\$PWD" "\${precmd_functions[(r)_ghostty_*]}" > '$WORK/zshrc-ran.part'
mv '$WORK/zshrc-ran.part' '$WORK/zshrc-ran'
ZSHEOF

say_step "Isolation: the binary reads the temporary home"
expect_cli 0 +show-config
grep -qx "font_size = 37" <<< "$OUT" || say_fail "+show-config did not read the isolated config: $OUT"
expect_cli 1 +reload-config
grep -q "Fantasma is not running" <<< "$ERR" || say_fail "Unexpected error before launch: $ERR"

say_step "Launch: socket is 0600 inside a 0700 directory"
launch_app
[[ "$(stat -f %Lp "$SOCKET")" == "600" ]] || say_fail "Socket mode is $(stat -f %Lp "$SOCKET"), expected 600"
[[ "$(stat -f %Lp "$SOCKET_DIR")" == "700" ]] || \
  say_fail "Socket directory mode is $(stat -f %Lp "$SOCKET_DIR"), expected 700"

say_step "Your own zsh files run, with the integration loaded beside them"
for _ in $(seq 1 60); do
  [[ ! -e "$WORK/zshrc-ran" ]] || break
  sleep 0.5
done
[[ -e "$WORK/zshrc-ran" ]] || say_fail "The .zshrc in ZDOTDIR did not run"
{ read -r zdotdir; read -r shell_dir; read -r integration || true; } < "$WORK/zshrc-ran"
[[ "$zdotdir" == "$ZSH_DIR" ]] || say_fail "ZDOTDIR is '$zdotdir' inside the shell, expected '$ZSH_DIR'"
[[ "$(cd "$shell_dir" && pwd -P)" == "$(cd "$WORK" && pwd -P)" ]] || \
  say_fail "The first shell started in '$shell_dir', expected '$WORK'"
[[ -n "$integration" ]] || say_fail "The zsh integration was not loaded"

say_step "Actions are accepted"
for args in "+reload-config" "+toggle-float" "+toggle-float" "+new-window" \
  "+toggle-float --width 700 --height 420 --x 50 --y 80" "+toggle-float --width=640 --x=-10"; do
  # shellcheck disable=SC2086 # split into arguments on purpose
  expect_cli 0 $args
  sleep 0.5
done

say_step "+new-window -e runs its command"
expect_cli 0 +new-window -e "touch '$WORK/command-ran'"
for _ in $(seq 1 60); do
  [[ ! -e "$WORK/command-ran" ]] || break
  sleep 0.5
done
[[ -e "$WORK/command-ran" ]] || say_fail "+new-window -e did not run its command"

say_step "Concurrent CLI calls all succeed"
concurrent=""
for _ in 1 2 3 4 5 6; do
  env HOME="$WORK" CFFIXED_USER_HOME="$WORK" "$BIN" +reload-config >/dev/null 2>>"$WORK/concurrent.err" </dev/null &
  track "$!"
  concurrent="$concurrent $!"
done
for pid in $concurrent; do
  wait_for_exit 60 "$pid" || say_fail "Concurrent +reload-config did not exit"
  wait "$pid" || say_fail "Concurrent +reload-config failed: $(cat "$WORK/concurrent.err")"
  untrack "$pid"
done

say_step "Blank and invalid requests are rejected"
expect_cli 2 +new-window -e " "
expect_cli 2 +new-window --command=
expect_cli 2 +new-window --width 500
expect_cli 2 +toggle-float --width 0
expect_cli 2 +toggle-float --height tall
expect_cli 1 +new-window -e "$(printf '%17000s' x)y"
grep -q "exceeds maximum size" <<< "$ERR" || say_fail "Unexpected oversized-request error: $ERR"

say_step "A client that is not Fantasma is refused"
cat > "$WORK/client.py" <<'PYEOF'
import json, socket, sys

client = socket.socket(socket.AF_UNIX, socket.SOCK_STREAM)
client.settimeout(30)
client.connect(sys.argv[1])
request = {"version": 1, "action": "new-window", "command": f"touch '{sys.argv[2]}'"}
try:
    client.sendall(json.dumps(request).encode() + b"\n")
except OSError:
    pass  # The server may refuse and close first.
response = b""
while True:
    try:
        chunk = client.recv(4096)
    except ConnectionResetError:
        continue  # Reported once when our request went unread; the reply follows.
    if not chunk:
        break
    response += chunk
print(json.loads(response)["error"])
PYEOF
run_bounded 60 python3 "$WORK/client.py" "$SOCKET" "$WORK/forged"
[[ "$RC" -eq 0 && "$OUT" == "Unauthorized IPC peer." ]] || \
  say_fail "Unexpected answer to a foreign client (exit $RC): $OUT $ERR"
# Requests run in order, so a forged one would have run by the next reply.
expect_cli 0 +reload-config
sleep 1
[[ ! -e "$WORK/forged" ]] || say_fail "A foreign client ran a command"

say_step "A second plain launch forwards to the running app and exits"
inode="$(stat -f %i "$SOCKET")"
expect_cli 0
app_alive || say_fail "First instance exited after the second launch"
[[ "$(stat -f %i "$SOCKET")" == "$inode" ]] || say_fail "Second launch replaced the socket"
expect_cli 0 +reload-config

say_step "+reload-config reports an unreadable config"
mv "$CONFIG" "$CONFIG.saved"
mkdir "$CONFIG" # unreadable as a file, even for root
expect_cli 1 +reload-config
[[ -n "$ERR" ]] || say_fail "+reload-config failed without a message"
rmdir "$CONFIG"
mv "$CONFIG.saved" "$CONFIG"
expect_cli 0 +reload-config

say_step "Relaunch after SIGKILL recovers the stale socket"
kill -KILL "$APP_PID"
wait "$APP_PID" 2>/dev/null || true
untrack "$APP_PID"
[[ -S "$SOCKET" ]] || say_fail "Expected SIGKILL to leave a stale socket"
expect_cli 1 +reload-config
grep -q "Fantasma is not running" <<< "$ERR" || say_fail "Unexpected stale-socket error: $ERR"
launch_app
[[ "$(stat -f %Lp "$SOCKET")" == "600" ]] || say_fail "Recovered socket is not 0600"

say_step "Graceful quit removes the socket"
# NSRunningApplication targets one PID and needs no Accessibility permission.
run_bounded 60 osascript -l JavaScript -e '
  function run(argv) {
    ObjC.import("AppKit");
    const app = $.NSRunningApplication.runningApplicationWithProcessIdentifier(parseInt(argv[0], 10));
    return app.isNil() ? "not found" : String(app.terminate);
  }' "$APP_PID"
if [[ "$RC" -eq 0 && "$OUT" == "true" ]]; then
  wait_for_exit 30 "$APP_PID" || say_fail "App did not quit within 30s"
  quit_rc=0
  wait "$APP_PID" || quit_rc=$?
  untrack "$APP_PID"
  [[ "$quit_rc" -eq 0 ]] || say_fail "App exited $quit_rc on a graceful quit"
  [[ ! -e "$SOCKET" ]] || say_fail "Graceful quit left the socket behind"
else
  echo "SKIP: could not send a quit request to PID $APP_PID: $OUT $ERR"
fi

echo "E2E LIVE IPC OK"
