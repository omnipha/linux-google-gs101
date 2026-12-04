# Issue #10 End-Image Refresh & Offline Audit (2026-12-04)

**Date**: 2026-12-04  
**Target Hardware**: Google Pixel 6 Pro (`raven`, Tensor GS101 SoC, hostname `mb010`)  
**Issues**: [#10](https://github.com/omnipha/linux-google-gs101/issues/10), [#15](https://github.com/omnipha/linux-google-gs101/issues/15), [#16](https://github.com/omnipha/linux-google-gs101/issues/16)

---

## 1. Offline `endimage-live-20261202-4k-fixed.img` Refresh & Audit

Updated [`Documentation/gs101/tests/repack-endimage-4k.sh`](../../tests/repack-endimage-4k.sh) to mirror the Issue #15 verified overlay files (`etc/modules-load.d/gs101-wifi.conf`, `etc/modprobe.d/99-issue15-no-bcmdhd.conf`, `etc/systemd/system/gs101-wifi-load.service`) alongside the Issue #14 `gs101-bt-init` fix and `0755`/`0644` (`0:0`) permissions, without touching the original `endimage-live-20261202.img` snapshot or overwriting `MINDSTORMS.nmconnection`.

- **Artifact**: `/home/gregor/phone-second-life-data/mb010/image-snapshots/endimage-live-20261202-4k-fixed.img`
- **Size**: `5,368,709,120` bytes
- **SHA256**: `4eee1a6db43b97f69a2e7d632b9a29620209e8c5f3142cab978f4e98e6706c34`
- **Offline Audit (`audit-endimage.sh`)**: `PASS=8 WARN=2 FAIL=0`
  - `SIG4K=True`, `HDR4K_CRC=True`, `PTAB4K_CRC=True`, `BAK4K_HDR=True`, `BAK4K_PTAB=True`
  - `SUBPARTS_OK=true`, `FDISK_PART_COUNT=2`, `E2FSCK_P1=clean`, `E2FSCK_P2=clean`
  - `P1_NONROOT=0`, `FSTAB_OWNER=0:0`, `ETC_BAD_PERM=0`, `MOD_BAD=0`, `FW_NONROOT=0`
  - `BT_INIT_COMPLETE=true`, `OVERLAY_MISSING=0`, `OVERLAY_DIFF=0`, `NM_PSK_PRESENT=true`
  - Remaining non-fatal warnings: residual `sys-subsystem-net-devices-wlan0.device.wants/wlan0-up.service` in historical snapshot and `1049 MiB` journal size.
- **`cand27` Overlay Bundle**:
  - `cand27/SHA256SUMS`: `33` entries verified **OK**
  - `cand27-rootfs.tar.gz` (`--owner=0 --group=0 --numeric-owner --sort=name`, `73` entries, `1,836,217` B): `37b53995e4cf7218ff4a342c2d45c306a35bf20051c0b30494ab2cd1d8c89f4e`

---

## 2. Live Device State (`mb010`, Boot Pair `cand28-debug-shell` v2)

- Currently running `cand28-debug-shell` v2 (`boot_a`: `4c172f54...`, `vendor_boot_a`: `ea14e7dd...`, kernel `#17`, 60 s unattended auto-continue self-recovery verified `+60.1 s` to SSH).
- Verified active after unattended auto-continue boot: `systemctl is-system-running = running`, `hci0 UP RUNNING PSCAN`, `s6sy761` touch (`spi0.0`), `panfrost` (`renderD128`), `seatd` + `phoc` + `phosh` + `squeekboard`, `fb0/blank = 0`, `sshd`, `unudhcpd@usb0`, `gs101-nat`, `nftables`, `RuntimeWatchdogSec=30s`.

---

## 3. Remaining Gates for Issue #10

1. **Issue #16 (`bcmdhd` <-> `exynos-acpm-protocol`)**: `bcmdhd` is currently contained via `99-issue15-no-bcmdhd.conf` (`blacklist bcmdhd`); `wlan0` bring-up requires resolving Issue #16.
2. **Owner Visual Acceptance**: Visual confirmation of `text-scaling-factor=1.5` on the Phosh display.
3. **Final Non-Debug Boot Pair Flash**: Flashing final non-debug `boot_a` + `vendor_boot_a` (and `userdata` only after explicit `/home/user` backup if ever deployed from snapshot) after Issue #16 and owner sign-off.
