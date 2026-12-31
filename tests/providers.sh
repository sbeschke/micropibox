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

skip() { printf 'skip %s\n' "$1"; }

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

# --- per-sandbox host ports ----------------------------------------------
# Two sandboxes on one host must not fight over 3000/8504, and a sandbox must
# keep the ports it was given across restarts (the URLs in its summary stay
# valid). Nothing here assumes a particular pair: the test machine may already
# use the defaults.
ports_file=$state/.ports
pi_port=$(sed -n 's/^PI_WEB_PORT=//p' "$ports_file")
beads_port=$(sed -n 's/^BEADS_PORT=//p' "$ports_file")
case $pi_port:$beads_port in
  [0-9]*:[0-9]*) ok 'a sandbox gets a host port pair' ;;
  *) nope 'a sandbox gets a host port pair' "$(cat "$ports_file")" ;;
esac
expect_match 'sandboxfile publishes the assigned beads-ui port' \
  "^  - \"127\\.0\\.0\\.1:$beads_port:$beads_port\"\$" "$state/Sandboxfile"
expect_match 'sandboxfile publishes the assigned PI WEB port' \
  "^  - \"127\\.0\\.0\\.1:$pi_port:$pi_port\"\$" "$state/Sandboxfile"
expect_contains 'rendered pi-web config uses the assigned port' \
  "\"port\": $pi_port," "$state/config/pi-web.json"
expect_contains 'rendered start-manual.sh uses the assigned ports' \
  "PI_WEB_PORT=$pi_port" "$state/scripts/start-manual.sh"
expect_contains 'rendered start-manual.sh uses the assigned beads port' \
  "BEADS_PORT=$beads_port" "$state/scripts/start-manual.sh"
expect_contains 'rendered boot.sh summary uses the assigned ports' \
  "PI_WEB_PORT=$pi_port" "$state/scripts/boot.sh"
if grep -rq '@@[A-Z_]*PORT@@' "$state"; then
  nope 'no unrendered port placeholder is left'
else
  ok 'no unrendered port placeholder is left'
fi

"$PROG" --dry-run --workdir "$PROJECT" >"$TMP/dry-ports" 2>&1
expect_contains '--dry-run prints the assigned ports' \
  "PI WEB $pi_port, beads-ui $beads_port" "$TMP/dry-ports"

cp -f "$ports_file" "$TMP/ports.before"
render
if cmp -s "$TMP/ports.before" "$ports_file"; then
  ok 'a restart keeps the sandbox ports'
else
  nope 'a restart keeps the sandbox ports' "$(cat "$ports_file")"
fi

# A second project must get its own pair, even while the first is stopped.
PROJECT_TWO=$TMP/project-two
mkdir -p "$PROJECT_TWO"
"$PROG" --dry-run --workdir "$PROJECT_TWO" >/dev/null 2>"$TMP/err"
ports_two=$MICROPIBOX_HOME/project-two/.ports
pi_port_two=$(sed -n 's/^PI_WEB_PORT=//p' "$ports_two")
beads_port_two=$(sed -n 's/^BEADS_PORT=//p' "$ports_two")
if [ -n "$pi_port_two" ] && [ "$pi_port_two" != "$pi_port" ] && [ "$beads_port_two" != "$beads_port" ]; then
  ok 'a second sandbox gets a different port pair'
else
  nope 'a second sandbox gets a different port pair' \
    "first $pi_port/$beads_port, second $pi_port_two/$beads_port_two"
fi
if [ "$(sed -n 's/^PI_WEB_PORT=//p' "$ports_file")" = "$pi_port" ]; then
  ok 'allocating for a second sandbox leaves the first one alone'
else
  nope 'allocating for a second sandbox leaves the first one alone'
fi

# A base port that is not a port number is a user error, not a silent default.
PROJECT_THREE=$TMP/project-three
mkdir -p "$PROJECT_THREE"
expect_fail 'an invalid port base is rejected' 'invalid MICROPIBOX_PI_WEB_PORT' \
  env MICROPIBOX_PI_WEB_PORT=0 "$PROG" --dry-run --workdir "$PROJECT_THREE"

# --- inference.coop model list --------------------------------------------
# The list is hand-written from https://docs.inference.coop/guides/models/ because
# GET /v1/models carries ids only; tools/check-inference-coop-models.mjs is what
# catches a rotation. Its fixture is a saved /v1/models body, so this stays
# offline.
MODELS=$REPO_ROOT/guest/providers/inference-coop/models.json
if command -v node >/dev/null 2>&1; then
  out=$(node "$REPO_ROOT/tools/check-inference-coop-models.mjs" \
    --from "$REPO_ROOT/tools/fixtures/inference-coop-models.json" 2>&1)
  rc=$?
  if [ "$rc" -eq 0 ]; then ok 'the pinned model list matches the recorded gateway list'
  else nope 'the pinned model list matches the recorded gateway list' "exit $rc: $out"; fi

  # The documented chat models must all be pinned; a model the co-op retires is
  # caught by the check above, not by this list.
  for id in \
    greenpt/deepseek-v4.1-flash tinfoil/deepseek-v4-1-flash tinfoil/glm-5.3 \
    tinfoil/inkling-2-small tinfoil/gpt-oss-120b greenpt/glm-5.3-flash \
    greenpt/glm-5.3 greenpt/kimi-k3.1-pro regolo/apertus-70b \
    regolo/qwen3.5-122b regolo/gemma4-31b regolo/mistral-small-4-119b \
    deepseek-flash-green glm-flash-green deepseek-flash-tee glm-tee; do
    if grep -Fq "\"id\": \"$id\"" "$MODELS"; then
      ok "models.json pins $id"
    else
      nope "models.json pins $id"
    fi
  done

  # A duplicate id would silently shadow a model in pi.
  cp -f "$MODELS" "$TMP/dup-models.json"
  node -e '
    const fs = require("node:fs");
    const file = process.argv[1];
    const doc = JSON.parse(fs.readFileSync(file, "utf8"));
    const models = doc.providers["inference-coop"].models;
    models.push(models[0]);
    fs.writeFileSync(file, JSON.stringify(doc));
  ' "$TMP/dup-models.json"
  if node "$REPO_ROOT/tools/check-inference-coop-models.mjs" --models "$TMP/dup-models.json" \
    --from "$REPO_ROOT/tools/fixtures/inference-coop-models.json" >/dev/null 2>&1; then
    nope 'a duplicate model id is rejected'
  else
    ok 'a duplicate model id is rejected'
  fi
else
  skip 'inference.coop model list checks (need node)'
fi

# --- second built-in provider ---------------------------------------------
render --provider openrouter
expect_contains 'switching providers on an existing sandbox warns' \
  "last rendered for provider 'inference-coop'" "$TMP/err"
expect_eq 'openrouter auth placeholder names its own secret' \
  '{"openrouter":{"type":"api_key","key":"$$MSB_OPENROUTER_API_KEY"}}' \
  "$(tr -d '[:space:]' <"$state/config/auth.json")"
expect_eq 'a preset without models.json lets pi supply the catalog' \
  '{}' "$(cat "$state/config/models.json")"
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
MICROPIBOX_PROVIDERS_DIR="$custom" render --provider nomodels
expect_eq 'a provider without models.json renders an empty catalog' \
  '{}' "$(cat "$state/config/models.json")"

mkdir -p "$custom/inject"
printf 'PROVIDER_LABEL=x\nPROVIDER_AUTH_ID=x\nPROVIDER_SECRET_NAME="X; touch /tmp/pwned"\nPROVIDER_GATEWAY_HOST=x.example\nPROVIDER_CHECK_URL=https://x.example/v1/models\n' \
  >"$custom/inject/provider.conf"
printf '{}\n' >"$custom/inject/models.json"
expect_fail 'a secret name with shell metacharacters is rejected' \
  'PROVIDER_SECRET_NAME' env MICROPIBOX_PROVIDERS_DIR="$custom" \
  "$PROG" --dry-run --provider inject --workdir "$PROJECT"


# --- pi provider presets ---------------------------------------------------
render --provider anthropic
expect_match 'anthropic substitutes the key into x-api-key' \
  '^        - "x-api-key"$' "$state/Sandboxfile"
expect_contains 'anthropic checks the key with x-api-key' \
  'PROVIDER_CHECK_MODE=x-api-key' "$state/config/provider.env"
expect_contains 'anthropic check url is versioned' \
  'PROVIDER_CHECK_URL=https://api.anthropic.com/v1/models' "$state/config/provider.env"
expect_eq 'anthropic auth.json names the preset auth id' \
  '{"anthropic":{"type":"api_key","key":"$$MSB_ANTHROPIC_API_KEY"}}' \
  "$(tr -d '[:space:]' <"$state/config/auth.json")"

render --provider google
expect_match 'google substitutes the key into x-goog-api-key' \
  '^        - "x-goog-api-key"$' "$state/Sandboxfile"
expect_contains 'google checks the key with x-goog-api-key' \
  'PROVIDER_CHECK_MODE=google' "$state/config/provider.env"

render --provider groq
expect_match 'a bearer preset keeps the authorization header' \
  '^        - "authorization"$' "$state/Sandboxfile"
if grep -Fq 'x-goog-api-key' "$state/Sandboxfile"; then
  nope 'bearer preset does not inherit another header' 
else
  ok 'bearer preset does not inherit another header'
fi

# An OAuth provider holds no host secret at all.
render --provider openai-codex
if grep -Fq 'secrets:' "$state/Sandboxfile"; then
  nope 'oauth provider renders no secrets block' "$(grep -A3 'secrets:' "$state/Sandboxfile")"
else
  ok 'oauth provider renders no secrets block'
fi
expect_eq 'oauth provider renders an empty auth.json' \
  '{}' "$(tr -d '[:space:]' <"$state/config/auth.json")"
expect_contains 'oauth provider tells the guest how it authenticates' \
  'PROVIDER_AUTH_KIND=oauth' "$state/config/provider.env"
if [ "$(dash -c ". $state/config/provider.env && printf %s \"\$PROVIDER_AUTH_KIND\"")" = oauth ]; then
  ok 'dash reads the oauth provider.env'
else
  nope 'dash reads the oauth provider.env'
fi

expect_fail 'a provider that needs extra host config is refused' \
  'needs more than one API key' "$PROG" --dry-run --provider azure --workdir "$PROJECT"
expect_fail 'oauth providers have no key to store' \
  'authenticates with a browser login' \
  "$PROG" --store-key --provider openai-codex

list=$(MICROPIBOX_PROVIDERS_DIR=$REPO_ROOT/guest/providers "$PROG" --list-providers 2>/dev/null)
case $list in
  *openai-codex*) ok 'list includes the oauth preset' ;;
  *) nope 'list includes the oauth preset' ;;
esac
case $list in
  *anthropic*) ok 'list includes the pi key presets' ;;
  *) nope 'list includes the pi key presets' ;;
esac
case $list in
  *'keyring service moonshotai'*) ok 'list shows a shared keyring item' ;;
  *) nope 'list shows a shared keyring item' ;;
esac

# Every bundled preset parses and is either usable or explicitly refused.
preset_failures=''
for conf in "$REPO_ROOT"/guest/providers/*/provider.conf; do
  preset=${conf%/provider.conf}
  preset=${preset##*/}
  [ "$preset" = inference-coop ] && continue
  if ! out=$("$PROG" --dry-run --provider "$preset" --workdir "$PROJECT" 2>&1); then
    case $out in
      *'needs more than one API key'* | *'authenticates with a browser login'*) ;;
      *) preset_failures="$preset_failures $preset: $out" ;;
    esac
  fi
done
if [ -z "$preset_failures" ]; then
  ok 'every bundled preset renders or is refused with an explanation'
else
  nope 'every bundled preset renders or is refused with an explanation' "$preset_failures"
fi

# --- interactive registration ---------------------------------------------
FAKEBIN=$TMP/bin
mkdir -p "$FAKEBIN"
cat >"$FAKEBIN/secret-tool" <<'EOF'
#!/bin/sh
# Minimal Secret Service stand-in: one file per "service" attribute.
dir=$HOME/.fake-keyring
cmd=$1
shift
service=''
while [ $# -gt 0 ]; do
  case $1 in
    --label=* | service=*) shift ;;
    service)
      service=$2
      shift 2
      ;;
    *) shift ;;
  esac
done
[ -n "$service" ] || exit 2
case $cmd in
  store)
    mkdir -p "$dir" || exit 1
    cat >"$dir/$service"
    ;;
  lookup)
    [ -f "$dir/$service" ] || exit 1
    cat "$dir/$service"
    ;;
  clear) rm -f "$dir/$service" ;;
  *) exit 2 ;;
esac
EOF
cat >"$FAKEBIN/curl" <<'EOF'
#!/bin/sh
# Offline: the key check is inconclusive and the model list cannot be fetched.
exit 7
EOF
chmod +x "$FAKEBIN/secret-tool" "$FAKEBIN/curl"
export HOME=$TMP/home
mkdir -p "$HOME"

reg() { PATH="$FAKEBIN:$PATH" "$PROG" --register-provider "$@"; }
reg_provider() { reg -p "$1"; }

# Registering a bundled preset stores its key under that provider's own item.
printf 'sk-ant-test-1234\nsk-ant-test-1234\n' | reg_provider anthropic >/dev/null 2>"$TMP/reg.err"
expect_eq 'registering a preset stores the key per provider' \
  'sk-ant-test-1234' "$(cat "$HOME/.fake-keyring/anthropic" 2>/dev/null)"
expect_contains 'registering a preset reports where the key went' \
  'service=anthropic' "$TMP/reg.err"

# A custom provider is written outside the checkout and can be launched.
printf '0\nacme\nAcme LLM\nhttps://llm.acme.test/v1\nacme\n\n\nnone\nopenai-completions\nacme-key-99\nacme-key-99\nfast,smart\n' \
  | reg >/dev/null 2>"$TMP/custom.err"
regdir=$MICROPIBOX_HOME/providers/acme
if [ -f "$regdir/provider.conf" ] && [ -f "$regdir/models.json" ]; then
  ok 'custom registration writes the definition outside the checkout'
else
  nope 'custom registration writes the definition outside the checkout' "$(cat "$TMP/custom.err")"
fi
expect_contains 'custom provider.conf carries the base url' \
  'PROVIDER_BASE_URL="https://llm.acme.test/v1"' "$regdir/provider.conf"
expect_contains 'custom provider.conf carries the secret name' \
  'PROVIDER_SECRET_NAME="ACME_API_KEY"' "$regdir/provider.conf"
expect_contains 'custom provider.conf carries the check mode' \
  'PROVIDER_CHECK_MODE="none"' "$regdir/provider.conf"
expect_contains 'custom models.json lists the ids' \
  '{ "id": "fast" },' "$regdir/models.json"
expect_eq 'custom registration stores the key under the provider name' \
  'acme-key-99' "$(cat "$HOME/.fake-keyring/acme" 2>/dev/null)"

render --provider acme
expect_contains 'a registered provider is found without extra setup' \
  'PROVIDER_NAME=acme' "$state/config/provider.env"
expect_match 'a registered provider is allow-listed by its host' \
  '^      - "llm\.acme\.test"$' "$state/Sandboxfile"

expect_fail 'a registered name cannot shadow a bundled preset' \
  'already exists' sh -c "printf '0\ninference-coop\n' | PATH='$FAKEBIN:$PATH' '$PROG' --register-provider"

out=$(reg_provider openai-codex 2>&1)
case $out in
  *'logs in inside the sandbox'*) ok 'registering an oauth provider explains the login' ;;
  *) nope 'registering an oauth provider explains the login' "$out" ;;
esac
expect_fail 'registering a manual provider explains what it needs' \
  'needs more than one API key' reg_provider azure
expect_fail 'registration rejects an unusable key' \
  'nothing stored' sh -c "printf 'bad key with spaces\nbad key with spaces\n' | PATH='$FAKEBIN:$PATH' '$PROG' --register-provider -p anthropic"

# --- first launch on a fresh machine --------------------------------------
# A launch with piped (non-terminal) stdin keeps failing with the old
# instructions instead of waiting for input.
cat >"$FAKEBIN/msb" <<'EOF'
#!/bin/sh
printf 'args=%s\nkey=%s\n' "$*" "${GROQ_API_KEY:-}" >"$MSB_LOG"
EOF
chmod +x "$FAKEBIN/msb"
export MSB_LOG=$TMP/msb.args
export PATH=$FAKEBIN:$PATH

rm -f "$HOME/.fake-keyring/cerebras" "$MSB_LOG"
out=$("$PROG" -p cerebras -w "$PROJECT" </dev/null 2>&1)
rc=$?
if [ "$rc" -ne 0 ] && printf '%s' "$out" | grep -Fq 'no Cerebras key found in the keyring'; then
  ok 'a non-interactive launch without a key still explains how to store one'
else
  nope 'a non-interactive launch without a key still explains how to store one' "exit $rc: $out"
fi

# A terminal launch on a machine with nothing configured runs the chooser and
# then continues into the launch it was asked for.
if command -v script >/dev/null 2>&1; then
  rm -f "$HOME/.fake-keyring/groq" "$MSB_LOG" "$MICROPIBOX_HOME/provider"
  printf 'groq\ngsk-pty-key\ngsk-pty-key\n' \
    | script -qec "$PROG -w $PROJECT" /dev/null >"$TMP/pty1.log" 2>&1
  expect_eq 'a first terminal launch asks for a provider and stores its key' \
    'gsk-pty-key' "$(cat "$HOME/.fake-keyring/groq" 2>/dev/null)"
  expect_eq 'a first terminal launch remembers the chosen provider' \
    'groq' "$(cat "$MICROPIBOX_HOME/provider" 2>/dev/null)"
  expect_contains 'a first terminal launch then starts the sandbox' \
    'args=run --file' "$MSB_LOG"
  expect_contains 'the launch gets the key it just stored' \
    'key=gsk-pty-key' "$MSB_LOG"

  list=$("$PROG" --list-providers 2>&1)
  case $list in
    *'groq (default)'*) ok 'the remembered provider is the listed default' ;;
    *) nope 'the remembered provider is the listed default' "$list" ;;
  esac

  # A second launch must not ask again.
  rm -f "$MSB_LOG"
  printf '' | script -qec "$PROG -w $PROJECT" /dev/null >"$TMP/pty2.log" 2>&1
  if grep -Fq 'number or name' "$TMP/pty2.log"; then
    nope 'a configured machine launches without asking again' "$(cat "$TMP/pty2.log")"
  else
    ok 'a configured machine launches without asking again'
  fi

  # --dry-run never asks: it is the offline inspect path.
  rm -f "$HOME/.fake-keyring/cerebras"
  printf '' | script -qec "$PROG -p cerebras --dry-run -w $PROJECT" /dev/null >"$TMP/pty4.log" 2>&1
  if grep -Eq 'input hidden|number or name' "$TMP/pty4.log"; then
    nope '--dry-run does not ask for a key' "$(cat "$TMP/pty4.log")"
  else
    ok '--dry-run does not ask for a key'
  fi

  # Naming a provider asks for that provider's key only (no chooser).
  rm -f "$HOME/.fake-keyring/cerebras" "$HOME/.fake-keyring/groq" "$MSB_LOG"
  printf 'csk-pty-key\ncsk-pty-key\n' \
    | script -qec "$PROG -p cerebras -w $PROJECT" /dev/null >"$TMP/pty3.log" 2>&1
  expect_eq 'a named provider asks only for its own key' \
    'csk-pty-key' "$(cat "$HOME/.fake-keyring/cerebras" 2>/dev/null)"
  if grep -Fq 'number or name' "$TMP/pty3.log"; then
    nope 'a named provider skips the chooser'
  else
    ok 'a named provider skips the chooser'
  fi
else
  skip 'first-launch chooser (needs script(1) for a pty)'
fi

printf '\n%d passed, %d failed\n' "$passed" "$failed"
[ "$failed" -eq 0 ]
