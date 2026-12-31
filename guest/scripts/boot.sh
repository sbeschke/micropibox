#!/bin/sh
# Runs from ~/.bashrc on the first shell of every boot: provision the guest
# once per sandbox rootfs, start PI WEB and beads-ui, print a short summary.
# Provisioning and startup output is shown on the boot console as it happens and
# appended to ~/.pi-web/logs, so a slow first boot never looks stuck. Set
# MICROPIBOX_QUIET=1 to keep that output in the log only.
set -eu

HOME="${HOME:-/root}"
export HOME
DATA_DIR="$HOME/.pi-web"
LOG_DIR="$DATA_DIR/logs"
PI_WEB_PORT=@@PI_WEB_PORT@@
BEADS_PORT=@@BEADS_PORT@@

# Provider metadata rendered by micropibox at sandbox creation. The defaults
# match the inference.coop provider, so a guest without the file (an older
# sandbox) keeps its behaviour.
PROVIDER_NAME=inference-coop
PROVIDER_LABEL="inference.coop"
PROVIDER_AUTH_KIND=key
PROVIDER_CHECK_MODE=bearer
PROVIDER_SECRET_NAME=INFERENCE_COOP_API_KEY
PROVIDER_CHECK_URL=https://gateway.inference.coop/v1/models
if [ -r "$DATA_DIR/provider.env" ]; then
  . "$DATA_DIR/provider.env"
fi

mkdir -p "$LOG_DIR"

log() { printf '[micropibox] %s\n' "$*" >&2; }

QUIET=${MICROPIBOX_QUIET:-}

# True when boot output should stay in the log instead of the console.
quiet_mode() {
  case $QUIET in
    '' | 0) return 1 ;;
    *) return 0 ;;
  esac
}

# Run a command so its output appears on the boot console and is appended to
# $1, and return the command's own exit status. A plain 'cmd | tee -a log' would
# report tee's status instead, turning a failed provisioning step into a
# success; under 'set -eu' the pipeline cannot simply be left to fail either.
# MICROPIBOX_QUIET=1 keeps the output in the log only (the pre-streaming
# behaviour).
run_visible() {
  log_file=$1
  shift
  if quiet_mode; then
    if "$@" >>"$log_file" 2>&1; then return 0; else return 1; fi
  fi
  status_file="$LOG_DIR/.run-visible.status"
  rm -f "$status_file"
  { "$@"; printf '%s\n' "$?" >"$status_file"; } 2>&1 | tee -a "$log_file"
  status=$(cat "$status_file" 2>/dev/null) || status=1
  rm -f "$status_file"
  return "$status"
}

# Prove that the provider accepts the credential this sandbox holds. Inside the
# guest the key variable only holds the microsandbox placeholder; microsandbox
# swaps in the host key for the provider's header on requests to its host.
# A failure here means either the sandbox holds a key the provider rejects (it is
# resolved when the sandbox is created) or substitution did not happen, so every
# model call in pi would fail with 401. Never fatal: log the evidence and go on.
check_credential() {
  local placeholder code header
  if [ "$PROVIDER_AUTH_KIND" != key ]; then
    log "credential check skipped: provider $PROVIDER_NAME authenticates without a host key"
    return 0
  fi
  if [ -z "$PROVIDER_CHECK_URL" ]; then
    log "credential check skipped: provider metadata has no check URL"
    return 0
  fi
  case $PROVIDER_CHECK_MODE in
    bearer) header='Authorization: Bearer ' ;;
    x-api-key) header='x-api-key: ' ;;
    google) header='x-goog-api-key: ' ;;
    none)
      log "credential check skipped: provider $PROVIDER_NAME has no documented key-check endpoint"
      return 0
      ;;
    *)
      log "credential check skipped: provider metadata is malformed (PROVIDER_CHECK_MODE '$PROVIDER_CHECK_MODE')"
      return 0
      ;;
  esac
  case $PROVIDER_SECRET_NAME in
    [A-Z_]*) ;;
    *)
      log "credential check skipped: provider metadata is malformed (PROVIDER_SECRET_NAME '$PROVIDER_SECRET_NAME')"
      return 0
      ;;
  esac
  case $PROVIDER_SECRET_NAME in
    *[!A-Z0-9_]*)
      log "credential check skipped: provider metadata is malformed (PROVIDER_SECRET_NAME '$PROVIDER_SECRET_NAME')"
      return 0
      ;;
  esac
  eval "placeholder=\${$PROVIDER_SECRET_NAME:-}"
  if [ -z "$placeholder" ]; then
    log "credential check skipped: $PROVIDER_SECRET_NAME is not set in the guest"
    return 0
  fi
  if ! command -v curl >/dev/null 2>&1; then
    log "credential check skipped: curl is not installed"
    return 0
  fi
  code=$(curl -sS -m 20 -o "$LOG_DIR/credential-check.json" \
    -w '%{http_code}' \
    -H "$header$placeholder" \
    "$PROVIDER_CHECK_URL" 2>"$LOG_DIR/credential-check.err") || code=000
  case $code in
    2??)
      : >"$LOG_DIR/credential-check.json"
      log "credential check passed: $PROVIDER_LABEL accepts this sandbox's key"
      ;;
    *)
      log "credential check FAILED (HTTP $code): $PROVIDER_LABEL does not accept the key this sandbox holds"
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
  if quiet_mode; then
    log "first boot: provisioning tools (a few minutes; log: $LOG_DIR/bootstrap.log)"
  else
    log "first boot: provisioning tools (a few minutes; output follows, log: $LOG_DIR/bootstrap.log)"
  fi
  if run_visible "$LOG_DIR/bootstrap.log" "$DATA_DIR/bootstrap.sh"; then
    : >"$DATA_DIR/.bootstrapped"
  else
    log "provisioning failed; see $LOG_DIR/bootstrap.log"
    log "rerun it with: $DATA_DIR/bootstrap.sh"
    exit 1
  fi
fi

if run_visible "$LOG_DIR/autostart.log" "$DATA_DIR/start-manual.sh"; then
  check_credential
  log "sandbox \"$(hostname)\" is ready"
  log "  PI WEB    http://127.0.0.1:$PI_WEB_PORT"
  log "  beads-ui  http://127.0.0.1:$BEADS_PORT"
  log "  provider  $PROVIDER_LABEL ($PROVIDER_NAME, $PROVIDER_AUTH_KIND)"
  log "  workspace /workspace (your mounted project)"
  log "  logs      $LOG_DIR  |  stop: $DATA_DIR/stop-manual.sh"
  if [ "$PROVIDER_AUTH_KIND" = oauth ]; then
    log "  login     run '/login $PROVIDER_NAME' in pi; the credential stays in this sandbox"
  fi
else
  log "services failed to start; see $LOG_DIR/autostart.log"
  exit 1
fi
