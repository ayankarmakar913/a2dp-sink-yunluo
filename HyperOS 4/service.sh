#!/system/bin/sh
# Late-start service: install CLI wrapper, patch & mount libbluetooth_jni.so before BT uses it,
# wait for boot completion + overlay service, apply overlay/props, and self-check BT state.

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

_mode=$(current_mode)

# Apply native patch + bind-mount ASAP as soon as apexd exposes /apex/com.android.bt.
if [ "$_mode" = "sink" ] || [ "$_mode" = "concurrent" ]; then
    _i=0
    while [ "$_i" -lt 20 ]; do
        [ -f "$BT_JNI" ] && break
        sleep 1
        _i=$((_i + 1))
    done
    ensure_native_bt_patch || log "WARNING: initial ensure_native_bt_patch failed"
fi

# Wait for Android boot_completed (up to 60s) so system_server services are ready.
_i=0
while [ "$_i" -lt 30 ]; do
    [ "$($ANDROID_GETPROP sys.boot_completed 2>/dev/null)" = "1" ] && break
    sleep 2
    _i=$((_i + 1))
done

# Wait briefly for OverlayManagerService readiness (up to 20s).
_i=0
while [ "$_i" -lt 10 ]; do
    "$ANDROID_CMD" overlay list --user 0 "$OVERLAY_TARGET" >/dev/null 2>&1 && break
    sleep 2
    _i=$((_i + 1))
done

case "$_mode" in
    source) set_source_props ;;
    concurrent) set_concurrent_props ;;
    *) set_sink_props ;;
esac

if [ "$_mode" = "sink" ] || [ "$_mode" = "concurrent" ]; then
    ensure_native_bt_patch || true

    _r=0
    while [ "$_r" -lt 3 ]; do
        ensure_audio_focus_overlay && break
        sleep 2
        _r=$((_r + 1))
    done

    # Allow BluetoothAdapter to finish SYSTEM_BOOT initialization, then verify mode + native patch.
    sleep 3
    if bt_state_is ON; then
        if ! _states_ok "$_mode" || ! bt_uses_patched_jni; then
            log "WARNING: BT boot state/patch mismatch for $_mode; restarting Bluetooth"
            restart_bluetooth "$_mode" || true
        fi
    fi
fi

sync_helper_flags || true
start_helper_daemon || true
