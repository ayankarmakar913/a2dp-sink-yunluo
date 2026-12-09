# A2DP Sink/Source Switcher for Redmi Pad (`yunluo`)

Magisk / KernelSU / SukiSU / APatch module that lets your **Redmi Pad (`yunluo`)** switch between normal Bluetooth audio output (**SOURCE**) and Bluetooth speaker mode (**SINK**, receiving audio from phones/PCs over A2DP).

> Use at your own risk. Root-level Bluetooth stack changes can affect pairing/audio stability across ROM updates.

## Repository Structure

| Folder | Target ROM | Latest Version | Notes |
| --- | --- | --- | --- |
| [`HyperOS 2/`](./HyperOS%202) | HyperOS 2 (Android 15) | `v1.0.2` | Original property + audio-focus overlay switcher |
| [`HyperOS 4/`](./HyperOS%204) | HyperOS 4 (`OS4.0.0.x`, Android 17 / SDK 37) | `v2.0.0` | Adds on-device `libbluetooth_jni.so` fix, Binder-safe logging, self-healing overlay, fast polling, and updated WebUI |

Download the zip matching your ROM from the [Releases](https://github.com/ayankarmakar913/a2dp-sink-yunluo/releases) page.

---

## What Changed in HyperOS 4 (`v2.0.0`)

On HyperOS 4 (`OS4.0.0.6.XAKCNXM`, Android 17):
1. **Fixes the 10-second Sink disconnect (`bta_av_ssm.cc:514`)**: Xiaomi/Mediatek added a guard in `bta_av_ssm_execute()` (`"return as codec_config is null"`) that aborts `BTA_AV_STR_OPEN_OK_EVT` when `BtaAvCo::GetPeerCurrentCodec()` is `null` (which only tracks Source peers). `common.sh` patches that single 4-byte branch on-device into `/data/adb/a2dp_sink_libbluetooth_jni.so` (re-verified by SHA-256 on APEX updates) and bind-mounts it into `init` + `zygote64`/`zygote` when in **SINK**/**CONCURRENT** mode—unmounting cleanly when switching back to **SOURCE**.
2. **Fixes SELinux `Failed transaction (2147483646)`**: Captures `cmd overlay` and `am force-stop` output via shell pipe instead of passing an `adb_data_file` FD to `system_server`.
3. **Self-healing audio focus overlay**: Re-fabricates `com.android.shell:A2dpSinkFocus` automatically if stale (`STATE_NO_IDMAP`) and waits for `sys.boot_completed=1` + `OverlayManagerService` at boot.
4. **Fast switching**: Replaces blind multi-second sleeps with 1-second state polling (~6–8 seconds per toggle).

---

## Installation

1. Download the zip for your ROM from [Releases](https://github.com/ayankarmakar913/a2dp-sink-yunluo/releases):
   - HyperOS 4: `A2DP-Sink-RedmiPad-yunluo-HyperOS4-v2.0.0.zip`
   - HyperOS 2: `A2DP-Sink-RedmiPad-yunluo-v1.0.2.zip`
2. Flash it in **KernelSU / SukiSU / Magisk / APatch** and **reboot**.
3. Fresh installs default safely to **SOURCE** mode (stock Bluetooth behavior) until you enable **SINK**.

---

## Usage

You can switch modes from:
- **Root Manager WebUI** (interactive status dashboard + buttons)
- **Root Manager Action button** (toggles Sink ↔ Source)
- **Terminal / ADB (`su`)**:
  ```sh
  su -c '/data/adb/a2dp-sink-yunluo on'          # Enable SINK (tablet acts as BT speaker)
  su -c '/data/adb/a2dp-sink-yunluo off'         # Restore SOURCE (normal BT output)
  su -c '/data/adb/a2dp-sink-yunluo toggle'      # Toggle current mode
  su -c '/data/adb/a2dp-sink-yunluo restart'     # Restart Bluetooth in current mode
  su -c '/data/adb/a2dp-sink-yunluo concurrent'  # Experimental dual SOURCE+SINK props
  su -c '/data/adb/a2dp-sink-yunluo status'      # Show properties, overlay, native patch, peer
  su -c '/data/adb/a2dp-sink-yunluo diag'        # Capture diagnostics and BT/Audio logs
  ```

---

## Troubleshooting

- **Module updated before reboot**: Wait for a reboot to promote `modules_update` -> `modules` so `service.sh`, WebUI, and Action button use the updated files (the `/data/adb/a2dp-sink-yunluo` CLI wrapper also targets pending updates automatically).
- **Phone stays silent or fails to connect**:
  1. Run `su -c '/data/adb/a2dp-sink-yunluo status'` and check that `audio focus overlay: true`, `native sink patch: active`, and `A2DP Sink State: Enabled`.
  2. Toggle Bluetooth off/on on both devices or tap **Restart Bluetooth** in WebUI.
  3. Forget & re-pair the tablet on your phone if it cached old A2DP Source UUIDs.
- **Uninstalling**: Uninstall the module in your root manager and reboot; `uninstall.sh` removes `/data/adb/a2dp_sink_libbluetooth_jni.so`, disables `A2dpSinkFocus`, clears markers, and restores stock props.

---

## Tested Hardware / Environment

- **HyperOS 4 (`v2.0.0`)**: Redmi Pad (`yunluo`, MTK), `OS4.0.0.6.XAKCNXM` (Android 17 / SDK 37), KernelSU `3.0.0` + Hybrid Mount, AAC streaming verified from OnePlus 9RT 5G.
- **HyperOS 2 (`v1.0.2`)**: Redmi Pad (`yunluo`, 22081283G), HyperOS 2 (Android 15).
