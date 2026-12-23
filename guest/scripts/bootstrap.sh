#!/bin/sh
# Provision the micropibox guest from its OCI base image.
# Idempotent: boot.sh runs this once per sandbox rootfs; it can also be rerun
# by hand. Tool versions are pinned here.
set -eu

export DEBIAN_FRONTEND=noninteractive

UV_VERSION="0.14.0"
UV_SHA256="5ef099434875a9c9178db4c6d058b829f9b0619aaf9258ee38dec848acc216b9"
PI_WEB_VERSION="1.202612.4"
BD_VERSION="1.4.0"
PI_VERSION="1.11.0"
BDUI_VERSION="0.12.6"
PI_AGENT_DIR="/root/.pi/agent"

echo "[bootstrap] installing system packages"
apt-get update
apt-get install -y --no-install-recommends \
  ca-certificates \
  curl \
  git \
  vim \
  libdbus-1-3 \
  libegl1 \
  libfontconfig1 \
  libfreetype6 \
  libgl1 \
  libglib2.0-0 \
  libice6 \
  libsm6 \
  libx11-6 \
  libxext6 \
  libxi6 \
  libxkbcommon0 \
  libxrender1
rm -rf /var/lib/apt/lists/*

echo "[bootstrap] installing uv ${UV_VERSION}"
if [ "$(uv --version 2>/dev/null || true)" != "uv ${UV_VERSION} (x86_64-unknown-linux-gnu)" ]; then
  tmpdir="$(mktemp -d)"
  trap 'rm -rf "$tmpdir"' EXIT
  url="https://github.com/astral-sh/uv/releases/download/${UV_VERSION}/uv-x86_64-unknown-linux-gnu.tar.gz"
  node - "$url" "$tmpdir/uv.tar.gz" <<'NODE'
const fs = require("node:fs");
const [url, dest] = process.argv.slice(2);
(async () => {
  const res = await fetch(url);
  if (!res.ok) {
    throw new Error(`GET ${url} -> ${res.status} ${res.statusText}`);
  }
  fs.writeFileSync(dest, Buffer.from(await res.arrayBuffer()));
})().catch((err) => {
  console.error(err);
  process.exit(1);
});
NODE
  ( cd "$tmpdir" && printf '%s  %s\n' "$UV_SHA256" "uv.tar.gz" | sha256sum -c - )
  tar -xzf "$tmpdir/uv.tar.gz" -C "$tmpdir"
  install -m 0755 "$tmpdir/uv-x86_64-unknown-linux-gnu/uv" /usr/local/bin/uv
  install -m 0755 "$tmpdir/uv-x86_64-unknown-linux-gnu/uvx" /usr/local/bin/uvx
  rm -rf "$tmpdir"
  trap - EXIT
fi
uv --version

echo "[bootstrap] installing global npm tools"
if ! (bd version 2>/dev/null | grep -q "^bd version ${BD_VERSION} ") \
  || [ "$(pi --version 2>/dev/null || true)" != "$PI_VERSION" ] \
  || [ "$(bdui --version 2>/dev/null || true)" != "$BDUI_VERSION" ]; then
  npm install -g --no-audit --no-fund \
    "@beads/bd@${BD_VERSION}" \
    "@earendil-works/pi-coding-agent@${PI_VERSION}" \
    "beads-ui@${BDUI_VERSION}"
fi
bd version
pi --version
bdui --version

echo "[bootstrap] installing pi-web extension ${PI_WEB_VERSION}"
installed_pi_web="$(node -p "require('${PI_AGENT_DIR}/npm/node_modules/@jmfederico/pi-web/package.json').version" 2>/dev/null || true)"
if [ "$installed_pi_web" != "$PI_WEB_VERSION" ] || [ ! -f "$PI_AGENT_DIR/settings.json" ]; then
  pi install "npm:@jmfederico/pi-web@${PI_WEB_VERSION}" --no-approve
fi

echo "[bootstrap] bootstrap complete"
