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
    _lines=${1:-350}
    _dir=$(_diag_dir)
    _ts=$(date '+%Y%m%d_%H%M%S')
    _out="$_dir/a2dp_sink_yunluo_diag_${_ts}.txt"
    {
        echo "=== A2DP Sink/Source Diagnostics (yunluo HyperOS 4) ==="
        echo "date: $(date)"
        echo "uptime: $(uptime 2>/dev/null || cat /proc/uptime 2>/dev/null)"
        echo "module: $(grep '^version=' "$MODDIR/module.prop" 2>/dev/null | cut -d= -f2) ($(grep '^versionCode=' "$MODDIR/module.prop" 2>/dev/null | cut -d= -f2))"
        echo "rom: $($ANDROID_GETPROP ro.build.display.id) / $($ANDROID_GETPROP ro.mi.os.version.name)"
        echo "sdk: $($ANDROID_GETPROP ro.build.version.sdk)"
        echo
        show_status
        echo
        echo "=== Module Files, Markers & Flags ==="
        ls -la "$MODDIR" /data/adb/a2dp_sink_yunluo* /data/local/tmp/a2dp_sink_yunluo* 2>&1 || true
        if [ -f "$MODDIR/A2dpSinkHelper.dex" ] && [ -f "$HELPER_DEX_TMP" ]; then
            if cmp -s "$MODDIR/A2dpSinkHelper.dex" "$HELPER_DEX_TMP"; then
                echo "dex_sync: match"
            else
                echo "dex_sync: MISMATCH"
            fi
        fi
        [ -f "$PREV_MODE_MARKER" ] && echo "prev_mode_marker: $(cat "$PREV_MODE_MARKER" 2>/dev/null)"
        echo
        echo "=== Overlay & Properties ==="
        overlay_list 2>&1 || true
        /system/bin/getprop | grep -iE 'bluetooth\.(profile|a2dp)\.|persist\.bluetooth\.|bluetooth\.device\.|log\.tag\.(A2dp|Avrcp|Headset)' | sort
        echo
        echo "=== Guard Locks & Connected Cache ==="
        echo "-- guard_locks --"
        cat /data/adb/a2dp_sink_yunluo.guard_locks 2>/dev/null || echo "(none)"
        echo "-- connected_file --"
        cat "$HELPER_CONNECTED_FILE" 2>/dev/null || echo "(none)"
        echo
        echo "=== Native Patch Cache & Mounts ==="
        ls -la "$PATCHED_JNI" "$PATCHED_META" "$PATCHED_SRC_JNI" "$PATCHED_SRC_META" 2>&1 || true
        cat "$PATCHED_META" 2>/dev/null || true
        [ -f "$PATCHED_SRC_META" ] && cat "$PATCHED_SRC_META" 2>/dev/null || true
        grep -n "libbluetooth_jni" /proc/1/mountinfo 2>/dev/null || echo "pid1: unmounted"
        for _zp in $(pidof zygote64 zygote 2>/dev/null); do
            echo "zygote($_zp):"
            grep "libbluetooth_jni" "/proc/$_zp/mountinfo" 2>/dev/null || echo "  unmounted"
        done
        _btp=$(pidof com.android.bluetooth 2>/dev/null | awk '{print $1}')
        [ -n "$_btp" ] && grep "libbluetooth_jni" "/proc/$_btp/maps" 2>/dev/null | head -n 4 || true
        echo
        echo "=== Bluetooth & Helper Processes ==="
        ps -A 2>/dev/null | grep -iE 'bluetooth|A2dpHelperMain|A2dpSinkHelper|A2dpSinkStateMachine' || true
        echo
        echo "=== Bluetooth Manager Profiles & Bonded State ==="
        _timeout_run 6 "$ANDROID_DUMPSYS" bluetooth_manager 2>/dev/null | awk '
            /^AdapterProperties|^Bonded devices|^Profile: (A2dpService|A2dpSinkService|HeadsetService|AvrcpControllerService|AvrcpTargetService)|^A2DP (Peers|Source|Sink) State|^BTA AV State/ {
                sec = $0; keep = 1; cnt = 0; print ""; print $0; next
            }
            /^Profile: |^[A-Z][A-Za-z0-9 ]+:/ {
                if (keep && $0 !~ /^(  |Source:|Sink:|State|Active|Max|SDP|Connected|Registered|Disabling|SCO|Default|mMax|mActive|mVolume|Desired|provider)/) keep = 0
            }
            keep && cnt < 80 { print; cnt++ }
        ' || true
        echo
        echo "=== Audio Focus & BT Routing (dumpsys audio) ==="
        _timeout_run 5 "$ANDROID_DUMPSYS" audio 2>/dev/null | awk '
            /Audio Focus stack entries/ { f=1; c=0 }
            f { print; if (++c > 60 || /No external focus policy/) f=0; next }
            /BT profile|A2DP|mAvrcp|MediaFocusControl/ { print; a=2; next }
            a > 0 { print; a-- }
        ' | tail -n 120 || true
        echo
        echo "=== Module Log (full) ==="
        cat "$LOG_FILE" 2>/dev/null || echo "(no module log yet)"
        echo
        echo "=== Helper Daemon Log (full) ==="
        cat "$HELPER_LOG" 2>/dev/null || echo "(no helper log yet)"
        echo
        echo "=== Recent Cross-Process BT/Audio/Helper Logcat (last $_lines matches) ==="
        /system/bin/logcat -d -b main,system -t 8000 2>/dev/null \
            | grep -iE 'a2dp|avrcp|BluetoothManagerService|AdapterService|AudioService|AudioFocus|AudioFlinger|MediaFocusControl|A2dpHelperMain|A2dpSinkHelper|helper-ex|bt_btif|bta_av|btif_av|BtifAvrcp|AAudio' \
            | tail -n "$_lines" || true
    } 2>&1 | cat > "$_out"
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
        _capture_diag "${2:-350}"
        ;;
    *)
        echo "Usage: ${0##*/} [toggle|on|off|concurrent|searchable [on|off|toggle]|autopair [on|off|toggle]|restart|status|diag [lines]]"
        exit 1
        ;;
esac
