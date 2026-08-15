#!/usr/bin/env bash
# Thin installer: build + install + reload. For per-device setup afterwards, run
#   sudo lefthand-mouse enable --click
set -euo pipefail
[[ ${EUID:-$(id -u)} -eq 0 ]] || exec sudo -E "$0" "$@"
cd "$(dirname "$(readlink -f "$0")")"

PREFIX="${PREFIX:-/usr/local}"
make
command -v pandoc >/dev/null 2>&1 && make man || echo "(pandoc absent; skipping man page)"
make install PREFIX="$PREFIX"
systemctl daemon-reload 2>/dev/null || true

cat <<EOF

Installed (PREFIX=$PREFIX). Next:
  sudo lefthand-mouse list            # see your mice
  sudo lefthand-mouse enable --click  # pick the one to make left-handed
EOF
