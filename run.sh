#!/bin/bash
set -euo pipefail

cd "$(dirname "$0")"
ROOT="$(pwd)"
TOOLS_DIR="$ROOT/tools"
BASE="$ROOT"

source "$TOOLS_DIR/common.sh"

[[ -x "$WINE" ]] || fail "GE-Proton wine not found at $WINE"
[[ -d "$GAME_DIR" ]] || fail "game not found at $GAME_DIR — run install.sh first"

setup_wine_env
launch_game
