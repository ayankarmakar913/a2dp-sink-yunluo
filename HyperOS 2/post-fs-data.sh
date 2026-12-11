#!/system/bin/sh
# Post-fs-data: apply saved A2DP role properties before system_server & com.android.bluetooth start.

case "$0" in
    */*) MODDIR=${0%/*} ;;
    *) MODDIR=. ;;
esac
MODDIR=$(cd "$MODDIR" 2>/dev/null && pwd) || MODDIR=/data/adb/modules/a2dp_sink_yunluo
. "$MODDIR/common.sh"

case "$(current_mode)" in
    source) set_source_props no_overlay ;;
    concurrent) set_concurrent_props no_overlay ;;
    *) set_sink_props no_overlay ;;
esac
