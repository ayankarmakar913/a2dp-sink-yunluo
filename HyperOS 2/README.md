# A2DP Sink/Source Switcher — Redmi Pad (yunluo) · HyperOS 2

A Magisk / KernelSU / SukiSU / APatch module for **Redmi Pad (`yunluo`, `22081283G`) on HyperOS 2 (Android 15 / SDK 35)** that switches the tablet between:
- **SINK mode** (receiver, *default on fresh install*): tablet receives A2DP media audio from 1 connected phone/PC/TV with connect/disconnect chimes and two-way AVRCP Absolute Volume sync.
- **SOURCE mode** (normal): tablet sends audio to Bluetooth headphones/speakers (multiple headphones supported).
- **CONCURRENT mode** (*experimental*): enables both Source and Sink profiles with strict automatic isolation via `A2dpHelperMain` (1 phone *or* headphones, without needing to switch modes manually).

> Using HyperOS 4 (Android 17)? Use the [`HyperOS 4/`](../HyperOS%204) variant instead.

## BEFORE YOU FLASH — READ THIS

- **TARGETED FOR: Redmi Pad (`yunluo`, `22081283G`) on a HyperOS 2 port, MTK, Android 15.** Do **NOT** flash this on other devices or different ROMs unless you know exactly what you are doing and accept the risk.
- **Tested on:** **Redmi Pad (`yunluo`, `22081283G`)**, **`AP3A.240905.015.A2`** (HyperOS 2 port), **Android 15 (SDK 35)**, MTK Bluetooth stack, rooted with **SukiSU (KernelSU-based)**. Magisk/KernelSU/APatch-compatible layout.
- **ROM/BT stack specific:** Relies on this device/ROM's Bluetooth stack behavior (A2DP role properties, AVRCP Controller/Target switching, `A2dpSinkFocus` audio-focus overlay, and the `A2dpHelperMain` single-source/isolation guard daemon). Other ROMs/ports may not work.
- **Root + runtime changes:** Modifies Bluetooth profile/persist properties, enables the `com.android.shell:A2dpSinkFocus` overlay in Sink/Concurrent modes, enforces strict 1-source-device / mode isolation rules, and manages the Bluetooth stack when switching modes.
- **Have recovery ready:** Know how to disable/remove root modules if Bluetooth/behavior becomes problematic. Back up important data.

## ⚠️ WARNING — DO THIS AT YOUR OWN RISK

You are choosing to flash root-level code from the internet onto your device.
- **Do this at your own risk. Don't blame me.**
- I am not responsible for bootloops, broken Bluetooth, lost pairings, bad audio, weird bugs, corrupted data, dead devices, thermonuclear incidents, alien invasions, timeline splits, or any other chaos.
- **If you somehow start a nuclear war because of an A2DP sink module, I don't care — I will laugh at you.**
- You are the captain now. Only proceed if you understand what you're doing.

## Install & control

1. Download `A2DP-Sink-RedmiPad-yunluo-HyperOS2-v1.1.1.zip` from [**Releases**](https://github.com/ayankarmakar913/a2dp-sink-yunluo/releases/latest) and install in **SukiSU / KernelSU / Magisk / APatch**, then **reboot**.
   - Fresh installs start in **SINK** mode (`Always Searchable: OFF`); upgrades keep existing configuration.
2. **WebUI** (if supported): module → **WebUI**.
   - Displays **Current Mode**, **Helper Guard**, **Connected Devices** (friendly device names & MACs for connected source or outputs), an alert banner if the helper/overlay needs attention, and an **Activity Log** checklist + startup/runtime logs.
   - Controls: **Switch to Source** *(blue)* / **Switch to Sink** *(green)*, **Always Searchable**, **Concurrent (Exp)** *(yellow)*, **Restart Bluetooth**, **Refresh Status**, and **Diagnostics** (saves a shareable `.txt` log to `/storage/emulated/0/Download/`).
   - *If your manager's WebUI exec isn't supported, use the Action button or commands below.*
3. **Action button:** Toggles Source ↔ Sink (or exits Concurrent back to previous mode).
4. **Commands (root fallback):**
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

**SINK mode:** Connect a phone/PC/TV to the tablet and play audio — it works like a normal Bluetooth speaker (with connect/disconnect chimes and two-way AVRCP Absolute Volume sync when supported by the source device). Only **1 source phone** can connect at a time in SINK/CONCURRENT modes; disconnect the active phone first to connect another one. Multiple headphones remain allowed in SOURCE and CONCURRENT (`OWNER_SINK`) modes.

## Build Locally

```sh
sh ./build.sh
```

Outputs `A2DP-Sink-RedmiPad-yunluo-HyperOS2-v1.1.1.zip`.

## No sound / troubleshooting

- **Quick fix:** Toggle **Bluetooth OFF and ON on both the source device and the tablet**, then reconnect and play.
- **Stuck SINK connection:** Open **WebUI** and tap **Restart Bluetooth** (or run `su -c /data/adb/a2dp-sink-yunluo restart`), then reconnect.
- **Source-side codec/capability or volume-sync issue:** **Forget & re-pair** the tablet on the source device, reconnect for media audio, check that **Disable absolute volume** is off on the phone, and check the source's audio/codec settings while connected.
- **Diagnosis:** Tap **Diagnostics** in WebUI or run `su -c /data/adb/a2dp-sink-yunluo diag` right after reproducing an issue — saves a full `.txt` log into `/storage/emulated/0/Download/`.

## Known limitations

- **Single source device rule:** Only 1 connected phone/source device (`ROLE_SOURCE`) is allowed at a time in `SINK` and `CONCURRENT` modes; multiple sink headphones stay unrestricted. Media audio only (A2DP), not HFP calls.
- **Device/ROM specific:** Behavior may vary on different ROMs/ports.

## Uninstall / recovery

Disable/remove the module in your root manager and reboot, or run `su -c /data/adb/a2dp-sink-yunluo off`. `uninstall.sh` stops the helper daemon, unlocks guarded profiles, disables `A2dpSinkFocus`, restores stock properties, and cleans runtime markers.

## Disclaimer

Provided **as-is**, without **any warranty**. **Use at your own risk. Don't blame me.** If international diplomacy collapses over a Bluetooth codec negotiation, I will still laugh at you.
