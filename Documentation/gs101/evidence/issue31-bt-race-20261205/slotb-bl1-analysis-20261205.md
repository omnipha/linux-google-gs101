# Issue #31 Slot `_b` & Initramfs Bluetooth Cold-Plug Race Analysis (2026-12-05)

## 1. Live Device Partition Backup & Slot `_b` Staging (`mb010`)

- Untouched slot `_b` partitions (`boot_b` -> `/dev/sda21`, `vendor_boot_b` -> `/dev/sda19`, `devinfo` -> `/dev/sdd1`) were backed up outside git with verified `SHA256SUMS`.
- `cand31-final` images were streamed to slot `_b` over root SSH and verified bit-for-bit on readback:
  - `boot_b`: `0af02e47020aa60adc16d37d7ac0c79dcd666e2c3bd7961f5471cab2a9f4aeba`
  - `vendor_boot_b`: `01caf0a083c10accb8c793dbe8fb4ef0f25ed08c390f2b5fed1e09c81503bd96` (rebuilt with `etc/modprobe.d/99-gs101-bt-defer.conf` and `etc/modules-load.d/bluetooth.conf` injected inside `vendor_ramdisk00`)
- Slot `_a` (`cand30` `#31`, `7.3.0-rc6-gs101`) remains untouched as the working fallback (`172.16.42.1` USB SSH and `192.168.178.151` WLAN).

## 2. Root Cause 1 (Fixed Offline & on Slot `_b`): Initramfs Early `hci_uart` Load

- Live `journalctl -b` analysis on `cand30` showed that even after removing `hci_uart` from `/etc/modules-load.d/bluetooth.conf` and installing `/etc/modprobe.d/99-gs101-bt-defer.conf` on `/` (rootfs), `hci_uart` still loaded during initramfs (`Dec 05 13:01:07`: `initramfs version: 3.12.7-r0` -> `hci_uart_bcm serial0-0` -> `firmware Patch file not found` -> `Opcode 0x140c failed: -16`) before `systemd-modules-load.service` / `switch_root`.
- Inspecting `vendor_boot.img`'s `vendor_ramdisk00` CPIO showed it bundles `usr/lib/modules/7.3.0-rc6-gs101/kernel/drivers/bluetooth/hci_uart.ko.zst`, `usr/bin/modprobe -> ../bin/kmod`, and `etc/mdev.conf` (`@modprobe -q -b "$MODALIAS"`), without `etc/modprobe.d/99-gs101-bt-defer.conf`.
- Updated `Documentation/gs101/tests/build-cand31-final-boot.sh`, `repack-endimage-4k.sh`, `audit-endimage.sh` (`PASS=25 WARN=0 FAIL=0`), `Documentation/gs101/rootfs/etc/modules-load.d/bluetooth.conf`, rebuilt `cand31-final/vendor_boot.img` and `endimage-cand31-final-4k.img`, and wrote the updated `vendor_boot.img` to `vendor_boot_b`.

## 3. Root Cause 2 (Hardware/Firmware Gate): Why `devinfo`-Only Slot `_b` Switch Reverted to `_a`

- Updating `/dev/disk/by-partlabel/devinfo` alone (`0x30: 030a0000`, `0x34: 030c0000`; see [`slotb-boot1.log`](file:///home/gregor/github_repos/linux-google-gs101/Documentation/gs101/evidence/issue31-bt-race-20261205/slotb-boot1.log)) and rebooting returned to `slot_a` in ~15 s with `devinfo` changed to `0x30: 030e0000`, `0x34: 03080000` (see [`slotb-boot1-verify.log`](file:///home/gregor/github_repos/linux-google-gs101/Documentation/gs101/evidence/issue31-bt-race-20261205/slotb-boot1-verify.log)), while `gs101-mark-boot-successful.service` logged `already marked successful (retry=3); no write needed`.
- Read-only disassembly of live `abl_a` and `bl1_a` explained both observations:
  1. `abl_a` (`0x55a0..0x55d4`, `0x94830 -> 0x53b4`) tracks the active boot slot via UFS `bBootLunEn` (`1` = `_a`, `2` = `_b`) alongside `devinfo` when `set_active` runs.
  2. `bl1_a` (`0x1c2c..0x1cac`) queries UFS `bBootLunEn` (`bl 0x2b70`), compares it with `devinfo` `0x30`/`0x34`, and if the booted UFS Boot LUN slot lacks `FLAG_ACTIVE` (`0x04`), sets `slot_a.flags |= 0x04` (`0x0a -> 0x0e`) and clears `slot_b.flags &= ~0x04` (`0x0c -> 0x08`) before writing `devinfo` back to UFS (`bl 0x1124`).
- On the currently running `cand30` kernel (`7.3.0-rc6-gs101 #31`), `CONFIG_SCSI_UFS_BSG` is not set (`/dev/bsg/ufs-bsg0` absent), `/sys/devices/platform/soc@0/14700000.ufs/attributes/boot_lun_enabled` is read-only (`0444`), and `ufshcd_query_attr` is not exported (`__ksymtab`).
- Therefore, booting `cand31-final` (either `slot_a` via `flash-cand31-final.sh` or `slot_b` via `fastboot set_active b`) requires entering Fastboot (`18d1:4ee0`) via operator `Power + Vol-Down`; once `cand31-final` or a kernel with `CONFIG_SCSI_UFS_BSG=y` is booted, `#31` end-to-end verification on live hardware can be completed cleanly.
