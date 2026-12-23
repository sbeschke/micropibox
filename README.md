# micropibox

A reusable [microsandbox](https://microsandbox.dev) definition that boots a
ready-to-use **pi** workbench for any project directory: **PI WEB** and
**beads-ui** are already running by the time you get a shell prompt.

Point it at a project, get:

| service  | URL                      | what it is                     |
| -------- | ------------------------ | ------------------------------ |
| PI WEB   | http://127.0.0.1:8504    | pi in the browser, session daemon |
| beads-ui | http://127.0.0.1:3000    | beads issue tracker UI         |

The project directory is mounted read-write at `/workspace` inside the guest.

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

Store the inference.coop API key once per machine (hidden input, kept in the
desktop keyring — never in a dotfile, shell history, or the project tree):

```sh
micropibox --store-key
```

Then, from inside any project directory:

```sh
cd ~/src/my-project
micropibox
```

First boot takes a few minutes: the guest installs its tools (`git`, `vim`,
`uv`, `bd`, `pi`, `bdui`, the pi-web extension) once per sandbox, then starts
the services and prints a short summary:

```
[micropibox] first boot: provisioning tools (a few minutes; log: /root/.pi-web/logs/bootstrap.log)
[micropibox] sandbox "my-project" is ready
[micropibox]   PI WEB    http://127.0.0.1:8504
[micropibox]   beads-ui  http://127.0.0.1:3000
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

Other options:

```sh
micropibox --dry-run     # render the definition, print the msb command, start nothing
micropibox --check-key   # ask the gateway whether the key (keyring or env) works
micropibox --forget-key  # delete the stored API key (do this before rotating)
micropibox --help
```

Anything after `--` is passed through to `msb run`, e.g.
`micropibox -- --cpus 8`.

## How it works

`bin/micropibox` renders `Sandboxfile.in` for the current project into
`~/.local/state/micropibox/<name>/` (definition + guest config), then runs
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
  overrides the root).
- Guest logs: `/root/.pi-web/logs/` (`bootstrap.log`, `autostart.log`, `web.log`,
  `sessiond.log`, `beads-ui.log`, and `credential-check.json` with the last
  gateway response to the boot-time key check). `bootstrap.log` and
  `autostart.log` duplicate what the boot console showed.
- `log` and `state` directories are host/guest-local; nothing is written into
  the project tree except by the tools you run in the sandbox.

The definition is rendered on every launch, but microsandbox applies config
only when it creates a sandbox. After editing `Sandboxfile.in` or
`guest/…`, remove the existing sandbox with microsandbox and launch again.

## Secrets

- The real inference.coop key exists only in the host keyring and in the
  environment of the `msb` process. Inside the guest,
  `INFERENCE_COOP_API_KEY` is the literal placeholder
  `$MSB_INFERENCE_COOP_API_KEY`; microsandbox substitutes the real value only
  into `Authorization` headers bound for `gateway.inference.coop`.
- pi's credential is preconfigured in `/root/.pi/agent/auth.json` as
  `$$MSB_INFERENCE_COOP_API_KEY`. The `$$` escapes pi's own `$NAME`
  interpolation, so pi sends the placeholder and microsandbox substitutes the
  real key. The file lives in the guest rootfs (not in `/workspace`) and
  contains no secret.
- Set `INFERENCE_COOP_API_KEY` to a real value in the environment to bypass the
  keyring (e.g. CI). The variable only wins when it holds a usable key (starts
  with `sk-`, no whitespace, not a placeholder); otherwise `micropibox` prints
  why it ignored it and falls back to the keyring, so a stale export in your
  shell cannot shadow a key you just stored.
- Never commit a key. If a key may have been exposed, rotate it.

### Rotating or fixing the key

microsandbox resolves a secret when it creates the sandbox, so the guest keeps
whatever key was current at that moment. After `micropibox --store-key`, remove
the existing sandbox (e.g. `msb remove micropibox` from its state directory) and
launch again; otherwise pi keeps using the old value.

`micropibox` checks the key before launching and refuses to start a sandbox the
gateway would reject (`--skip-key-check` overrides this, `--check-key` runs only
the check). The guest repeats the check on every boot and prints it in the boot
summary, so a 401 in pi is reported as *which* half broke:

| where | what it proves |
| ----- | -------------- |
| host check (`micropibox`, before launch) | the stored key itself is accepted by the gateway |
| guest check (boot summary) | the key the sandbox holds is accepted *after* microsandbox substitution |

- Host check fails: the keyring entry is wrong or stale. `micropibox
  --forget-key`, `--store-key`, then recreate the sandbox.
- Host check fails right after `--store-key`, with a message about the key not
  starting with `sk-`: an `INFERENCE_COOP_API_KEY` exported in your shell was
  used instead of the keyring. Check where it leaks from (`grep -n
  INFERENCE_COOP_API_KEY ~/.bashrc ~/.profile ~/.bash_profile ~/.zshrc`), then
  `unset INFERENCE_COOP_API_KEY`; current versions ignore an unusable variable
  and read the keyring anyway. A key exported from a dotfile is a leak; rotate
  it and keep it only in the keyring.
- Host check passes but the guest check fails: the sandbox holds an older key,
  or microsandbox did not substitute the placeholder into the `Authorization`
  header. Recreate the sandbox first; if the guest check still fails with the
  same message, substitution is not happening and pi should not rely on it
  (`/root/.pi/agent/auth.json` can temporarily hold the real key instead).
- Both pass but pi still returns 401: inspect
  `/root/.pi-web/logs/sessiond.log`; the request is reaching the gateway with a
  key the gateway rejects, which points at pi's credential handling, not at
  microsandbox.

## Known limits

- Host ports are fixed (3000, 8504), so run one sandbox at a time per host.
- Only the inference.coop provider is configured; see the beads issues for
  planned work.
