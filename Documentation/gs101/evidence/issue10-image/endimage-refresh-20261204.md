# Issue #10 End-Image Refresh & Offline Audit (2026-12-04)

**Date**: 2026-12-04
**Target Hardware**: Google Pixel 6 Pro (`raven`, Tensor GS101 SoC, hostname `mb010`)
**Issues**: [#10](https://github.com/omnipha/linux-google-gs101/issues/10), [#15](https://github.com/omnipha/linux-google-gs101/issues/15), [#16](https://github.com/omnipha/linux-google-gs101/issues/16)

---

## 1. Offline `endimage-live-20261202-4k-fixed.img` Refresh & Audit

Updated [`Documentation/gs101/tests/repack-endimage-4k.sh`](../../tests/repack-endimage-4k.sh) to mirror the Issue #15 + Issue #16 verified overlay files (`etc/modules-load.d/gs101-wifi.conf`, `etc/modprobe.d/99-gs101-bcmdhd-defer.conf`, `etc/systemd/system/gs101-cpufreq-performance.service`, `etc/systemd/system/gs101-wifi-load.service`, and `sysinit.target.wants/gs101-cpufreq-performance.service` + `multi-user.target.wants/gs101-wifi-load.service` symlinks; removing `etc/modprobe.d/99-issue15-no-bcmdhd.conf`) alongside the Issue #14 `gs101-bt-init` fix and `0755`/`0644` (`0:0`) permissions, without touching the original `endimage-live-20261202.img` snapshot or overwriting `MINDSTORMS.nmconnection`.

- **Artifact**: `/home/gregor/phone-second-life-data/mb010/image-snapshots/endimage-live-20261202-4k-fixed.img`
- **Size**: `5,368,709,120` bytes
- **SHA256**: `f043849a8ddd79dc26bb8d09c17bdfd980dd3cde7610c856de3ec1c1170d93de`
- **Offline Audit (`audit-endimage.sh`)**: `PASS=8 WARN=2 FAIL=0`
  - `SIG4K=True`, `HDR4K_CRC=True`, `PTAB4K_CRC=True`, `BAK4K_HDR=True`, `BAK4K_PTAB=True`
  - `SUBPARTS_OK=true`, `FDISK_PART_COUNT=2`, `E2FSCK_P1=clean`, `E2FSCK_P2=clean`
  - `P1_NONROOT=0`, `FSTAB_OWNER=0:0`, `ETC_BAD_PERM=0`, `MOD_BAD=0`, `FW_NONROOT=0`
  - `BT_INIT_COMPLETE=true`, `OVERLAY_MISSING=0`, `OVERLAY_DIFF=0`, `NM_PSK_PRESENT=true`
  - Remaining non-fatal warnings: residual `sys-subsystem-net-devices-wlan0.device.wants/wlan0-up.service` in historical snapshot and `1049 MiB` journal size.
- **`cand27` Overlay Bundle**:
  - `cand27/SHA256SUMS`: `34` entries verified **OK**
  - `cand27-rootfs.tar.gz` (`--owner=0 --group=0 --numeric-owner --sort=name`, `76` entries, `1,836,521` B): `94eb04267d2c3445f51a8d0b01292c892d6c52df3242cb0055edc0a781a6f3a2`

---

## 2. Live Device State (`mb010`, Boot Pair `cand28-debug-shell` v2)

- Currently running `cand28-debug-shell` v2 (`boot_a`: `4c172f54...`, `vendor_boot_a`: `ea14e7dd...`, kernel `7.3.0-rc6-gs101 #17`, 60 s unattended auto-continue self-recovery verified).
- Verified across an unattended warm reboot + continuous `64.6 min` (`3889.73 s`) monitor ([Issue #16 Evidence](../issue16-acpm-wifi/acpm-dvfs-bcmdhd-fix-20261204.md)):
  - `systemctl is-system-running = running`
  - `gs101-cpufreq-performance.service` (`policy0/4/6 = performance`, `total_trans = 623/357/441` static)
  - `gs101-wifi-load.service`: `bcmdhd` active, `wlan0:connected:MINDSTORMS`, `ping -I wlan0 -c 5 -W 2 1.1.1.1` `5/5 received` (`0%` loss, `10.993/17.900/30.536 ms`)
  - `gs101-bt-init.service`: `hci0 UP RUNNING PSCAN`
  - `0` `exynos-acpm-protocol` timeouts, `batt_temp=220` (`22.0 C`), `s6sy761` touch (`spi0.0`), `panfrost`, `phoc` + `phosh`, `sshd`, `RuntimeWatchdogSec=30s`.

---

## 3. Remaining Gates for Issue #10

1. **Owner Visual Acceptance**: Visual confirmation of `text-scaling-factor=1.5` on the Phosh display.
2. **Final Non-Debug Boot Pair Flash**: Flashing final non-debug `boot_a` + `vendor_boot_a` (and `userdata` only after explicit `/home/user` backup if ever deployed from snapshot) after owner sign-off.
