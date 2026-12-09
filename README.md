# A2DP Sink/Source Switcher — Redmi Pad (yunluo)

A Magisk / KernelSU / SukiSU / APatch module for **Redmi Pad (`yunluo`)** that switches the tablet between:
- **SOURCE mode** (normal): tablet sends audio to Bluetooth headphones or speakers.
- **SINK mode** (receiver): tablet receives Bluetooth A2DP media audio from a phone, PC, or TV and plays it through the tablet like a Bluetooth speaker.
- **CONCURRENT mode** (*experimental*, HyperOS 4): attempts dual Source + Sink property state.

## Choose Your ROM Build

| Folder | Target ROM / Android | Current Release | Flashable Zip |
| --- | --- | --- | --- |
| [`HyperOS 4/`](./HyperOS%204) | **HyperOS 4** (`OS4.0.0.x`, **Android 17 / SDK 37**) | `v2.0.1` | `A2DP-Sink-RedmiPad-yunluo-HyperOS4-v2.0.1.zip` |
| [`HyperOS 2/`](./HyperOS%202) | **HyperOS 2** (port, **Android 15 / SDK 35**) | `v1.0.3` | `A2DP-Sink-RedmiPad-yunluo-HyperOS2-v1.0.3.zip` |

Download the zip matching your ROM from [**Releases**](https://github.com/ayankarmakar913/a2dp-sink-yunluo/releases/latest). Both flashable zips and both changelogs are included on every release page.

## BEFORE YOU FLASH — READ THIS

- **TARGETED FOR: Redmi Pad (`yunluo`, `22081283G`, MTK)** running either **HyperOS 2 (Android 15)** or **HyperOS 4 (Android 17)**. Flash the zip built for your ROM version, and do **NOT** flash this blindly on unrelated devices or random ROMs unless you accept the consequences.
- **Tested on:**
  - **HyperOS 4 (`v2.0.1`):** Redmi Pad (`yunluo`), **`OS4.0.0.6.XAKCNXM`** (**Android 17 / SDK 37**), rooted with **KernelSU `3.0.0`** (AAC playback and two-way AVRCP Absolute Volume sync tested from OnePlus 9RT 5G).
  - **HyperOS 2 (`v1.0.3`):** Redmi Pad (`yunluo`, `22081283G`), **`AP3A.240905.015.A2`** (HyperOS 2 port, **Android 15 / SDK 35**), rooted with **SukiSU**.
  - Magisk, KernelSU, SukiSU, and APatch layouts are supported.
- **ROM & BT stack specific:** Relies on MediaTek/Xiaomi A2DP and AVRCP property handling (`avrcp.controller` in Sink mode for two-way volume sync, `avrcp.target` in Source mode) and focus overlays. On **HyperOS 4**, it also bypasses Xiaomi/MTK's `bta_av_ssm.cc:514` (`codec_config == null`) Sink abort check inside `/apex/com.android.bt/lib64/libbluetooth_jni.so` via an automatic on-device 4-byte branch patch cached at `/data/adb/a2dp_sink_libbluetooth_jni.so` (SHA-256 verified against the APEX binary) and bind-mounted only when SINK/CONCURRENT mode is active.
- **Root & runtime modifications:** Changes Bluetooth profile/persist properties, fabricates/enables the `com.android.shell:A2dpSinkFocus` audio-focus overlay, restarts `com.android.bluetooth`, and manages namespace mounts on HyperOS 4.
- **Keep recovery handy:** Make sure you know how to disable or remove root modules in recovery / safe mode if Bluetooth misbehaves. Back up important data first.

## ⚠️ WARNING — DO THIS AT YOUR OWN RISK

You are flashing root-level Bluetooth modifications downloaded from GitHub onto your own hardware.
- **Everything here is at your own risk — you accept full responsibility.**
- **Zero liability:** No blame will be accepted for bootloops, broken or stuck Bluetooth, wiped pairings, audio glitches, weird system quirks, data loss, hardware damage, spontaneous timeline anomalies, or anything else that goes sideways.
- **If turning your tablet into a Bluetooth speaker somehow triggers an orbital laser strike or crashes the stock market, that is entirely between you and fate — I will just sit back and laugh.**
- Only proceed if you understand rooted Android recovery and basic troubleshooting.

## Install & control

1. Download the zip matching your ROM from [**Releases**](https://github.com/ayankarmakar913/a2dp-sink-yunluo/releases/latest) (`A2DP-Sink-RedmiPad-yunluo-HyperOS4-v2.0.1.zip` or `A2DP-Sink-RedmiPad-yunluo-HyperOS2-v1.0.3.zip`) and flash it in **KernelSU / SukiSU / Magisk / APatch**, then **reboot**.
   - Fresh installs on HyperOS 4 default safely to **SOURCE** mode until you switch to **SINK**.
   - Both ROM variants include `updateJson` auto-update support inside their `module.prop`, so updates for your installed ROM variant appear directly inside compatible root managers.
2. **WebUI** (if supported by your root manager): module → **WebUI**.
   - Live status grid (**Current Mode**, **Audio Focus Overlay**, **BT Props**, **Native Sink Patch**, **Sink Active Peer**)
   - **Toggle Mode** (dynamic switch between Source and Sink)
   - **Restart Bluetooth** (useful if an incoming connection stalls)
   - **Concurrent (Exp)** (HyperOS 4 only) / **Refresh Status** / **Diagnostics**
   - *If your root manager does not expose a WebUI shell bridge (`ksu`/`kernelsu`/`apatch`), use the Action button or root CLI below.*
3. **Action button:** Toggles Source ↔ Sink.
4. **Commands (root shell fallback):**
   ```sh
   su -c /data/adb/a2dp-sink-yunluo status
   su -c /data/adb/a2dp-sink-yunluo toggle      # Source <-> Sink
   su -c /data/adb/a2dp-sink-yunluo on          # SINK (tablet acts as BT speaker)
   su -c /data/adb/a2dp-sink-yunluo off         # SOURCE (normal BT audio output)
   su -c /data/adb/a2dp-sink-yunluo restart     # Restart Bluetooth, keep current mode
   su -c /data/adb/a2dp-sink-yunluo concurrent  # Dual Source+Sink props (HyperOS 4, experimental)
   su -c /data/adb/a2dp-sink-yunluo diag [120]  # Capture diagnostics and BT/Audio logs
   ```

**SINK mode:** Pair and connect a source device (phone/PC/TV) to the tablet and start media playback. When the source negotiates **AVRCP Absolute Volume**, volume keys on either device sync both sliders two-way (moving the tablet's Control Center volume bar) and stream full-level audio. To play from a different source device, disconnect the active source first and connect the new one.

## No sound / troubleshooting

- **Quick reset:** Toggle **Bluetooth OFF and ON on both the source device and the tablet**, then reconnect and play audio.
- **Stuck / half-connected SINK:** Open **WebUI** and tap **Restart Bluetooth**, then reconnect. CLI fallback: `su -c /data/adb/a2dp-sink-yunluo restart`.
- **Just updated the module:** Reboot so `modules_update` promotes into `modules` cleanly (`service.sh`, WebUI, and scripts stay in sync).
- **Source cached old capabilities / volume doesn't sync or sounds quiet:** **Forget & re-pair** the tablet on your source device, confirm Media audio is enabled, ensure **Disable absolute volume** is OFF in the phone's Developer Options, and reconnect (if a source device doesn't negotiate Absolute Volume, keep its Bluetooth volume at **100%**).
- **Check live state / codec (while connected or playing):**
  ```sh
  su -c '/data/adb/a2dp-sink-yunluo status'
  su -c 'dumpsys bluetooth_manager 2>/dev/null | grep -E "A2DP (Source|Sink) State|Active peer|Connected|Streaming|SEP codec|State Machine" | head -15'
  ```
- **Diagnostics:** `su -c /data/adb/a2dp-sink-yunluo diag 120` (run right after reproducing an issue).

## Known limitations

- **Exclusive roles:** Normal operation switches between SOURCE and SINK (`concurrent` on HyperOS 4 is experimental and depends on stack SDP/routing). Media audio only (A2DP), not HFP calls.
- **Volume sync dependency:** Two-way volume sync (AVRCP Absolute Volume) depends on the connected source device also enabling Absolute Volume with the tablet; otherwise mobile and tablet volumes stay separate.
- **ROM / APEX updates:** If an OTA updates `/apex/com.android.bt`, `common.sh` checks SHA-256 and the exact branch signature before patching; if the binary differs unexpectedly, it skips patching rather than corrupting Bluetooth.

## Uninstall / recovery

Disable or uninstall the module in your root manager and reboot, or switch back immediately with `su -c /data/adb/a2dp-sink-yunluo off`.  
Uninstalling runs `uninstall.sh` to restore stock properties, disable `A2dpSinkFocus`, clean markers/wrapper, and remove `/data/adb/a2dp_sink_libbluetooth_jni.so` (HyperOS 4).

## Repo contents

- [`HyperOS 2/`](./HyperOS%202) — Module source for HyperOS 2 (Android 15, `v1.0.3`)
- [`HyperOS 4/`](./HyperOS%204) — Module source for HyperOS 4 (Android 17, `v2.0.1`)
- [`LICENSE`](./LICENSE) — MIT

## Disclaimer

Provided **as-is**, without **any warranty**. **Flash and run at your own risk.** If a rogue Bluetooth codec handshake derails global telecommunications or convinces your toaster to secede, I claim zero responsibility — and I will still laugh.
