#!/bin/sh
# Stop PI WEB and beads-ui processes started by start-manual.sh.
set -eu

HOME="${HOME:-/root}"
DATA_DIR="$HOME/.pi-web"

pid_matches() {
  [ -n "${1:-}" ] || return 1
  kill -0 "$1" 2>/dev/null || return 1
  tr '\0' ' ' <"/proc/$1/cmdline" 2>/dev/null | grep -Fq "$2" || return 1
}

stop_verified_pid() {
  pid="$1"
  marker="$2"
  if pid_matches "$pid" "$marker"; then
    kill "$pid" 2>/dev/null || true
    i=0
    while [ "$i" -lt 30 ] && kill -0 "$pid" 2>/dev/null; do
      sleep 0.1
      i=$((i + 1))
    done
    if kill -0 "$pid" 2>/dev/null; then
      kill -9 "$pid" 2>/dev/null || true
    fi
    echo "Stopped $marker (pid $pid)"
  fi
}

for name in web sessiond; do
  case "$name" in
    web) marker="dist/server/index.js" ;;
    sessiond) marker="dist/server/sessiond.js" ;;
  esac
  pid_file="$DATA_DIR/$name.pid"
  if [ -f "$pid_file" ]; then
    pid=$(cat "$pid_file" 2>/dev/null || true)
    stop_verified_pid "$pid" "$marker"
    rm -f "$pid_file"
  fi
done

for dir in "${BDUI_RUNTIME_DIR:-/dev/shm/beads-ui}" /tmp/beads-ui; do
  pid_file="$dir/server.pid"
  if [ -f "$pid_file" ]; then
    pid=$(cat "$pid_file" 2>/dev/null || true)
    stop_verified_pid "$pid" "beads-ui/server/index.js"
    rm -f "$pid_file"
  fi
done

echo "PI WEB and beads-ui stopped."
