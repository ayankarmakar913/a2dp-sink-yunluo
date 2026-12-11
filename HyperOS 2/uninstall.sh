#!/system/bin/sh
# Cleanup on module uninstall: stop helper daemon, restore SOURCE props, clean markers and runtime files.

case "$0" in
    */*) MODDIR=${0%/*} ;;
    *) MODDIR=. ;;
esac
MODDIR=$(cd "$MODDIR" 2>/dev/null && pwd) || MODDIR=/data/adb/modules/a2dp_sink_yunluo
. "$MODDIR/common.sh" 2>/dev/null || true

stop_helper_daemon 2>/dev/null || true
if bt_state_is ON; then
    run_helper focus-reset >/dev/null 2>&1 || true
    run_helper enforce-policy source >/dev/null 2>&1 || true
fi
disable_audio_focus_overlay 2>/dev/null || true
set_source_props no_overlay 2>/dev/null || true
rm -f "$MODE_MARKER" "$CONCURRENT_MARKER" "$PREV_MODE_MARKER" "$AUTOPAIR_MARKER" "$WRAPPER_BIN" \
    /data/adb/a2dp_sink_yunluo.guard_locks \
    "$HELPER_DEX_TMP" "$HELPER_SINK_FLAG" "$HELPER_CONCURRENT_FLAG" "$HELPER_SOURCE_FLAG" \
    "$HELPER_AUTOPAIR_FLAG" "$HELPER_PID" "$HELPER_CONNECTED_FILE" \
    "$HELPER_LOG" "${HELPER_LOG}.tmp" \
    "$LOG_FILE" "${LOG_FILE}.tmp" 2>/dev/null || true
