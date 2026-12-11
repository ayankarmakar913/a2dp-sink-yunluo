#!/system/bin/sh
# Late-start service: install CLI wrapper, wait for boot + overlay readiness, apply mode props, self-check BT, and start helper daemon.

case "$0" in
    */*) MODDIR=${0%/*} ;;
    *) MODDIR=. ;;
esac
MODDIR=$(cd "$MODDIR" 2>/dev/null && pwd) || MODDIR=/data/adb/modules/a2dp_sink_yunluo
. "$MODDIR/common.sh"

mkdir -p /data/adb 2>/dev/null || true
cat <<'EOF' > /data/adb/a2dp-sink-yunluo
#!/system/bin/sh
if [ -f /data/adb/modules/a2dp_sink_yunluo/update ] && [ -f /data/adb/modules_update/a2dp_sink_yunluo/action.sh ]; then
    exec /system/bin/sh /data/adb/modules_update/a2dp_sink_yunluo/action.sh "$@"
elif [ -f /data/adb/modules/a2dp_sink_yunluo/action.sh ]; then
    exec /system/bin/sh /data/adb/modules/a2dp_sink_yunluo/action.sh "$@"
elif [ -f /data/adb/modules_update/a2dp_sink_yunluo/action.sh ]; then
    exec /system/bin/sh /data/adb/modules_update/a2dp_sink_yunluo/action.sh "$@"
fi
echo "a2dp_sink_yunluo module not found." >&2
exit 1
EOF
chmod 0755 /data/adb/a2dp-sink-yunluo 2>/dev/null || true

_i=0
while [ "$_i" -lt 30 ]; do
    [ "$($ANDROID_GETPROP sys.boot_completed 2>/dev/null)" = "1" ] && break
    sleep 2
    _i=$((_i + 1))
done

_i=0
while [ "$_i" -lt 10 ]; do
    "$ANDROID_CMD" overlay list --user 0 "$OVERLAY_TARGET" >/dev/null 2>&1 && break
    sleep 2
    _i=$((_i + 1))
done

_mode=$(current_mode)
case "$_mode" in
    source) set_source_props || true ;;
    concurrent) set_concurrent_props || true ;;
    *) set_sink_props || true ;;
esac

if [ "$_mode" = "sink" ] || [ "$_mode" = "concurrent" ]; then
    _r=0
    while [ "$_r" -lt 3 ]; do
        ensure_audio_focus_overlay && break
        sleep 2
        _r=$((_r + 1))
    done

    sleep 3
    if bt_state_is ON && ! _states_ok "$_mode"; then
        log "WARNING: BT boot state mismatch for $_mode; restarting Bluetooth"
        restart_bluetooth "$_mode" || true
    fi
fi

sync_helper_flags || true
start_helper_daemon || true
if [ "$_mode" != "source" ] && autopair_enabled && bt_state_is ON; then
    run_helper scanmode 23 >/dev/null 2>&1 || true
fi
