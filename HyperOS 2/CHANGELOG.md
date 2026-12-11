# Changelog

## v1.1.0
- **Guard daemon, single-source lock & mode isolation:** Added the `A2dpHelperMain` guard daemon enforcing **1 active Source device (phone)** at a time in `SINK` and `CONCURRENT` modes (automatically unlocking paired phones when disconnected), strict `SOURCE`/`SINK`/`CONCURRENT` profile isolation (while allowing **multiple headphones**), stale audio focus reset, and Binder recovery.
- **Chimes, Always Searchable & defaults:** Fresh installs default to `SINK` mode with `Always Searchable: OFF`; **Always Searchable** (`searchable` / `autopair`) and connect/disconnect chimes now work in both `SINK` and `CONCURRENT` modes.
- **WebUI redesign, stability & Diagnostics export:** Simplified WebUI cards to **`Current Mode`**, **`Sink Helper`**, and **`Connected Devices`** (names + MACs for phones or multiple headphones), added yellow `Switch to Sink` / blue `Switch to Source` buttons and conditional health alerts, fixed WebUI FD hangs & BT restart flow, and updated **`Diagnostics`** to save a full report directly to `/storage/emulated/0/Download/`.

## v1.0.3
- Enable two-way **AVRCP Absolute Volume sync** in SINK/CONCURRENT mode (`bluetooth.profile.avrcp.controller.enabled=true`, `avrcp.target.enabled=false`, plus `persist.bluetooth.avrcp.*`), while keeping `avrcp.target.enabled=true` in SOURCE mode.
- Allows mobile and tablet volume sliders to stay synchronized (with Control Center / volume bar updates and full-scale A2DP audio) when the source device negotiates Absolute Volume.
- Display AVRCP role properties and volume handler strategy in `status` output.

## v1.0.2
- Add in-module update support (`updateJson`) for root managers.
- No functional changes to audio switching behavior.

## v1.0.1
- WebUI: dynamic toggle label (Toggle Sink / Toggle Source) and simplified Restart button.
- Removed unused SBC-forcing/interop handling and related dead code.
- Documentation and installer text cleanup.

## v1.0.0
- Initial stable release for Redmi Pad (yunluo, 22081283G) on HyperOS 2 (MTK, Android 15).
- A2DP SOURCE/SINK switching with WebUI, Action button, and CLI.
