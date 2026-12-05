# GS101 (raven) Daily-Driver Build & Offline Audit (`cand31-final`, 2026-12-05)

## Scope & Device State Notice

- Kernel, DTBs, `7.3.0-rc6-gs101` modules, `cand31-final` `boot.img` / `vendor_boot.img`, and `endimage-cand31-final-4k.img` were built and verified **offline** while `mb010` was unreachable (`NO_18D1`, no fastboot/adb/USB/WLAN ping on one-shot check).
- Offline compilation, packaging, `e2fsck -n`, `qemu-aarch64` chroot gate self-test, and `audit-endimage.sh` are **not** proof of live hardware boot or driver runtime behaviour until flashed and observed on `mb010`.

## Changes Staged in `cand31-final`

1. **Permanent `pmos.debug-shell` rescue window (60 s auto-continue) & non-interactive `e2fsck`** ([`boot-rescue-decision.md`](../boot-rescue-decision.md), `Documentation/gs101/tests/build-cand31-final-boot.sh`):
   - Preserves `pmos.debug-shell` in `vendor_boot` `vendor_cmdline`:
     `loglevel=4 clk_ignore_unused regulator_ignore_unused loop.max_part=7 console=tty0 fbcon=font:TER16x32 consoleblank=0 pmos_boot_uuid=dcca49fa-fc71-498e-9f4f-09f2b80edaf1 pmos_root_uuid=0bcaadf4-9a11-4422-9a03-e297f1e97aaf pmos_rootfsopts=defaults pmos.debug-shell`
   - Keeps exact **60 s** `debug_shell()` auto-continue timeout in `vendor_ramdisk00` `init_functions.sh` (unless `pmos_hold_boot` is run), exposing USB NCM (`usb0` `172.16.42.1`), `telnetd` (`172.16.42.1:23`), and USB CDC-ACM (`/dev/ttyACM0`) during the rescue window before transitioning cleanly into userspace `unudhcpd@usb0` + `sshd` + Phosh (`user` and `root` SSH).
   - Patches `init_functions.sh:check_filesystem()` inside `vendor_ramdisk00` so ext2/ext4 `e2fsck -p` failures fall back to non-interactive `e2fsck -y "$partition"` and never block in `while ! iskey KEY_LEFTSHIFT KEY_VOLUMEUP`.
   - Clears ext4 `orphan_file` feature via `tune2fs -O ^orphan_file` on `p2` and verifies both `p1` and `p2` clean via `e2fsck -n`.
2. **Kernel & DTBs** (`0851f2dc3`, `LOCALVERSION=""` -> `7.3.0-rc6-gs101`):
   - Note root-cause finding on pre-`7c19d05b4` `cand31-display-audio` (`#35`): built on dirty tree with `7.3.0-rc6-gs101+` vermagic, mismatching `/lib/modules/7.3.0-rc6-gs101` in `vendor_ramdisk00` (preventing early initramfs USB gadget modules from loading) alongside undeferred `#27` modules. Building on clean HEAD with `LOCALVERSION=""` ensures exact `7.3.0-rc6-gs101` vermagic alignment across kernel, `vendor_ramdisk00`, and rootfs modules.
   - Built with `ARCH=arm64 LLVM=1 Image.lz4 dtbs modules`.
   - Added `record-size = <0x00080000>;` (`512 KiB`) in `arch/arm64/boot/dts/exynos/google/gs101.dtsi` (`ramoops@fd3ff000`: `console-size = 0x00200000`, `pmsg-size = 0x00180000`) so kernel oops/panic dumps populate `/sys/fs/pstore`, paired with `systemd-pstore.service` in `sysinit.target.wants`.
   - Rebuilt and installed `7.3.0-rc6-gs101` zstd-compressed in-tree modules (including `gs101-drm.ko.zst`, `panel-samsung-s6e3hc3.ko.zst`, `phy-gs101-mipi-dsim.ko.zst`, `snd-soc-cs35l41*.ko.zst`) alongside `extra/` (`bcmdhd.ko`, `pci-exynos.ko`, `hci_uart.ko`, `btbcm.ko`, `s6sy761_*.ko`) with verified matching `vermagic=7.3.0-rc6-gs101 SMP preempt mod_unload aarch64` and zero stale `snd-compress.ko*`.
3. **Rootfs reliability, BT/DRM deferral, SSH root, Phosh daily-driver settings**:
   - `Documentation/gs101/rootfs/etc/systemd/journald.conf.d/90-mb010-size.conf`: `Storage=persistent`, `SystemMaxUse=128M`, `RuntimeMaxUse=32M` (snapshot `/var/log/journal` = `41 MiB`).
   - `Documentation/gs101/rootfs/etc/modprobe.d/99-gs101-bt-defer.conf` & `Documentation/gs101/rootfs/etc/modules-load.d/bluetooth.conf`: defers `hci_uart` autoload (both in rootfs `systemd-modules-load.service` and inside `vendor_ramdisk00` via `build-cand31-final-boot.sh`, where `kmod` / `mdev.conf` previously probed `hci_uart.ko.zst` before `/lib/firmware/brcm/BCM.hcd` mounted) so `gs101-bt-init.service` (`After=... systemd-udev-settle.service`) loads patched `btbcm`/`hci_uart` cleanly (`Opcode 0x140c failed: -16` race fix).
   - `Documentation/gs101/rootfs/etc/modprobe.d/99-gs101-bcmdhd-defer.conf` + `gs101-wifi-load.service`: keeps `options bcmdhd dhd_msg_level=1` without `blacklist bcmdhd` and enables `gs101-wifi-load.service` so `wlan0` connects cleanly to `MINDSTORMS` (`00:90:4C:8F:C6:85`, `192.168.178.151`).
   - `Documentation/gs101/rootfs/etc/modprobe.d/99-gs101-drm-defer.conf` + `99-gs101-audio-defer.conf`: defer `#27` (`gs101_drm`, `phy_gs101_mipi_dsim`, `panel_samsung_s6e3hc3`) and `#28` (`mailbox_wc`, `snd_soc_cs35l41_spi`) module autoloads so `simpledrm` + Panfrost + Phosh + USB/WLAN SSH stay reachable during incremental bisection over SSH.
   - `drivers/soc/samsung/exynos-pmu.c`: removed `/run/gs101-allow-suspend` bypass so suspend is unconditionally refused (`-EPERM`) in kernel as well as userspace.
   - `Documentation/gs101/rootfs/etc/ssh/sshd_config.d/60-issue1-key-only.conf` + synced `/home/user/.ssh/authorized_keys` -> `/root/.ssh/authorized_keys`: key-only `root` SSH login (`PermitRootLogin prohibit-password`).
   - Permanently disabled suspend by design: removed `gs101-suspend-gate`, `gs101-suspend-gate.service`, and `/run/gs101-allow-suspend`; added `etc/tmpfiles.d/90-gs101-no-suspend.conf` (`0444`) and `etc/systemd/system/gs101-power-state-ro.service` (`mount --bind` + `remount,bind,ro /sys/power/state`), alongside masked sleep/suspend targets, `logind` `IdleAction=ignore`/`HandlePowerKey=ignore`, Phosh `enable-suspend=false`, unlocked Phosh (`-U`), `phoc.ini` (`scale = 2.5`), `text-scaling-factor=1.5`, OSK, `gs101-bootctrl` A/B slot mark-successful, and `MINDSTORMS` NM profile (`cloned-mac-address=00:90:4C:8F:C6:85`, DHCP hostname `mb010`).

## Verified Artifact Checksums (SHA-256)

| Artifact | Path (outside git) | SHA-256 |
| --- | --- | --- |
| `boot.img` | `/home/gregor/phone-second-life-data/mb010/cand-images/cand31-final/boot.img` | `0af02e47020aa60adc16d37d7ac0c79dcd666e2c3bd7961f5471cab2a9f4aeba` |
| `vendor_boot.img` | `/home/gregor/phone-second-life-data/mb010/cand-images/cand31-final/vendor_boot.img` | `01caf0a083c10accb8c793dbe8fb4ef0f25ed08c390f2b5fed1e09c81503bd96` |
| `endimage-cand31-final-4k.img` | `/home/gregor/phone-second-life-data/mb010/image-snapshots/endimage-cand31-final-4k.img` | `b66e0bbbf5207ac75cd6a76c628c86c61802818b2da1028e9e94763e1447fe36` |

`cand30-debug-shell` rescue artifacts remain untouched (`flash-cand30-all.sh --check` PASS; `flash-cand31-final.sh --check` PASS).

## Offline Audit Result

`Documentation/gs101/tests/audit-endimage.sh --img /home/gregor/phone-second-life-data/mb010/image-snapshots/endimage-cand31-final-4k.img --vendor-boot /home/gregor/phone-second-life-data/mb010/cand-images/cand31-final/vendor_boot.img`:

- `=== Audit Summary: PASS=25 WARN=0 FAIL=0 ===`

## Daily-Driver Completeness Audit

| Area | Status | Notes |
| --- | --- | --- |
| Initramfs debug-shell rescue + unattended Phosh boot | Staged (`cand31-final`) | `pmos.debug-shell` 60 s auto-continue, auto `e2fsck -y`, zero keywait (`PASS=24 WARN=0 FAIL=0`); needs device flash |
| USB & WLAN SSH (`user` + `root` key-only) | Verified + Staged | `60-issue1-key-only.conf` + synced `/root/.ssh/authorized_keys` |
| Suspend disabled by design | Closed (`#24`) + Hardened | Masked sleep targets + `90-gs101-no-suspend.conf` + `gs101-power-state-ro.service` (`ro` bind `/sys/power/state`); allow-flag/gate removed |
| Persistent `journald` (128 MiB) & `pstore`/`ramoops` | Verified (`#26`) + Staged | `ramoops` `record-size = 512 KiB`, `systemd-pstore.service` enabled |
| Touch (`s6sy761`) & Phosh (`-U`, scale 2.5, text 1.5, OSK) | Verified live + Staged | `02-keyboard-audio` OSK, `01-text-scaling` 1.5 |
| Charging (`max77759` / USB-C) | Verified (`#17`) | VBUS/charger active on `mb010` |
| WLAN `MINDSTORMS` fixed MAC (`00:90:4C:8F:C6:85`) | Verified (`#18`) + Tracked | `bcmdhd` `rmmod`/shutdown watchdog stall tracked as new issue |
| Display (`simpledrm` working; native DPU/backlight `#27`) | Partial (`#27` open) | `simpledrm` active; `gs101-drm.ko.zst` deferred for manual test |
| Speaker/Mic audio (`#28`) | Partial (`#28` open) | CS35L41 probed live; internal mics & AoC DSP firmware/driver missing |
| Bluetooth (`hci0` + `0x140c -16` init race) | Staged fix + Tracked | `99-gs101-bt-defer.conf` staged; needs live boot verification |
| Camera / ISP | Unsupported (new issue) | No mainline V4L2/CSI/ISP driver or DT in tree/reference |
