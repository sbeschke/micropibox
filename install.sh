#!/usr/bin/env bash
# Install the `micropibox` command on PATH.
#
#   ./install.sh              # symlink into ~/.local/bin
#   PREFIX=/usr/local ./install.sh   # symlink into another bin directory
#   ./install.sh --uninstall  # remove the link again
#
# The link points at bin/micropibox in this checkout, so `git pull` updates the
# command. (Use `--copy` if you want a standalone copy instead.)
set -euo pipefail

PROG=${0##*/}
REPO_ROOT=$(cd -- "$(dirname -- "$(readlink -f -- "${BASH_SOURCE[0]}")")" && pwd)
PREFIX=${PREFIX:-$HOME/.local/bin}
TARGET=$PREFIX/micropibox
SOURCE=$REPO_ROOT/bin/micropibox

die() {
  printf '%s: error: %s\n' "$PROG" "$*" >&2
  exit 1
}

usage() {
  cat <<USAGE
Usage: $PROG [--copy | --uninstall]

Installs the micropibox launcher into $PREFIX (override with PREFIX=...).

  (default)     symlink $PREFIX/micropibox -> $SOURCE
  --copy        copy the launcher instead of symlinking
  --uninstall   remove $PREFIX/micropibox
USAGE
}

mode=symlink
case ${1:-} in
  --copy) mode=copy ;;
  --uninstall) mode=uninstall ;;
  -h | --help) usage; exit 0 ;;
  '') ;;
  *)
    usage >&2
    die "unknown option: $1"
    ;;
esac

[ -f "$SOURCE" ] || die "launcher not found at $SOURCE"
chmod 0755 "$SOURCE"

if [ "$mode" = uninstall ]; then
  if [ -e "$TARGET" ] || [ -L "$TARGET" ]; then
    rm -f "$TARGET"
    printf 'removed %s\n' "$TARGET"
  else
    printf 'nothing to remove at %s\n' "$TARGET"
  fi
  exit 0
fi

mkdir -p "$PREFIX"
if [ "$mode" = copy ]; then
  install -m 0755 "$SOURCE" "$TARGET"
  printf 'installed %s (copy)\n' "$TARGET"
else
  ln -sfn "$SOURCE" "$TARGET"
  printf 'installed %s -> %s\n' "$TARGET" "$SOURCE"
fi

case ":$PATH:" in
  *":$PREFIX:"*) ;;
  *)
    printf '\n%s is not on your PATH. Add this to your shell profile:\n\n' "$PREFIX"
    printf '  export PATH="%s:$PATH"\n\n' "$PREFIX"
    ;;
esac

command -v msb >/dev/null 2>&1 \
  || printf 'note: `msb` (microsandbox) is not on your PATH yet; install it before launching a sandbox.\n'
