#!/system/bin/sh
# Cleanup on module uninstall: disable overlay, unmount/remove patched JNI, restore SOURCE props.

case "$0" in
    */*) MODDIR=${0%/*} ;;
    *) MODDIR=. ;;
esac
MODDIR=$(cd "$MODDIR" 2>/dev/null && pwd) || MODDIR=/data/adb/modules/a2dp_sink_yunluo
. "$MODDIR/common.sh"

stop_helper_daemon || true
if bt_state_is ON; then
    run_helper focus-reset >/dev/null 2>&1 || true
    run_helper enforce-policy source >/dev/null 2>&1 || true
fi
disable_audio_focus_overlay || true
umount_native_bt_patch || true
set_source_props no_overlay || true
if _rp=$(resetprop_bin 2>/dev/null); then
    "$_rp" persist.bluetooth.disable.mihc false 2>/dev/null || true
    "$_rp" --delete persist.bluetooth.opus.enabled 2>/dev/null || true
    "$_rp" --delete bluetooth.a2dp.source.aac_priority.config 2>/dev/null || true
fi
rm -f "$MODE_MARKER" "$CONCURRENT_MARKER" "$PREV_MODE_MARKER" "$AUTOPAIR_MARKER" "$WRAPPER_BIN" \
    /data/adb/a2dp_sink_yunluo.guard_locks \
    "$PATCHED_JNI" "${PATCHED_JNI}.tmp" "$PATCHED_META" \
    "$PATCHED_SRC_JNI" "${PATCHED_SRC_JNI}.tmp" "$PATCHED_SRC_META" \
    "$HELPER_DEX_TMP" "$HELPER_SINK_FLAG" "$HELPER_CONCURRENT_FLAG" "$HELPER_SOURCE_FLAG" \
    "$HELPER_AUTOPAIR_FLAG" "$HELPER_PID" "$HELPER_CONNECTED_FILE" \
    "$HELPER_LOG" "${HELPER_LOG}.tmp" \
    "$LOG_FILE" "${LOG_FILE}.tmp" 2>/dev/null || true
