#!/bin/sh
# Start PI WEB and beads-ui for this sandbox (no systemd needed).
# Idempotent: safe to call at boot and manually. Logs go to ~/.pi-web/logs.
set -eu

HOME="${HOME:-/root}"
export HOME
PKG_DIR="${HOME}/.pi/agent/npm/node_modules/@jmfederico/pi-web"
export PI_WEB_PI_PACKAGE_DIR="${PI_WEB_PI_PACKAGE_DIR:-/usr/local/lib/node_modules/@earendil-works/pi-coding-agent}"
DATA_DIR="${HOME}/.pi-web"
CONFIG_DIR="${HOME}/.config/pi-web"
LOG_DIR="$DATA_DIR/logs"
PI_WEB_PORT=@@PI_WEB_PORT@@
BEADS_PORT=@@BEADS_PORT@@
mkdir -p "$LOG_DIR" "$CONFIG_DIR"

# Serialize concurrent callers (boot shell + manual invocations).
if command -v flock >/dev/null 2>&1; then
  exec 9>/dev/shm/micropibox-services.lock
  flock 9
fi

if [ ! -f "$CONFIG_DIR/config.json" ]; then
  printf '{\n  "host": "0.0.0.0",\n  "port": %s,\n  "allowedHosts": []\n}\n' "$PI_WEB_PORT" >"$CONFIG_DIR/config.json"
fi

# True if $1 is a live process and its cmdline contains $2.
pid_matches() {
  [ -n "${1:-}" ] || return 1
  kill -0 "$1" 2>/dev/null || return 1
  tr '\0' ' ' <"/proc/$1/cmdline" 2>/dev/null | grep -Fq "$2" || return 1
}

# True if something accepts TCP connections on 127.0.0.1:$1.
port_open() {
  node -e '
    const net = require("net");
    const s = net.connect({ host: "127.0.0.1", port: Number(process.argv[1]) });
    const done = (code) => { try { s.destroy(); } catch {} process.exit(code); };
    s.setTimeout(400, () => done(1));
    s.on("connect", () => done(0));
    s.on("error", () => done(1));
  ' "$1" >/dev/null 2>&1
}

start_pi_web_proc() {
  name="$1"
  script="$2"
  marker="$3"
  pid_file="$DATA_DIR/$name.pid"
  pid=""
  if [ -f "$pid_file" ]; then
    pid=$(cat "$pid_file" 2>/dev/null || true)
  fi
  if pid_matches "$pid" "$marker"; then
    echo "PI WEB $name already running (pid $pid)"
    return 0
  fi
  rm -f "$pid_file"
  (
    cd "$PKG_DIR"
    exec 9>&-
    nohup node "$script" >>"$LOG_DIR/$name.log" 2>&1 </dev/null &
    echo $! >"$pid_file"
  )
  echo "PI WEB $name started (pid $(cat "$pid_file"))"
}

start_beads_ui() {
  # Use tmpfs so a stale PID file from a previous boot can never be reused.
  BDUI_RUNTIME_DIR="${BDUI_RUNTIME_DIR:-/dev/shm/beads-ui}"
  export BDUI_RUNTIME_DIR
  pid_file="$BDUI_RUNTIME_DIR/server.pid"
  pid=""
  if [ -f "$pid_file" ]; then
    pid=$(cat "$pid_file" 2>/dev/null || true)
  fi
  if pid_matches "$pid" "beads-ui/server/index.js"; then
    echo "beads-ui already running (pid $pid)"
    return 0
  fi
  rm -f "$pid_file"
  if port_open "$BEADS_PORT"; then
    echo "port $BEADS_PORT already has a listener; leaving beads-ui as-is"
    return 0
  fi
  (
    cd /workspace
    exec 9>&-
    if command -v bdui >/dev/null 2>&1; then
      bdui start --host 0.0.0.0 --port "$BEADS_PORT"
    else
      npx --no-install beads-ui start --host 0.0.0.0 --port "$BEADS_PORT"
    fi
  ) >>"$LOG_DIR/beads-ui.log" 2>&1
  echo "beads-ui started (pid $(cat "$pid_file" 2>/dev/null || echo unknown))"
}

wait_for_port() {
  port="$1"
  i=0
  while [ "$i" -lt 300 ]; do
    if port_open "$port"; then
      return 0
    fi
    sleep 0.1
    i=$((i + 1))
  done
  return 1
}

start_pi_web_proc sessiond dist/server/sessiond.js "dist/server/sessiond.js"
start_pi_web_proc web dist/server/index.js "dist/server/index.js"
start_beads_ui

if ! wait_for_port "$PI_WEB_PORT"; then
  echo "PI WEB did not start listening on port $PI_WEB_PORT" >&2
  exit 1
fi
if ! wait_for_port "$BEADS_PORT"; then
  echo "beads-ui did not start listening on port $BEADS_PORT" >&2
  exit 1
fi

echo "Services up: PI WEB http://127.0.0.1:$PI_WEB_PORT  |  beads-ui http://127.0.0.1:$BEADS_PORT"
