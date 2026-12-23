#!/usr/bin/env bash
# Smoke tests for the micropibox launcher's provider rendering. Everything runs
# offline in a throwaway MICROPIBOX_HOME: no sandbox is started and no key is
# read. Run with: bash tests/providers.sh
set -uo pipefail

REPO_ROOT=$(cd -- "$(dirname -- "$(readlink -f -- "${BASH_SOURCE[0]}")")/.." && pwd)
PROG=$REPO_ROOT/bin/micropibox
TMP=$(mktemp -d)
trap 'rm -rf "$TMP"' EXIT

export MICROPIBOX_HOME=$TMP/state
PROJECT=$TMP/project
mkdir -p "$PROJECT"

passed=0
failed=0

ok() {
  passed=$((passed + 1))
  printf 'ok   %s\n' "$1"
}

nope() {
  failed=$((failed + 1))
  printf 'FAIL %s\n' "$1"
  shift
  [ $# -eq 0 ] || printf '     %s\n' "$*"
}

# expect_eq <name> <expected> <actual>
expect_eq() {
  if [ "$2" = "$3" ]; then ok "$1"; else nope "$1" "expected: $2" "actual:   $3"; fi
}

# expect_match <name> <grep -E pattern> <file>
expect_match() {
  if grep -Eq -- "$2" "$3"; then ok "$1"; else nope "$1" "no match for /$2/ in $3"; fi
}

# expect_contains <name> <literal> <file>
expect_contains() {
  if grep -Fq -- "$2" "$3"; then ok "$1"; else nope "$1" "'$2' not in $3"; fi
}

# expect_fail <name> <expected message fragment> <command...>
expect_fail() {
  local name=$1 want=$2 out rc
  shift 2
  out=$("$@" 2>&1)
  rc=$?
  if [ "$rc" -ne 0 ] && printf '%s' "$out" | grep -Fq -- "$want"; then
    ok "$name"
  else
    nope "$name" "exit $rc, output: $out"
  fi
}

render() {
  MICROPIBOX_PROVIDERS_DIR=${MICROPIBOX_PROVIDERS_DIR:-$REPO_ROOT/guest/providers} \
    "$PROG" --dry-run --workdir "$PROJECT" "$@" >/dev/null 2>"$TMP/err"
}

# --- default provider ------------------------------------------------------
render
state=$MICROPIBOX_HOME/project
expect_eq 'default provider is inference-coop' \
  '{"inference-coop":{"type":"api_key","key":"$$MSB_INFERENCE_COOP_API_KEY"}}' \
  "$(tr -d '[:space:]' <"$state/config/auth.json")"
expect_eq 'default models.json is the provider models.json' \
  "$(cat "$REPO_ROOT/guest/providers/inference-coop/models.json")" \
  "$(cat "$state/config/models.json")"
expect_match 'sandboxfile declares the provider secret' \
  '^  INFERENCE_COOP_API_KEY:$' "$state/Sandboxfile"
expect_match 'sandboxfile allows the provider host only' \
  '^      - "gateway\.inference\.coop"$' "$state/Sandboxfile"
expect_contains 'provider.env carries the secret name' \
  'PROVIDER_SECRET_NAME=INFERENCE_COOP_API_KEY' "$state/config/provider.env"
expect_contains 'provider.env carries the check url' \
  'PROVIDER_CHECK_URL=https://gateway.inference.coop/v1/models' "$state/config/provider.env"
expect_match 'provider.env is sourceable by the guest /bin/sh' \
  "^PROVIDER_NAME=inference-coop$" "$state/config/provider.env"
if [ "$(dash -c ". $state/config/provider.env && printf %s \"\$PROVIDER_SECRET_NAME\"")" = INFERENCE_COOP_API_KEY ]; then
  ok 'dash reads provider.env'
else
  nope 'dash reads provider.env'
fi
if [ -z "$(cat "$TMP/err")" ]; then ok 'no warning on first render'; else nope 'no warning on first render' "$(cat "$TMP/err")"; fi

# --- second built-in provider ---------------------------------------------
render --provider openrouter
expect_contains 'switching providers on an existing sandbox warns' \
  "last rendered for provider 'inference-coop'" "$TMP/err"
expect_eq 'openrouter auth placeholder names its own secret' \
  '{"openrouter":{"type":"api_key","key":"$$MSB_OPENROUTER_API_KEY"}}' \
  "$(tr -d '[:space:]' <"$state/config/auth.json")"
expect_contains 'openrouter models.json replaces the model list' \
  '"id": "anthropic/claude-sonnet-4.5"' "$state/config/models.json"
expect_match 'openrouter secret is allow-listed for openrouter.ai' \
  '^      - "openrouter\.ai"$' "$state/Sandboxfile"
if grep -Fq INFERENCE_COOP "$state/Sandboxfile"; then
  nope 'no inference.coop leftover in the rendered sandboxfile'
else
  ok 'no inference.coop leftover in the rendered sandboxfile'
fi

# --- provider selection through the environment ---------------------------
MICROPIBOX_PROVIDER=openrouter "$PROG" --dry-run --workdir "$PROJECT" >"$TMP/dry" 2>&1
expect_contains 'MICROPIBOX_PROVIDER selects the provider' \
  'provider: openrouter' "$TMP/dry"

# --- a provider defined outside the checkout ------------------------------
custom=$TMP/custom
mkdir -p "$custom/mycorp"
cat >"$custom/mycorp/provider.conf" <<'EOF'
PROVIDER_LABEL="My Corp LLM"
PROVIDER_AUTH_ID="mycorp"
PROVIDER_BASE_URL="https://llm.example.com/v1/"
PROVIDER_SECRET_NAME="MYCORP_API_KEY"
PROVIDER_GATEWAY_HOST="llm.example.com"
PROVIDER_KEY_PREFIX="mc-"
EOF
printf '%s\n' '{"providers":{"mycorp":{"baseUrl":"https://llm.example.com/v1","api":"openai-completions","models":[{"id":"smart-1"}]}}}' \
  >"$custom/mycorp/models.json"

MICROPIBOX_PROVIDERS_DIR="$custom:$REPO_ROOT/guest/providers" render --provider mycorp
expect_contains 'custom provider is rendered' \
  'PROVIDER_NAME=mycorp' "$state/config/provider.env"
expect_eq 'check url is derived from baseUrl (no double slash)' \
  'https://llm.example.com/v1/models' \
  "$(dash -c ". $state/config/provider.env && printf %s \"\$PROVIDER_CHECK_URL\"")"
expect_eq 'a label with spaces survives rendering' \
  'My Corp LLM' \
  "$(dash -c ". $state/config/provider.env && printf %s \"\$PROVIDER_LABEL\"")"
expect_match 'custom provider host is allow-listed' \
  '^      - "llm\.example\.com"$' "$state/Sandboxfile"
expect_contains 'custom secret reaches the guest config' \
  'PROVIDER_SECRET_NAME=MYCORP_API_KEY' "$state/config/provider.env"

list=$(MICROPIBOX_PROVIDERS_DIR="$custom:$REPO_ROOT/guest/providers" "$PROG" --list-providers 2>/dev/null)
case $list in
  *'inference-coop (default)'*) ok 'list marks the default provider' ;;
  *) nope 'list marks the default provider' "$list" ;;
esac
case $list in
  *mycorp*) ok 'list includes providers outside the checkout' ;;
  *) nope 'list includes providers outside the checkout' "$list" ;;
esac

# --- error handling -------------------------------------------------------
expect_fail 'unknown provider is rejected' \
  "unknown provider 'nope'" "$PROG" --dry-run --provider nope --workdir "$PROJECT"
expect_fail 'invalid provider name is rejected' \
  "invalid provider name 'Nope'" "$PROG" --dry-run --provider Nope --workdir "$PROJECT"

mkdir -p "$custom/broken"
printf 'PROVIDER_LABEL=x\nPROVIDER_AUTH_ID="bad id"\nPROVIDER_SECRET_NAME=X_KEY\nPROVIDER_GATEWAY_HOST=x.example\nPROVIDER_CHECK_URL=https://x.example/v1/models\n' \
  >"$custom/broken/provider.conf"
printf '{}\n' >"$custom/broken/models.json"
expect_fail 'malformed provider.conf is rejected' \
  'PROVIDER_AUTH_ID' env MICROPIBOX_PROVIDERS_DIR="$custom" \
  "$PROG" --dry-run --provider broken --workdir "$PROJECT"

mkdir -p "$custom/nomodels"
printf 'PROVIDER_LABEL=x\nPROVIDER_AUTH_ID=x\nPROVIDER_SECRET_NAME=X_KEY\nPROVIDER_GATEWAY_HOST=x.example\nPROVIDER_CHECK_URL=https://x.example/v1/models\n' \
  >"$custom/nomodels/provider.conf"
expect_fail 'missing models.json is rejected' \
  'models.json is missing' env MICROPIBOX_PROVIDERS_DIR="$custom" \
  "$PROG" --dry-run --provider nomodels --workdir "$PROJECT"

mkdir -p "$custom/inject"
printf 'PROVIDER_LABEL=x\nPROVIDER_AUTH_ID=x\nPROVIDER_SECRET_NAME="X; touch /tmp/pwned"\nPROVIDER_GATEWAY_HOST=x.example\nPROVIDER_CHECK_URL=https://x.example/v1/models\n' \
  >"$custom/inject/provider.conf"
printf '{}\n' >"$custom/inject/models.json"
expect_fail 'a secret name with shell metacharacters is rejected' \
  'PROVIDER_SECRET_NAME' env MICROPIBOX_PROVIDERS_DIR="$custom" \
  "$PROG" --dry-run --provider inject --workdir "$PROJECT"

printf '\n%d passed, %d failed\n' "$passed" "$failed"
[ "$failed" -eq 0 ]
