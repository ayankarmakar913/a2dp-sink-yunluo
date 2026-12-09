#!/system/bin/sh
# Installer script for Magisk / KernelSU / SukiSU / APatch.

SKIPMOUNT=0
PROPFILE=0
POSTFSDATA=1
LATESTARTSERVICE=1

MODE_MARKER=/data/adb/a2dp_sink_yunluo.disabled
CONCURRENT_MARKER=/data/adb/a2dp_sink_yunluo.concurrent
LIVE_MOD=/data/adb/modules/a2dp_sink_yunluo

DEV=$(getprop ro.product.vendor.device 2>/dev/null)
[ -z "$DEV" ] && DEV=$(getprop ro.product.device 2>/dev/null)
SDK=$(getprop ro.build.version.sdk 2>/dev/null)
MIOS=$(getprop ro.mi.os.version.name 2>/dev/null)

ui_print "********************************************************"
ui_print "  A2DP Sink/Source Switcher (Redmi Pad yunluo)"
ui_print "  HyperOS 4 / Android 17 Edition"
ui_print "********************************************************"
ui_print "- Device: ${DEV:-unknown} | SDK: ${SDK:-unknown} | OS: ${MIOS:-unknown}"

case "$DEV" in
    yunluo) ;;
    *) ui_print "! Warning: built for Redmi Pad (yunluo), found '${DEV:-unknown}'." ;;
esac

if [ -f /vendor/etc/a2dp_in_audio_policy_configuration.xml ]; then
    ui_print "- Audio HAL A2DP input policy: present"
else
    ui_print "! Warning: a2dp_in_audio_policy_configuration.xml not found!"
fi

if [ -f /apex/com.android.bt/lib64/libbluetooth_jni.so ]; then
    if grep -qFa "return as codec_config is null" /apex/com.android.bt/lib64/libbluetooth_jni.so 2>/dev/null; then
        ui_print "- Native codec_config guard detected: auto-patch enabled on Sink switch"
    else
        ui_print "- Native codec_config guard: absent (no native patch required)"
    fi
fi

if [ ! -f "$MODE_MARKER" ] && [ ! -f "$CONCURRENT_MARKER" ] && [ ! -d "$LIVE_MOD" ]; then
    mkdir -p /data/adb 2>/dev/null || true
    : > "$MODE_MARKER"
    ui_print "- Fresh install: initial mode set to SOURCE (normal BT)."
    ui_print "- Reboot, then toggle SINK via WebUI, Action button, or CLI:"
    ui_print "  su -c '/data/adb/a2dp-sink-yunluo on'"
else
    ui_print "- Upgrade detected: keeping your existing mode configuration."
fi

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

set_perm_recursive "$MODPATH" 0 0 0755 0644
for _f in action.sh common.sh post-fs-data.sh service.sh uninstall.sh; do
    [ -f "$MODPATH/$_f" ] && set_perm "$MODPATH/$_f" 0 0 0755
done
