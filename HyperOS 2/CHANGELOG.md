# Changelog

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
