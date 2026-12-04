# Issue #10 End-Image Refresh & Offline Audit (2026-12-04)

**Date**: 2026-12-04
**Target Hardware**: Google Pixel 6 Pro (`raven`, Tensor GS101 SoC, hostname `mb010`)
**Issues**: [#10](https://github.com/omnipha/linux-google-gs101/issues/10), [#17](https://github.com/omnipha/linux-google-gs101/issues/17), [#18](https://github.com/omnipha/linux-google-gs101/issues/18), [#19](https://github.com/omnipha/linux-google-gs101/issues/19)

---

## 1. Offline `endimage-live-20261202-4k-fixed.img` & `cand29-debug-shell` Build

Updated [`Documentation/gs101/tests/repack-endimage-4k.sh`](../../tests/repack-endimage-4k.sh) to:
- Sync fresh `7.3.0-rc6-gs101` kernel modules + uncompressed `extra/` overrides (`bcmdhd`, `hci_uart`, `btbcm`, `btqca`, `bluetooth`, `rfcomm`, `hidp`, `panfrost`, `gpu-sched`, `pci-exynos`, `cfg80211`, `rfkill`, `s6sy761_core`, `s6sy761_spi`) + `depmod`, removing stale `.bak`/`.orig`/duplicate crypto modules.
- Install `regulatory.db` + `regulatory.db.p7s` into `/lib/firmware/`.
- Sync `11-wlan0-ssh.nft` (SSH + mDNS + LLMNR over `wlan0`), `90-mdns.conf` (`MulticastDNS=yes`, `LLMNR=yes`), and remove residual `sys-subsystem-net-devices-wlan0.device.wants/wlan0-up.service`.
- Update `MINDSTORMS.nmconnection` networking settings (`cloned-mac-address=00:90:4C:8F:C6:85`, `dhcp-client-id=mac`, `dhcp-hostname=mb010`, `dhcp-send-hostname=1`, `mdns=2`, `llmnr=2`) while preserving the existing live PSK (no PSK in git).

### Artifact Inventory & Audit Results

- **4K GPT End-Image**: `/home/gregor/phone-second-life-data/mb010/image-snapshots/endimage-live-20261202-4k-fixed.img` (`5,368,709,120` B)
  - SHA256: `cda67bf46ebfb853cc23c2039e9d5a3c88461763f965070aec755369b05686b5`
  - Offline Audit (`audit-endimage.sh`): **`PASS=8 WARN=1 FAIL=0`** (`SIG4K=True`, `SUBPARTS_OK=true`, `E2FSCK_P1=clean`, `E2FSCK_P2=clean`, `OVERLAY_MISSING=0`, `OVERLAY_DIFF=0`, `NM_PSK_PRESENT=true`, `BT_INIT_COMPLETE=true`, `WLAN0_UP_DEVICE_WANT=false`, `MOD_BAD=0`). Remaining warning: historical `1049 MiB` journal size.
- **`cand29-debug-shell` Boot Pair** (preserves `cand28` 60 s auto-continue debug-shell escape hatch; updates kernel with `soc-gs` ACPM RX-drain port + `max77759` charger sync + `syscon-reboot` cold reboot fix + `CONFIG_CPU_FREQ_DEFAULT_GOV_PERFORMANCE=y`, 2-FDT `gs101-raven.dtb` with native `samsung,s6sy791` touch + `max77759` DT wiring, and matched initramfs modules):
  - `boot.img`: `12882bd2c96034536d577869c16fd2122ead828538ec26ebc99938ace352de0d`
  - `vendor_boot.img`: `0cfd8c04888411b85e912e63409d4b8cbfc0174263b543c118719c987e0b5828`
- **`cand27` Overlay Bundle**:
  - `cand27/SHA256SUMS`: `49` entries verified **OK**
  - `cand27-rootfs.tar.gz` (`--owner=0 --group=0 --numeric-owner --sort=name`, `93` entries, `2,907,824` B): `02aa760c5a134fb927ba107473311c10e82289aa04b3625d1e835dbaf341e028`
- **Combined Flash Script (`--check` verified `rc=0`)**: [`Documentation/gs101/tests/flash-cand29-all.sh`](../../tests/flash-cand29-all.sh) (`boot_a` + `vendor_boot_a` + `userdata`).

---

## 2. Blocker Recorded During Flash Transition

Attempting `sudo reboot bootloader` from `cand28` (kernel `#17`, which predates commit `7bb4776fb`) invoked `REBOOT_COLD` instead of `REBOOT_WARM` and triggered the documented `PAD_CTRL_PWR_HOLD=0` USB wedge (`usb 1-1: device descriptor read/64, error -71`, `unable to enumerate USB device`), blocking automated entry into fastboot until hardware key reset (`Power + Vol-Down`). Once fastboot is entered, run `./Documentation/gs101/tests/flash-cand29-all.sh` and capture the Phosh `text-scaling-factor=1.5` screenshot (`grim`).
