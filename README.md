# Omnipha Linux for Google Tensor GS101

Mainline-based Linux kernel source for Google Tensor GS101 devices. The first
bring-up target is Google Pixel 6 Pro (`raven`). This repository contains kernel
sources, not a complete bootable image or installer. A successful compile does
not demonstrate that the kernel boots or that device features work.

## Source and history

The initial source tree is identical to Nura's Tensor/Exynos Linux
[`tensor-master`](https://gitlab.nura.eco/soc/tensor-exynos/linux/-/tree/tensor-master)
commit `e8f42849a581ea8e915ad0f10c25951e696dc6b5` (Linux 7.3.0-rc6).
The imported root snapshot commit is `2b9171062b902a04d116bb907cb66b3ebb1b3d90`
with tree `f8364cb8afa1bb9853f2d3db2391df137f031d64`, the same Git tree as the
upstream commit. This import is a new root commit, **not** the original commit
or the complete upstream history. The full upstream history is maintained at
the source URL; obtain it separately when reviewing authorship or changes.

Development in this repository is on the `main` branch. Build configuration,
reproducible commands and appropriate device packaging are tracked in
[issue #1](https://github.com/omnipha/linux-google-gs101/issues/1).
The external Tensor tree has a Raven device tree, but source presence does not
establish working hardware support.

## Current status and safety

Status measured on the device 2026-12-01 (kernel `7.3.0-rc6-gs101 #17`, boot_a `cand26-boot.img` `4c172f54…`, vendor_boot_a `cand26-vendor_boot.img` `1d3f3a7e…`):

| Function | State | Evidence |
| :--- | :--- | :--- |
| Boot into Phosh | Works, unattended, 13 h uptime without reset | `systemctl is-system-running` = `running`, phoc/phosh up since 09:47 |
| Touch | Works (`s6sy761`, `event1`) | `touch-bind.service` active; DT node on the device is `sec,sec_ts` on `spi0.0`, bound via `driver_override` |
| Wi-Fi (BCM4389, `bcmdhd`) | Works, reboot-persistent | `wlan0` connected, gateway ping 3–6 ms, Internet via NAT |
| GPU (Panfrost) | Works, closed in #11 | phoc `gles2` on `renderD128`, Mesa 26.3.1 panfrost |
| Bluetooth | **Broken** (`hci0` DOWN, `command 0xfc18 tx timeout`, `BCM: Reset failed`) | present on every boot since 2026-11-30 20:13; tracked as a separate regression issue |
| NAT / Internet | Works | host -> usb0 -> wlan0, ICMP/TCP/80/DNS measured |
| Final image | Not built; `cand27` is a rootfs overlay only, not flashed | #10 open |

Boot evidence and artifact hashes: [`Documentation/gs101/raven-boot-failure-analysis.md`](Documentation/gs101/raven-boot-failure-analysis.md). The display scanout is still `simpledrm` (bootloader framebuffer); there is no `exynos_drm` DPU driver in this tree. Image composition is tracked in [`Documentation/gs101/image-build-manifest.md`](Documentation/gs101/image-build-manifest.md). Before any device boot or flash test, obtain explicit operator authorization and verify device identity, artifact checksums, partition/slot targets, backups and the device-specific recovery path.

The framebuffer console path is proven on the device (a `CONFIG_CMDLINE_EXTEND`-appended `console=tty0`, because the bootloader strips every `console=` token; 16x32 font, getty login prompt on the panel), see [`Documentation/gs101/raven-display-console.md`](Documentation/gs101/raven-display-console.md).

Do not commit private keys, passwords, serial numbers, device dumps, proprietary
firmware blobs or other private data. Follow the kernel licensing notices in
[`COPYING`](COPYING) and the individual source files.
