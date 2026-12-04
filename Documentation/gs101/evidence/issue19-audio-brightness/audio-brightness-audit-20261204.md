# Issue #19 Audio (PulseAudio/BlueZ/USB-C) & SimpleDRM Display Brightness Audit (2026-12-04)

**Date**: 2026-12-04
**Target Hardware**: Google Pixel 6 Pro (`raven`, Tensor GS101 SoC, `mb010`)
**Issue**: [#19](https://github.com/omnipha/linux-google-gs101/issues/19)

## 1. Audio Subsystem

1. **Internal speakers / handset audio limitation (verified in reference DT)**:
   - Pixel 6 Pro (`gs101-raven-audio.dtsi` / `gs101-slider-audio.dtsi`) routes the `cs35l41` smart amps and `cs40l2x` codecs behind Google's AoC DSP (`aoc_snd_card`, proprietary DSP firmware/IPC), which is not upstream in mainline GS101 (`gs101-overlay-anchors.dtsi:37`). `/proc/asound/cards` reports `--- no soundcards ---` without AoC.
2. **Working Audio Paths (BlueZ A2DP + USB-C UAC)**:
   - Installed `pulseaudio-utils-17.0-r10` (`pactl`), `alsa-utils-1.2.16-r0`, `alsa-ucm-conf` on live `mb010`.
   - Verified `pulseaudio` 17.0 daemon running (`PID 5007`, `/run/user/10000/pulse/native`) with `module-udev-detect`, `module-bluetooth-policy`, `module-bluetooth-discover`, `module-bluez5-discover`, `module-alsa-card`, and `auto_null` fallback sink.
   - Built and packaged `snd-usb-audio.ko.zst` + `snd-usbmidi-lib.ko.zst` (`CONFIG_SND_USB_AUDIO=m`) in fresh `cand29-modules` (`/lib/modules/7.3.0-rc6-gs101/kernel/sound/usb/`) and refreshed `endimage-live-20261202-4k-fixed.img`.

## 2. Display Brightness & Blanking (`simpledrm`)

1. **Hardware backlight scope**:
   - Active display driver is `simple-framebuffer` (`simpledrm` on `/dev/dri/card0`, bootloader `cont_splash_mem`); upstream mainline GS101 has no DECON/DSIM MIPI-DSI driver for `samsung,s6e3hc3`, so `/sys/class/backlight` is empty.
2. **Wayland gamma protocol check on `phoc`**:
   - Tested `gammastep -m wayland -o -O 5500 -b 0.7:0.7 -v` against live `phoc` (`wayland-0`): `Warning: 1/1 output(s) do not support gamma adjustment` (`simpledrm` exposes no KMS CRTC gamma LUT).
3. **Working power/blanking controls**:
   - `/sys/class/graphics/fb0/blank` (`0` wake / `1` blank) and `gpio-keys` hardware Power/Volume keys work for display blank/wake.
