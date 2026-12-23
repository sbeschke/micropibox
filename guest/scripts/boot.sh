#!/bin/sh
# Runs from ~/.bashrc on the first shell of every boot: provision the guest
# once per sandbox rootfs, start PI WEB and beads-ui, print a short summary.
# Detailed output goes to ~/.pi-web/logs.
set -eu

HOME="${HOME:-/root}"
export HOME
DATA_DIR="$HOME/.pi-web"
LOG_DIR="$DATA_DIR/logs"
PI_WEB_PORT=8504
BEADS_PORT=3000

mkdir -p "$LOG_DIR"

log() { printf '[micropibox] %s\n' "$*"; }

if [ ! -x "$DATA_DIR/bootstrap.sh" ]; then
  log "guest is missing $DATA_DIR/bootstrap.sh; the sandbox rootfs looks broken"
  exit 1
fi

if [ ! -e "$DATA_DIR/.bootstrapped" ]; then
  log "first boot: provisioning tools (a few minutes; log: $LOG_DIR/bootstrap.log)"
  if "$DATA_DIR/bootstrap.sh" >>"$LOG_DIR/bootstrap.log" 2>&1; then
    : >"$DATA_DIR/.bootstrapped"
  else
    log "provisioning failed; see $LOG_DIR/bootstrap.log"
    log "rerun it with: $DATA_DIR/bootstrap.sh"
    exit 1
  fi
fi

if "$DATA_DIR/start-manual.sh" >>"$LOG_DIR/autostart.log" 2>&1; then
  log "sandbox \"$(hostname)\" is ready"
  log "  PI WEB    http://127.0.0.1:$PI_WEB_PORT"
  log "  beads-ui  http://127.0.0.1:$BEADS_PORT"
  log "  workspace /workspace (your mounted project)"
  log "  logs      $LOG_DIR  |  stop: $DATA_DIR/stop-manual.sh"
else
  log "services failed to start; see $LOG_DIR/autostart.log"
  exit 1
fi
