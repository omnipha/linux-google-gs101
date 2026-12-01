# Rootfs Overlay Completeness Audit (`touch-bind` & Runtime Configs) -> `cand26-rootfs.tar.gz` v5 (STEER 93 — Issue #10)

**Date**: 2026-12-01  
**Target Hardware**: Google Pixel 6 Pro (`raven`, Google Tensor GS101 SoC)  
**Scope**: Read-only live rootfs runtime catalog via SSH (`user@172.16.42.1`), bit-for-bit capture of `touch-bind` and essential Boot/Phosh/Touch/NAT/SSH runtime configs into `Documentation/gs101/rootfs/`, `cand26-rootfs.tar.gz` **v5** packaging & manifest updates, and offline code-comment note in `s6sy761_core.c`. **Zero device writes, zero flash, zero reboot, zero kernel builds.**

---

## 1. Honest Verification Hierarchy (Flash != Boot != Visible Display)

- **Device I/O**: Strictly **read-only SSH** (`ls`, `cat`, `sha256sum`, `systemctl status`, `command -v`). Zero files written on device, zero restarts/reboots, zero fastboot/adb commands.
- **Flash Status**: **No flash executed** in STEER 93.
- **Boot / Visible Display Status**: Unchanged live `cand26` normal boot (`#17`, no `pmos.debug-shell`; supervisor-verified visible Phosh display at `09:56 CET`).
- **Offline Packaging Status**: **PASS** (`cand26-rootfs.tar.gz` v5 verified byte-for-byte against v4 + live device hashes).

---

## 2. Task 1 — Bit-for-Bit `touch-bind` Capture & Dependency Audit (`10:35:50 CET`)

Captured read-only from the live device (where `touch-bind.service` is `enabled` and `active (exited)` since `09:47:38 CET`):

1. [`Documentation/gs101/rootfs/etc/systemd/system/touch-bind.service`](file:///home/gregor/github_repos/linux-google-gs101/Documentation/gs101/rootfs/etc/systemd/system/touch-bind.service) (`0644`, `205` B, SHA256 `15703b9351c2fec8512a0ba137b7677352c1faac577237e3f34f7a5e948aeba6`):
   - `Type=oneshot`, `RemainAfterExit=yes`, `After=local-fs.target`, `ExecStart=/usr/local/bin/touch-bind.sh`, `WantedBy=multi-user.target`.
2. [`Documentation/gs101/rootfs/usr/local/bin/touch-bind.sh`](file:///home/gregor/github_repos/linux-google-gs101/Documentation/gs101/rootfs/usr/local/bin/touch-bind.sh) (`0755`, `573` B, SHA256 `a26d5a63daf2272002c97172425b775ca4e87f8fe42f5303eff6a322f1258577`):
   - `sh -n` syntax check: `OK`.
   - **Dependency audit**:
     - Shell / CLI utilities: `/bin/sh` (`/usr/sbin/sh`), `modprobe` (`/usr/sbin/modprobe`), `sleep` (`/usr/sbin/sleep`), `readlink` (`/usr/sbin/readlink`) — all base postmarketOS/BusyBox/kmod binaries (zero missing dependencies).
     - Kernel modules: `s6sy761_core` and `s6sy761_spi` — already packaged in `cand26-rootfs.tar.gz` under `./lib/modules/7.3.0-rc6-gs101/extra/`.
     - Sysfs paths: `/sys/bus/spi/devices/spi0.0/{driver,driver_override,power/control}` and `/sys/bus/spi/drivers/s6sy761/bind`.

---

## 3. Task 2 — Complete Live Runtime Catalog (`/etc` & `/usr/local`) vs. Overlay v4

Read-only catalog performed at `10:35:50–10:36:29 CET` across `/etc/systemd/system`, `/etc/modprobe.d`, `/etc/modules-load.d`, `/etc/sysctl.d`, `/etc/udev/rules.d`, `/etc/phosh`, `/etc/dconf/db/local.d`, `/etc/NetworkManager/conf.d`, `/etc/ssh/sshd_config.d`, `/etc/nftables.d`, and `/usr/local/bin`.

### 3.1 Added to Repo Overlay & `cand26-rootfs.tar.gz` v5 (8 Essential Non-Secret Files)

All 8 files were verified with `sha256sum -c` to match the live device **bit-for-bit**:

| Path | Mode | Bytes | Verified Live & Repo SHA256 | Justification |
| :--- | :---: | :---: | :--- | :--- |
| `etc/systemd/system/touch-bind.service` | `0644` | 205 | `15703b9351c2fec8512a0ba137b7677352c1faac577237e3f34f7a5e948aeba6` | Required (Task 1): binds mainline `s6sy761` to Raven SPI panel at boot. |
| `usr/local/bin/touch-bind.sh` | `0755` | 573 | `a26d5a63daf2272002c97172425b775ca4e87f8fe42f5303eff6a322f1258577` | Required (Task 1): executable script invoked by `touch-bind.service`. |
| `etc/udev/rules.d/90-touchscreen-power.rules` | `0644` | 85 | `6586cb67eba58b57c855d5242119468d83dcb61ff132d8a1522a49330afc1a47` | Touch companion rule: keeps `s6sy761` `power/control="on"` on udev add/change. |
| `etc/modules-load.d/bluetooth.conf` | `0644` | 9 | `51ddb5112f9137d75138b310809bb1560c35a0ef38efdbf0cd3febab713b0275` | Boot/BT autoload: `hci_uart`. |
| `etc/modules-load.d/gs101-gpu.conf` | `0644` | 19 | `0215da689fb2bb19201dc196337bb3b86ca354ff9376cea2de92febb665e38c1` | Boot/Phosh GPU autoload: `gpu-sched`, `panfrost`. |
| `etc/modules-load.d/gs101-wifi.conf` | `0644` | 27 | `1775c3118e0fd0939d46565e63fe0acaa4fcd786df41a7c839dc76942331c5e6` | Boot/Wi-Fi autoload: `pci_exynos`, `cfg80211`, `bcmdhd`. |
| `etc/systemd/system/seatd.service` | `0644` | 232 | `80216e6975c4c17d132454b7a377081209d3f4d952e069b5038fd6ff6cb34399` | Phosh prerequisite: `seatd -g seat` daemon ordered `Before=display-manager.service`. |
| `etc/systemd/system/unudhcpd@usb0.service.d/route.conf` | `0644` | 80 | `0d2e846fdd172e3ab1f4cd3d969c41fd349a2f6b127f34196342907c50e8aad4` | USB gadget default route drop-in (`ip route replace default via 172.16.42.2 dev usb0`). *(See STEER 92 note regarding metric vs. `wlan0`.)* |

### 3.2 Cataloged Live Runtime Files Intentionally NOT Added to v5 (Document-Only)

| Live Path on Device | Purpose | Reason Excluded from v5 Tarball |
| :--- | :--- | :--- |
| `/etc/modprobe.d/blacklist.conf` (`2247` B) | Stock Alpine/pmOS blacklist (`tiny_power_button`, legacy fb/ISDN/1394). | **Verified zero GS101/touch/`sec_ts`/`s6sy`/`bcmdhd` entries** (`grep` returned no matches). No custom GS101 blacklist exists on live device; stock distro file should not be shadowed. |
| `/etc/ssh/sshd_config.d/60-issue1-key-only.conf` (`169` B) | Pubkey-only SSH policy (`PasswordAuthentication no`, `PermitRootLogin prohibit-password`). | Already part of base Issue #1 rootfs hardening (untouched). |
| `/etc/dconf/db/local.d/00-no-lockscreen` & `locks/00-no-lockscreen` | Disables lockscreen, suspend, and screen dimming. | Dev/test convenience policy; should remain an explicit image-profile decision rather than silently baked into base overlay. |
| `/etc/systemd/system/getty@tty1.service.d/{override,autologin}.conf` + `/usr/local/bin/autologin` | BusyBox `getty` syntax override + tty1 autologin helper. | Dev-only autologin should not be baked into default overlay; note BusyBox `getty` syntax (`getty 0 %I ${TERM}`) for endimage build. |
| `/etc/systemd/system/{poweroff,reboot}.target.d/10-mb010-force.conf` | `JobTimeoutSec=40`, `JobTimeoutAction=reboot-force`. | Unpatched-kernel reboot safeguard; not needed once `SWRESET_SYSTEM` kernel (`7bb4776fb`) is active. |
| `/etc/systemd/system/touchmon.service` + `/usr/local/bin/touchmon-recorder.py` | Background `libinput-debug-events` logger to `/var/log/touchmon.log`. | Diagnostic tool only; not required for touch functionality. |
| `/etc/systemd/system/wlan0-up.service` + `/usr/local/bin/gs101-wifi-service.sh` | Legacy oneshot Wi-Fi bringup script (`no secret keywords`). | Superseded by NetworkManager `MINDSTORMS.nmconnection` (existing connection file in tarball left completely untouched). |

*Note on systemd enablement symlinks*: Installing the overlay into an endimage should enable `gs101-nat.service`, `touch-bind.service`, `seatd.service`, `nftables.service`, `sshd.service`, `unudhcpd@usb0.service`, and `NetworkManager.service` via `systemctl enable` (or `multi-user.target.wants` / `sysinit.target.wants` symlinks during image assembly).

---

## 4. `cand26-rootfs.tar.gz` v5 Verification & Manifest Updates

- **Archive path**: `/home/gregor/phone-second-life-data/mb010/cand-images/cand26-rootfs.tar.gz`
- **v5 Size**: `1,833,000` bytes
- **v5 SHA256**: `313ebaa5c1d2d7cd465bfb12ca1a882682e24c7fbc2dd8bb169a99ed9615f71a`
- **Entry count**: `50` (`37` entries from v4 + 5 parent directories + 8 new files; `-rwxr-xr-x` mode preserved on `./usr/local/bin/touch-bind.sh`)
- **Byte-identity verification vs. v4**:
  - `diff -rq` between extracted v4 and v5 showed ONLY the 8 newly added files/directories (`bluetooth.conf`, `gs101-gpu.conf`, `gs101-wifi.conf`, `seatd.service`, `touch-bind.service`, `unudhcpd@usb0.service.d/`, `etc/udev/`, `usr/local/`).
  - `sha256sum -c` verified **15/15** original v4 files are byte-identical in v5 (including existing `MINDSTORMS.nmconnection`, untouched).
- **Manifests updated**:
  - `/home/gregor/phone-second-life-data/mb010/cand-images/SHA256SUMS`: appended v5 line (`313ebaa5...`), all historical lines preserved.
  - `/home/gregor/phone-second-life-data/mb010/cand-images/cand26/SHA256SUMS`: appended all 8 new hashes; `sha256sum -c SHA256SUMS` passed `25/25 OK`.
  - [`Documentation/gs101/evidence/issue10-image/cand26-deployment-readiness.md`](file:///home/gregor/github_repos/linux-google-gs101/Documentation/gs101/evidence/issue10-image/cand26-deployment-readiness.md): updated `cand26-rootfs.tar.gz` row to v5.

---

## 5. Task 4 — Offline `s6sy761_core.c` Comment Note (No Build)

Added a documentation-only comment in [`drivers/input/touchscreen/s6sy761_core.c`](file:///home/gregor/github_repos/linux-google-gs101/drivers/input/touchscreen/s6sy761_core.c#L448-L458) explaining that the `the axis have not been set` warning checks `ABS_X`/`ABS_Y` prior to `input_mt_init_slots()` copying `ABS_MT_POSITION_X`/`Y`, and is confirmed a false positive by STEER 92 live `EVIOCGABS` verification (`0..1440 x 0..3120`, `res=20`). Zero executable code modified; zero builds performed.
