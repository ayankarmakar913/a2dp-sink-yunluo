# Changelog (HyperOS 4 / Android 17)

## v2.0.1
- Enable two-way **AVRCP Absolute Volume sync** in SINK/CONCURRENT mode (`bluetooth.profile.avrcp.controller.enabled=true`, `avrcp.target.enabled=false`, plus `persist.bluetooth.avrcp.*`), while restoring `avrcp.target.enabled=true` cleanly in SOURCE mode.
- Enables synchronized mobile ↔ tablet volume slider / Control Center updates, full-scale A2DP audio levels matching native playback when Absolute Volume is negotiated, and track metadata display via `AvrcpControllerService`.
- Display AVRCP role properties and volume handler strategy in `status` output.

## v2.0.0
- Add HyperOS 4 (`OS4.0.0.x`, Android 17 / SDK 37) support for Redmi Pad (`yunluo`).
- Automatically patch Xiaomi/MTK's `bta_av_ssm.cc` `codec_config == null` guard in `libbluetooth_jni.so` on-device via cache + bind-mount (fixes 10-second A2DP Sink connection drop with zero large binary blobs in the zip).
- Fix SELinux Binder `Failed transaction (2147483646)` when logging `cmd overlay` and `am force-stop` output.
- Self-heal fabricated `A2dpSinkFocus` overlay (`STATE_NO_IDMAP` / cache reset recovery).
- Replace fixed 18s sleeps with fast 1s polling (~6–7s switch time) and add boot-time APEX mount + state self-check in `service.sh`.
- Modernize WebUI with live status cards (`mode`, `overlay`, `props`, `native sink patch`, `active peer`).
