# Issue #31 Verification Status & Flash Blocker (`2026-12-05`)

## Summary

- **Verdict**: `PACKAGE_BLOCKED #31` (cannot enter `18d1:4ee0` fastboot via software from running `cand30` Linux without physical key press).
- **Root-cause confirmation on live `mb010` (`#31`, `7.3.0-rc6-gs101`)**:
  - Live `/etc/modprobe.d/99-gs101-bt-defer.conf` is absent on the `cand30`-recovered device; `/proc/version` is `Linux version 7.3.0-rc6-gs101 #31 SMP PREEMPT Sat Dec 5 01:25:58 CET 2026`.
  - Live `journalctl -b` confirms the exact two-stage cold-plug race:
    - `Dec 05 12:11:51`: initial `hci_uart` load fails `BCM: firmware Patch file not found, tried: 'brcm/BCM.hcd'` and logs `Bluetooth: hci0: Opcode 0x140c failed: -16`.
    - `Dec 05 12:11:53`: `gs101-bt-init.sh` reloads `btbcm` + `hci_uart` (`loaded ... bd_addr=AA:AA:AA:AA:AA:AA`) and succeeds with `BCM 'brcm/BCM.hcd' Patch`.

## Offline Fix Ready in `cand31-final` (`main` @ `87813c8a6`)

- `Documentation/gs101/rootfs/etc/modprobe.d/99-gs101-bt-defer.conf`: `blacklist hci_uart`
- `Documentation/gs101/rootfs/etc/systemd/system/gs101-bt-init.service`: `After=local-fs.target systemd-modules-load.service systemd-udev-settle.service`
- Offline verification (`audit-endimage.sh` + `flash-cand31-final.sh --check`): `PASS=24 WARN=0 FAIL=0`, `check` exit `0`.
- Staged SHA-256 checksums (`/home/gregor/phone-second-life-data/mb010/cand-images/cand31-final/` and `/home/gregor/phone-second-life-data/mb010/image-snapshots/`):
  - `boot.img`: `0af02e47020aa60adc16d37d7ac0c79dcd666e2c3bd7961f5471cab2a9f4aeba`
  - `vendor_boot.img`: `8b270596a6130cc46902ab73ada251b07bffaeb8ca099708ffe6cedada55af05` (`pmos.debug-shell` 60 s auto-continue preserved per `Documentation/gs101/boot-rescue-decision.md`)
  - `endimage-cand31-final-4k.img`: `0156e1fe19958f60c7529fab384a914badacdf62eef209a2805bcb92907ce2b8`

## Flash Attempt & Software Fastboot Blocker Evidence

- Executed `bash Documentation/gs101/tests/flash-cand31-final.sh --watch 240 --interval 5` at `2026-12-05T12:06:21+01:00`:
  - Log: `/home/gregor/phone-second-life-data/mb010/flash-scripts/flash-cand31-final-20261205-120621.log`
  - Exit code `2`: `ERROR: No fastboot device present.` (`+0s` SSH `systemctl reboot --reboot-argument=bootloader`, followed by `+35s..+235s` debug-shell `reboot bootloader` retries over `172.16.42.1:23`, no `18d1:4ee0` enumerated).
- Earlier software fastboot attempts on the same `cand30` build also returned to Linux (`18d1:d001`) instead of `18d1:4ee0`:
  - `busctl SetRebootParameter s "bootloader"` + `systemctl reboot` (`cold` and `warm` modes)
  - Direct `nvmem` write `0x800000fc` to `/sys/bus/nvmem/devices/max77759-nvmem.2.auto/nvmem` (`abl` cleared bytes back to `0x80000000` and booted Linux)
  - Direct `LINUX_REBOOT_CMD_RESTART2` syscall (`b"bootloader"`) over SSH (`syscon-reboot` priority `192` uses `0x3a00 = 0x2` `SWRESET_SYSTEM`)
  - Initramfs BusyBox `/usr/bin/reboot bootloader` (`Usage: reboot [-d DELAY] [-nf]`)
- **Post-attempt health check (`12:12` CET)**: `mb010` remains healthy and reachable over USB (`root@172.16.42.1`) and WLAN `MINDSTORMS` (`192.168.178.151`, `12.9 ms` ping). No live rootfs/flash bypass was attempted (`fastboot` `18d1:4ee0` with `raven` identity gate required).
