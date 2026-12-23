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

log() { printf '[micropibox] %s\n' "$*" >&2; }

# Prove that the gateway accepts the credential this sandbox holds. Inside the
# guest INFERENCE_COOP_API_KEY is only the microsandbox placeholder; microsandbox
# swaps in the host key for Authorization headers sent to gateway.inference.coop.
# A failure here means either the sandbox holds a key the gateway rejects (it is
# resolved when the sandbox is created) or substitution did not happen, so every
# model call in pi would fail with 401. Never fatal: log the evidence and go on.
check_credential() {
  local placeholder=${INFERENCE_COOP_API_KEY:-} code
  if [ -z "$placeholder" ]; then
    log "credential check skipped: INFERENCE_COOP_API_KEY is not set in the guest"
    return 0
  fi
  if ! command -v curl >/dev/null 2>&1; then
    log "credential check skipped: curl is not installed"
    return 0
  fi
  code=$(curl -sS -m 20 -o "$LOG_DIR/credential-check.json" \
    -w '%{http_code}' \
    -H "Authorization: Bearer $placeholder" \
    https://gateway.inference.coop/v1/models 2>"$LOG_DIR/credential-check.err") || code=000
  case $code in
    2??)
      : >"$LOG_DIR/credential-check.json"
      log "credential check passed: the gateway accepts this sandbox's key"
      ;;
    *)
      log "credential check FAILED (HTTP $code): the gateway does not accept the key this sandbox holds"
      log "  response: $(head -c 300 "$LOG_DIR/credential-check.json" 2>/dev/null)"
      log "  model calls in pi will fail with 401; the key is fixed when the sandbox is created,"
      log "  so store a working key on the host and recreate the sandbox (see README)"
      ;;
  esac
  return 0
}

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
  check_credential
  log "sandbox \"$(hostname)\" is ready"
  log "  PI WEB    http://127.0.0.1:$PI_WEB_PORT"
  log "  beads-ui  http://127.0.0.1:$BEADS_PORT"
  log "  workspace /workspace (your mounted project)"
  log "  logs      $LOG_DIR  |  stop: $DATA_DIR/stop-manual.sh"
else
  log "services failed to start; see $LOG_DIR/autostart.log"
  exit 1
fi
