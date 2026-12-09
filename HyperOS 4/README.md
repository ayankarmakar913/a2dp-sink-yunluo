# A2DP Sink/Source Switcher — Redmi Pad (yunluo) · HyperOS 4

A Magisk / KernelSU / SukiSU / APatch module for **Redmi Pad (`yunluo`) on HyperOS 4 (Android 17 / SDK 37)** that switches the tablet between:
- **SOURCE mode** (normal): tablet outputs audio to Bluetooth headphones/speakers.
- **SINK mode** (receiver): tablet receives A2DP media audio from a phone/PC/TV and plays it like a Bluetooth speaker.
- **CONCURRENT mode** (*experimental*): tries enabling both Source and Sink properties together.

> Using HyperOS 2 (Android 15)? Use the [`HyperOS 2/`](../HyperOS%202) variant instead.

## BEFORE YOU FLASH — READ THIS

- **TARGETED FOR: Redmi Pad (`yunluo`, MTK) on HyperOS 4 (`OS4.0.0.x`, Android 17 / SDK 37).** Do **NOT** flash on other devices or incompatible Android/ROM versions unless you understand the risks.
- **Tested on:** **Redmi Pad (`yunluo`)**, **`OS4.0.0.6.XAKCNXM`**, **Android 17 (SDK 37)**, MTK Bluetooth stack, rooted with **KernelSU `3.0.0`**, AAC playback and two-way AVRCP Absolute Volume sync verified from OnePlus 9RT 5G.
- **How it works on HyperOS 4:** Uses only stock `/system/bin` tools (`toybox`, `cmd`, `am`, `dumpsys`, `nsenter`). Switches AVRCP role per mode (`avrcp.controller` in SINK for Absolute Volume sync + metadata; `avrcp.target` in SOURCE) and automatically patches Xiaomi/MTK's `bta_av_ssm_execute()` (`bta_av_ssm.cc:514`, `"return as codec_config is null"`) guard in `/apex/com.android.bt/lib64/libbluetooth_jni.so` on-device into `/data/adb/a2dp_sink_libbluetooth_jni.so` (re-checked via SHA-256 on APEX updates) and bind-mounts it across `init` + `zygote64`/`zygote` while SINK/CONCURRENT mode is active.
- **Keep recovery ready:** Know how to disable/remove root modules if Bluetooth acts up, and back up important data beforehand.

## ⚠️ WARNING — DO THIS AT YOUR OWN RISK

You are choosing to run root-level code and native Bluetooth stack patches on your tablet.
- **Do this at your own risk — you take full responsibility.**
- **Zero liability:** No responsibility is assumed for bootloops, broken Bluetooth, lost pairings, audio issues, data corruption, bricked devices, or unintended chaos.
- **If an A2DP handshake manages to summon a mild apocalypse, that's on you — I'll just laugh.**
- Proceed only if you know how to recover a rooted Android device.

## Install & control

1. Download `A2DP-Sink-RedmiPad-yunluo-HyperOS4-v2.0.1.zip` from [**Releases**](https://github.com/ayankarmakar913/a2dp-sink-yunluo/releases/latest), flash in **KernelSU / SukiSU / Magisk / APatch**, and **reboot**.
   - Fresh installs start safely in **SOURCE** mode until you enable **SINK**.
2. **WebUI** (module → **WebUI**): shows live **Current Mode**, **Audio Focus Overlay**, **BT Props**, **Native Sink Patch**, and **Sink Active Peer**, with **Toggle Mode**, **Restart Bluetooth**, **Concurrent (Exp)**, **Refresh Status**, and **Diagnostics**.
3. **Action button:** Toggles Source ↔ Sink.
4. **Commands (root CLI):**
   ```sh
   su -c /data/adb/a2dp-sink-yunluo status
   su -c /data/adb/a2dp-sink-yunluo toggle
   su -c /data/adb/a2dp-sink-yunluo on
   su -c /data/adb/a2dp-sink-yunluo off
   su -c /data/adb/a2dp-sink-yunluo restart
   su -c /data/adb/a2dp-sink-yunluo concurrent
   su -c /data/adb/a2dp-sink-yunluo diag [120]
   ```

## Build Locally

```sh
sh ./build.sh
```

Outputs `A2DP-Sink-RedmiPad-yunluo-HyperOS4-v2.0.1.zip`.

## No sound / troubleshooting

- **Quick fix:** Toggle **Bluetooth OFF and ON** on both devices, then reconnect.
- **Stuck SINK connection:** Tap **Restart Bluetooth** in WebUI or run `su -c /data/adb/a2dp-sink-yunluo restart`.
- **Source cached old capabilities / volume not syncing:** **Forget & re-pair** the tablet on the source device and ensure *Disable absolute volume* is off on the phone.
- **Capture logs:** `su -c /data/adb/a2dp-sink-yunluo diag 120`.

## Uninstall / recovery

Uninstall or disable the module in your root manager and reboot (or run `su -c /data/adb/a2dp-sink-yunluo off`). `uninstall.sh` unmounts and deletes `/data/adb/a2dp_sink_libbluetooth_jni.so`, disables `A2dpSinkFocus`, clears markers, and restores stock properties.

## Disclaimer

Provided **as-is**, with **no warranty**. **Use at your own risk.**
