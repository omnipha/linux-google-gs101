# Post-Hang Initramfs Debug-Shell Investigation & Fix (2026-12-05)

## Incident Summary

On 2026-12-05 (boot `4db132e2`, `cand31-final`, kernel `7.3.0-rc6-gs101 #37`), live loading of `gs101_drm` / `panel_samsung_s6e3hc3` / `phy_gs101_mipi_dsim` hit DSI command timeouts (`-110`), `vblank wait timed out`, and `flip_done timed out` (`18:04:14`-`18:04:38`), then froze the SoC hard after `18:05:39`. After an owner power cycle, `mb010` stayed in the postmarketOS initramfs debug shell instead of completing the 60 s auto-continue into Phosh, until the owner re-entered fastboot and flashed `cand30` to `boot_b` / `vendor_boot_b`.

## Observed Evidence on `mb010`

1. **Journal & Boot History (`journalctl -b 0`, `cand30` recovery at `19:15:39`)**:
   - There is no persisted journal entry between boot `-1` (`4db132e2`, `17:27:58`–`18:05:39`) and boot `0` (`61ce4783`, `19:15:39`).
   - During boot `0` (`19:15:39`, `cand30`), `init_2nd.sh` ran `e2fsck -p /dev/loop0p2` and logged:
     - `pmOS_root: recovering journal`
     - `pmOS_root: clean, 194023/7200768 files, 2114731/28774928 blocks`
     - `Resize 'ext4' root filesystem (/dev/loop0p2)` -> `Please run 'e2fsck -f /dev/loop0p2' first.`
   - Because `cand30` recovery replaced only `boot_b` / `vendor_boot_b` and left `userdata` untouched, the fact that `/dev/loop0p2` (`pmOS_root`) **still had an unrecovered ext4 journal** at `19:15:39` proves that the post-`18:05:39` boot stopped in the initramfs **before** `init_2nd.sh:resize_root_filesystem()` (`check_filesystem /dev/loop0p2` / `mount_root_partition()`).

2. **`/var/lib/systemd/pstore/` and `ramoops` State**:
   - `/var/lib/systemd/pstore/` contains only three files from earlier boots:
     - `pmsg-ramoops-0` (`1717` bytes, `Dec 5 16:54`): stage-1/2 initramfs log from `cand31-final` (`mount subpartitions of /dev/sda27`, `[pmOS-rd] debug_shell: 60s timeout reached...`, `Please run 'e2fsck -f /dev/loop0p2' first.`).
     - `console-ramoops-0` (`4767` bytes, `Dec 5 17:26`) and `dmesg-ramoops-1` (`109376` bytes, `Dec 5 17:26`): `drm_encoder_init` NULL-pointer oops from boot `-2` (`gs101_dsim_bind`).
   - Boot `0` (`19:15:39`) logged `ramoops: found existing invalid buffer, size 4194304, start 81952`; the hard SoC hang/power-cycle produced no usable `pstore` crash log from `18:05:39`, and `/pmOS_init.log` resided solely in initramfs tmpfs (lost on reboot).

3. **Live Subpartition Filesystem State (`tune2fs -l`, `/etc/fstab`)**:
   - `/dev/loop0p2` (`pmOS_root`, `ext4`): still has `orphan_file` and `orphan_present` enabled (`Last checked: Fri Dec 4 20:05:04 2026`), causing `resize2fs 1.47.4` on every boot to emit `Please run 'e2fsck -f /dev/loop0p2' first.` even when `e2fsck -p` reports clean.
   - `/dev/loop0p1` (`pmOS_boot`, `ext2` without journal): `Filesystem state: not clean`; every boot logs `EXT4-fs (loop0p1): warning: mounting unchecked fs, running e2fsck is recommended` because `/etc/fstab` sets `<pass> = 0` and `init_2nd.sh` skips `mount_boot_partition /sysroot/boot "rw"` (the only caller of `check_filesystem` for `pmOS_boot`) whenever `/sysroot/etc/fstab` is non-empty.

4. **Initramfs Control-Flow & Hard-Reset Stall Mechanisms (`init_functions.sh` / `init_2nd.sh` / `init_functions_2nd.sh`)**:
   - `init_2nd.sh` invokes `debug_shell()` before `check_keys()`, `mount_subpartitions()`, `wait_root_partition()`, and `resize_root_filesystem()` (which is why `/dev/loop0p2` remained unrecovered).
   - `check_keys()` is called directly after `debug_shell()` (`init_2nd.sh`) and on every poll iteration inside `wait_partition()` (`30` tries); `KEY_LEFTSHIFT` / `KEY_VOLUMEUP` (e.g. hardware-reset button press/bounce) invoked `fail_halt_boot()`.
   - `fail_halt_boot()` invoked `debug_shell()` **even when `/tmp/continue_boot` already existed** (spawning `buffyboard`, `getty` printing `/README` `"postmarketOS debug shell"`, and `telnetd`, then returning immediately) and immediately entered an infinite `while true; do sleep 1; done` (`Looping forever`), trapping the device in the debug-shell screen/console forever without touching `/dev/loop0p2`.
   - `mount_subpartitions()` called `find_root_partition` immediately after `losetup --show -Pf --direct-io=on --sector-size 4096 "$partition"` without waiting for `/dev/loop0p*` device nodes to settle, risking premature `losetup -d` teardown and a `wait_root_partition()` timeout into `fail_halt_boot()`.
   - `debug_shell()` teardown killed `telnetd` and `buffyboard`, but left `run_getty` loops (`pmos_getty`) running until `switch_root`.
   - Prior `build-cand31-final-boot.sh` treated `e2fsck -y` exit codes `1`/`2` (errors fixed / reboot recommended) as `status="fail"` via `|| status="fail"` and omitted `-f` (`e2fsck -f -y`).

## Root Fix Implemented in Image Tooling

Updated `Documentation/gs101/tests/build-cand31-final-boot.sh` and `Documentation/gs101/tests/audit-endimage.sh` (preserving `pmos.debug-shell` and its exact **60 s** `debug_shell()` auto-continue timeout per `Documentation/gs101/boot-rescue-decision.md`):

- **`init_functions.sh`**:
  - `check_filesystem()`: runs `e2fsck -p "$partition"`, falls back to non-interactive `e2fsck -f -y "$partition"` on exit code `>= 4`, only treats exit code `>= 4` as failure (`0`/`1`/`2` treated as clean/repaired), and removes `while ! iskey KEY_LEFTSHIFT KEY_VOLUMEUP`.
  - `mount_subpartitions()`: runs `udevadm settle` and waits up to `1 s` for `${SUBPARTITION_LOOP}p1` / `${SUBPARTITION_LOOP}p2` before calling `find_root_partition`.
  - `debug_shell()`: kills `pmos_getty` / `getty.*pmos_getty` background loops alongside `telnetd` and `buffyboard` on exit.
  - `check_keys()`: skips key checks once `/tmp/continue_boot` is set, and never triggers `fail_halt_boot()` on `KEY_VOLUMEUP` / `KEY_LEFTSHIFT`.
  - `fail_halt_boot()`: clears `/tmp/continue_boot`, opens a fresh 60 s `debug_shell` rescue window, and then runs `sync; reboot -f` instead of spinning forever in `while true; do sleep 1; done`.
- **`init_functions_2nd.sh`**:
  - Keeps `resize2fs "$partition"` non-fatal (`|| echo "WARNING: ..."`).
- **`init_2nd.sh`**:
  - Unconditionally runs `check_filesystem` on `pmOS_boot` before `switch_root` (even when `/sysroot/etc/fstab` handles `/boot` mounting).
  - Copies `/pmOS_init.log` to `/sysroot/var/log/pmOS_init.log` prior to `switch_root` so future initramfs boots leave persistent logs across reboots.

## Offline Verification (before next kernel/display test)

- `bash -n` on `build-cand31-final-boot.sh` and `audit-endimage.sh`: PASS.
- Python patcher applied cleanly to unpacked `/dev/sda19` (`cand30` `vendor_ramdisk00`) copy; `busybox ash -n` passed on patched `init_functions.sh`, `init_functions_2nd.sh`, and `init_2nd.sh`, confirming zero `while ! iskey` / `Looping forever` blocks, 60 s `debug_wait_start` preserved, `e2fsck -f -y` fallback present, and pre-mount `pmOS_boot` `check_filesystem` enabled.
