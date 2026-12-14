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
HELPER_LOG=/data/local/tmp/a2dp_sink_yunluo.helper.log
MODE_MARKER=/data/adb/a2dp_sink_yunluo.disabled
CONCURRENT_MARKER=/data/adb/a2dp_sink_yunluo.concurrent
PREV_MODE_MARKER=/data/adb/a2dp_sink_yunluo.prev_mode
AUTOPAIR_MARKER=/data/adb/a2dp_sink_yunluo.autopair
WRAPPER_BIN=/data/adb/a2dp-sink-yunluo
HELPER_DEX_TMP=/data/local/tmp/a2dp_sink_yunluo.dex
HELPER_SINK_FLAG=/data/local/tmp/a2dp_sink_yunluo.sink
HELPER_CONCURRENT_FLAG=/data/local/tmp/a2dp_sink_yunluo.concurrent
HELPER_SOURCE_FLAG=/data/local/tmp/a2dp_sink_yunluo.source
HELPER_AUTOPAIR_FLAG=/data/local/tmp/a2dp_sink_yunluo.autopair
HELPER_PID=/data/local/tmp/a2dp_sink_yunluo.helper.pid
HELPER_CONNECTED_FILE=/data/local/tmp/a2dp_sink_yunluo.connected
PATCHED_JNI=/data/adb/a2dp_sink_libbluetooth_jni.so
PATCHED_META=/data/adb/a2dp_sink_libbluetooth_jni.meta
PATCHED_SRC_JNI=/data/adb/a2dp_source_libbluetooth_jni.so
PATCHED_SRC_META=/data/adb/a2dp_source_libbluetooth_jni.meta
# Keep experimental tablet Source Opus code in place but disabled until higher-bitrate encoder support is added.
ENABLE_SOURCE_OPUS=0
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

delete_prop() {
    "$_rp" --delete "$1" 2>/dev/null || true
}

# --- Audio focus RRO overlay ---

overlay_list() {
    "$ANDROID_CMD" overlay list --user 0 "$OVERLAY_TARGET" 2>/dev/null
}

_timeout_run() {
    _t="$1"; shift
    if [ -x /system/bin/timeout ]; then
        /system/bin/timeout "$_t" "$@"
    else
        "$@"
    fi
}

overlay_lookup() {
    _timeout_run 3 "$ANDROID_CMD" overlay lookup --user 0 "$OVERLAY_TARGET" "$OVERLAY_RES" 2>/dev/null | tail -1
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

# --- Native libbluetooth_jni.so patches for HyperOS 4 / MTK A2DP Sink & Source Opus ---

_target_patched_jni() {
    case "${1:-$(current_mode)}" in
        source) [ "${ENABLE_SOURCE_OPUS:-0}" = "1" ] && echo "$PATCHED_SRC_JNI" || echo "$PATCHED_JNI" ;;
        *) echo "$PATCHED_JNI" ;;
    esac
}

_ns_has_patched_mount() {
    _tp=$(_target_patched_jni "${2:-}")
    _tb=${_tp##*/}
    awk -v tgt="$BT_JNI" -v base="$_tb" '$5 == tgt && $4 ~ ("/" base "$") {ok=1} END{exit !ok}' "/proc/$1/mountinfo" 2>/dev/null
}

_ns_has_any_jni_mount() {
    awk -v tgt="$BT_JNI" '$5 == tgt {ok=1} END{exit !ok}' "/proc/$1/mountinfo" 2>/dev/null
}

find_stock_bt_jni() {
    for _p in /apex/com.android.bt@*/lib64/libbluetooth_jni.so; do
        [ -f "$_p" ] && { echo "$_p"; return 0; }
    done
    [ -f "$BT_JNI" ] && ! _ns_has_any_jni_mount self && { echo "$BT_JNI"; return 0; }
    return 1
}

_native_needs_patch() {
    _nm=${1:-$(current_mode)}
    if [ "$_nm" = "source" ]; then
        [ "${ENABLE_SOURCE_OPUS:-0}" = "1" ] || return 1
        [ -f "$PATCHED_SRC_JNI" ] && return 0
        _stk=$(find_stock_bt_jni) || return 1
        _find_source_opus_patch "$_stk" >/dev/null 2>&1
        return $?
    fi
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

_patch_u32_at() {
    # Args: <file> <dec_off> <expected_le_hex> <new_le_hex> <label>
    _pf=$1
    _poff=$2
    _pexp=$3
    _pnew=$4
    _plbl=$5

    _cur4=$(dd if="$_pf" bs=1 skip="$_poff" count=4 status=none | xxd -p -c 8)
    if [ "$_cur4" != "$_pexp" ]; then
        log "ERROR: $_plbl unexpected bytes '$_cur4' at $_poff (expected '$_pexp')"
        return 1
    fi

    _b0=$(echo "$_pnew" | cut -c1-2)
    _b1=$(echo "$_pnew" | cut -c3-4)
    _b2=$(echo "$_pnew" | cut -c5-6)
    _b3=$(echo "$_pnew" | cut -c7-8)
    /system/bin/printf "\\x${_b0}\\x${_b1}\\x${_b2}\\x${_b3}" | dd of="$_pf" bs=1 seek="$_poff" conv=notrunc status=none || return 1

    _chk4=$(dd if="$_pf" bs=1 skip="$_poff" count=4 status=none | xxd -p -c 8)
    if [ "$_chk4" != "$_pnew" ]; then
        log "ERROR: $_plbl patch verification failed ($_chk4 != $_pnew)"
        return 1
    fi
    return 0
}

_find_tbz_site() {
    # Locate a single `tbz w0, #0, +imm` site using a NUL/0x0a-free byte needle and optional 4-byte guard.
    # Prints "<poff_dec> <orig_le_hex> <new_le_hex>"
    _stk=$1
    _lbl=$2
    _needle_hex=$3
    _delta=$4
    _guard_off=${5:-0}
    _guard_hex=${6:-}

    _esc=$(printf '%s' "$_needle_hex" | sed 's/../\\x&/g')
    _pat=$(printf "$_esc")
    _hits=""
    _cnt=0
    for _hit in $(grep -boFa "$_pat" "$_stk" 2>/dev/null | cut -d: -f1); do
        _poff=$((_hit + _delta))
        [ "$_poff" -ge 0 ] || continue
        if [ -n "$_guard_hex" ]; then
            _goff=$((_poff + _guard_off))
            _glen=$((${#_guard_hex} / 2))
            _ghx=$(dd if="$_stk" bs=1 skip="$_goff" count="$_glen" status=none | xxd -p -c 32)
            [ "$_ghx" = "$_guard_hex" ] || continue
        fi
        _orig4=$(dd if="$_stk" bs=1 skip="$_poff" count=4 status=none | xxd -p -c 8)
        _new4=$(awk -v hx="$_orig4" '
            function hex2dec(h,  i, c, v) {
                v = 0
                for (i = 1; i <= length(h); i++) {
                    c = index("0123456789abcdef", tolower(substr(h, i, 1))) - 1
                    if (c < 0) return -1
                    v = v * 16 + c
                }
                return v
            }
            function dec2le32(v,  b0, b1, b2, b3) {
                b0 = v % 256; v = int(v / 256)
                b1 = v % 256; v = int(v / 256)
                b2 = v % 256; b3 = int(v / 256) % 256
                return sprintf("%02x%02x%02x%02x", b0, b1, b2, b3)
            }
            BEGIN {
                if (length(hx) != 8) exit 1
                w = hex2dec(substr(hx,7,2) substr(hx,5,2) substr(hx,3,2) substr(hx,1,2))
                # tbz w0, #0, +imm14: 0x36000000 .. 0x3607ffe0 with (w % 32) == 0
                if (w < 905969664 || w > 906493920 || (w % 32) != 0) exit 1
                imm = int((w - 905969664) / 32)
                if (imm <= 0 || imm >= 16384) exit 1
                print dec2le32(335544320 + imm)
            }' 2>/dev/null)
        if [ -n "$_new4" ]; then
            _hits="$_poff $_orig4 $_new4"
            _cnt=$((_cnt + 1))
        fi
    done
    [ "$_cnt" -eq 1 ] && { echo "$_hits"; return 0; }
    log "WARNING: $_lbl signature count=$_cnt (expected 1)"
    return 1
}

_apply_avrcp_concurrent_patches() {
    _stk=$1
    _tmp=$2
    _applied=0
    # 6 sites enabling AVRCP remote features (0x965b) / absolute volume when A2DP source+sink are both enabled:
    # btif_av_get_peer_sep / bta_av A2DP source check gates on tbz w0, #0, +imm.
    # Leave avrcp_s1 (0x5fe518) and avrcp_s5 (0x7810ec) at stock so:
    # - s1: second bta_av_api_enable preserves bta_av_cb (source SDP handle & reg_audio)
    # - s5: Concurrent handle_rc_ctrl_features_all reads peer_tg_features ([x19, #5274])
    for _spec in \
        "avrcp_s2:893269793f01086b:-4:12:41250054" \
        "avrcp_s3:185144f95855:-20:4:a0420091" \
        "avrcp_s4:195144f9f919:-20:4:e00315aa" \
        "avrcp_s6:281740f9f40301aaa8831ef8:32:4:880e4039"
    do
        _IFS_SAVE=$IFS
        IFS=:
        set -- $_spec
        IFS=$_IFS_SAVE
        _slbl=$1; _sneedle=$2; _sdelta=$3; _sg_off=$4; _sg_hex=$5
        _sinfo=$(_find_tbz_site "$_stk" "$_slbl" "$_sneedle" "$_sdelta" "$_sg_off" "$_sg_hex") || continue
        set -- $_sinfo
        if _patch_u32_at "$_tmp" "$1" "$2" "$3" "$_slbl"; then
            _applied=$((_applied + 1))
        fi
    done
    log "Applied $_applied/4 AVRCP Concurrent Mode patches"
    [ "$_applied" -gt 0 ]
}

_apply_concurrent_vol_patches() {
    # 1) avrcp_cat2 (bta_av_api_register @ 0x5feff8): skip 0x110a registering
    #    Cat-1 0x110c when avrcp.target=false so 0x110b registers 0x110c with Cat-2 (0x0002).
    # 2) avrcp_sdp_keep (bta_av_api_register @ 0x5ff420): nop `str xzr, [x20, #216]`
    #    so 0x110b registering second preserves sdp_a2dp_handle.
    _stk=$1
    _tmp=$2
    _vol_applied=0

    _pat_cat2=$(printf '\x08\xc1\x1d\x91\x89\xc2\x41\x79')
    _c_hits=""
    _c_cnt=0
    for _pos in $(grep -boFa "$_pat_cat2" "$_stk" 2>/dev/null | cut -d: -f1); do
        _off=$((_pos - 8))
        [ "$_off" -ge 0 ] || continue
        _hx=$(dd if="$_stk" bs=1 skip="$_off" count=4 status=none | xxd -p -c 8)
        if [ "$_hx" = "c0020037" ]; then
            _c_hits="$_off"
            _c_cnt=$((_c_cnt + 1))
        fi
    done
    if [ "$_c_cnt" -eq 1 ]; then
        if _patch_u32_at "$_tmp" "$_c_hits" "c0020037" "16000014" "avrcp_cat2"; then
            _vol_applied=$((_vol_applied + 1))
        else
            return 1
        fi
    fi

    _pat_sdp=$(printf '\x68\x21\x82\x52')
    _s_hits=""
    _s_cnt=0
    for _pos in $(grep -boFa "$_pat_sdp" "$_stk" 2>/dev/null | cut -d: -f1); do
        _hx=$(dd if="$_stk" bs=1 skip="$_pos" count=12 status=none | xxd -p -c 24)
        if [ "$_hx" = "682182529f6e00f9df02086b" ]; then
            _s_hits="$((_pos + 4))"
            _s_cnt=$((_s_cnt + 1))
        fi
    done
    if [ "$_s_cnt" -eq 1 ]; then
        if _patch_u32_at "$_tmp" "$_s_hits" "9f6e00f9" "1f2003d5" "avrcp_sdp_keep"; then
            _vol_applied=$((_vol_applied + 1))
        else
            return 1
        fi
    fi

    return 0
}

_apply_sink_active_kempty_patch() {
    # Guard set_active_peer_int (peer_sep == A2DP_SOURCE) against RawAddress::kEmpty (00:00:00:00:00:00)
    # calls from Java AvrcpControllerService/A2dpSinkService.setActiveDevice(null) when a rejected
    # peripheral closes AVRCP while an active source peer is streaming (prevents muting playback).
    # Real disconnects still clear active_peer_ natively via BtifAvSink::SetActivePeer(kEmpty).
    _stk=$1
    _tmp=$2

    _pat_kempty=$(printf '\x70\x15\xfa\x97\x35\xe0\x9f\x52')
    _hits=""
    _cnt=0
    for _pos in $(grep -boFa "$_pat_kempty" "$_stk" 2>/dev/null | cut -d: -f1); do
        _p_promise=$(dd if="$_stk" bs=1 skip=$((_pos - 20)) count=4 status=none | xxd -p -c 8)
        _p_cmp=$(dd if="$_stk" bs=1 skip=$((_pos + 12)) count=4 status=none | xxd -p -c 8)
        if [ "$_p_promise" = "e00314aa" ] && [ "$_p_cmp" = "1f050471" ]; then
            _hits="$_pos"
            _cnt=$((_cnt + 1))
        fi
    done
    [ "$_cnt" -eq 1 ] || {
        log "WARNING: sink_kempty signature count=$_cnt (expected 1)"
        return 1
    }

    _k_applied=0
    for _kspec in \
        "$((_hits + 16)):81040054:e1000054:kempty_b1" \
        "$((_hits + 40)):c1030054:21000054:kempty_b2" \
        "$((_hits + 44)):40cbff90:690240b9:kempty_ldr" \
        "$((_hits + 48)):00583c91:6a0a4079:kempty_ldrh" \
        "$((_hits + 52)):6315fa97:29010a2a:kempty_orr" \
        "$((_hits + 56)):0800150a:a9fdff34:kempty_cbz" \
        "$((_hits + 60)):1f050471:21030054:kempty_bne" \
        "$((_hits + 64)):a1060054:07000014:kempty_skip"
    do
        _IFS_SAVE=$IFS
        IFS=:
        set -- $_kspec
        IFS=$_IFS_SAVE
        _patch_u32_at "$_tmp" "$1" "$2" "$3" "$4" || return 1
        _k_applied=$((_k_applied + 1))
    done
    log "Applied $_k_applied/8 set_active_peer_int kEmpty guard instructions"
    return 0
}

_find_source_opus_patch() {
    # Locate the Opus offload/board check (`bl ...` right after `cmp w22, #6`) in yunluo libbluetooth_jni.so.
    # Prints "<poff_dec> <orig_le_hex>"
    _stk=$1
    _pat_opus=$(printf '\x2a\x1d\x40\xb9\x5f\x01\x16\x6b')
    _o_hits=""
    _o_cnt=0
    for _hit in $(grep -boFa "$_pat_opus" "$_stk" 2>/dev/null | cut -d: -f1); do
        _pre=$(dd if="$_stk" bs=1 skip=$((_hit + 52)) count=8 status=none | xxd -p -c 16)
        case "$_pre" in
            df1a007161??0054) ;;
            *) continue ;;
        esac
        _poff=$((_hit + 60))
        _bl=$(dd if="$_stk" bs=1 skip="$_poff" count=4 status=none | xxd -p -c 8)
        case "$_bl" in
            ??????94|??????95|??????96|??????97) ;;
            *) continue ;;
        esac
        _post=$(dd if="$_stk" bs=1 skip=$((_hit + 64)) count=8 status=none | xxd -p -c 16)
        [ "$_post" = "e85340b90800080a" ] || continue
        _o_hits="$_poff $_bl"
        _o_cnt=$((_o_cnt + 1))
    done
    [ "$_o_cnt" -eq 1 ] && { echo "$_o_hits"; return 0; }
    log "WARNING: source_opus signature count=$_o_cnt (expected 1)"
    return 1
}

_apply_source_opus_patch() {
    _stk=$1
    _tmp=$2
    _oinfo=$(_find_source_opus_patch "$_stk") || return 1
    set -- $_oinfo
    _patch_u32_at "$_tmp" "$1" "$2" "20008052" "source_opus"
}

prepare_patched_bt_jni() {
    _pmode=${1:-$(current_mode)}
    _stk=$(find_stock_bt_jni) || { log "ERROR: stock libbluetooth_jni.so not found"; return 1; }
    _orig_sha=$(sha256sum "$_stk" 2>/dev/null | awk '{print $1}')
    [ -n "$_orig_sha" ] || return 1

    if [ "$_pmode" = "source" ]; then
        [ "${ENABLE_SOURCE_OPUS:-0}" = "1" ] || return 2
        if [ -f "$PATCHED_SRC_JNI" ] && [ -f "$PATCHED_SRC_META" ]; then
            _s_ver=""; _s_orig=""; _s_patch=""
            . "$PATCHED_SRC_META" 2>/dev/null || true
            if [ "$_s_ver" = "1" ] && [ "$_s_orig" = "$_orig_sha" ] && [ -n "$_s_patch" ]; then
                _cur_sha=$(sha256sum "$PATCHED_SRC_JNI" 2>/dev/null | awk '{print $1}')
                if [ "$_cur_sha" = "$_s_patch" ]; then
                    chown 0:0 "$PATCHED_SRC_JNI" 2>/dev/null || true
                    chmod 0644 "$PATCHED_SRC_JNI" 2>/dev/null || true
                    [ -x /system/bin/chcon ] && /system/bin/chcon u:object_r:system_lib_file:s0 "$PATCHED_SRC_JNI" 2>/dev/null || true
                    return 0
                fi
            fi
        fi

        _oinfo=$(_find_source_opus_patch "$_stk") || return 2
        set -- $_oinfo
        _tmp="${PATCHED_SRC_JNI}.tmp"
        rm -f "$_tmp" 2>/dev/null || true
        cp -f "$_stk" "$_tmp" || { rm -f "$_tmp"; return 1; }
        if ! _patch_u32_at "$_tmp" "$1" "$2" "20008052" "source_opus"; then
            rm -f "$_tmp"
            return 1
        fi
        chown 0:0 "$_tmp" 2>/dev/null || true
        chmod 0644 "$_tmp" 2>/dev/null || true
        [ -x /system/bin/chcon ] && /system/bin/chcon u:object_r:system_lib_file:s0 "$_tmp" 2>/dev/null || true
        mv -f "$_tmp" "$PATCHED_SRC_JNI" || { rm -f "$_tmp"; return 1; }
        [ -x /system/bin/chcon ] && /system/bin/chcon u:object_r:system_lib_file:s0 "$PATCHED_SRC_JNI" 2>/dev/null || true
        _patch_sha=$(sha256sum "$PATCHED_SRC_JNI" 2>/dev/null | awk '{print $1}')
        printf '_s_ver=1\n_s_orig=%s\n_s_patch=%s\n_s_off=%s\n_s_orig4=%s\n' "$_orig_sha" "$_patch_sha" "$1" "$2" > "$PATCHED_SRC_META"
        log "Prepared source-opus libbluetooth_jni.so s1 (opus_off=$1 orig=$2)"
        return 0
    fi

    if ! grep -qFa "return as codec_config is null" "$_stk" 2>/dev/null; then
        return 2
    fi

    _want_opus=0
    [ "${ENABLE_SOURCE_OPUS:-0}" = "1" ] && _want_opus=1

    if [ -f "$PATCHED_JNI" ] && [ -f "$PATCHED_META" ]; then
        _m_ver=""
        _m_orig=""
        _m_patch=""
        _m_opus=""
        . "$PATCHED_META" 2>/dev/null || true
        if [ "$_m_ver" = "5" ] && [ "$_m_orig" = "$_orig_sha" ] && [ -n "$_m_patch" ] && [ "${_m_opus:-0}" = "$_want_opus" ]; then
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
    _c_off=$1
    _c_exp=$2
    _c_new=$3

    _tmp="${PATCHED_JNI}.tmp"
    rm -f "$_tmp" 2>/dev/null || true
    cp -f "$_stk" "$_tmp" || { rm -f "$_tmp"; return 1; }

    if ! _patch_u32_at "$_tmp" "$_c_off" "$_c_exp" "$_c_new" "codec_guard"; then
        rm -f "$_tmp"
        return 1
    fi

    _avrcp_n=0
    if _apply_avrcp_concurrent_patches "$_stk" "$_tmp"; then
        _avrcp_n=$_applied
    fi
    _vol_n=0
    if _apply_concurrent_vol_patches "$_stk" "$_tmp"; then
        _vol_n=$_vol_applied
    fi
    _kempty_ok=0
    if _apply_sink_active_kempty_patch "$_stk" "$_tmp"; then
        _kempty_ok=1
    fi
    _opus_ok=0
    if [ "$_want_opus" = "1" ] && _apply_source_opus_patch "$_stk" "$_tmp"; then
        _opus_ok=1
    fi

    chown 0:0 "$_tmp" 2>/dev/null || true
    chmod 0644 "$_tmp" 2>/dev/null || true
    [ -x /system/bin/chcon ] && /system/bin/chcon u:object_r:system_lib_file:s0 "$_tmp" 2>/dev/null || true
    mv -f "$_tmp" "$PATCHED_JNI" || { rm -f "$_tmp"; return 1; }
    [ -x /system/bin/chcon ] && /system/bin/chcon u:object_r:system_lib_file:s0 "$PATCHED_JNI" 2>/dev/null || true

    _patch_sha=$(sha256sum "$PATCHED_JNI" 2>/dev/null | awk '{print $1}')
    printf '_m_ver=5\n_m_orig=%s\n_m_patch=%s\n_m_avrcp=%s\n_m_vol=%s\n_m_kempty=%s\n_m_opus=%s\n' "$_orig_sha" "$_patch_sha" "$_avrcp_n" "$_vol_n" "$_kempty_ok" "$_opus_ok" > "$PATCHED_META"
    log "Prepared patched libbluetooth_jni.so v5 (codec_off=$_c_off orig=$_c_exp new=$_c_new avrcp=$_avrcp_n/4 vol=$_vol_n/2 kempty=$_kempty_ok/1 opus=$_opus_ok/1)"
    return 0
}

_mount_in_ns() {
    _ns_pid=$1
    _tjni=$2
    _mmode=$3
    [ -d "/proc/$_ns_pid" ] || return 0
    _ns_has_patched_mount "$_ns_pid" "$_mmode" && return 0
    command -v nsenter >/dev/null 2>&1 || return 1
    if _ns_has_any_jni_mount "$_ns_pid"; then
        _run_and_log nsenter -t "$_ns_pid" -m -- umount -l "$BT_JNI" || true
    fi
    _run_and_log nsenter -t "$_ns_pid" -m -- mount -o bind "$_tjni" "$BT_JNI"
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
    _emode=${1:-$(current_mode)}
    if [ "$_emode" = "source" ] && [ "${ENABLE_SOURCE_OPUS:-0}" != "1" ]; then
        umount_native_bt_patch || true
        return 0
    fi
    [ -f "$BT_JNI" ] || return 1
    prepare_patched_bt_jni "$_emode"
    _rc=$?
    [ "$_rc" -eq 2 ] && return 0
    [ "$_rc" -eq 0 ] || return 1
    _tjni=$(_target_patched_jni "$_emode")

    if command -v nsenter >/dev/null 2>&1; then
        _mount_in_ns 1 "$_tjni" "$_emode" || return 1
        for _zp in $(pidof zygote64 zygote 2>/dev/null); do
            _mount_in_ns "$_zp" "$_tjni" "$_emode" || return 1
        done
    fi
    if ! _ns_has_patched_mount self "$_emode"; then
        if _ns_has_any_jni_mount self; then
            umount "$BT_JNI" >/dev/null 2>&1 || umount -l "$BT_JNI" >/dev/null 2>&1 || true
        fi
        mount -o bind "$_tjni" "$BT_JNI" >/dev/null 2>&1 || true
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
    _bmode=${1:-$(current_mode)}
    _native_needs_patch "$_bmode" || return 0
    _tjni=$(_target_patched_jni "$_bmode")
    [ -f "$_tjni" ] || return 1
    _btpid=$(pidof com.android.bluetooth 2>/dev/null | awk '{print $1}')
    [ -n "$_btpid" ] || return 1
    _pi=$(stat -c '%i' "$_tjni" 2>/dev/null)
    [ -n "$_pi" ] || return 1
    awk -v ino="$_pi" -v tgt="$BT_JNI" '$5 == ino && $6 == tgt {ok=1} END{exit !ok}' "/proc/$_btpid/maps" 2>/dev/null
}

# --- Role properties & BT service control ---

_apply_opus_props() {
    if [ "${ENABLE_SOURCE_OPUS:-0}" = "1" ]; then
        set_prop persist.bluetooth.opus.enabled true
        set_prop bluetooth.a2dp.source.aac_priority.config 1201
        if [ "${1:-}" = "concurrent" ]; then
            set_prop persist.bluetooth.disable.mihc true
        else
            set_prop persist.bluetooth.disable.mihc false
        fi
        return 0
    fi

    # Enable A2DP Sink Opus decoding in SINK/CONCURRENT modes while keeping Source Opus disabled cleanly.
    delete_prop bluetooth.a2dp.source.aac_priority.config
    case "${1:-}" in
        source)
            set_prop persist.bluetooth.opus.enabled false
            set_prop persist.bluetooth.disable.mihc false
            ;;
        concurrent)
            set_prop persist.bluetooth.opus.enabled true
            set_prop persist.bluetooth.disable.mihc true
            ;;
        *)
            set_prop persist.bluetooth.opus.enabled true
            set_prop persist.bluetooth.disable.mihc false
            ;;
    esac
}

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
    _apply_opus_props sink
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
    _apply_opus_props source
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
    _apply_opus_props concurrent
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
    _ts=$(date '+%Y-%m-%d %H:%M:%S')
    _out=$("$ANDROID_CMD" bluetooth_manager "$1" 2>&1)
    [ -n "$_out" ] && printf '%s\n' "$_out" | awk -v ts="$_ts" '{print "[" ts "] " $0}' >> "$LOG_FILE" 2>/dev/null || true
    echo "$_out" | grep -qiE 'Success|enabled|disabled' && return 0
    _out=$("$ANDROID_SVC" bluetooth "$1" 2>&1)
    [ -n "$_out" ] && printf '%s\n' "$_out" | awk -v ts="$_ts" '{print "[" ts "] " $0}' >> "$LOG_FILE" 2>/dev/null || true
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
    echo sink
}

# --- SINK helper daemon (chimes, Auto-Pair, dual-device focus) running as uid=2000 ---

_helper_dex_src() {
    for _d in "${MODDIR:-}/A2dpSinkHelper.dex" "/data/adb/modules/a2dp_sink_yunluo/A2dpSinkHelper.dex"; do
        [ -f "$_d" ] && { echo "$_d"; return 0; }
    done
    return 1
}

_ensure_helper_dex() {
    _src=$(_helper_dex_src) || { log "ERROR: A2dpSinkHelper.dex not found"; return 1; }
    if [ ! -f "$HELPER_DEX_TMP" ] || ! cmp -s "$_src" "$HELPER_DEX_TMP" 2>/dev/null; then
        cp -f "$_src" "$HELPER_DEX_TMP" || return 1
    fi
    chown 2000:2000 "$HELPER_DEX_TMP" 2>/dev/null || true
    chmod 0644 "$HELPER_DEX_TMP" 2>/dev/null || true
    [ -x /system/bin/chcon ] && /system/bin/chcon u:object_r:shell_data_file:s0 "$HELPER_DEX_TMP" 2>/dev/null || true
    return 0
}

autopair_enabled() {
    [ -f "$AUTOPAIR_MARKER" ]
}

_write_tmp_flag() {
    : > "$1" 2>/dev/null || return 1
    chown 2000:2000 "$1" 2>/dev/null || true
    chmod 0644 "$1" 2>/dev/null || true
    [ -x /system/bin/chcon ] && /system/bin/chcon u:object_r:shell_data_file:s0 "$1" 2>/dev/null || true
}

sync_helper_flags() {
    _cm=$(current_mode)
    rm -f "$HELPER_SINK_FLAG" "$HELPER_CONCURRENT_FLAG" "$HELPER_SOURCE_FLAG" "$HELPER_AUTOPAIR_FLAG" 2>/dev/null || true
    case "$_cm" in
        sink)
            _write_tmp_flag "$HELPER_SINK_FLAG" || true
            if autopair_enabled; then
                _write_tmp_flag "$HELPER_AUTOPAIR_FLAG" || true
            fi
            ;;
        concurrent)
            _write_tmp_flag "$HELPER_CONCURRENT_FLAG" || true
            if autopair_enabled; then
                _write_tmp_flag "$HELPER_AUTOPAIR_FLAG" || true
            fi
            ;;
        source)
            _write_tmp_flag "$HELPER_SOURCE_FLAG" || true
            ;;
    esac
}

run_helper() {
    _ensure_helper_dex || return 1
    CLASSPATH="$HELPER_DEX_TMP" /system/bin/app_process /system/bin A2dpHelperMain "$@"
}

_find_helper_pids() {
    ps -A -o PID,ARGS 2>/dev/null | awk '$2 ~ /(^|\/)app_process$/ && ($4 == "A2dpHelperMain" || $4 == "A2dpSinkHelper") && $5 == "daemon" {print $1}'
}

helper_running() {
    if [ -f "$HELPER_PID" ]; then
        _hp=$(cat "$HELPER_PID" 2>/dev/null)
        if [ -n "$_hp" ] && { tr '\0' ' ' < "/proc/$_hp/cmdline"; } 2>/dev/null | grep -Eq '^(.*\/)?app_process .* (A2dpHelperMain|A2dpSinkHelper) daemon '; then
            return 0
        fi
    fi
    [ -n "$(_find_helper_pids)" ]
}

_kill_helper_tree() {
    _hp_list=$(cat "$HELPER_PID" 2>/dev/null)
    _pids=$(ps -A -o PID,PPID,ARGS 2>/dev/null | awk -v roots="$_hp_list" '
        BEGIN {
            n = split(roots, r)
            for (i = 1; i <= n; i++) if (r[i] ~ /^[0-9]+$/) want[r[i]] = 1
        }
        NR > 1 {
            pid = $1; ppid = $2
            if (($3 ~ /(^|\/)app_process$/ && ($5 == "A2dpHelperMain" || $5 == "A2dpSinkHelper") && $6 == "daemon") ||
                ($3 ~ /(^|\/)logcat$/ && (index($0, "A2dpSinkStateMachine") || index($0, "A2dpSinkStreamHandler") || index($0, "HeadsetStateMachine")) && index($0, "-T"))) {
                want[pid] = 1
            }
            parent[pid] = ppid
            pids[++cnt] = pid
        }
        END {
            changed = 1
            while (changed) {
                changed = 0
                for (i = 1; i <= cnt; i++) {
                    p = pids[i]
                    if (!want[p] && want[parent[p]]) {
                        want[p] = 1
                        changed = 1
                    }
                }
            }
            for (i = 1; i <= cnt; i++) {
                if (want[pids[i]]) print pids[i]
            }
        }')
    [ -n "$_pids" ] && kill $_pids 2>/dev/null || true
    rm -f "$HELPER_PID" 2>/dev/null || true
}

start_helper_daemon() {
    _force_restart=0
    [ "${1:-}" = "force" ] && _force_restart=1
    _src=$(_helper_dex_src) 2>/dev/null || true
    if [ -n "$_src" ] && [ -f "$HELPER_DEX_TMP" ] && ! cmp -s "$_src" "$HELPER_DEX_TMP" 2>/dev/null; then
        _force_restart=1
    fi
    sync_helper_flags
    _ensure_helper_dex || return 1
    if [ "$_force_restart" -eq 0 ] && helper_running; then
        return 0
    fi

    if _rp=$(resetprop_bin 2>/dev/null); then
        set_prop log.tag.A2dpSinkStateMachine D
        set_prop log.tag.A2dpSinkStreamHandler D
        set_prop log.tag.AvrcpControllerStateMachine D
        set_prop log.tag.A2dpStateMachine D
        set_prop log.tag.HeadsetStateMachine D
        set_prop log.tag.A2dpService D
        set_prop log.tag.HeadsetService D
        set_prop log.tag.A2dpSinkService D
    fi

    _kill_helper_tree
    if [ -f "$HELPER_LOG" ]; then
        _hsz=$(wc -c < "$HELPER_LOG" 2>/dev/null || echo 0)
        if [ "${_hsz:-0}" -gt 131072 ] 2>/dev/null; then
            tail -n 100 "$HELPER_LOG" > "${HELPER_LOG}.tmp" 2>/dev/null && mv -f "${HELPER_LOG}.tmp" "$HELPER_LOG" || : > "$HELPER_LOG"
        fi
    fi
    : >> "$HELPER_LOG" 2>/dev/null || true
    chown 0:0 "$HELPER_LOG" 2>/dev/null || true
    chmod 0644 "$HELPER_LOG" 2>/dev/null || true
    [ -x /system/bin/chcon ] && /system/bin/chcon u:object_r:shell_data_file:s0 "$HELPER_LOG" 2>/dev/null || true

    (
        for _fd in 3 4 5 6 7 8 9; do
            eval "exec ${_fd}>&-" 2>/dev/null || true
        done
        # Also close any inherited pipe FDs > 9 (e.g. root manager WebUI stdout/stderr pipes)
        # without touching mksh's private FDs like /dev/tty.
        for _fd_path in /proc/self/fd/*; do
            _fd=${_fd_path##*/}
            case "$_fd" in
                ''|*[!0-9]*) ;;
                *)
                    if [ "$_fd" -gt 9 ] && _tgt=$(readlink "$_fd_path" 2>/dev/null); then
                        case "$_tgt" in
                            pipe:*) eval "exec ${_fd}>&-" 2>/dev/null || true ;;
                        esac
                    fi
                    ;;
            esac
        done
        # In mksh subshells $$ stays the parent PID; exec a fresh sh so $$ is the child PID,
        # moving the daemon (and its child logcat) out of Termux/WebUI app cgroups.
        exec /system/bin/sh -c '
            for _cg in \
                /sys/fs/cgroup/cgroup.procs \
                /dev/memcg/cgroup.procs \
                /dev/cpuset/cgroup.procs \
                /dev/cpuctl/cgroup.procs \
                /dev/blkio/cgroup.procs \
                /dev/stune/cgroup.procs \
                /sys/fs/cgroup/memory/cgroup.procs \
                /sys/fs/cgroup/freezer/cgroup.procs; do
                [ -w "$_cg" ] && echo "$$" > "$_cg" 2>/dev/null || true
            done
            CLASSPATH="$1" exec /system/bin/app_process /system/bin A2dpHelperMain daemon "$2" "$3" "$4" "$5"
        ' a2dp_helper_launch "$HELPER_DEX_TMP" "$HELPER_SINK_FLAG" "$HELPER_AUTOPAIR_FLAG" "$HELPER_CONCURRENT_FLAG" "$HELPER_SOURCE_FLAG"
    ) </dev/null >> "$HELPER_LOG" 2>&1 &
    _i=0
    while [ "$_i" -lt 30 ]; do
        _hp=$(_find_helper_pids | head -n 1)
        if [ -n "$_hp" ]; then
            printf '%s\n' "$_hp" > "$HELPER_PID"
            log "Started A2dpHelperMain daemon (pid=$_hp)"
            return 0
        fi
        sleep 0.1 2>/dev/null || sleep 1
        _i=$((_i + 1))
    done
    log "WARNING: A2dpHelperMain daemon PID not confirmed after launch"
    return 1
}

stop_helper_daemon() {
    rm -f "$HELPER_SINK_FLAG" "$HELPER_CONCURRENT_FLAG" "$HELPER_SOURCE_FLAG" "$HELPER_AUTOPAIR_FLAG" "$HELPER_CONNECTED_FILE" 2>/dev/null || true
    _kill_helper_tree
    if bt_state_is ON; then
        _sm=$(run_helper scanmode get 2>/dev/null | tail -n 1)
        if [ "$_sm" = "23" ]; then
            run_helper scanmode 21 >/dev/null 2>&1 || true
            log "Restored BT scan mode 21 (connectable)"
        fi
    fi
}

set_autopair() {
    _act=${1:-toggle}
    _cm=$(current_mode)
    if [ "$_cm" = "source" ]; then
        echo "Always Searchable is only available in SINK or CONCURRENT mode."
        return 1
    fi
    if [ "$_act" = "toggle" ]; then
        if autopair_enabled; then
            _act=off
        else
            _act=on
        fi
    fi
    case "$_act" in
        on|enable|1|true)
            mkdir -p /data/adb 2>/dev/null || true
            : > "$AUTOPAIR_MARKER"
            sync_helper_flags
            start_helper_daemon || true
            if bt_state_is ON; then
                run_helper scanmode 23 >/dev/null 2>&1 || true
            fi
            log "Always Searchable enabled (discoverable) in $_cm mode"
            echo "Always Searchable: ON (discoverable)."
            ;;
        off|disable|0|false)
            rm -f "$AUTOPAIR_MARKER" 2>/dev/null || true
            sync_helper_flags
            if bt_state_is ON; then
                run_helper scanmode 21 >/dev/null 2>&1 || true
            fi
            log "Always Searchable disabled (scan mode connectable) in $_cm mode"
            echo "Always Searchable: OFF."
            ;;
        *)
            echo "Usage: searchable|autopair [on|off|toggle]"
            return 1
            ;;
    esac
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

    stop_helper_daemon || true
    if bt_state_is ON; then
        run_helper focus-reset >/dev/null 2>&1 || true
    fi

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

        ensure_native_bt_patch "$_mode" || true

        _apply_mode_props "$_mode" >/dev/null 2>&1 || true
        bt_service_cmd enable || true

        _i=0
        while [ "$_i" -lt 25 ]; do
            _apply_mode_props "$_mode" no_overlay >/dev/null 2>&1 || true
            if bt_state_is ON && _states_ok "$_mode"; then
                sleep 1
                if _states_ok "$_mode"; then
                    log "BT states OK for $_mode"
                    start_helper_daemon || true
                    run_helper enforce-policy "$_mode" >/dev/null 2>&1 || true
                    if [ "$_mode" = "sink" ] || [ "$_mode" = "concurrent" ]; then
                        if autopair_enabled; then
                            run_helper scanmode 23 >/dev/null 2>&1 || true
                        else
                            run_helper scanmode 21 >/dev/null 2>&1 || true
                        fi
                    elif [ "$_mode" = "source" ]; then
                        run_helper scanmode 21 >/dev/null 2>&1 || true
                    fi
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
    ensure_native_bt_patch "$_mode" || true
    _apply_mode_props "$_mode" >/dev/null 2>&1 || true
    bt_service_cmd enable || true

    _i=0
    while [ "$_i" -lt 30 ]; do
        _apply_mode_props "$_mode" no_overlay >/dev/null 2>&1 || true
        _states_ok "$_mode" && {
            log "BT states OK for $_mode (final attempt)"
            start_helper_daemon || true
            run_helper enforce-policy "$_mode" >/dev/null 2>&1 || true
            if [ "$_mode" = "sink" ] || [ "$_mode" = "concurrent" ]; then
                if autopair_enabled; then
                    run_helper scanmode 23 >/dev/null 2>&1 || true
                else
                    run_helper scanmode 21 >/dev/null 2>&1 || true
                fi
            elif [ "$_mode" = "source" ]; then
                run_helper scanmode 21 >/dev/null 2>&1 || true
            fi
            return 0
        }
        sleep 2
        _i=$((_i + 2))
    done
    _states_ok "$_mode"
}

_recent_mode_logs() {
    echo "=== Startup & Runtime Logs ==="
    if [ -f "$LOG_FILE" ]; then
        tail -n 100 "$LOG_FILE" 2>/dev/null | awk '
            /No such process/ || /^[[:space:]]*$/ { next }
            {
                lines[++n] = $0
                if (!in_ses && $0 ~ /\] (mode=|restarting BT for )/) {
                    start_i = n
                    in_ses = 1
                }
                if ($0 ~ /\] (Started A2dpHelperMain|WARNING: A2dpHelperMain)/) {
                    in_ses = 0
                }
            }
            END {
                s = (start_i > 0) ? start_i : (n > 18 ? n - 17 : 1)
                if (n - s > 22) {
                    for (i = s; i < s + 6; i++) print lines[i]
                    print "..."
                    for (i = n - 14; i <= n; i++) print lines[i]
                } else {
                    for (i = s; i <= n; i++) print lines[i]
                }
            }'
    fi
    if [ -f "$HELPER_LOG" ]; then
        tail -n 100 "$HELPER_LOG" 2>/dev/null | awk '
            /^libc: / || /^[[:space:]]*$/ { next }
            {
                lines[++n] = $0
                if ($0 ~ /\[helper\] daemon started/) {
                    h_start = n; seen_daemon = 1
                } else if ($0 ~ /\[helper-ex\] guards active/) {
                    if (!seen_daemon || (n - h_start > 3)) {
                        h_start = n
                    }
                    seen_daemon = 0
                }
            }
            END {
                s = (h_start > 0) ? h_start : (n > 12 ? n - 11 : 1)
                if (n - s > 18) {
                    for (i = s; i < s + 4; i++) print lines[i]
                    print "..."
                    for (i = n - 11; i <= n; i++) print lines[i]
                } else {
                    for (i = s; i <= n; i++) print lines[i]
                }
            }'
    fi
}

show_status() {
    _mode=$(current_mode)
    _prev=$(cat "$PREV_MODE_MARKER" 2>/dev/null)
    case "$_prev" in sink|source) ;; *) _prev=none ;; esac
    if [ "$_mode" = "sink" ] || [ "$_mode" = "concurrent" ]; then
        if autopair_enabled; then
            _ap="ON (discoverable)"
        else
            _ap="OFF"
        fi
    else
        _ap="unavailable (SINK/CONCURRENT)"
    fi
    if helper_running; then
        _sh="running"
    else
        _sh="stopped"
    fi
    echo "=== A2DP mode status (yunluo HyperOS 4) ==="
    case "$_mode" in
        sink) echo "mode:                      SINK (tablet receives audio)" ;;
        source) echo "mode:                      SOURCE (normal Bluetooth output)" ;;
        concurrent) echo "mode:                      CONCURRENT (source+sink, EXPERIMENTAL)" ;;
    esac
    echo "previous mode:             $_prev"
    echo "always searchable:         $_ap"
    echo "helper guard:              $_sh"
    echo "source property:           $($ANDROID_GETPROP bluetooth.profile.a2dp.source.enabled)"
    echo "sink property:             $($ANDROID_GETPROP bluetooth.profile.a2dp.sink.enabled)"
    echo "avrcp tgt / ctrl:          $($ANDROID_GETPROP bluetooth.profile.avrcp.target.enabled) / $($ANDROID_GETPROP bluetooth.profile.avrcp.controller.enabled)"
    echo "audio focus overlay:       $(overlay_lookup)"

    if _native_needs_patch "$_mode"; then
        if bt_uses_patched_jni "$_mode"; then
            _np="active"
        elif _ns_has_patched_mount 1 "$_mode"; then
            _np="mounted (BT restart needed)"
        else
            _np="inactive"
        fi
    else
        _np="not needed"
    fi
    echo "native sink patch:         $_np"

    _conn=""
    if helper_running && [ -s "$HELPER_CONNECTED_FILE" ]; then
        _conn=$(head -n 1 "$HELPER_CONNECTED_FILE" 2>/dev/null | tr -d '\r')
    fi

    _timeout_run 5 "$ANDROID_DUMPSYS" bluetooth_manager 2>/dev/null | awk -v ext_conn="$_conn" '
        function flush_scb(   c) {
            if (scb_in_use == "true" && scb_peer != "") {
                c = (scb_conf != "" && scb_conf != "None" && scb_conf != "Invalid" && scb_conf != "null") ? scb_conf : scb_sep
                if (c != "" && c != "None" && c != "Invalid" && c != "null") {
                    scb_codec[scb_peer] = c
                }
            }
            scb_sep = ""; scb_conf = ""; scb_peer = ""; scb_in_use = ""
        }
        /A2DP Sink State/ { sec = "sink" }
        /A2DP Source State/ { sec = "src" }
        /^Profile: / { sec = ""; sm_tail = ""; sm_conn = 0 }
        /A2dpStateMachine for / {
            sm_tail = ""; sm_conn = 0
            if (match($0, /([0-9A-Fa-f]{2}|[Xx]{2}):([0-9A-Fa-f]{2}|[Xx]{2}):([0-9A-Fa-f]{2}|[Xx]{2}):([0-9A-Fa-f]{2}|[Xx]{2}):[0-9A-Fa-f]{2}:[0-9A-Fa-f]{2}/)) {
                sm_tail = tolower(substr($0, RSTART + RLENGTH - 5, 5))
            }
        }
        sm_tail != "" && /mConnectionState:/ {
            sm_conn = ($0 ~ /CONNECTED/ && $0 !~ /DISCONNECTED/) ? 1 : 0
        }
        sm_tail != "" && sm_conn && /mCodecConfig:/ {
            if (match($0, /codecName:[^,}]+/)) {
                cname = substr($0, RSTART + 10, RLENGTH - 10)
                if (cname != "" && cname != "null" && cname != "None" && cname != "Invalid") {
                    if (cname == "LHDC" && match($0, /mCodecType:[0-9]+/)) {
                        ct = substr($0, RSTART + 11, RLENGTH - 11) + 0
                        if (ct == 19) cname = "LHDCv5"
                        else if (ct == 18) cname = "LHDCv3"
                        else if (ct == 17) cname = "LHDCv2"
                    }
                    src_codec[sm_tail] = cname
                }
            }
        }
        /^AVDTP Stack State:/ { flush_scb(); in_avdtp = 1; in_scb = 0; next }
        in_avdtp && (/^Socket Events:/ || /^[A-Z]/) { flush_scb(); in_avdtp = 0; in_scb = 0 }
        in_avdtp && /^[[:space:]]*Stream control block:/ { flush_scb(); in_scb = 1; next }
        in_avdtp && in_scb && /^[[:space:]]*$/ { flush_scb(); in_scb = 0; next }
        in_avdtp && in_scb && /^[[:space:]]*SEP codec:/ {
            line = $0; sub(/^[[:space:]]*SEP codec:[[:space:]]*/, "", line); gsub(/[[:space:]]+$/, "", line)
            scb_sep = line
        }
        in_avdtp && in_scb && /^[[:space:]]*Configured codec:/ {
            line = $0; sub(/^[[:space:]]*Configured codec:[[:space:]]*/, "", line); gsub(/[[:space:]]+$/, "", line)
            scb_conf = line
        }
        in_avdtp && in_scb && /^[[:space:]]*Channel control block peer:/ {
            if (match($0, /[0-9A-Fa-f]{2}:[0-9A-Fa-f]{2}[[:space:]]*$/)) {
                scb_peer = tolower(substr($0, RSTART, 5))
            }
        }
        in_avdtp && in_scb && /^[[:space:]]*In use:/ {
            if ($0 ~ /true/) scb_in_use = "true"
        }
        !ext_conn && (sec == "sink" || sec == "src") && /Active peer:/ {
            v = $3
            if (v != "" && v != "null" && v != "00:00:00:00:00:00" && !seen[v]++) {
                peers = (peers ? peers ", " : "") v
            }
        }
        /A2DP Source State|A2DP Sink State|SDP A2DP|A2dpSinkService|Active Device =|Desired Volume Strategy|mVolumeHandler/ {
            norm = $0
            gsub(/^[[:space:]]+|[[:space:]]+$/, "", norm)
            if (!line_seen[norm]++ && n < 14) lines[++n] = $0
        }
        END {
            flush_scb()
            c = ext_conn ? ext_conn : (peers ? peers : "none")
            if (c != "none") {
                m = split(c, devs, /,[[:space:]]*/)
                out_c = ""
                for (i = 1; i <= m; i++) {
                    d = devs[i]
                    gsub(/^[[:space:]]+|[[:space:]]+$/, "", d)
                    if (d == "") continue
                    t = ""
                    if (match(d, /([0-9A-Fa-f]{2}|[Xx]{2}):([0-9A-Fa-f]{2}|[Xx]{2}):([0-9A-Fa-f]{2}|[Xx]{2}):([0-9A-Fa-f]{2}|[Xx]{2}):[0-9A-Fa-f]{2}:[0-9A-Fa-f]{2}/)) {
                        t = tolower(substr(d, RSTART + RLENGTH - 5, 5))
                    }
                    codec = (t != "" && scb_codec[t] != "") ? scb_codec[t] : ((t != "" && src_codec[t] != "") ? src_codec[t] : "")
                    if (codec != "") d = d " [" codec "]"
                    out_c = (out_c ? out_c ", " : "") d
                }
                if (out_c != "") c = out_c
            }
            print "connected devices:         " c
            print ""
            for (i = 1; i <= n; i++) print lines[i]
        }'
    echo
    _recent_mode_logs
}
