#!/system/bin/sh
# Shared helpers for A2DP Sink/Source Switcher (Redmi Pad yunluo · HyperOS 2 / Android 15).
# Markers: MODE_MARKER exists -> SOURCE; CONCURRENT_MARKER exists -> CONCURRENT (experimental); else SINK.

case "$0" in
    */*) SELF=$0 ;;
    *) SELF=./$0 ;;
esac
if command -v readlink >/dev/null 2>&1; then
    _resolved=$(readlink -f "$SELF" 2>/dev/null) && [ -n "$_resolved" ] && SELF=$_resolved
fi
MODDIR=${MODDIR:-$(dirname "$SELF")}
case "$MODDIR" in /*) ;; *) MODDIR=$(cd "$MODDIR" 2>/dev/null && pwd) || MODDIR=/data/adb/modules/a2dp_sink_yunluo ;; esac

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

_apply_avrcp() {
    set_prop bluetooth.profile.avrcp.target.enabled "$1"
    set_prop bluetooth.profile.avrcp.controller.enabled "$2"
    set_prop persist.bluetooth.avrcp.target.enabled "$1"
    set_prop persist.bluetooth.avrcp.controller.enabled "$2"
}

set_sink_props() {
    _rp=$(resetprop_bin) || { log "ERROR: resetprop not found"; return 1; }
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
    _rp=$(resetprop_bin) || return 1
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
    _rp=$(resetprop_bin) || return 1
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

# --- Helper daemon (mode isolation, single-source lock, chimes, Always Searchable) ---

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
    echo "=== A2DP mode status (yunluo HyperOS 2) ==="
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

    _conn=""
    if helper_running && [ -s "$HELPER_CONNECTED_FILE" ]; then
        _conn=$(head -n 1 "$HELPER_CONNECTED_FILE" 2>/dev/null | tr -d '\r')
    fi

    _timeout_run 5 "$ANDROID_DUMPSYS" bluetooth_manager 2>/dev/null | awk -v ext_conn="$_conn" '
        /A2DP Sink State/ { sec = "sink" }
        /A2DP Source State/ { sec = "src" }
        /^Profile: / { sec = "" }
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
            c = ext_conn ? ext_conn : (peers ? peers : "none")
            print "connected devices:         " c
            print ""
            for (i = 1; i <= n; i++) print lines[i]
        }'
    echo
    _recent_mode_logs
}
