#!/usr/bin/env bash
set -euo pipefail

DIR="$(cd "$(dirname "$0")" && pwd)"
VER="$(grep '^version=' "$DIR/module.prop" | cut -d= -f2)"
OUT="$DIR/A2DP-Sink-RedmiPad-yunluo-HyperOS2-${VER}.zip"

rm -f "$OUT"
cd "$DIR"

chmod 0755 action.sh common.sh post-fs-data.sh service.sh uninstall.sh build.sh
chmod 0644 module.prop customize.sh webroot/index.html

zip -9r "$OUT" \
  module.prop customize.sh post-fs-data.sh service.sh action.sh uninstall.sh common.sh README.md LICENSE webroot \
  -x '*.git*' '*.zip' 'build.sh'
echo "Built: $OUT"
