# Changelog (HyperOS 4 / Android 17)

## v2.2.0
- **Live `[Codec]` badge in WebUI & `status`:** Parses `AVDTP Stack State` (plus `A2dpStateMachine` fallback across Source, Sink, and Concurrent modes) in `show_status()` and renders the active negotiated codec pill (e.g. `[Opus]`, `[AAC]`, `[SBC]`, `[LDAC]`, `[LHDCv5]`, `[aptX]`) next to each connected device chip in the WebUI.
- **Opus A2DP Sink decoding (`SINK` & `CONCURRENT` modes):** Enables `persist.bluetooth.opus.enabled=true` while in `SINK`/`CONCURRENT` modes so Opus-capable sources automatically negotiate Opus (falling back seamlessly to AAC/SBC for sources without Opus), sets `persist.bluetooth.disable.mihc=true` only in `CONCURRENT` mode so both Source and Sink Opus fit within `AVDT_NUM_SEPS=12`, and restores stock `persist.bluetooth.disable.mihc=false` and `persist.bluetooth.opus.enabled=false` in `SOURCE` mode.
- **Preserved future Source Opus hook (`ENABLE_SOURCE_OPUS=0`):** Keeps the dynamic tablet-side Source Opus patch infrastructure (`_find_source_opus_patch`, `$PATCHED_SRC_JNI`) intact inside `common.sh` / `uninstall.sh` gated off by default (`ENABLE_SOURCE_OPUS=0`) so Bluetooth headphones keep stock high-bitrate LDAC/LHDC/aptX/AAC/SBC priority cleanly.

## v2.1.1
- **WebUI colors & card copy:** Applied a consistent mode color scheme across pills, cards, and action buttons (**Blue** = `SOURCE`, **Green** = `SINK`, **Yellow** = `CONCURRENT`), highlighted **`Always Searchable: ON`** in translucent red, and simplified **`Helper Guard`** / **`Current Mode`** labels to neutral device terminology.
- **Refined `Activity Log`:** Shows a concise per-component status checklist (`Current Mode`, `Always Searchable`, `Helper Guard`, `Audio Focus Overlay`, `Native Sink Patch`, `A2DP Profiles`, `AVRCP Volume Sync`, `Connected Devices`) followed cleanly by the latest **`Startup & Runtime Logs`** from mode activation through `guards active`.
- **Deduplicated status & full Diagnostics capture:** Removed duplicate `sink active peer:` / repeated `Active Device =` lines from `status`, extended boot helper PID confirmation to 3s, and upgraded **`Diagnostics`** to include full trimmed module/helper logs, Bluetooth profile/bonded state sections, audio focus stack, cross-process logcat (`main,system`), and clean pipe redirection to `/storage/emulated/0/Download/` without SELinux Binder denials.

## v2.1.0
- **CONCURRENT mode mute & volume sync fixes:** Patch `libbluetooth_jni.so` (`_m_ver=4`) to enable AVRCP Cat-2/SDP/Absolute Volume in `CONCURRENT` mode (`avrcp_cat2`, `avrcp_sdp_keep`, `avrcp_s2..s6`) and block stray `RawAddress::kEmpty` calls in `set_active_peer_int` so turning on headphones while streaming from a phone no longer mutes playback.
- **Single-source lock & full mode isolation:** Strictly allow **1 connected Source device (phone)** at a time in `SINK` and `CONCURRENT` modes (automatically unlocking other paired phones on disconnect), keep phones & headphones mutually isolated in `CONCURRENT`, and allow **multiple headphones (`ROLE_SINK`)** concurrently in `SOURCE` / `CONCURRENT`.
- **Chimes, Always Searchable & defaults:** Fresh installs now start in `SINK` mode with `Always Searchable: OFF`; **Always Searchable** (`searchable` / `autopair`) works in both `SINK` and `CONCURRENT`; connect/disconnect audio chimes work reliably in both `SINK` and `CONCURRENT`.
- **WebUI redesign & Diagnostics export:** Replaced raw debug/duplicate status cards with clean **`Current Mode`**, **`Sink Helper`**, and multi-device **`Connected Devices`** (names + MACs) cards plus conditional health alerts, yellow `Switch to Sink` / blue `Switch to Source` controls, fixed SukiSU WebUI bridge/pipe FD hangs, and updated **`Diagnostics`** to save a shareable `.txt` report straight to `/storage/emulated/0/Download/`.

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
