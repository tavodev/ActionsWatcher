#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."
./scripts/build-app.sh
# macOS would only bring the old process forward, so close it to run the new build.
pkill -x ActionsWatcher && sleep 1 || true
open "build/ActionsWatcher.app" --args "$@"
