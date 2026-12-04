# Issue #19 Audio (PulseAudio/BlueZ/USB-C) & SimpleDRM Display Brightness Audit (2026-12-04)

**Date**: 2026-12-04
**Target Hardware**: Google Pixel 6 Pro (`raven`, Tensor GS101 SoC, `mb010`)
**Issue**: [#19](https://github.com/omnipha/linux-google-gs101/issues/19)

## 1. Audio Subsystem

1. **Internal speakers / handset audio limitation (verified in reference DT)**:
   - Pixel 6 Pro (`gs101-raven-audio.dtsi` / `gs101-slider-audio.dtsi`) routes the `cs35l41` smart amps and `cs40l2x` codecs behind Google's AoC DSP (`aoc_snd_card`, proprietary DSP firmware/IPC), which is not upstream in mainline GS101 (`gs101-overlay-anchors.dtsi:37`). `/proc/asound/cards` reports `--- no soundcards ---` without AoC.
2. **USB-C Audio & BlueZ A2DP Readiness (`cand30` Image + Live)**:
   - Installed `pulseaudio-utils-17.0-r10` (`pactl`), `alsa-utils-1.2.16-r0` (`aplay`), and `alsa-ucm-conf-1.2.16.1-r1` both on live `mb010` and offline into `endimage-cand30-4k.img` (via `apk.static --no-scripts`, plus `sound.target.wants/{alsa-restore,alsa-state}.service`).
   - Verified `pulseaudio` 17.0 running (`PID 5007`, `/run/user/10000/pulse/native`) with `module-udev-detect`, `module-bluetooth-policy`, `module-bluetooth-discover`, `module-bluez5-discover`, `module-alsa-card`, and `auto_null` sink.
   - Added [`etc/pulse/default.pa.d/90-gs101-audio.pa`](../../rootfs/etc/pulse/default.pa.d/90-gs101-audio.pa) (`load-module module-switch-on-connect`) and verified `/usr/lib/pulseaudio/modules/module-switch-on-connect.so` is present in the image so newly attached USB-C UAC and BlueZ A2DP sinks activate automatically.
   - Built and packaged `snd-usb-audio.ko.zst` + `snd-usbmidi-lib.ko.zst` (`CONFIG_SND_USB_AUDIO=m`) inside `cand30` `/lib/modules/7.3.0-rc6-gs101/kernel/sound/usb/`.

## 2. Display Brightness, Blanking, & Keyboard Layout (`simpledrm`)

1. **Hardware backlight scope (`android-kernel-gs` reference check)**:
   - `samsung,s6e3hc3` panel in `gs101-raven-display.dtsi` has only `vddd` and `vci` regulators; brightness is MIPI-DSI DCS `0x51` inside DECON/DSIM (not upstream). Active driver is `simple-framebuffer` (`simpledrm`), so `/sys/class/backlight` is empty and `gammastep` reports `1/1 output(s) do not support gamma adjustment`.
2. **SimpleDRM display blank/wake control (`cand30`)**:
   - Added [`etc/udev/rules.d/90-fb-blank-perm.rules`](../../rootfs/etc/udev/rules.d/90-fb-blank-perm.rules) (grants `video` group `0664` access to `/sys/class/graphics/fb0/blank`) and [`usr/local/bin/gs101-display`](../../rootfs/usr/local/bin/gs101-display) (`on` / `off` / `toggle` / `status` for `fb0/blank` + `/sys/class/drm/card0-Unknown-1` state).
3. **Keyboard layout & Squeekboard OSK (`cand30`)**:
   - Added [`etc/dconf/db/local.d/02-keyboard-audio`](../../rootfs/etc/dconf/db/local.d/02-keyboard-audio) setting `sources=[('xkb', 'us')]` and `screen-keyboard-enabled=true`, and recompiled [`etc/dconf/db/local`](../../rootfs/etc/dconf/db/local).
