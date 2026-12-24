#!/usr/bin/env bash
set -euo pipefail
exec python3 "$HOME/.config/quickshell/metro/scripts/bt-helper.py" connect "$@"
