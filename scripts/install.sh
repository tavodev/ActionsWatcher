#!/bin/bash
# Builds, signs and installs ActionsWatcher in ~/Applications, replacing the running copy.
# The signing identity (SHA-1 or name) comes from SIGN_IDENTITY or from the untracked .signing-identity file.
# A stable identity keeps the macOS notification permission and Keychain access across updates.
set -euo pipefail
cd "$(dirname "$0")/.."

if [ -z "${SIGN_IDENTITY:-}" ] && [ -f .signing-identity ]; then
    SIGN_IDENTITY="$(tr -d '[:space:]' <.signing-identity)"
fi
export SIGN_IDENTITY="${SIGN_IDENTITY:--}"
if [ "$SIGN_IDENTITY" = "-" ]; then
    echo "Aviso: firma ad hoc. macOS puede volver a pedir permisos en cada versión." >&2
fi

./scripts/build-app.sh
source="$PWD/build/ActionsWatcher.app"
target="$HOME/Applications/ActionsWatcher.app"
codesign --verify --strict "$source"

# Copy next to the destination first, so a failed copy never leaves the app half installed.
mkdir -p "$HOME/Applications"
staging="$(mktemp -d "$HOME/Applications/.ActionsWatcher.XXXXXX")"
trap 'rm -rf "$staging"' EXIT
ditto "$source" "$staging/ActionsWatcher.app"
codesign --verify --strict "$staging/ActionsWatcher.app"

pkill -x ActionsWatcher && sleep 1 || true
if [ -e "$target" ]; then mv "$target" "$staging/previous.app"; fi
mv "$staging/ActionsWatcher.app" "$target"
open "$target"
printf 'Instalada: %s\n' "$target"
