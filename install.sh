#!/bin/bash
set -euo pipefail

cd "$(dirname "$0")"
ROOT="$(pwd)"
TOOLS_DIR="$ROOT/tools"
BASE="$ROOT"

source "$TOOLS_DIR/common.sh"

install_proton
patch_wintrust
patch_bcrypt
setup_wine_env
ensure_wine_prefix
install_client

echo
echo "Installation complete at $GAME_DIR"
echo "Now run run.sh to play."
echo
read -r -p "Press Return to close..." || true
