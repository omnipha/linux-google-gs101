# Issue #22 Resolution: GS101 `devinfo` A/B `markBootSuccessful` & 5x Mixed Reboot Verification (2026-12-04)

## 1. Root Cause Analysis
- On Google Pixel 6 Pro (`raven`, Tensor GS101), `ABL` tracks per-slot A/B boot health in `/dev/disk/by-partlabel/devinfo` (`/dev/sdd1`, `8192` bytes) under `DEVI` header v3.15 (`magic=0x49564544`, `ver=3.15`):
  - `slots[0]` (`_a`) lives at byte offset `0x0030..0x0033` (`retry_count`, flags bitfield: `bit 0` `unbootable`, `bit 1` `successful`, `bit 2` `active`, `bit 3` `fastboot_ok`, `unused[2]`).
  - `slots[1]` (`_b`) lives at byte offset `0x0034..0x0037`.
- Verified empirically across a 1-reboot byte-for-byte diff (`diff_count=1` across all 8192 bytes):
  - `offset 0x0030: 0x02 -> 0x01` (every boot with `successful=0` decrements `retry_count` in `devinfo` by 1).
  - Once `retry_count` reaches `1` with `successful=0`, subsequent Linux warm resets (`sudo reboot`, `systemctl reboot`, `reboot -f`, `sysrq-b`) are intercepted by `BL1` into fastboot (`18d1:4ee0`, `enter-reason: BL1 requested`, `slot-retry-count:a: 1`, `slot-successful:a: no`), whereas `fastboot reboot` performs a one-shot boot and `fastboot flash boot_a` resets `retry_count` to `3`.

## 2. Redacted `devinfo` Hex Diff (`0x0030..0x003f` Only; No Device Identifiers)
Full host-side byte backup saved strictly outside git (`/home/gregor/phone-second-life-data/mb010/backups/devinfo-backup-20261204.bin`, sha256 `6fde002dfb0c8fbd624aef12284a0dc7df5ca8911d7be3bf376d12e1e8ae2c05`).

```text
BEFORE 0x30..0x3f: 01 0c 00 00 02 03 00 00 00 00 00 00 00 00 00 00
BEFORE slot_a:     retry=1 unbootable=0 successful=0 active=1 fastboot_ok=1
AFTER  0x30..0x3f: 03 0e 00 00 02 03 00 00 00 00 00 00 00 00 00 00
AFTER  slot_a:     retry=3 unbootable=0 successful=1 active=1 fastboot_ok=1
```
- Offline idempotency & surgical bounds test (`cmp -l` against backup): only bytes `0x0030` (`retry`) and `0x0031` (`flags`) changed; calling `gs101-bootctrl mark-successful` when already `030e0000` performs zero writes.

## 3. Implementation & 5x Mixed-Path Reboot Verification
- Added [`gs101-bootctrl`](file:///home/gregor/github_repos/linux-google-gs101/Documentation/gs101/rootfs/usr/local/bin/gs101-bootctrl) (`status` / `mark-successful`) and [`gs101-mark-boot-successful.service`](file:///home/gregor/github_repos/linux-google-gs101/Documentation/gs101/rootfs/etc/systemd/system/gs101-mark-boot-successful.service) enabled in `multi-user.target.wants`, wired into [`repack-endimage-4k.sh`](file:///home/gregor/github_repos/linux-google-gs101/Documentation/gs101/tests/repack-endimage-4k.sh) and [`audit-endimage.sh`](file:///home/gregor/github_repos/linux-google-gs101/Documentation/gs101/tests/audit-endimage.sh).
- Full 5-cycle mixed-path reboot log: [`reboot-5x-devinfo-20261204.log`](file:///home/gregor/github_repos/linux-google-gs101/Documentation/gs101/evidence/reboot-5x-devinfo-20261204.log) (`0` fastboot fallbacks; `ABL` preserved `slot_a` `raw=030e0000` `retry=3 successful=1` across every boot):
  1. `sudo reboot` -> USB disc `+16s`, enum `+37s` (`18d1:d001`), SSH `+102s`, `SERVICE=active`, `raw=030e0000`, `PHOSH=active`, `SPAM=0`, `ACPM=0`.
  2. `systemctl reboot` -> USB disc `+14s`, enum `+35s`, SSH `+101s`, `SERVICE=active`, `raw=030e0000`, `PHOSH=active`, `WLAN0=192.168.178.151/24`, `SPAM=0`, `ACPM=0`.
  3. `/sbin/reboot -f` -> USB disc `+9s`, enum `+30s`, SSH `+95s`, `SERVICE=active`, `raw=030e0000`, `PHOSH=active`, `SPAM=0`, `ACPM=0`.
  4. `sysrq-b` (after `remount,ro /boot`) -> USB disc `+7s`, enum `+22s`, SSH `+88s`, `SERVICE=active`, `raw=030e0000`, `PHOSH=active`, `SPAM=0`, `ACPM=0`.
  5. `sudo reboot` -> USB disc `+16s`, enum `+37s`, SSH `+102s`, `SERVICE=active`, `raw=030e0000`, `PHOSH=active`, `SPAM=0`, `ACPM=0`.
- Updated 4K end-image (`endimage-cand30-4k.img`) SHA256: `0bb7ad2d3f98dfa9d6f163d4649959725806be90f41366a8850484f12c55a4ea`.
