# A2DP Sink/Source Switcher — Redmi Pad (yunluo)

A Magisk / KernelSU / SukiSU / APatch module for **Redmi Pad (`yunluo`)** that switches the tablet between:
- **SOURCE mode** (normal): tablet sends audio to Bluetooth headphones or speakers.
- **SINK mode** (receiver, *default on fresh install*): tablet receives Bluetooth A2DP media audio from a phone, PC, or TV and plays it through the tablet like a Bluetooth speaker.
- **CONCURRENT mode** (*experimental*): enables both Source and Sink profiles with automatic role isolation (allows **1 phone** or **headphones** without manually switching modes or restarting Bluetooth).

## Choose Your ROM Build

| Folder | Target ROM / Android | Current Release | Flashable Zip |
| --- | --- | --- | --- |
| [`HyperOS 4/`](./HyperOS%204) | **HyperOS 4** (`OS4.0.0.x`, **Android 17 / SDK 37**) | [`v2.2.0`](https://github.com/ayankarmakar913/a2dp-sink-yunluo/releases/tag/v2.2.0) | `A2DP-Sink-RedmiPad-yunluo-HyperOS4-v2.2.0.zip` |
| [`HyperOS 2/`](./HyperOS%202) | **HyperOS 2** (port, **Android 15 / SDK 35**) | [`v1.1.1`](https://github.com/ayankarmakar913/a2dp-sink-yunluo/releases/tag/v2.1.1) | `A2DP-Sink-RedmiPad-yunluo-HyperOS2-v1.1.1.zip` |

Download the zip matching your ROM from [**Releases**](https://github.com/ayankarmakar913/a2dp-sink-yunluo/releases).

## BEFORE YOU FLASH — READ THIS

- **TARGETED FOR: Redmi Pad (`yunluo`, `22081283G`, MTK)** running either **HyperOS 2 (Android 15)** or **HyperOS 4 (Android 17)**. Flash the zip built for your ROM version, and do **NOT** flash this blindly on unrelated devices or random ROMs unless you accept the consequences.
- **Tested on:**
  - **HyperOS 4 (`v2.2.0`):** Redmi Pad (`yunluo`), **`OS4.0.0.6.XAKCNXM`** (**Android 17 / SDK 37**), rooted with **KernelSU `3.0.0`** / **SukiSU** / **APatch** (Opus & AAC Sink playback, two-way AVRCP Absolute Volume sync, CONCURRENT isolation, live `[Codec]` WebUI badges, and SINK/CONCURRENT chimes verified with OnePlus 9RT 5G & realme Buds T200x).
  - **HyperOS 2 (`v1.1.1`):** Redmi Pad (`yunluo`, `22081283G`), **`AP3A.240905.015.A2`** (HyperOS 2 port, **Android 15 / SDK 35**), rooted with **SukiSU**.
  - Magisk, KernelSU, SukiSU, and APatch layouts are supported.
- **ROM & BT stack specific:** Relies on MediaTek/Xiaomi A2DP and AVRCP property handling (`avrcp.controller` in Sink/Concurrent mode for two-way volume sync, `avrcp.target` in Source mode), audio-focus overlays (`com.android.shell:A2dpSinkFocus`), and the lightweight `A2dpHelperMain` guard daemon. On **HyperOS 4**, it also enables **Opus A2DP Sink** (`persist.bluetooth.opus.enabled=true` in Sink/Concurrent modes, keeping Source Opus disabled by default via `ENABLE_SOURCE_OPUS=0` with the code hook preserved for future updates) and patches Xiaomi/MTK's `/apex/com.android.bt/lib64/libbluetooth_jni.so` on-device into `/data/adb/a2dp_sink_libbluetooth_jni.so` (SHA-256 verified against the APEX binary; bind-mounted only in SINK/CONCURRENT mode) to fix the `bta_av_ssm.cc` `codec_config == null` disconnect, enable Concurrent AVRCP Absolute Volume sync, and block stray `kEmpty` active-peer resets.
- **Root & runtime modifications:** Changes Bluetooth profile/persist properties, manages the `A2dpSinkFocus` overlay, restarts `com.android.bluetooth` on mode changes, enforces single-source / mode isolation policies via `A2dpHelperMain`, and manages namespace mounts on HyperOS 4.
- **Keep recovery ready:** Make sure you know how to disable or remove root modules in recovery / safe mode if Bluetooth misbehaves. Back up important data first.

## ⚠️ WARNING — DO THIS AT YOUR OWN RISK

You are flashing root-level Bluetooth modifications downloaded from GitHub onto your own hardware.
- **Everything here is at your own risk — you accept full responsibility.**
- **Zero liability:** No blame will be accepted for bootloops, broken or stuck Bluetooth, wiped pairings, audio glitches, weird system quirks, data loss, hardware damage, spontaneous timeline anomalies, or anything else that goes sideways.
- **If turning your tablet into a Bluetooth speaker somehow triggers an orbital laser strike or crashes the stock market, that is entirely between you and fate — I will just sit back and laugh.**
- Only proceed if you understand rooted Android recovery and basic troubleshooting.

## Install & control

1. Download the zip matching your ROM from [**Releases**](https://github.com/ayankarmakar913/a2dp-sink-yunluo/releases) (`A2DP-Sink-RedmiPad-yunluo-HyperOS4-v2.2.0.zip` or `A2DP-Sink-RedmiPad-yunluo-HyperOS2-v1.1.1.zip`) and flash it in **KernelSU / SukiSU / Magisk / APatch**, then **reboot**.
   - Fresh installs start in **SINK** mode (`Always Searchable: OFF`); upgrades preserve your existing configuration.
   - Both ROM variants include `updateJson` auto-update support inside `module.prop` so compatible root managers notify you when updates for your installed ROM variant arrive.
2. **WebUI** (if supported by your root manager): module → **WebUI**.
   - **Status cards & Activity Log:** **`Current Mode`**, **`Helper Guard`** (live guard daemon status), and **`Connected Devices`** (displays friendly names, MACs, and the live negotiated **`[Codec]` badge** on HyperOS 4 for a connected source or multiple connected outputs), an automatic health alert banner if the guard or overlay/patch needs attention, plus an **Activity Log** checklist and live startup/runtime logs.
   - **Controls:**
     - **Switch to Source** *(blue)* / **Switch to Sink** *(green)* (grayed out while in `CONCURRENT` mode)
     - **Always Searchable: ON/OFF** (available in `SINK` & `CONCURRENT`, highlighted translucent red when active so sources can find & pair without opening BT Settings)
     - **Concurrent (Exp)** *(yellow)* (tap to enable Concurrent mode; tap again to return to your previous mode)
     - **Restart Bluetooth** & **Refresh Status**
     - **Diagnostics** (captures a full report & recent BT/Audio logs straight to internal storage `/storage/emulated/0/Download/a2dp_sink_yunluo_diag_*.txt`)
   - *If your root manager does not expose a WebUI shell bridge (`ksu`/`kernelsu`/`apatch`), use the Action button or root CLI below.*
3. **Action button:** Toggles Source ↔ Sink (or exits Concurrent back to your previous mode).
4. **Commands (root shell fallback):**
   ```sh
   su -c /data/adb/a2dp-sink-yunluo status
   su -c /data/adb/a2dp-sink-yunluo toggle          # Source <-> Sink
   su -c /data/adb/a2dp-sink-yunluo on              # SINK (tablet acts as BT speaker)
   su -c /data/adb/a2dp-sink-yunluo off             # SOURCE (normal BT audio output)
   su -c /data/adb/a2dp-sink-yunluo concurrent      # Toggle CONCURRENT mode (experimental)
   su -c /data/adb/a2dp-sink-yunluo searchable      # Toggle Always Searchable (on|off|toggle)
   su -c /data/adb/a2dp-sink-yunluo restart         # Restart Bluetooth, keep current mode
   su -c /data/adb/a2dp-sink-yunluo diag            # Save diagnostics log to /storage/emulated/0/Download/
   ```

**SINK & CONCURRENT modes:** Pair and connect a phone/PC/TV to the tablet and start media playback (with connect/disconnect audio chimes and two-way **AVRCP Absolute Volume** sync when supported by the source). Only **1 source phone** may connect at a time in SINK/CONCURRENT mode; disconnect the active phone before connecting another source (or before connecting headphones in CONCURRENT mode). Multiple headphones remain allowed in SOURCE and CONCURRENT (`OWNER_SINK`) modes.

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
- **Shareable bug report:** Tap **Diagnostics** in WebUI (or run `su -c /data/adb/a2dp-sink-yunluo diag`) right after reproducing an issue and share the `.txt` file saved in your **Downloads** folder.

## Known limitations

- **Single source device rule:** Only 1 connected phone/source device (`ROLE_SOURCE`) is permitted at a time in `SINK` and `CONCURRENT` modes; multiple sink devices (headphones) remain unrestricted in `SOURCE` and `CONCURRENT` (when no phone is connected). Media audio only (A2DP), not HFP calls.
- **Volume sync dependency:** Two-way volume sync (AVRCP Absolute Volume) depends on the connected source device also enabling Absolute Volume with the tablet; otherwise mobile and tablet volumes stay separate.
- **ROM / APEX updates (HyperOS 4):** If an OTA updates `/apex/com.android.bt`, `common.sh` checks SHA-256 and the exact branch signatures before patching; if the binary differs unexpectedly, it skips patching rather than corrupting Bluetooth.

## Uninstall / recovery

Disable or uninstall the module in your root manager and reboot, or switch back immediately with `su -c /data/adb/a2dp-sink-yunluo off`.  
Uninstalling runs `uninstall.sh` to unlock any guarded profiles, disable `A2dpSinkFocus`, restore stock properties, clean markers/wrapper, and remove `/data/adb/a2dp_sink_libbluetooth_jni.so` (HyperOS 4).

## Repo contents

- [`HyperOS 2/`](./HyperOS%202) — Module source for HyperOS 2 (Android 15, `v1.1.1`)
- [`HyperOS 4/`](./HyperOS%204) — Module source for HyperOS 4 (Android 17, `v2.2.0`)
- [`LICENSE`](./LICENSE) — MIT

## Disclaimer

Provided **as-is**, without **any warranty**. **Flash and run at your own risk.** If a rogue Bluetooth codec handshake derails global telecommunications or convinces your toaster to secede, I claim zero responsibility — and I will still laugh.
