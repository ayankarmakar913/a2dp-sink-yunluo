#!/system/bin/sh
# Toggle/control A2DP Sink <-> Source mode (Action button, WebUI, or CLI).

case "$0" in
    */*) MODDIR=${0%/*} ;;
    *) MODDIR=. ;;
esac
MODDIR=$(cd "$MODDIR" 2>/dev/null && pwd) || MODDIR=/data/adb/modules/a2dp_sink_yunluo
. "$MODDIR/common.sh"

ACTION=${1:-toggle}

_diag_dir() {
    for _d in /storage/emulated/0/Download /sdcard/Download /data/media/0/Download /data/adb; do
        [ -d "$_d" ] && { echo "$_d"; return 0; }
    done
    echo /data/adb
}

_capture_diag() {
    _lines=${1:-150}
    _dir=$(_diag_dir)
    _ts=$(date '+%Y%m%d_%H%M%S')
    _out="$_dir/a2dp_sink_yunluo_diag_${_ts}.txt"
    {
        echo "=== A2DP Sink/Source Diagnostics (yunluo HyperOS 4) ==="
        echo "date: $(date)"
        echo "module: $(grep '^version=' "$MODDIR/module.prop" 2>/dev/null | cut -d= -f2) ($(grep '^versionCode=' "$MODDIR/module.prop" 2>/dev/null | cut -d= -f2))"
        echo "rom: $($ANDROID_GETPROP ro.build.display.id) / $($ANDROID_GETPROP ro.mi.os.version.name)"
        echo "sdk: $($ANDROID_GETPROP ro.build.version.sdk)"
        echo
        show_status
        echo
        echo "=== Overlay & Properties ==="
        overlay_list 2>&1 || true
        /system/bin/getprop | grep -iE 'bluetooth\.profile\.(a2dp|avrcp)|persist\.bluetooth\.a2dp' | sort
        echo
        echo "=== Guard Locks ==="
        cat /data/adb/a2dp_sink_yunluo.guard_locks 2>/dev/null || echo "(none)"
        echo
        echo "=== Native Patch Cache & Mounts ==="
        ls -la "$PATCHED_JNI" "$PATCHED_META" 2>&1 || true
        cat "$PATCHED_META" 2>/dev/null || true
        grep -n "libbluetooth_jni" /proc/1/mountinfo 2>/dev/null || echo "pid1: unmounted"
        for _zp in $(pidof zygote64 zygote 2>/dev/null); do
            echo "zygote($_zp):"
            grep "libbluetooth_jni" "/proc/$_zp/mountinfo" 2>/dev/null || echo "  unmounted"
        done
        _btp=$(pidof com.android.bluetooth 2>/dev/null | awk '{print $1}')
        [ -n "$_btp" ] && grep "libbluetooth_jni" "/proc/$_btp/maps" 2>/dev/null | head -n 4 || true
        echo
        echo "=== Bluetooth Processes ==="
        ps -A 2>/dev/null | grep -iE 'bluetooth|A2dpHelperMain' || true
        echo
        echo "=== Audio BT Section ==="
        _timeout_run 5 "$ANDROID_DUMPSYS" audio 2>/dev/null | grep -iE 'BT profile|A2DP|mAvrcp|MediaFocusControl' -A 2 | tail -n 30 || true
        echo
        echo "=== Module Log (tail -n 120) ==="
        tail -n 120 "$LOG_FILE" 2>/dev/null || echo "(no module log yet)"
        echo
        echo "=== Helper Daemon Log (tail -n 120) ==="
        tail -n 120 "$HELPER_LOG" 2>/dev/null || echo "(no helper log yet)"
        echo
        echo "=== Recent BT/Audio Logcat ==="
        if [ -n "$_btp" ]; then
            /system/bin/logcat -d -t 400 --pid="$_btp" 2>/dev/null | grep -iE 'a2dp|avrcp|BluetoothManagerService|AdapterService|AudioFocus|bt_btif|bta_av|btif_av|BtifAvrcp|AAudio' | tail -n "$_lines" || true
        else
            /system/bin/logcat -d -t 300 2>/dev/null | grep -iE 'a2dp|avrcp|BluetoothManagerService|AudioFocus' | tail -n "$_lines" || true
        fi
    } > "$_out" 2>&1
    chmod 0664 "$_out" 2>/dev/null || true

    echo "Saved diagnostics log to:"
    echo "$_out"
    echo
    show_status
}

case "$ACTION" in
    status|state)
        show_status
        ;;
    off|disable|source)
        rm -f "$CONCURRENT_MARKER" "$PREV_MODE_MARKER" "$AUTOPAIR_MARKER" 2>/dev/null || true
        : > "$MODE_MARKER"
        set_source_props || { echo "Could not set properties."; exit 1; }
        restart_bluetooth source || true
        echo
        show_status
        echo
        echo "Source mode restored (normal Bluetooth audio output)."
        ;;
    on|enable|sink)
        rm -f "$MODE_MARKER" "$CONCURRENT_MARKER" "$PREV_MODE_MARKER" "$AUTOPAIR_MARKER" 2>/dev/null || true
        set_sink_props || { echo "Could not set properties."; exit 1; }
        restart_bluetooth sink || true
        echo
        show_status
        echo
        echo "Sink mode on. Pair/connect from your source device and play audio."
        echo "No sound? Toggle BT off/on on both devices, or run: restart"
        ;;
    concurrent|both|dual)
        _cur=$(current_mode)
        if [ "$_cur" = "concurrent" ]; then
            _prev=$(cat "$PREV_MODE_MARKER" 2>/dev/null)
            case "$_prev" in
                source) _prev=source ;;
                *) _prev=sink ;;
            esac
            echo "Exiting CONCURRENT mode; restoring previous mode ($_prev)..."
            rm -f "$PREV_MODE_MARKER" 2>/dev/null || true
            exec /system/bin/sh "$MODDIR/action.sh" "$_prev"
        fi
        printf '%s\n' "$_cur" > "$PREV_MODE_MARKER"
        echo "EXPERIMENTAL: enabling CONCURRENT A2DP source+sink (previous mode: $_cur)."
        rm -f "$MODE_MARKER" "$AUTOPAIR_MARKER" 2>/dev/null || true
        : > "$CONCURRENT_MARKER"
        set_concurrent_props || { echo "Could not set properties."; exit 1; }
        restart_bluetooth concurrent || true
        echo
        show_status
        ;;
    searchable|autopair|discoverable|pair)
        set_autopair "${2:-toggle}" || exit 1
        echo
        show_status
        ;;
    restart|reload|reset)
        _cm=$(current_mode)
        echo "Restarting Bluetooth in ${_cm} mode..."
        restart_bluetooth "$_cm" || true
        echo
        show_status
        echo
        echo "Restarted. Reconnect devices as needed."
        ;;
    toggle|"")
        _cur=$(current_mode)
        if [ "$_cur" = "concurrent" ]; then
            exec /system/bin/sh "$MODDIR/action.sh" concurrent
        elif [ "$_cur" = "source" ]; then
            exec /system/bin/sh "$MODDIR/action.sh" on
        else
            exec /system/bin/sh "$MODDIR/action.sh" off
        fi
        ;;
    diag|debug|logs)
        _capture_diag "${2:-80}"
        ;;
    *)
        echo "Usage: ${0##*/} [toggle|on|off|concurrent|searchable [on|off|toggle]|autopair [on|off|toggle]|restart|status|diag [lines]]"
        exit 1
        ;;
esac
