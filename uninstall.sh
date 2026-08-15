#!/usr/bin/env bash
# Thin uninstaller: turn off all swaps, then remove installed files.
set -euo pipefail
[[ ${EUID:-$(id -u)} -eq 0 ]] || exec sudo -E "$0" "$@"
cd "$(dirname "$(readlink -f "$0")")"

PREFIX="${PREFIX:-/usr/local}"
# Restore every configured mouse first (resets keymaps live, stops units).
lefthand-mouse disable --all 2>/dev/null || true
make uninstall PREFIX="$PREFIX"
systemctl daemon-reload 2>/dev/null || true
echo "Removed. All mice are back to normal."
