# A2DP Sink/Source Switcher — Redmi Pad (yunluo) · HyperOS 4

A Magisk / KernelSU / SukiSU / APatch module for **Redmi Pad (`yunluo`) on HyperOS 4 (Android 17 / SDK 37)** that switches the tablet between:
- **SINK mode** (receiver, *default on fresh install*): tablet receives A2DP media audio from 1 connected phone/PC/TV with connect/disconnect chimes and two-way AVRCP Absolute Volume sync.
- **SOURCE mode** (normal): tablet outputs audio to Bluetooth headphones/speakers (multiple headphones supported).
- **CONCURRENT mode** (*experimental*): enables both Source and Sink profiles together with strict automatic isolation (1 phone *or* headphones, zero mode-switch BT restart needed).

> Using HyperOS 2 (Android 15)? Use the [`HyperOS 2/`](../HyperOS%202) variant instead.

## BEFORE YOU FLASH — READ THIS

- **TARGETED FOR: Redmi Pad (`yunluo`, MTK) on HyperOS 4 (`OS4.0.0.x`, Android 17 / SDK 37).** Do **NOT** flash on other devices or incompatible Android/ROM versions unless you understand the risks.
- **Tested on:** **Redmi Pad (`yunluo`)**, **`OS4.0.0.6.XAKCNXM`**, **Android 17 (SDK 37)**, MTK Bluetooth stack, rooted with **KernelSU `3.0.0`** / **SukiSU** / **APatch** (verified with OnePlus 9RT 5G over Opus/AAC & realme Buds T200x).
- **How it works on HyperOS 4:** Switches AVRCP role per mode (`avrcp.controller` in SINK/CONCURRENT for Absolute Volume sync + metadata; `avrcp.target` in SOURCE), enables **Opus A2DP Sink** (`persist.bluetooth.opus.enabled=true` in SINK/CONCURRENT, with `disable.mihc=true` only in CONCURRENT to respect the 12-SEP AVDTP cap; tablet-side Source Opus remains disabled via `ENABLE_SOURCE_OPUS=0` while preserving the code hook for future updates), runs the `A2dpHelperMain` guard daemon (single-source lock, mode isolation, Always Searchable, connect/disconnect chimes), and automatically patches `/apex/com.android.bt/lib64/libbluetooth_jni.so` on-device into `/data/adb/a2dp_sink_libbluetooth_jni.so` (SHA-256 verified on APEX updates; bind-mounted across `init` + `zygote64`/`zygote` while SINK/CONCURRENT is active) for:
  - `bta_av_ssm_execute()` (`codec_config == null` guard fix)
  - CONCURRENT AVRCP Cat-2/SDP/Absolute Volume patches (`avrcp_cat2`, `avrcp_sdp_keep`, `avrcp_s2..s6`)
  - `set_active_peer_int` `RawAddress::kEmpty` guard (prevents rejected headphones from muting an active source phone in CONCURRENT mode).
- **Keep recovery ready:** Know how to disable/remove root modules if Bluetooth acts up, and back up important data beforehand.

## ⚠️ WARNING — DO THIS AT YOUR OWN RISK

You are choosing to run root-level code and native Bluetooth stack patches on your tablet.
- **Do this at your own risk — you take full responsibility.**
- **Zero liability:** No responsibility is assumed for bootloops, broken Bluetooth, lost pairings, audio issues, data corruption, bricked devices, or unintended chaos.
- **If an A2DP handshake manages to summon a mild apocalypse, that's on you — I'll just laugh.**
- Proceed only if you know how to recover a rooted Android device.

## Install & control

1. Download `A2DP-Sink-RedmiPad-yunluo-HyperOS4-v2.2.0.zip` from [**Releases**](https://github.com/ayankarmakar913/a2dp-sink-yunluo/releases/latest), flash in **KernelSU / SukiSU / Magisk / APatch**, and **reboot**.
   - Fresh installs start in **SINK** mode with **Always Searchable: OFF** (upgrades keep existing config).
2. **WebUI** (module → **WebUI**): shows **Current Mode**, **Helper Guard**, **Connected Devices** (friendly names + MACs + live negotiated **`[Codec]` badge** for connected source or outputs), an automatic health alert banner if needed, and an **Activity Log** checklist + startup/runtime logs, with **Switch to Source** *(blue)* / **Switch to Sink** *(green)*, **Always Searchable**, **Concurrent (Exp)** *(yellow)*, **Restart Bluetooth**, **Refresh Status**, and **Diagnostics** (saves a full `.txt` log to `/storage/emulated/0/Download/`).
3. **Action button:** Toggles Source ↔ Sink (or exits Concurrent back to previous mode).
4. **Commands (root CLI):**
   ```sh
   su -c /data/adb/a2dp-sink-yunluo status
   su -c /data/adb/a2dp-sink-yunluo toggle
   su -c /data/adb/a2dp-sink-yunluo on
   su -c /data/adb/a2dp-sink-yunluo off
   su -c /data/adb/a2dp-sink-yunluo concurrent
   su -c /data/adb/a2dp-sink-yunluo searchable [on|off|toggle]
   su -c /data/adb/a2dp-sink-yunluo restart
   su -c /data/adb/a2dp-sink-yunluo diag [150]
   ```

## Build Locally

```sh
sh ./build.sh
```

Outputs `A2DP-Sink-RedmiPad-yunluo-HyperOS4-v2.2.0.zip`.

## No sound / troubleshooting

- **Quick fix:** Toggle **Bluetooth OFF and ON** on both devices, then reconnect.
- **Stuck SINK connection:** Tap **Restart Bluetooth** in WebUI or run `su -c /data/adb/a2dp-sink-yunluo restart`.
- **Source cached old capabilities / volume not syncing:** **Forget & re-pair** the tablet on the source device and ensure *Disable absolute volume* is off on the phone.
- **Capture logs:** Tap **Diagnostics** in WebUI or run `su -c /data/adb/a2dp-sink-yunluo diag` to save a shareable `.txt` report inside `/storage/emulated/0/Download/`.

## Uninstall / recovery

Uninstall or disable the module in your root manager and reboot (or run `su -c /data/adb/a2dp-sink-yunluo off`). `uninstall.sh` unlocks guarded profiles, unmounts and deletes `/data/adb/a2dp_sink_libbluetooth_jni.so`, disables `A2dpSinkFocus`, clears markers, and restores stock properties.

## Disclaimer

Provided **as-is**, with **no warranty**. **Use at your own risk.**
