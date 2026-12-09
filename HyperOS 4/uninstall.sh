#!/system/bin/sh
# Cleanup on module uninstall: disable overlay, unmount/remove patched JNI, restore SOURCE props.

case "$0" in
    */*) MODDIR=${0%/*} ;;
    *) MODDIR=. ;;
esac
MODDIR=$(cd "$MODDIR" 2>/dev/null && pwd) || MODDIR=/data/adb/modules/a2dp_sink_yunluo
. "$MODDIR/common.sh"

disable_audio_focus_overlay || true
umount_native_bt_patch || true
set_source_props no_overlay || true
rm -f "$MODE_MARKER" "$CONCURRENT_MARKER" "$WRAPPER_BIN" \
    "$PATCHED_JNI" "${PATCHED_JNI}.tmp" "$PATCHED_META" \
    "$LOG_FILE" "${LOG_FILE}.tmp" 2>/dev/null || true
