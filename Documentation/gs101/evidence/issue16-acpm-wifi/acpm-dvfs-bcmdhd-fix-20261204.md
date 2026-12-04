# Issue #16 Root-Cause Analysis, Fix, and 64.6-Minute Live Verification (2026-12-04)

**Date**: 2026-12-04
**Target Hardware**: Google Pixel 6 Pro (`raven`, Tensor GS101 SoC, hostname `mb010`)
**Boot Pair**: `cand28-debug-shell` v2 (`boot_a`: `4c172f54ef5280c3bd63337613fd909f6695ab1d2c777f9913e658f05ca3fcf9`, `vendor_boot_a`: `ea14e7dd6f93ee5892b8ffb3b22e691ddf3db97969ee61172382027999b026b4`, kernel `7.3.0-rc6-gs101 #17`)
**Issues**: [#16](https://github.com/omnipha/linux-google-gs101/issues/16), [#15](https://github.com/omnipha/linux-google-gs101/issues/15)

---

## 1. Root-Cause Diagnosis (`bcmdhd` + `exynos-acpm-protocol` `ch:0` Timeout)

Source inspection and controlled live isolation established why `bcmdhd` triggered an unlogged APM/SoC hard reset under `ondemand` CPUFreq scaling:

1. **ACPM `ch:0` ownership**: In [`drivers/clk/samsung/clk-acpm.c`](../../../drivers/clk/samsung/clk-acpm.c#L63), GS101 ACPM clocks (`acpm_clk_gs101`) bind `.mbox_chan_id = 0` and call `acpm->ops.dvfs_ops.get_rate` / `set_rate` via [`drivers/firmware/samsung/exynos-acpm-dvfs.c`](../../../drivers/firmware/samsung/exynos-acpm-dvfs.c#L1-L68) (`acpm_set_xfer(..., false)`).
2. **Polling timeout & `bitmap_seqnum` leak**: In [`drivers/firmware/samsung/exynos-acpm.c`](../../../drivers/firmware/samsung/exynos-acpm.c#L310-L357), synchronous DVFS polling uses `ACPM_POLL_TIMEOUT_US` (`100 ms`) in `acpm_dequeue_by_polling()`. When `ch:0` stalls under concurrent `ondemand` CPUFreq transitions and active `bcmdhd` (`dhd_open()` / BCM4389), ACPM logs `Timeout! ch:%u s:%u bitmap:%lx.`, skips `clear_bit_unlock`, and leaks sequence-number slots on channel `0`, leading to an APM/SoC hard reset with empty `pstore`.
3. **Why earlier boot isolation passed without `bcmdhd`**: Live `/sys/devices/system/cpu/cpufreq/policy*/scaling_governor` (`policy0`, `policy4`, `policy6`) defaulted to `ondemand`, constantly firing `ch:0` DVFS rate changes. Once `bcmdhd` was loaded alongside active `ondemand` scaling, ACPM `ch:0` resets recurred; keeping `bcmdhd` blacklisted eliminated resets in Issue #15 isolation.
4. **Controlled H16-A live test (`task-421`, 180 s)**: Switching `policy0`, `policy4`, and `policy6` to `performance` before `modprobe bcmdhd` froze `total_trans` at `2603/2141/2217` across all three clusters and produced `wlan0:connected:MINDSTORMS`, `ping -I wlan0 -c 5 -W 2 1.1.1.1` (`5/5` received, `0%` loss, `10.705–30.562 ms`), `hci0 UP RUNNING PSCAN`, `batt_temp=220` (`22.0 C`), and `0` `exynos-acpm-protocol` timeouts over 180 s.

---

## 2. Reversible Rootfs Fix (Live Device + Repo Overlay)

Replaced the temporary Issue #15 `bcmdhd` blacklist on live `/sysroot` (with backup in `/root/backup-issue16-20261204/`) and mirrored byte-identical units into [`Documentation/gs101/rootfs/`](../../rootfs/):

| File / Symlink | SHA256 | Role |
| :--- | :--- | :--- |
| [`etc/modprobe.d/99-gs101-bcmdhd-defer.conf`](../../rootfs/etc/modprobe.d/99-gs101-bcmdhd-defer.conf) | `8b575ee3f66be924d29e0faf5b0b6e5782ee01371a438a4d9ef7adf6bc565cff` | `blacklist bcmdhd` blocks `udevd` coldplug autoload (`modprobe -b`) before `performance` governor and `udev-settle` (replaces `99-issue15-no-bcmdhd.conf`) |
| [`etc/systemd/system/gs101-cpufreq-performance.service`](../../rootfs/etc/systemd/system/gs101-cpufreq-performance.service) | `49b15c92820b2dc0395141c44c59b2818ed6d03d04f9b1d933753379ced9baf9` | Sets `performance` on `/sys/devices/system/cpu/cpufreq/policy*/scaling_governor` (`After=local-fs.target`, `Before=sysinit.target gs101-wifi-load.service NetworkManager.service`) |
| [`etc/systemd/system/gs101-wifi-load.service`](../../rootfs/etc/systemd/system/gs101-wifi-load.service) | `27c54fb05eccc4320e288715d283ef683333263cc26120c0a649fdce7b49a029` | Loads `/sbin/modprobe bcmdhd` after `systemd-udev-settle.service`, `gs101-bt-init.service`, and `gs101-cpufreq-performance.service`, `Before=NetworkManager.service` |
| `sysinit.target.wants/gs101-cpufreq-performance.service` | symlink -> `/etc/systemd/system/gs101-cpufreq-performance.service` | Enables CPUFreq governor lock on early boot |
| `multi-user.target.wants/gs101-wifi-load.service` | symlink -> `/etc/systemd/system/gs101-wifi-load.service` | Enables deferred `bcmdhd` load before `NetworkManager` |

- `sudo systemctl daemon-reload && sudo systemd-analyze verify /etc/systemd/system/gs101-cpufreq-performance.service /etc/systemd/system/gs101-wifi-load.service`: `rc=0`, 0 warnings.

---

## 3. Unattended Reboot & 64.6-Minute Live Stability Verification

Executed an unattended warm reboot (`echo warm | sudo tee /sys/kernel/reboot/mode && sync && sudo reboot`) through `cand28-debug-shell` v2 (60 s auto-continue):

- **SSH Up**: `+107.1 s` (`2026-12-04T14:12:58+01:00`).
- **60-Minute Monitor (`stability-60m-wlan-bt-20261204.sh 3720`, `14:13:55`–`15:16:27+01:00`)**: `rc=0` across every 60 s keepalive and every 5-minute full telemetry probe (`t+0s`..`t+3720s`).

| Elapsed (`script`) | `proc_uptime` | `systemd` | `wlan0` / `1.1.1.1` ping | `hci0` | `phoc` / `phosh` | `fb0_blank` | `batt_temp` | `acpm` timeouts | `policy0/4/6 total_trans` |
| :--- | :--- | :--- | :--- | :--- | :--- | :--- | :--- | :--- | :--- |
| `t+0s` | `128.10s` | `running` | `connected:MINDSTORMS` / `ok` | `UP RUNNING` | `1` / `1` | `0` | `220` (`22.0 C`) | `0` | `623/357/441` |
| `t+300s` | `430.53s` | `running` | `connected:MINDSTORMS` / `ok` | `UP RUNNING` | `1` / `1` | `1` | `220` (`22.0 C`) | `0` | `623/357/441` |
| `t+900s` | `1035.24s` | `running` | `connected:MINDSTORMS` / `ok` | `UP RUNNING` | `1` / `1` | `1` | `220` (`22.0 C`) | `0` | `623/357/441` |
| `t+1800s` | `1942.19s` | `running` | `connected:MINDSTORMS` / `ok` | `UP RUNNING` | `1` / `1` | `1` | `220` (`22.0 C`) | `0` | `623/357/441` |
| `t+2700s` | `2849.34s` | `running` | `connected:MINDSTORMS` / `ok` | `UP RUNNING` | `1` / `1` | `1` | `220` (`22.0 C`) | `0` | `623/357/441` |
| `t+3600s` | `3756.64s` | `running` | `connected:MINDSTORMS` / `ok` | `UP RUNNING` | `1` / `1` | `1` | `220` (`22.0 C`) | `0` | `623/357/441` |
| `t+3720s` | `3878.30s` | `running` | `connected:MINDSTORMS` / `ok` | `UP RUNNING` | `1` / `1` | `1` | `220` (`22.0 C`) | `0` | `623/357/441` |

- **Final Direct Probe (`2026-12-04T15:16:37+01:00`)**:
  - `uptime`: `3889.73s` (`up 1:04`, `64.8 min`), `load average: 0.17, 0.14, 0.09`, `systemctl is-system-running = running`.
  - WLAN: `ping -I wlan0 -c 5 -W 2 1.1.1.1` -> `5/5 received`, `0% packet loss`, `rtt 10.993/17.900/30.536 ms`.
  - Bluetooth: `hci0 UP RUNNING PSCAN` (`BD Address: 43:89:00:00:76:93`).
  - Touchscreen & GPU/Display: `spi0.0` bound to `s6sy761`; modules `bcmdhd`, `hci_uart`, `btbcm`, `s6sy761_spi`, `panfrost`, `pci_exynos` loaded.

---

## 4. `cand27` Overlay Bundle

- Updated `/home/gregor/phone-second-life-data/mb010/cand-images/cand27/` (`cand27/SHA256SUMS`: `34` entries verified **OK**).
- `cand27-rootfs.tar.gz` (`--owner=0 --group=0 --numeric-owner --sort=name`, `76` entries, `1,836,521` B): SHA256 `94eb04267d2c3445f51a8d0b01292c892d6c52df3242cb0055edc0a781a6f3a2`.
