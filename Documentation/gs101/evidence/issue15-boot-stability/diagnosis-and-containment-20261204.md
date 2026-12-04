# Issue #15: Boot Stability Diagnosis, Reversible Rootfs Fixes, and Current Blocker (2026-12-04)

**Date**: 2026-12-04

**Target Hardware**: Google Pixel 6 Pro (`raven`, Tensor GS101 SoC, hostname `mb010`)

**Running Boot Pair**: `cand26-debug-shell` (`boot.img` `4c172f54...`, `vendor_boot.img` `c0fca4c2...`, kernel `7.3.0-rc6-gs101 #17`)

**Issue**: [#15](https://github.com/omnipha/linux-google-gs101/issues/15)

---

## 1. Journal & Host USB Forensics

Comparing the 19h 38m stable boot (`001019f8772f4c28b7682f179035e1b4`, `2026-12-02 00:25:52` – `20:04:38 CET`, ended by clean `upowerd` poweroff) against the four subsequent boots:

| Boot ID | Start (CET) | Last Journal Entry | Host USB Disconnect / Event | Gap / Signature |
| :--- | :--- | :--- | :--- | :--- |
| `d72e761211c5478895e3ab4ec167fce3` | `2026-12-02 22:33:07` | `22:35:04` (`dhd_flow_rings_delete: ifindex 0`) | `22:35:16` disconnect (`NETDEV WATCHDOG` at `22:33:59`, `22:34:04`) | `131 s` after enum |
| `4d0e0b5b7ade4c85bfe8b15a947e9c0b` | `2026-12-02 22:41:48` | `22:41:49` (after `bcmdhd` + `pci_exynos` + `zramstart`) | `22:42:42` disconnect (`NETDEV WATCHDOG` at `22:42:24–37`) | `56 s` after enum; `35–53 s` freeze |
| `5b19a6c1b4c5469cb5716414878901d6` | `2026-12-03 08:07:06` | `08:07:07` (`Starting Wait for udev To Complete Device Initialization...`) | `08:08:07` disconnect (`pmos_continue_boot` at `08:07:01`) | `65 s` after continue; `60 s` after last log |
| `0a2ad604307f46318f77f4a771df81f8` | `2026-12-04 08:02:51` | `08:03:16` (`Bluetooth: hci0: BCM: Streamed 1500 patchram chunks...`) | `08:03:54` disconnect (`pmos_continue_boot` at `08:02:46`) | `68 s` after continue; `38 s` after last log |

- In all resets, `/sys/fs/pstore` was empty on subsequent initramfs entry (consistent with `s3c2410-wdt` `30s` hardware watchdog reset or SoC reset rather than a `ramoops`-captured kernel panic), and `/dev/loop0p2` required ext4 journal recovery (`EXT4-fs (loop0p2): recovery complete`).
- While sitting in `cand26-debug-shell` initramfs (`07:04 UTC` onward, >3h 40m), the device never reset.

---

## 2. Rootfs Defects Identified Read-Only on `/sysroot`

1. **Early `bcmdhd` autoload violating STEER 60 (`image-build-manifest.md`)**:
   - `/sysroot/etc/modules-load.d/gs101-wifi.conf` contained `pci_exynos`, `cfg80211`, and `bcmdhd`, loading `bcmdhd` in `systemd-modules-load.service` prior to `systemd-udev-settle.service` (`Wait for udev`).
2. **Ownership and mode drift (`10000:10000` / `0700` / `0600`)**:
   - `/sysroot/etc/{systemd,systemd/system,dconf,dconf/db,dconf/db/local.d,modules-load.d,sysctl.d,phosh}` were `0700 10000:10000`, causing `systemd-resolved` `Permission denied` errors on `/etc/systemd/...`; `/etc/nftables.d` was `0755 10000:10000`; `/etc/fstab` was `1000:1000`; `/lib/modules/7.3.0-rc6-gs101/extra/*.ko` had mixed `10000:10000` / `0600` (`bcmdhd.ko` `0600 0:0`).
3. **Legacy `sec_touch.ko` still on disk**:
   - `/sysroot/lib/modules/7.3.0-rc6-gs101/kernel/drivers/input/touchscreen/sec_touch.ko` (`0600`) was still present in `modules.dep`.
4. **Unsupported sysctl keys in `/sysroot/etc/sysctl.d/90-mb010-selfreset.conf`**:
   - Still contained `kernel.softlockup_panic=1`, `kernel.hung_task_panic=1`, `kernel.hung_task_timeout_secs=30` (unsupported on kernel `#17`).

---

## 3. Reversible Changes Applied to `/sysroot` (Pending Boot Verification)

Backups taken on target under `/root/backup-issue15-20261204/` (`gs101-wifi.conf`, `90-mb010-selfreset.conf`, `watchdog.conf`, `sec_touch.ko`):

1. Normalized directory/file ownership and permissions (`0:0`, `0755` on the `/etc/*` dirs above, `0644` on `/etc/fstab` and `/lib/modules/7.3.0-rc6-gs101/extra/*.ko`).
2. Removed `/lib/modules/7.3.0-rc6-gs101/kernel/drivers/input/touchscreen/sec_touch.ko` and ran `chroot /sysroot depmod -a 7.3.0-rc6-gs101`.
3. Updated `/etc/sysctl.d/90-mb010-selfreset.conf` to `kernel.panic = 8`, `kernel.panic_on_rcu_stall = 1`, `kernel.panic_on_oops = 1`.
4. Removed `bcmdhd` from `/etc/modules-load.d/gs101-wifi.conf` (keeping `pci_exynos` and `cfg80211`) and added `/etc/systemd/system/gs101-wifi-load.service` (enabled in `multi-user.target.wants`, `After=local-fs.target systemd-modules-load.service systemd-udev-settle.service gs101-bt-init.service`, `Wants=systemd-udev-settle.service`, `Before=NetworkManager.service`, `ExecStart=/sbin/modprobe bcmdhd`).
5. Verified offline inside `/sysroot` chroot: `systemd-analyze verify /etc/systemd/system/gs101-wifi-load.service` (`rc=0`), `nft -c -f /etc/nftables.nft` (`rc=0`), and flushed with `sync`.

Repo overlay (`Documentation/gs101/rootfs/`) is intentionally **not** updated until these changes are verified on a completed boot.

---

## 4. Current Blocker (`pmos_continue_boot` Halted at Initramfs `fsck` Prompt)

- When connecting to `cand26-debug-shell`, `/dev/loop0p2` was already pre-mounted `rw` on `/sysroot` (with `/sysroot/{proc,dev,sys}` mounted) from the prior morning session (`07:39 UTC` / `08:39 CET`), and `/sysroot` was not unmounted prior to `pmos_continue_boot`.
- Unpacking `cand26-debug-shell/vendor_boot.img` (`vendor_ramdisk00`, `init_functions.sh` / `init_functions_2nd.sh`) confirmed that `pmos_continue_boot` touches `/tmp/continue_boot` and kills `telnetd.*:23`, after which `init_2nd.sh` invokes `resize_root_filesystem()` -> `check_filesystem /dev/loop0p2` -> `e2fsck -p /dev/loop0p2`.
- Because `/dev/loop0p2` was mounted `rw`, `e2fsck -p` exited `>=4`, causing `check_filesystem()` to wait indefinitely in `while ! iskey KEY_LEFTSHIFT KEY_VOLUMEUP ; do :; done`.
- **Current device state**: USB CDC-NCM `18d1:d001` (`enxf6bcc479f16d`, device 32) remains up and responsive to ICMP (`172.16.42.1`, ~2.5 ms RTT, 0% loss, >3 min with zero disconnect/reset); TCP ports `22`, `23`, and `5555` return `Connection refused`; `/dev/ttyACM*` is absent.
- **Operator action required**: Press **`Volume-Up`** on the Pixel 6 Pro to advance past the initramfs `fsck` warning prompt (continuing into the patched `/sysroot` boot), OR hold **`Power + Volume-Down`** to enter fastboot (`18d1:4ee0`).
