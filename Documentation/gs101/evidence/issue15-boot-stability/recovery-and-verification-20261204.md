# Issue #15 Recovery, Root-Cause Isolation, and 34-Minute Stability Verification (2026-12-04)

**Date**: 2026-12-04  
**Target Hardware**: Google Pixel 6 Pro (`raven`, Tensor GS101 SoC, hostname `mb010`)  
**Boot Pair**: `cand28-debug-shell` v2 (`boot_a`: `4c172f54ef5280c3bd63337613fd909f6695ab1d2c777f9913e658f05ca3fcf9`, `vendor_boot_a`: `ea14e7dd6f93ee5892b8ffb3b22e691ddf3db97969ee61172382027999b026b4` [v1 `0b7a2ea6...`], kernel `7.3.0-rc6-gs101 #17`)
**Issues**: [#15](https://github.com/omnipha/linux-google-gs101/issues/15) (containment & stability verified) -> Follow-up [#16](https://github.com/omnipha/linux-google-gs101/issues/16) (`bcmdhd` <-> `exynos-acpm-protocol`)

---

## 1. Bounded Fastboot Watcher & Guarded `cand28-debug-shell` Flash

- **Watcher**: `/home/gregor/phone-second-life-data/mb010/flash-scripts/watcher-4h-issue15-20261204.sh` (`cap=14400s`, `15s` poll interval, `300s` heartbeat log, concurrent-flasher guard active).
- **Trigger**: `18d1:4ee0` detected at `2026-12-04T12:48:12+01:00`; invoked [`flash-cand28-debug-shell.sh`](../../tests/flash-cand28-debug-shell.sh) once.
- **Pre-Flash Cryptographic & Identity Gates**:
  - `cand28-debug-shell/boot.img`: `4c172f54ef5280c3bd63337613fd909f6695ab1d2c777f9913e658f05ca3fcf9` (**OK**)
  - `cand28-debug-shell/vendor_boot.img`: `0b7a2ea62e1f0792f6fb11ca25aec346ef46ee462d55e642d46b4a63f322ecd6` (**OK**)
  - `cand14-boot-rollback.img`: `84323d06a8df3b2cdcc9e05ccba802951e123d4cf2bc28ba781358f69020de36` (**OK**)
  - `cand18-vendor_boot-rollback.img`: `8a6840fbbc2035862a46123f5b25539d1085903a16d38a8904bb2966142ac818` (**OK**)
  - `product`: `raven` (expected `raven`, **MATCH**)
  - `serialno` SHA256: `8e9a5ee954b6824e99f551ff1d0283c1be7e0974f97ead2a6d21652356695020` (**MATCH**, redacted in public repo)
- **Fastboot `getvar` Before / After & Partitions Written** *(no `set_active`, no `erase`, no relock)*:
  - Before: `current-slot: a`, `unlocked: yes`, `slot-successful:a: no`, `slot-unbootable:a: no`, `max-download-size: 0xf900000`
  - `fastboot flash boot_a`: `14176 KB` (`0.518s` `OKAY`)
  - `fastboot flash vendor_boot_a`: `23916 KB` (`0.917s` `OKAY`)
  - After: `product: raven`, `current-slot: a`, `unlocked: yes`, `slot-successful:a: no`, `slot-unbootable:a: no`
- **Result**: `fastboot reboot` brought up `cand28-debug-shell` TCP/23 at `12:48:40+01:00`; `pmos_continue_boot` cleanly unmounted `/sysroot`, passed `e2fsck -p /dev/loop0p2` (`rc=0`), and reached SSH in `17.1 s` (`12:49:23+01:00`).

---

## 2. Controlled Root-Cause Isolation (H1–H4)

Each subsequent boot after `switch_root` reset until `bcmdhd` was isolated:

| Run / Boot ID | Hypothesis Tested | Observed Behavior & Cutoff | USB Disconnect / `pstore` | Verdict |
| :--- | :--- | :--- | :--- | :--- |
| `6f320eced3d34c95ac8dc1e6115a412e` (`12:49:11`) | Baseline Issue #15 rootfs (`gs101-wifi.conf` without `bcmdhd`, no modprobe blacklist) | `udevd` still autoloaded `bcmdhd` via PCI modalias (`14e4:4441`) at `12:49:12.201`; `dhd_open` ran at `12:49:14`; last journal entry `12:49:30.479` | `12:49:38` (`+33 s` after `pmos_continue_boot`); `pstore` empty | **FAIL** (`udevd` bypassed `gs101-wifi-load.service`) |
| `e1a702063730425c972b5ceadfde82fc` (`12:51:51`) | **H1**: Remove `/etc/systemd/system.conf.d/watchdog.conf` (`RuntimeWatchdogSec=30s`) | Reached SSH `+20.5 s`; `wlan0` connecting; froze after `12:52:19` | `12:52:57` (`+68 s`); `pstore` empty | **FALSIFIED** `watchdog.conf` |
| `1d75a131b17048439227ee0129c3e647` (`12:53:41`) | **H2**: Also disable `gs101-bt-init.service` (`hci0 DOWN`, zero patchram) | Reached `running`, `wlan0` connected; kernel logged `exynos-acpm-protocol firmware:power-management: Timeout! ch:0 s:34 bitmap:200000000.` at `12:54:32`; SSH lost `+83.7 s` | `12:55:37` (`+118 s`) -> fastboot (`slot-retry-count:a: 1`); `pstore` empty | **FALSIFIED** `gs101-bt-init` / `BCM.hcd` |
| `9ee64ab7b48849088d0aaad11a2fc8ad` (`12:57:46`–`13:01:10`) | **H3**: Add `/etc/modprobe.d/99-issue15-no-bcmdhd.conf` (`blacklist bcmdhd`) | Booted to SSH in `5.5 s`; stayed **100% stable** (`>4 min`, `0` ACPM timeouts). Loading `bcmdhd` live at `13:01:07` triggered immediate hang after `13:01:10.824` (`dhd_ndev_upd_features_handler`) | `13:01:50` (`NETDEV WATCHDOG` + USB disconnect) -> fastboot; `pstore` empty | **CONFIRMED** `bcmdhd` as trigger |
| `005990b7053d4bc49f550226d0122a48` (`13:02:30`–`13:10:14`) | **H4 (Live 5-step `bcmdhd` bisection)**: `nmcli radio wifi off` -> `modprobe bcmdhd` -> `ip link set wlan0 up` -> `nmcli radio wifi on` | `modprobe bcmdhd` (`Power OFF`): `45 s` clean (`0` ACPM timeouts). `ip link set wlan0 up` (`dhd_open()`): logged `exynos-acpm-protocol: Timeout! ch:0 s:3 bitmap:4.` at `+55.7 s` (`[198.769113]`). `nmcli radio wifi on`: logged `Timeout! ch:0 s:17 bitmap:10004.` and `s:28 bitmap:8010004.`, then hung after `13:09:44` | `13:10:14` -> fastboot; `pstore` empty | **PINPOINTED** `bcmdhd` `dhd_open()` -> `exynos-acpm-protocol` `ch:0` timeout (tracked in **Issue #16**) |

---

## 3. H5 Verification: >= 30 Min Unattended Stability With Containment

With `99-issue15-no-bcmdhd.conf` (`blacklist bcmdhd`) active and **both** `/etc/systemd/system.conf.d/watchdog.conf` (`RuntimeWatchdogSec=30s`) and `gs101-bt-init.service` restored:

- **Boot**: `pmos_continue_boot` at `2026-12-04T13:12:15+01:00` -> `SSH_UP` at `+6.5 s` (`13:12:22+01:00`).
- **31-Minute Periodic Monitor (`stability-30m-20261204.sh`, `13:14:01`–`13:45:12 CET`)**:
  - `t+0s`: `proc_uptime=204.19s`, `sys=running`, `hci0=UP RUNNING`, `fb0_blank=0`
  - `t+300s`: `proc_uptime=505.81s`, `sys=running`, `hci0=UP RUNNING`, `fb0_blank=0`
  - `t+600s`: `proc_uptime=807.42s`, `sys=running`, `hci0=UP RUNNING`, `fb0_blank=0`
  - `t+900s`: `proc_uptime=1109.10s`, `sys=running`, `hci0=UP RUNNING`, `fb0_blank=0`
  - `t+1200s`: `proc_uptime=1410.70s`, `sys=running`, `hci0=UP RUNNING`, `fb0_blank=0`
  - `t+1500s`: `proc_uptime=1712.43s`, `sys=running`, `hci0=UP RUNNING`, `fb0_blank=0`
  - `t+1800s`: `proc_uptime=2014.07s`, `sys=running`, `hci0=UP RUNNING`, `fb0_blank=0`
  - `t+1860s`: `proc_uptime=2074.48s`, `sys=running`, `hci0=UP RUNNING`, `fb0_blank=0`
- **Final Live Snapshot (`2026-12-04T13:45:19+01:00`)**:
  - `uptime`: `34 min` (`2082.07 s`), `load average: 0.00, 0.00, 0.00`, `systemctl is-system-running = running`
  - `journalctl -b --no-pager -g "exynos-acpm-protocol"`: `-- No entries --` (**0** timeouts)
  - `hci0`: `UP RUNNING PSCAN` (`BD Address: 43:89:00:00:76:93`, `gs101-bt-init.service` active)
  - Touch & GPU & UI: `spi0.0 -> s6sy761` (`touch-bind.service` active), `panfrost` (`renderD128`), `seatd`, `phoc`, `phosh`, `squeekboard` running, `/sys/class/graphics/fb0/blank = 0`
  - USB & Networking & Firewall: `sshd.service`, `unudhcpd@usb0.service`, `gs101-nat.service`, `nftables.service`, `NetworkManager.service`, `systemd-udev-settle.service` all active

---

## 4. Repo Overlay & `cand27` Depot Synchronization

Verified rootfs changes mirrored into `Documentation/gs101/rootfs/` and `/home/gregor/phone-second-life-data/mb010/cand-images/cand27/`:

1. `etc/modules-load.d/gs101-wifi.conf` (`d6f117b26f9218dd4de268cf138828d4941f2777b07bc5a0df7ccca0a8dc2225`): `pci_exynos`, `cfg80211` (`bcmdhd` omitted per STEER 60).
2. `etc/modprobe.d/99-issue15-no-bcmdhd.conf` (`8b575ee3f66be924d29e0faf5b0b6e5782ee01371a438a4d9ef7adf6bc565cff`): `blacklist bcmdhd` (prevents `udevd` coldplug autoload until Issue #16 is resolved).
3. `etc/systemd/system/gs101-wifi-load.service` (`d610dcf89cd661454038f57a7a93ccc0397ffca6bec91b676ebb035a9b89acf3`): staged unit (`After=systemd-udev-settle.service`), intentionally not linked in `multi-user.target.wants` while Issue #16 is open.
4. **Overlay Permission & Ownership Normalization**: Normalized `cand27/` directory modes to `0755`, regular files to `0644` (`0755` on `/usr/local/bin/*.sh`, `0600` preserved on `MINDSTORMS.nmconnection` placeholder `d7501137...`), eliminating the root cause of the `0700 10000:10000` rootfs permission drift seen on `/sysroot`.
5. **Repacked Tarball & Depot Checksums**:
   - `cand27/SHA256SUMS`: `33` entries verified **OK**.
   - `cand27-rootfs.tar.gz` (`--owner=0 --group=0 --numeric-owner --sort=name`, `73` entries, `1,836,217` B): `37b53995e4cf7218ff4a342c2d45c306a35bf20051c0b30494ab2cd1d8c89f4e` (appended to `/home/gregor/phone-second-life-data/mb010/cand-images/SHA256SUMS`).

---

## 5. `cand28-debug-shell` v2 (60 s Auto-Continue Self-Recovery) Flash & Unattended Verification

- **Initramfs update**: Added 60 s auto-continue timer in `debug_shell()` (`init_functions.sh`, `pmos_hold_boot` creates `/tmp/debug_shell_hold` to pause when interactive debugging is needed); repacked `cand28-debug-shell/vendor_boot.img` (`24,492,032` B, SHA256 `ea14e7dd6f93ee5892b8ffb3b22e691ddf3db97969ee61172382027999b026b4`).
- **Unattended reboot to fastboot**: Set `/sys/kernel/reboot/mode = warm` over SSH (`13:48:58`), executed `sudo reboot bootloader`, fastboot ready at `+16 s`.
- **Guarded flash (`flash-cand28-debug-shell.sh`, `13:49:14`)**:
  - SHA256 + `product=raven` + `serialno` SHA256 gates passed; before/after `getvar` (`current-slot: a`, `unlocked: yes`, `slot-successful:a: no`, `slot-unbootable:a: no`); flashed only `boot_a` (`0.572s`) and `vendor_boot_a` (`0.966s`); zero `set_active`/`erase`/`relock`.
  - `fastboot reboot` -> `TCP/23` ready at `13:49:39+01:00`.
- **Unattended 60 s auto-continue proof (zero TCP/23 interaction, zero keypress)**:
  - `AUTO_CONTINUE_SSH_UP at +60.1s` (`2026-12-04T13:50:39+01:00`).
  - Post-boot SSH check (`13:51:25`–`13:51:32`): `systemctl is-system-running = running`, `hci0 UP RUNNING PSCAN` (`43:89:00:00:76:93`), `s6sy761` (`spi0.0`), `seatd` + `phoc` + `phosh` + `squeekboard`, `fb0/blank = 0`, `0` `exynos-acpm-protocol` timeouts.
