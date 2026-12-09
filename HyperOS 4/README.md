# A2DP Sink/Source Switcher — HyperOS 4 (`yunluo`)

HyperOS 4 (Android 17 / SDK 37) Magisk / KernelSU / SukiSU / APatch module for Redmi Pad (`yunluo`).

## Build Locally

```sh
sh ./build.sh
```

Outputs `A2DP-Sink-RedmiPad-yunluo-HyperOS4-v2.0.0.zip`.

## Notes

- Uses only stock Android `/system/bin` tools (`toybox`, `cmd`, `am`, `dumpsys`, `nsenter`).
- Patches `bta_av_ssm_execute()` (`bta_av_ssm.cc:514`) from the device's stock `/apex/com.android.bt*/lib64/libbluetooth_jni.so` on-device into `/data/adb/a2dp_sink_libbluetooth_jni.so`, checking SHA-256 on updates.
- See the root [`README.md`](../README.md) for installation, CLI commands, and troubleshooting.
