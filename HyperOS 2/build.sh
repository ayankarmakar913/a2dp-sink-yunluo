#!/usr/bin/env sh
set -eu

DIR=$(cd "$(dirname "$0")" && pwd)
VER=$(grep '^version=' "$DIR/module.prop" | cut -d= -f2)
OUT="$DIR/A2DP-Sink-RedmiPad-yunluo-HyperOS2-${VER}.zip"

rm -f "$OUT"
cd "$DIR"

chmod 0755 action.sh common.sh post-fs-data.sh service.sh uninstall.sh build.sh
chmod 0644 module.prop customize.sh A2dpSinkHelper.dex webroot/index.html

FILES="module.prop customize.sh common.sh post-fs-data.sh service.sh action.sh uninstall.sh A2dpSinkHelper.dex webroot"
[ -f README.md ] && FILES="$FILES README.md"
[ -f LICENSE ] && FILES="$FILES LICENSE"

# shellcheck disable=SC2086
zip -9r "$OUT" $FILES -x 'src/*' '*.git*' '*.zip' 'build.sh'
echo "Built: $OUT"
