#!/system/bin/sh
# Shared helpers for A2DP Sink/Source Switcher (Redmi Pad yunluo, HyperOS 4 / Android 17).
# Markers: MODE_MARKER exists -> SOURCE; CONCURRENT_MARKER exists -> CONCURRENT (experimental); else SINK.

SELF=$0
if command -v readlink >/dev/null 2>&1; then
    _resolved=$(readlink -f "$SELF" 2>/dev/null) && [ -n "$_resolved" ] && SELF=$_resolved
fi
MODDIR=${MODDIR:-$(dirname "$SELF")}
case "$MODDIR" in
    /*) ;;
    *) MODDIR=$(cd "$MODDIR" 2>/dev/null && pwd) || MODDIR=/data/adb/modules/a2dp_sink_yunluo ;;
esac

LOG_FILE=${LOG_FILE:-/data/adb/a2dp_sink_yunluo.log}
MODE_MARKER=/data/adb/a2dp_sink_yunluo.disabled
CONCURRENT_MARKER=/data/adb/a2dp_sink_yunluo.concurrent
WRAPPER_BIN=/data/adb/a2dp-sink-yunluo
PATCHED_JNI=/data/adb/a2dp_sink_libbluetooth_jni.so
PATCHED_META=/data/adb/a2dp_sink_libbluetooth_jni.meta
BT_JNI=/apex/com.android.bt/lib64/libbluetooth_jni.so
OVERLAY_PKG=com.android.shell:A2dpSinkFocus
OVERLAY_TARGET=com.android.bluetooth
OVERLAY_RES=com.android.bluetooth:bool/a2dp_sink_automatically_request_audio_focus

PATH=/data/adb/ksu/bin:/data/adb/ap/bin:/data/adb/magisk:/debug_ramdisk:/system/bin:$PATH

ANDROID_SVC=/system/bin/svc
ANDROID_AM=/system/bin/am
ANDROID_CMD=/system/bin/cmd
ANDROID_DUMPSYS=/system/bin/dumpsys
ANDROID_GETPROP=/system/bin/getprop

_trim_log() {
    [ -f "$LOG_FILE" ] || return 0
    _sz=$(wc -c < "$LOG_FILE" 2>/dev/null || echo 0)
    if [ "${_sz:-0}" -gt 262144 ] 2>/dev/null; then
        tail -n 200 "$LOG_FILE" > "${LOG_FILE}.tmp" 2>/dev/null && mv -f "${LOG_FILE}.tmp" "$LOG_FILE" 2>/dev/null || : > "$LOG_FILE"
    fi
}

log() {
    _trim_log
    echo "[$(date '+%Y-%m-%d %H:%M:%S')] $*" >> "$LOG_FILE" 2>/dev/null || true
}

# Never pass an adb_data_file FD across Binder to system_server (cmd/am fails SELinux with Failed transaction).
_run_and_log() {
    _ral_out=$("$@" 2>&1)
    _ral_rc=$?
    if [ -n "$_ral_out" ]; then
        _trim_log
        printf '%s\n' "$_ral_out" >> "$LOG_FILE" 2>/dev/null || true
    fi
    return $_ral_rc
}

resetprop_bin() {
    command -v resetprop >/dev/null 2>&1 && { command -v resetprop; return 0; }
    for p in /data/adb/ksu/bin/resetprop /data/adb/ap/bin/resetprop /data/adb/magisk/resetprop /debug_ramdisk/resetprop; do
        [ -x "$p" ] && { echo "$p"; return 0; }
    done
    return 1
}

set_prop() {
    "$_rp" "$1" "$2" 2>/dev/null || true
}

# --- Audio focus RRO overlay ---

overlay_list() {
    "$ANDROID_CMD" overlay list --user 0 "$OVERLAY_TARGET" 2>/dev/null
}

overlay_lookup() {
    "$ANDROID_CMD" overlay lookup --user 0 "$OVERLAY_TARGET" "$OVERLAY_RES" 2>/dev/null | tail -1
}

ensure_audio_focus_overlay() {
    [ -x "$ANDROID_CMD" ] || return 1
    [ "$(overlay_lookup)" = "true" ] && return 0

    if overlay_list | grep -q 'A2dpSinkFocus'; then
        _run_and_log "$ANDROID_CMD" overlay enable --user 0 "$OVERLAY_PKG" || true
        [ "$(overlay_lookup)" = "true" ] && return 0
    fi

    _run_and_log "$ANDROID_CMD" overlay fabricate \
        --target "$OVERLAY_TARGET" \
        --name A2dpSinkFocus \
        "$OVERLAY_RES" 0x12 0xffffffff || true
    _run_and_log "$ANDROID_CMD" overlay enable --user 0 "$OVERLAY_PKG" || true
    [ "$(overlay_lookup)" = "true" ]
}

disable_audio_focus_overlay() {
    [ -x "$ANDROID_CMD" ] || return 1
    overlay_list | grep -q 'A2dpSinkFocus' || return 0
    _run_and_log "$ANDROID_CMD" overlay disable --user 0 "$OVERLAY_PKG" || true
}

# --- Native bta_av_ssm.cc codec_config==null patch for HyperOS 4 / MTK A2DP Sink ---

_ns_has_patched_mount() {
    awk -v tgt="$BT_JNI" '$5 == tgt && $4 ~ /a2dp_sink_libbluetooth_jni\.so$/ {ok=1} END{exit !ok}' "/proc/$1/mountinfo" 2>/dev/null
}

_ns_has_any_jni_mount() {
    awk -v tgt="$BT_JNI" '$5 == tgt {ok=1} END{exit !ok}' "/proc/$1/mountinfo" 2>/dev/null
}

find_stock_bt_jni() {
    for _p in /apex/com.android.bt@*/lib64/libbluetooth_jni.so; do
        [ -f "$_p" ] && { echo "$_p"; return 0; }
    done
    [ -f "$BT_JNI" ] && ! _ns_has_patched_mount self && { echo "$BT_JNI"; return 0; }
    return 1
}

_native_needs_patch() {
    [ -f "$PATCHED_JNI" ] && return 0
    _stk=$(find_stock_bt_jni) || return 1
    grep -qFa "return as codec_config is null" "$_stk" 2>/dev/null
}

_find_codec_guard_patch() {
    # Locate the unique ARM64 pattern inside bta_av_ssm_execute:
    #   mov  wN, #0x121a        (BTA_AV_STR_OPEN_OK_EVT)
    #   cmp  ...
    #   b.ne <+target>          <-- patched to unconditional `b <+target>`
    #   cbnz x0, <+(target-4)>
    # Outputs: "<patch_offset_dec> <expected_orig_le_hex> <patch_le_hex>"
    _stk=$1

    # Fast exact signature path (~50ms on 15MB library)
    _pat8=$(printf '\x48\x43\x82\x52\x1f\x21\x35\x6b')
    _exact_hits=""
    _exact_cnt=0
    for _hit in $(grep -boFa "$_pat8" "$_stk" 2>/dev/null | cut -d: -f1); do
        _hx=$(dd if="$_stk" bs=1 skip="$_hit" count=16 status=none | xxd -p -c 32)
        if [ "$_hx" = "484382521f21356ba1020054800200b5" ]; then
            _exact_hits="$((_hit + 8)) a1020054 15000014"
            _exact_cnt=$((_exact_cnt + 1))
        fi
    done
    if [ "$_exact_cnt" -eq 1 ]; then
        echo "$_exact_hits"
        return 0
    fi

    # Fallback path: scan all `mov w0..w15, #0x121a` candidates (`?? 43 82 52`) and decode ARM64 `b.ne` + `cbnz x0`
    _pat3=$(printf '\x43\x82\x52')
    _fb_hits=""
    _fb_cnt=0
    for _pos in $(grep -boFa "$_pat3" "$_stk" 2>/dev/null | cut -d: -f1); do
        _off=$((_pos - 1))
        [ "$_off" -ge 0 ] || continue
        _hx=$(dd if="$_stk" bs=1 skip="$_off" count=20 status=none | xxd -p -c 40)
        _res=$(awk -v off="$_off" -v hx="$_hx" '
            function hex2dec(h,  i, c, v) {
                v = 0
                for (i = 1; i <= length(h); i++) {
                    c = index("0123456789abcdef", tolower(substr(h, i, 1))) - 1
                    if (c < 0) return -1
                    v = v * 16 + c
                }
                return v
            }
            function le32(s) {
                return hex2dec(substr(s,7,2) substr(s,5,2) substr(s,3,2) substr(s,1,2))
            }
            function dec2le32(v,  b0, b1, b2, b3) {
                b0 = v % 256; v = int(v / 256)
                b1 = v % 256; v = int(v / 256)
                b2 = v % 256; b3 = int(v / 256) % 256
                return sprintf("%02x%02x%02x%02x", b0, b1, b2, b3)
            }
            BEGIN {
                if (length(hx) < 32) exit 1
                w0 = le32(substr(hx, 1, 8))
                w1 = le32(substr(hx, 9, 8))
                w2 = le32(substr(hx, 17, 8))
                w3 = le32(substr(hx, 25, 8))
                # w0: movz wN, #0x121a (0x52824340..0x5282435f)
                if (w0 < 1384268608 || w0 > 1384268639) exit 1
                # w1: cmp (SUBS WZR, ..., `.. .. .. 6b`)
                if (substr(hx, 15, 2) != "6b") exit 1
                # w2: b.ne +imm (byte3=54, byte2=00, (w2 % 16)==1)
                if (substr(hx, 23, 2) != "54" || substr(hx, 21, 2) != "00" || (w2 % 16) != 1) exit 1
                # w3: cbnz x0, +imm (byte3=b5, byte2=00, (w3 % 32)==0)
                if (substr(hx, 31, 2) != "b5" || substr(hx, 29, 2) != "00" || (w3 % 32) != 0) exit 1
                imm2 = int((w2 % 16777216) / 32)
                imm3 = int((w3 % 16777216) / 32)
                if (imm2 != imm3 + 1 || imm2 <= 0) exit 1
                # unconditional `b +imm2`: 0x14000000 + imm2 = 335544320 + imm2
                print (off + 8), substr(hx, 17, 8), dec2le32(335544320 + imm2)
            }' 2>/dev/null)
        if [ -n "$_res" ]; then
            _fb_hits="$_res"
            _fb_cnt=$((_fb_cnt + 1))
        fi
    done
    [ "$_fb_cnt" -eq 1 ] && { echo "$_fb_hits"; return 0; }
    return 1
}

prepare_patched_bt_jni() {
    _stk=$(find_stock_bt_jni) || { log "ERROR: stock libbluetooth_jni.so not found"; return 1; }
    if ! grep -qFa "return as codec_config is null" "$_stk" 2>/dev/null; then
        return 2
    fi

    _orig_sha=$(sha256sum "$_stk" 2>/dev/null | awk '{print $1}')
    [ -n "$_orig_sha" ] || return 1

    if [ -f "$PATCHED_JNI" ] && [ -f "$PATCHED_META" ]; then
        _m_orig=""
        _m_patch=""
        . "$PATCHED_META" 2>/dev/null || true
        if [ "$_m_orig" = "$_orig_sha" ] && [ -n "$_m_patch" ]; then
            _cur_sha=$(sha256sum "$PATCHED_JNI" 2>/dev/null | awk '{print $1}')
            if [ "$_cur_sha" = "$_m_patch" ]; then
                chown 0:0 "$PATCHED_JNI" 2>/dev/null || true
                chmod 0644 "$PATCHED_JNI" 2>/dev/null || true
                [ -x /system/bin/chcon ] && /system/bin/chcon u:object_r:system_lib_file:s0 "$PATCHED_JNI" 2>/dev/null || true
                return 0
            fi
        fi
    fi

    _pinfo=$(_find_codec_guard_patch "$_stk") || { log "ERROR: unique bta_av_ssm_execute guard signature not found in $_stk"; return 1; }
    set -- $_pinfo
    _poff=$1
    _pexp=$2
    _pnew=$3

    _tmp="${PATCHED_JNI}.tmp"
    rm -f "$_tmp" 2>/dev/null || true
    cp -f "$_stk" "$_tmp" || { rm -f "$_tmp"; return 1; }

    _cur4=$(dd if="$_tmp" bs=1 skip="$_poff" count=4 status=none | xxd -p -c 8)
    if [ "$_cur4" != "$_pexp" ]; then
        log "ERROR: unexpected bytes '$_cur4' at $_poff (expected '$_pexp')"
        rm -f "$_tmp"
        return 1
    fi

    _b0=$(echo "$_pnew" | cut -c1-2)
    _b1=$(echo "$_pnew" | cut -c3-4)
    _b2=$(echo "$_pnew" | cut -c5-6)
    _b3=$(echo "$_pnew" | cut -c7-8)
    /system/bin/printf "\\x${_b0}\\x${_b1}\\x${_b2}\\x${_b3}" | dd of="$_tmp" bs=1 seek="$_poff" conv=notrunc status=none || { rm -f "$_tmp"; return 1; }

    _chk4=$(dd if="$_tmp" bs=1 skip="$_poff" count=4 status=none | xxd -p -c 8)
    if [ "$_chk4" != "$_pnew" ]; then
        log "ERROR: patch verification failed ($_chk4 != $_pnew)"
        rm -f "$_tmp"
        return 1
    fi

    chown 0:0 "$_tmp" 2>/dev/null || true
    chmod 0644 "$_tmp" 2>/dev/null || true
    [ -x /system/bin/chcon ] && /system/bin/chcon u:object_r:system_lib_file:s0 "$_tmp" 2>/dev/null || true
    mv -f "$_tmp" "$PATCHED_JNI" || { rm -f "$_tmp"; return 1; }
    [ -x /system/bin/chcon ] && /system/bin/chcon u:object_r:system_lib_file:s0 "$PATCHED_JNI" 2>/dev/null || true

    _patch_sha=$(sha256sum "$PATCHED_JNI" 2>/dev/null | awk '{print $1}')
    printf '_m_orig=%s\n_m_patch=%s\n' "$_orig_sha" "$_patch_sha" > "$PATCHED_META"
    log "Prepared patched libbluetooth_jni.so (off=$_poff orig=$_pexp new=$_pnew)"
    return 0
}

_mount_in_ns() {
    _ns_pid=$1
    [ -d "/proc/$_ns_pid" ] || return 0
    _ns_has_patched_mount "$_ns_pid" && return 0
    command -v nsenter >/dev/null 2>&1 || return 1
    if _ns_has_any_jni_mount "$_ns_pid"; then
        _run_and_log nsenter -t "$_ns_pid" -m -- umount -l "$BT_JNI" || true
    fi
    _run_and_log nsenter -t "$_ns_pid" -m -- mount -o bind "$PATCHED_JNI" "$BT_JNI"
}

_umount_in_ns() {
    _ns_pid=$1
    [ -d "/proc/$_ns_pid" ] || return 0
    _ns_has_any_jni_mount "$_ns_pid" || return 0
    command -v nsenter >/dev/null 2>&1 || return 0
    _run_and_log nsenter -t "$_ns_pid" -m -- umount "$BT_JNI" || \
        _run_and_log nsenter -t "$_ns_pid" -m -- umount -l "$BT_JNI" || true
}

ensure_native_bt_patch() {
    [ -f "$BT_JNI" ] || return 1
    prepare_patched_bt_jni
    _rc=$?
    [ "$_rc" -eq 2 ] && return 0
    [ "$_rc" -eq 0 ] || return 1

    if command -v nsenter >/dev/null 2>&1; then
        _mount_in_ns 1 || return 1
        for _zp in $(pidof zygote64 zygote 2>/dev/null); do
            _mount_in_ns "$_zp" || return 1
        done
    fi
    if ! _ns_has_patched_mount self; then
        mount -o bind "$PATCHED_JNI" "$BT_JNI" >/dev/null 2>&1 || true
    fi
    return 0
}

umount_native_bt_patch() {
    _umount_in_ns 1
    for _zp in $(pidof zygote64 zygote 2>/dev/null); do
        _umount_in_ns "$_zp"
    done
    if _ns_has_any_jni_mount self; then
        umount "$BT_JNI" >/dev/null 2>&1 || umount -l "$BT_JNI" >/dev/null 2>&1 || true
    fi
}

bt_uses_patched_jni() {
    _native_needs_patch || return 0
    [ -f "$PATCHED_JNI" ] || return 1
    _btpid=$(pidof com.android.bluetooth 2>/dev/null | awk '{print $1}')
    [ -n "$_btpid" ] || return 1
    _pi=$(stat -c '%i' "$PATCHED_JNI" 2>/dev/null)
    [ -n "$_pi" ] || return 1
    awk -v ino="$_pi" -v tgt="$BT_JNI" '$5 == ino && $6 == tgt {ok=1} END{exit !ok}' "/proc/$_btpid/maps" 2>/dev/null
}

# --- Role properties & BT service control ---

_apply_avrcp() {
    # Set BOTH runtime and persist AVRCP properties explicitly per role:
    # - SINK/CONCURRENT (target=false, controller=true): enables AvrcpControllerService (two-way Absolute Volume sync + metadata)
    # - SOURCE (target=true, controller=false): restores normal tablet-to-headphone AVRCP Target behavior
    set_prop bluetooth.profile.avrcp.target.enabled "$1"
    set_prop bluetooth.profile.avrcp.controller.enabled "$2"
    set_prop persist.bluetooth.avrcp.target.enabled "$1"
    set_prop persist.bluetooth.avrcp.controller.enabled "$2"
}

set_sink_props() {
    _rp=$(resetprop_bin) || { log "ERROR: resetprop not found"; return 1; }
    # MTK/HyperOS: set BOTH runtime and persist properties explicitly for both roles.
    set_prop bluetooth.profile.a2dp.source.enabled false
    set_prop bluetooth.profile.a2dp.sink.enabled true
    set_prop persist.bluetooth.a2dp.source.enabled false
    set_prop persist.bluetooth.a2dp.sink.enabled true
    _apply_avrcp false true
    [ "${1:-}" = "no_overlay" ] || ensure_audio_focus_overlay || true
    log "mode=sink src=$($ANDROID_GETPROP bluetooth.profile.a2dp.source.enabled) sink=$($ANDROID_GETPROP bluetooth.profile.a2dp.sink.enabled) avrcpc=$($ANDROID_GETPROP bluetooth.profile.avrcp.controller.enabled) avrcpt=$($ANDROID_GETPROP bluetooth.profile.avrcp.target.enabled)"
    [ "$($ANDROID_GETPROP bluetooth.profile.a2dp.sink.enabled)" = "true" ] && [ "$($ANDROID_GETPROP bluetooth.profile.a2dp.source.enabled)" = "false" ]
}

set_source_props() {
    _rp=$(resetprop_bin) || { log "ERROR: resetprop not found"; return 1; }
    set_prop bluetooth.profile.a2dp.source.enabled true
    set_prop bluetooth.profile.a2dp.sink.enabled false
    set_prop persist.bluetooth.a2dp.source.enabled true
    set_prop persist.bluetooth.a2dp.sink.enabled false
    _apply_avrcp true false
    [ "${1:-}" = "no_overlay" ] || disable_audio_focus_overlay || true
    log "mode=source src=$($ANDROID_GETPROP bluetooth.profile.a2dp.source.enabled) sink=$($ANDROID_GETPROP bluetooth.profile.a2dp.sink.enabled) avrcpc=$($ANDROID_GETPROP bluetooth.profile.avrcp.controller.enabled) avrcpt=$($ANDROID_GETPROP bluetooth.profile.avrcp.target.enabled)"
    [ "$($ANDROID_GETPROP bluetooth.profile.a2dp.source.enabled)" = "true" ] && [ "$($ANDROID_GETPROP bluetooth.profile.a2dp.sink.enabled)" = "false" ]
}

set_concurrent_props() {
    _rp=$(resetprop_bin) || { log "ERROR: resetprop not found"; return 1; }
    set_prop bluetooth.profile.a2dp.source.enabled true
    set_prop bluetooth.profile.a2dp.sink.enabled true
    set_prop persist.bluetooth.a2dp.source.enabled true
    set_prop persist.bluetooth.a2dp.sink.enabled true
    _apply_avrcp false true
    [ "${1:-}" = "no_overlay" ] || ensure_audio_focus_overlay || true
    log "mode=concurrent src=$($ANDROID_GETPROP bluetooth.profile.a2dp.source.enabled) sink=$($ANDROID_GETPROP bluetooth.profile.a2dp.sink.enabled) avrcpc=$($ANDROID_GETPROP bluetooth.profile.avrcp.controller.enabled)"
    [ "$($ANDROID_GETPROP bluetooth.profile.a2dp.sink.enabled)" = "true" ] && [ "$($ANDROID_GETPROP bluetooth.profile.a2dp.source.enabled)" = "true" ]
}

_apply_mode_props() {
    case "$1" in
        sink) set_sink_props "${2:-}" ;;
        source) set_source_props "${2:-}" ;;
        concurrent) set_concurrent_props "${2:-}" ;;
        *) return 1 ;;
    esac
}

bt_service_cmd() {
    _out=$("$ANDROID_CMD" bluetooth_manager "$1" 2>&1)
    echo "$_out" >> "$LOG_FILE" 2>/dev/null || true
    echo "$_out" | grep -qiE 'Success|enabled|disabled' && return 0
    _out=$("$ANDROID_SVC" bluetooth "$1" 2>&1)
    echo "$_out" >> "$LOG_FILE" 2>/dev/null || true
    echo "$_out" | grep -qi 'Success'
}

force_stop_bluetooth() {
    _run_and_log "$ANDROID_AM" force-stop com.android.bluetooth || true
    _run_and_log "$ANDROID_AM" force-stop com.xiaomi.bluetooth || true
    _run_and_log killall com.android.bluetooth com.xiaomi.bluetooth || true
}

bt_pid_running() {
    if command -v pidof >/dev/null 2>&1; then
        pidof com.android.bluetooth >/dev/null 2>&1
    else
        ps -A 2>/dev/null | grep -q '[c]om\.android\.bluetooth$'
    fi
}

bt_state_is() {
    "$ANDROID_DUMPSYS" bluetooth_manager 2>/dev/null | grep -qiE "^[[:space:]]*State:[[:space:]]*$1([[:space:]]|$)"
}

sink_state_is() {
    "$ANDROID_DUMPSYS" bluetooth_manager 2>/dev/null | grep -qi "A2DP Sink State: $1"
}

source_state_is() {
    "$ANDROID_DUMPSYS" bluetooth_manager 2>/dev/null | grep -qi "A2DP Source State: $1"
}

current_mode() {
    [ -f "$MODE_MARKER" ] && { echo source; return; }
    [ -f "$CONCURRENT_MARKER" ] && { echo concurrent; return; }
    [ "$($ANDROID_GETPROP bluetooth.profile.a2dp.sink.enabled)" = "true" ] && [ "$($ANDROID_GETPROP bluetooth.profile.a2dp.source.enabled)" = "true" ] && { echo concurrent; return; }
    [ "$($ANDROID_GETPROP bluetooth.profile.a2dp.sink.enabled)" = "true" ] && { echo sink; return; }
    echo source
}

_states_ok() {
    case "$1" in
        sink) sink_state_is Enabled && source_state_is Disabled ;;
        source) source_state_is Enabled && sink_state_is Disabled ;;
        concurrent) sink_state_is Enabled && source_state_is Enabled ;;
        *) return 1 ;;
    esac
}

restart_bluetooth() {
    _mode=${1:-sink}
    case "$_mode" in
        sink|source|concurrent) ;;
        enabled) _mode=sink ;;
        disabled) _mode=source ;;
        *) return 1 ;;
    esac
    _rp=$(resetprop_bin) || { log "ERROR: resetprop not found"; return 1; }

    _attempt=1
    while [ "$_attempt" -le 3 ]; do
        log "restarting BT for $_mode (attempt $_attempt)"
        _apply_mode_props "$_mode" no_overlay >/dev/null 2>&1 || true
        bt_service_cmd disable || true

        _i=0
        while [ "$_i" -lt 8 ]; do
            if ! bt_pid_running && ! bt_state_is ON; then
                break
            fi
            sleep 1
            _i=$((_i + 1))
        done

        force_stop_bluetooth || true
        sleep 1

        if [ "$_mode" = "source" ]; then
            umount_native_bt_patch || true
        else
            ensure_native_bt_patch || true
        fi

        _apply_mode_props "$_mode" >/dev/null 2>&1 || true
        bt_service_cmd enable || true

        _i=0
        while [ "$_i" -lt 25 ]; do
            _apply_mode_props "$_mode" no_overlay >/dev/null 2>&1 || true
            if bt_state_is ON && _states_ok "$_mode"; then
                sleep 1
                if _states_ok "$_mode"; then
                    log "BT states OK for $_mode"
                    return 0
                fi
            fi
            sleep 1
            _i=$((_i + 1))
        done

        log "WARNING: states not OK for $_mode after attempt $_attempt"
        _attempt=$((_attempt + 1))
    done

    log "final corrective restart for $_mode"
    _apply_mode_props "$_mode" >/dev/null 2>&1 || true
    bt_service_cmd disable || true
    sleep 4
    force_stop_bluetooth || true
    sleep 2
    if [ "$_mode" = "source" ]; then
        umount_native_bt_patch || true
    else
        ensure_native_bt_patch || true
    fi
    _apply_mode_props "$_mode" >/dev/null 2>&1 || true
    bt_service_cmd enable || true

    _i=0
    while [ "$_i" -lt 30 ]; do
        _apply_mode_props "$_mode" no_overlay >/dev/null 2>&1 || true
        _states_ok "$_mode" && { log "BT states OK for $_mode (final attempt)"; return 0; }
        sleep 2
        _i=$((_i + 2))
    done
    _states_ok "$_mode"
}

show_status() {
    _mode=$(current_mode)
    echo "=== A2DP mode status (yunluo HyperOS 4) ==="
    case "$_mode" in
        sink) echo "mode:                      SINK (tablet receives audio)" ;;
        source) echo "mode:                      SOURCE (normal Bluetooth output)" ;;
        concurrent) echo "mode:                      CONCURRENT (source+sink, EXPERIMENTAL)" ;;
    esac
    echo "source property:           $($ANDROID_GETPROP bluetooth.profile.a2dp.source.enabled)"
    echo "sink property:             $($ANDROID_GETPROP bluetooth.profile.a2dp.sink.enabled)"
    echo "avrcp tgt / ctrl:          $($ANDROID_GETPROP bluetooth.profile.avrcp.target.enabled) / $($ANDROID_GETPROP bluetooth.profile.avrcp.controller.enabled)"
    echo "audio focus overlay:       $(overlay_lookup)"

    if _native_needs_patch; then
        if bt_uses_patched_jni; then
            _np="active"
        elif _ns_has_patched_mount 1; then
            _np="mounted (BT restart needed)"
        else
            _np="inactive"
        fi
    else
        _np="not needed"
    fi
    echo "native sink patch:         $_np"

    _dump=$("$ANDROID_DUMPSYS" bluetooth_manager 2>/dev/null)
    _peer=$(printf '%s\n' "$_dump" | awk '/A2DP Sink State/{f=1} f&&/Active peer:/{print $3; exit}')
    case "$_peer" in ""|null|00:00:00:00:00:00) _peer=none ;; esac
    echo "sink active peer:          $_peer"
    echo
    printf '%s\n' "$_dump" | grep -E 'A2DP Source State|A2DP Sink State|SDP A2DP|A2dpSinkService|Active Device =|Desired Volume Strategy|mVolumeHandler' | head -n 14
}
