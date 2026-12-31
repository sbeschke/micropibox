# micropibox

A reusable [microsandbox](https://microsandbox.dev) definition that boots a
ready-to-use **pi** workbench for any project directory: **PI WEB** and
**beads-ui** are already running by the time you get a shell prompt.

Point it at a project, get:

| service  | default URL              | what it is                     |
| -------- | ------------------------ | ------------------------------ |
| PI WEB   | http://127.0.0.1:8504    | pi in the browser, session daemon |
| beads-ui | http://127.0.0.1:3000    | beads issue tracker UI         |

Every sandbox gets its own host port pair starting there, so several projects can
run side by side; the boot summary prints the pair that sandbox was given. The
project directory is mounted read-write at `/workspace` inside the guest.

## Requirements (host)

- [microsandbox](https://microsandbox.dev) (`msb` on `PATH`) with a working
  container runtime.
- `secret-tool` for the keyring: `sudo apt install libsecret-tools`, plus a
  running Secret Service daemon (GNOME Keyring on an Ubuntu desktop).

## Install

```sh
git clone <this-repo> ~/src/micropibox
~/src/micropibox/install.sh          # symlinks ~/.local/bin/micropibox
```

If `~/.local/bin` is not on your `PATH`, `install.sh` prints the line to add.
`PREFIX=/usr/local ./install.sh` installs elsewhere; `./install.sh --uninstall`
removes it.

## Use

Store the API key of the provider you use once per machine (hidden input, kept
in the desktop keyring — never in a dotfile, shell history, or the project tree):

```sh
micropibox --store-key                            # inference.coop (the default)
micropibox --provider openrouter --store-key      # or a bundled preset
micropibox --register-provider                    # pick one from a list instead
```

Then, from inside any project directory:

```sh
cd ~/src/my-project
micropibox
```

There is nothing to configure first: on a machine where no provider has been set
up yet, the first `micropibox` run opens the provider chooser (the
`--register-provider` flow below), stores the key it asks for, and then carries
on with the launch. The provider it registered is remembered, so later launches
go straight to the sandbox; only a missing key for it is asked for again. This
only happens in a terminal — a piped or scripted launch still fails with the
exact command to run.

First boot takes a few minutes: the guest installs its tools (`git`, `vim`,
`uv`, `bd`, `pi`, `bdui`, the pi-web extension) once per sandbox, then starts
the services and prints a short summary:

```
[micropibox] first boot: provisioning tools (a few minutes; log: /root/.pi-web/logs/bootstrap.log)
[micropibox] sandbox "my-project" is ready
[micropibox]   PI WEB    http://127.0.0.1:8504
[micropibox]   beads-ui  http://127.0.0.1:3000
[micropibox]   provider  inference.coop (inference-coop, key)
[micropibox]   workspace /workspace (your mounted project)
[micropibox]   logs      /root/.pi-web/logs  |  stop: /root/.pi-web/stop-manual.sh
```

The summary is followed by the bash prompt. Later boots skip provisioning and
only start the services.

### Name and workdir

Both are derived from the directory you run the command in:

- **workdir** — that directory, mounted at `/workspace`.
- **name** — its basename, lowercased, non-alphanumerics turned into `-`
  (long names are truncated and get a short path hash). The name is also the
  guest hostname and the microsandbox name. Two different directories with the
  same basename get distinct sandboxes automatically (`web` vs `web-4f3a1c`).

Override either:

```sh
micropibox --name web-prod --workdir ~/src/web
micropibox -n api -w ~/src/api-service
```

### Ports

The first sandbox on a host gets the first free pair starting at 3000
(beads-ui) and 8504 (PI WEB); each later sandbox gets the next free pair, and
ports another sandbox already owns stay reserved even while it is stopped. The
assignment is written to the sandbox's state directory
(`~/.local/state/micropibox/<name>/.ports`), so restarting a sandbox keeps its
URLs. Host and guest use the same port numbers; `--dry-run` prints the pair.

To start from different numbers (e.g. a firewall range), set
`MICROPIBOX_BEADS_PORT` and `MICROPIBOX_PI_WEB_PORT` before the sandbox's first
launch. A sandbox created by an older micropibox adopts the ports in its already
rendered definition, so upgrading does not move existing URLs.

Other options:

```sh
micropibox --dry-run          # render the definition, print the msb command, start nothing
micropibox --provider NAME    # use another model provider (see Providers below)
micropibox --register-provider # pick a provider, store its key, make it the default
micropibox --list-providers   # what can be selected, and where each key lives
micropibox --check-key        # ask the provider whether the key (keyring or env) works
micropibox --forget-key       # delete the stored API key (do this before rotating)
micropibox --help
```

Anything after `--` is passed through to `msb run`, e.g.
`micropibox -- --cpus 8`.

## Providers

A sandbox is configured for exactly one model provider. A provider is a
directory of metadata, so nothing about a provider is hardcoded in the launcher:

- `provider.conf` — sourced by `micropibox`: the label, pi's provider id, the
  auth kind, the base and check URLs, the microsandbox secret name and the
  header fields the key is substituted into, the only host the key may be sent
  to, and the keyring service/prefix for that key.
- `models.json` — optional. If present it is pi's model list for the provider
  and is copied into the guest verbatim; if absent, pi uses its own built-in
  catalog for that provider, which stays current with pi. Only `inference-coop`
  pins a list (it is not a pi built-in); see [its model list](#inferencecoop-models).

### inference.coop models

`guest/providers/inference-coop/models.json` pins the co-op's chat models: the
twelve provider-prefixed ids from the [model list](https://docs.inference.coop/guides/models/)
plus the four stable aliases (`deepseek-flash-green`, `glm-flash-green`,
`deepseek-flash-tee`, `glm-tee`), each with the context window, image input,
thinking levels and price the docs publish. The aliases are kept because the
co-op re-points them when a provider retires a model, so a config that pins one
survives the transition; the pinned ids give you an exact model version.

The list is hand-written because the API cannot supply it: `GET /v1/models`
returns ids only (`{id, object, created, owned_by}`), while every field pi needs
comes from that docs page. What the API is good for is detecting rotation:

```sh
node tools/check-inference-coop-models.mjs              # compare with the gateway
node tools/check-inference-coop-models.mjs --json       # the same, machine-readable
```

It reads the key from `INFERENCE_COOP_API_KEY` or the keyring item
`micropibox --store-key` writes, names ids the gateway serves that the file
lacks and ids the file pins that the gateway dropped, and never prints the key.
After a rotation, update the docs-derived fields by hand, then recreate the
sandbox — microsandbox applies config only when it creates one.

Two things the file deliberately does not contain:

- **Prices are pinned conversions.** pi wants USD per 1M tokens; the co-op
  prices Tinfoil in USD but GreenPT and Regolo in EUR (billed at the ECB daily
  rate). The EUR rows are converted at the **ECB reference rate of 2026-12-31
  (1 EUR = 1.0585 USD)** and rounded to four decimals, so they are stable for
  reading a session's cost but not a billing statement — your actual usage draws
  on the monthly allowance. Re-pin the rate deliberately (and update this line)
  rather than letting the numbers drift. Where the docs print `—` for a cached
  input price, and for cache writes, which the co-op does not price separately,
  the entry repeats the input rate instead of claiming a discount.
- **Models pi cannot carry.** Embeddings (`greenpt/green-embeddings`,
  `greenpt/qwen3-embedding-8b`, `tinfoil/qwen-embed-text`,
  `tinfoil/nomic-embed-text`), speech (`tinfoil/whisper-large-v3-turbo`,
  `tinfoil/voxtral-small-24b`, `tinfoil/voxtral-tts`) and image generation
  (`regolo/qwen-image`) need model types pi does not have for this endpoint (its
  image APIs are OpenRouter-only), and the two decision models (`metis`,
  `clef-flash`) are classifier models that only codemode can call. They are
  listed in `NOT_PINNABLE` in the check script, so a new id still shows up as a
  decision to make instead of noise.

Output limits (`maxTokens`) are left at pi's default: the co-op's page publishes
context windows but no per-model output cap.

### Presets

`guest/providers/` ships a preset for every provider pi supports. The presets
are generated from pi's own provider registry (`tools/gen-provider-presets.mjs`),
so a preset uses the same provider id, API-key variable and endpoint pi does.
They fall into the same three kinds pi has:

| kind | micropibox |
| ---- | ---------- |
| API key | the key lives in the host keyring and reaches the guest only as a microsandbox placeholder; it is checked before launch |
| browser login | no host key at all: the sandbox gets no secret, and you run `/login <provider>` inside pi, where the credential stays for the life of the sandbox |
| extra host config | listed for parity with pi but refused with an explanation, because pi needs more than one host value (Azure endpoint, AWS credential chain, Vertex project/location, Cloudflare account/gateway ids, TypeSafe decision models) |

The presets are generated, not hand-written: after a pi update that adds or
renames a provider, run `node tools/gen-provider-presets.mjs` from the
pi-coding-agent package directory. The script reads pi's provider registry,
fails on a provider its overlay does not describe (and on an overlay entry pi
dropped), and rewrites `guest/providers/*/provider.conf` only.

`micropibox --list-providers` prints them all with the variable each key comes
from (abridged):

```
Providers (search order: /path/to/micropibox/guest/providers:/home/you/.local/state/micropibox/providers)
  key    anthropic                Anthropic                env ANTHROPIC_API_KEY, key check via x-api-key
  key    deepseek                 DeepSeek                 env DEEPSEEK_API_KEY
  key    google                   Google                   env GEMINI_API_KEY, key check via google
  key    inference-coop (default) inference.coop           env INFERENCE_COOP_API_KEY
  key    openrouter               OpenRouter               env OPENROUTER_API_KEY
  ...
  oauth  openai-codex             OpenAI Codex             browser login: run /login openai-codex in the sandbox
  manual azure                    Azure                    needs AZURE_OPENAI_API_KEY plus AZURE_OPENAI_BASE_URL (or AZURE_OPENAI_RESOURCE_NAME)
```

Each provider has its own keyring item, so keys never collide, and only the
selected provider's secret is configured in the sandbox. (The only exceptions
are the pairs pi authenticates with one shared credential,
`moonshotai`/`moonshotai-cn` and `opencode`/`opencode-go`: they share a keyring
item, which `--list-providers` shows.)

```sh
micropibox --provider openrouter --store-key   # keyring item: service=openrouter
micropibox --provider openrouter               # launch with that provider
```

`SECRET_SERVICE` overrides the keyring service, `SECRET_LABEL` the item label,
and `KEY_CHECK_URL` the endpoint the key check queries. `MICROPIBOX_PROVIDER`
sets the default provider when `--provider` is not given.

### Registering a provider

`micropibox --register-provider` is the interactive path: it lists every
provider (0 is `custom`), stores the chosen provider's key, makes it the provider
a plain launch uses, and, for `custom`, writes the definition outside the
checkout. A terminal launch runs the same flow by itself on a machine where no
provider has been configured yet (see Use above).

```
$ micropibox --register-provider
Provider to register:
   0) custom (own base URL, auth id and models)
   1) ant-ling                     env ANT_LING_API_KEY
   ...
  11) openrouter                   env OPENROUTER_API_KEY
   ...
  38) openai-codex                 browser login: run /login openai-codex in the sandbox
   ...
number or name: 11
OpenRouter API key (input hidden):
confirm by pasting it again:
micropibox: OpenRouter accepts the key (https://openrouter.ai/api/v1/models)
micropibox: stored the OpenRouter key in the keyring (service=openrouter)
```

The key is checked against the provider before it is stored, so a rejected key
never reaches the keyring (providers without a key-check route are stored
unchecked, with a note). `micropibox --register-provider -p NAME` skips the
menu; `--provider NAME --store-key` is the same store-and-check flow without it.
Picking a browser-login provider explains `/login` instead of asking for a key,
and picking an "extra host config" provider prints what pi needs.

Choosing `0` (`custom`) asks for the fields a provider directory needs and
writes it to `~/.local/state/micropibox/providers/<name>/`, outside the
checkout:

```
provider name (lowercase letters, digits, -): mycorp
human-readable label [mycorp]: My Corp LLM
base URL (the endpoint pi should call, e.g. https://llm.example.com/v1): https://llm.example.com/v1
pi auth id (keys auth.json and models.json) [mycorp]:
key environment variable (created by microsandbox) [MYCORP_API_KEY]:
required key prefix (empty for none):
key check mode (bearer, x-api-key, google, none) [bearer]:
pi API style (openai-completions, anthropic-messages, google-generative-ai) [openai-completions]:
My Corp LLM API key (input hidden):
confirm by pasting it again:
```

Then micropibox probes `<base URL>/models` with the stored key and writes the
ids it finds into `models.json`; if the provider has no listing route, it asks
for comma-separated ids instead. Registered providers are searched after
`MICROPIBOX_PROVIDERS_DIR` (or after the bundled presets when that is unset), so
a registration never shadows a preset, and a colliding name is refused. A
registered provider is an ordinary directory: edit `provider.conf` or
`models.json` by hand, re-register the key with `--store-key`, and launch with
`micropibox --provider mycorp`.

`provider.conf` is sourced as shell, so only point `MICROPIBOX_PROVIDERS_DIR` at
directories you trust. `micropibox` validates the fields before rendering: ids,
the secret name, the host, the header fields and the URLs have fixed character
sets because they end up in YAML, JSON and a guest shell file.

### Adding a provider by hand

Without the form, put the two files in a directory of your own and point
`MICROPIBOX_PROVIDERS_DIR` at it (colon-separated, searched in order; the first
match wins, so a directory placed first can also override a bundled preset):

```sh
mkdir -p ~/.config/micropibox/providers/mycorp
$EDITOR ~/.config/micropibox/providers/mycorp/provider.conf
export MICROPIBOX_PROVIDERS_DIR=~/.config/micropibox/providers
micropibox --provider mycorp --store-key
micropibox --provider mycorp
```

Minimal `provider.conf` for an OpenAI-compatible endpoint:

```sh
PROVIDER_LABEL="My Corp LLM"                    # logs, key prompt, boot summary
PROVIDER_AUTH_ID="mycorp"                       # provider id in models.json
PROVIDER_BASE_URL="https://llm.example.com/v1"  # check URL defaults to <this>/models
PROVIDER_SECRET_NAME="MYCORP_API_KEY"           # microsandbox secret + env variable
PROVIDER_GATEWAY_HOST="llm.example.com"         # the only host the key is sent to
```

Everything else is optional: `PROVIDER_AUTH_KIND` (`key`, `oauth` or `manual`,
default `key`), `PROVIDER_CHECK_URL`, `PROVIDER_CHECK_MODE` (`bearer`,
`x-api-key`, `google` or `none`, default `bearer`), `PROVIDER_SECRET_HEADERS`
(space-separated header fields the placeholder is substituted into, default
`authorization`), `PROVIDER_KEY_SERVICE` (default: the provider name),
`PROVIDER_KEY_ENV` (default: `PROVIDER_SECRET_NAME`), `PROVIDER_KEY_LABEL`
(default: `"<label> API key"`) and `PROVIDER_KEY_PREFIX` (default: empty, i.e.
no prefix check). `models.json` is a normal pi model file
(`{"providers": { ... }}`) and is optional.

Registering a provider also makes it the one a plain `micropibox` uses; the
choice is remembered in `~/.local/state/micropibox/provider` (`--list-providers`
marks it `(default)`). `--provider` or `MICROPIBOX_PROVIDER` still override it for
a single run.

microsandbox applies a definition when it creates a sandbox, so switching
provider means removing the existing sandbox and launching again (see below).

## How it works

`bin/micropibox` renders `Sandboxfile.in` for the current project into
`~/.local/state/micropibox/<name>/` (definition + guest config: the provider's
`models.json` or an empty catalog for pi's built-ins, pi's credential
placeholder, and the guest-side `provider.env`), then runs
`msb run --file … --name …`. The guest's `~/.bashrc` calls
`/root/.pi-web/boot.sh`, which provisions on first boot, starts PI WEB and
beads-ui, waits for both ports, prints the summary, and returns to bash.
Provisioning and startup output is streamed to that console while it runs (a
first boot takes minutes) and is appended to the logs at the same time, so the
terminal is never silent and the log is still the complete record. Everything
after the summary is written to the log only. `boot.sh` honours
`MICROPIBOX_QUIET=1` (keep boot output in the log, echo nothing) for callers that
run it themselves, e.g. `MICROPIBOX_QUIET=1 /root/.pi-web/boot.sh`.

- Sandbox state: `~/.local/state/micropibox/<name>/` (`MICROPIBOX_HOME`
  overrides the root), including its `.ports` assignment. Providers registered
  with `--register-provider` live in
  `~/.local/state/micropibox/providers/<name>/`; `~/.local/state/micropibox/provider`
  holds the provider a plain launch uses (delete it to fall back to
  `inference-coop`).
- Guest logs: `/root/.pi-web/logs/` (`bootstrap.log`, `autostart.log`, `web.log`,
  `sessiond.log`, `beads-ui.log`, and `credential-check.json` with the last
  provider response to the boot-time key check). `bootstrap.log` and
  `autostart.log` duplicate what the boot console showed.
- `log` and `state` directories are host/guest-local; nothing is written into
  the project tree except by the tools you run in the sandbox.

The definition is rendered on every launch, but microsandbox applies config
only when it creates a sandbox. After editing `Sandboxfile.in`, `guest/…` or a
provider, or after switching `--provider`, remove the existing sandbox with
microsandbox and launch again.

The provider rendering, the presets and the registration flow have offline
smoke tests (no sandbox, no key, a stub `secret-tool`): `bash tests/providers.sh`.
They include the `inference.coop` model list checked against a saved
`/v1/models` body (`tools/fixtures/inference-coop-models.json`), so the suite
needs `node` for those checks and skips them without it.

## Secrets

- Only the selected provider's key is configured, so a sandbox holds one secret —
  and a browser-login provider holds none. The real key exists only in the host
  keyring and in the environment of the `msb` process. Inside the guest, the
  provider's variable (for the default provider `INFERENCE_COOP_API_KEY`) is the
  literal placeholder `$MSB_INFERENCE_COOP_API_KEY`; microsandbox substitutes
  the real value only into the provider's header fields (`authorization` for
  bearer providers, `x-api-key` or `x-goog-api-key` where pi uses those) and only
  on requests to the provider's host (`gateway.inference.coop` by default).
- pi's credential is generated into `/root/.pi/agent/auth.json` as
  `$$MSB_INFERENCE_COOP_API_KEY` (the provider's secret name, from
  `provider.conf`). The `$$` escapes pi's own `$NAME` interpolation, so pi sends
  the placeholder and microsandbox substitutes the real key. The file lives in
  the guest rootfs (not in `/workspace`) and contains no secret.
- Set the provider's key variable to a real value in the environment to bypass
  the keyring (e.g. CI): `INFERENCE_COOP_API_KEY`, `OPENROUTER_API_KEY`, or
  whatever `--list-providers` names. The variable only wins when it holds a
  usable key (matches the provider's prefix when it declares one, no whitespace,
  not a placeholder); otherwise `micropibox` prints why it ignored it and falls
  back to the keyring, so a stale export in your shell cannot shadow a key you
  just stored.
- Never commit a key. If a key may have been exposed, rotate it.

### Rotating or fixing the key

microsandbox resolves a secret when it creates the sandbox, so the guest keeps
whatever key was current at that moment. After `micropibox --store-key`, remove
the existing sandbox (e.g. `msb remove micropibox` from its state directory) and
launch again; otherwise pi keeps using the old value. Pass the same `--provider`
to `--store-key`, `--forget-key` and the launch: the keyring item is per
provider.

`micropibox` checks the key before launching and refuses to start a sandbox the
provider would reject (`--skip-key-check` overrides this, `--check-key` runs only
the check). The guest repeats the check on every boot and prints it in the boot
summary, so a 401 in pi is reported as *which* half broke:

| where | what it proves |
| ----- | -------------- |
| host check (`micropibox`, before launch) | the stored key itself is accepted by the provider |
| guest check (boot summary) | the key the sandbox holds is accepted *after* microsandbox substitution |

- Host check fails: the keyring entry for that provider is wrong or stale.
  `micropibox --forget-key` (add `--provider NAME` if it is not the default),
  `--store-key`, then recreate the sandbox.
- Host check fails right after `--store-key`, with a message about the key's
  prefix: a key variable exported in your shell was used instead of the keyring
  (`INFERENCE_COOP_API_KEY`, `OPENROUTER_API_KEY`, … — `--list-providers` names
  it). Check where it leaks from (`grep -n INFERENCE_COOP_API_KEY ~/.bashrc
  ~/.profile ~/.bash_profile ~/.zshrc`), then `unset` it; current versions
  ignore an unusable variable and read the keyring anyway. A key exported from a
  dotfile is a leak; rotate it and keep it only in the keyring.
- Host check passes but the guest check fails: the sandbox holds an older key,
  or microsandbox did not substitute the placeholder into the provider's header. Recreate the sandbox first; if the guest check still fails with the
  same message, substitution is not happening and pi should not rely on it
  (`/root/.pi/agent/auth.json` can temporarily hold the real key instead).
- Both pass but pi still returns 401: inspect
  `/root/.pi-web/logs/sessiond.log`; the request is reaching the provider with a
  key the provider rejects, which points at pi's credential handling, not at
  microsandbox.

## Known limits

- Ports are remembered per sandbox. If another program takes a sandbox's port
  while it is stopped, starting that sandbox again fails until the port is free
  or the sandbox is recreated with different ports.
- One provider per sandbox; switching providers means recreating the sandbox.
- Providers pi authenticates with more than one host value (Azure, Bedrock,
  Vertex, Cloudflare, TypeSafe, Google AI Ultra) are listed but not configurable
  yet; `--register-provider` offers `custom` for the single-endpoint case.
