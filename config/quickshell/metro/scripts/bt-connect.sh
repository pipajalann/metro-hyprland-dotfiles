#!/usr/bin/env bash
set -euo pipefail
exec "$HOME/.local/bin/metro-core" bt-helper connect "$@"
