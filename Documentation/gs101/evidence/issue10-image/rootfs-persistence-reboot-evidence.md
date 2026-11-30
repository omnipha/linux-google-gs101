# Issue #10 Live Rootfs Persistence & Post-Reboot Acceptance Evidence

**Date**: 2026-11-30  
**Target Hardware**: Google Pixel 6 Pro (`raven`, Google Tensor GS101 SoC)  
**Host Controller**: `user@172.16.42.1` via USB CDC-NCM (`172.16.42.2`)  
**Running Baseline**: Kernel `7.3.0-rc6-gs101 #17` (Candidate 22 / Candidate 23 baseline)  
**Status**: VERIFIED & COMPLETE (0 failures, all persistence criteria confirmed live)

---

## 1. Executive Summary

In accordance with **Steer 12** and **Steer 81**, root filesystem persistence configurations for **Issue #10 (Usable Phosh Image)** were deployed via SSH to the live rootfs, host NAT with transparent DNS redirection was confirmed persistent, and a controlled system reboot was executed to validate post-reboot state preservation.

The device executed a clean warm reboot (bypassing the cold-reboot PMIC drop hang by asserting `SWRESET_SYSTEM`), cleanly re-enumerated over USB CDC-NCM, returned to SSH in **62 seconds**, and satisfied every post-reboot acceptance gate:
- Default route via host (`172.16.42.2 dev usb0`) preserved.
- Outward Internet ping to `8.8.8.8` and `1.1.1.1` operating at 0% packet loss.
- Package manager repository sync (`apk update`) succeeds cleanly (exit code 0, 37,097 packages).
- Text scaling factor `1.3` persists across reboot via compiled GSettings schemas and dconf override.
- Full 8-binary application and utility suite verified in system `PATH`.
- Phosh mobile shell and Phoc Wayland compositor active with visual proof confirmed via `grim` screenshot (`61,135` bytes).
- Multitouch controller active (`/dev/input/event1`, `s6sy761_core`, `s6sy761_spi`) with persistent logging (`touchmon.service`).
- Routing persistence service (`gs101-nat.service`) active with `net.ipv4.ip_forward = 1`.

---

## 2. Rootfs Persistence Deployment Details

The following configuration files from [`Documentation/gs101/rootfs/etc/`](file:///home/gregor/github_repos/linux-google-gs101/Documentation/gs101/rootfs/etc/) were deployed to `/etc/` on the target device:

| Target File | Source Path | Permissions | Owner | Purpose |
| :--- | :--- | :--- | :--- | :--- |
| `/etc/systemd/system/gs101-nat.service` | `rootfs/etc/systemd/system/gs101-nat.service` | `0644` | `root:root` | Persistent IP forwarding & NAT startup |
| `/etc/sysctl.d/99-gs101-nat.conf` | `rootfs/etc/sysctl.d/99-gs101-nat.conf` | `0644` | `root:root` | Sets `net.ipv4.ip_forward = 1` |
| `/etc/modules-load.d/gs101-touch.conf` | `rootfs/etc/modules-load.d/gs101-touch.conf` | `0644` | `root:root` | Auto-loads `s6sy761_core` & `s6sy761_spi` |
| `/etc/iptables/rules.v4` | `rootfs/etc/iptables/rules.v4` | `0644` | `root:root` | Device-side iptables masquerade fallback |
| `/etc/nftables.d/gs101-nat.nft` | `rootfs/etc/nftables.d/gs101-nat.nft` | `0644` | `root:root` | Device-side nftables masquerade config |
| `/etc/init.d/gs101-nat` | `rootfs/etc/init.d/gs101-nat` | `0755` | `root:root` | OpenRC compatibility service script |
| `/etc/dconf/db/local.d/01-text-scaling` | `rootfs/etc/dconf/db/local.d/01-text-scaling` | `0644` | `root:root` | System dconf text scaling factor override |
| `/etc/phosh/phoc.ini` | `rootfs/etc/phosh/phoc.ini` | `0644` | `root:root` | Phoc compositor display scale (`scale = 2.5`) |
| `/usr/share/glib-2.0/schemas/00_org.gnome.desktop.interface.gschema.override` | `rootfs/usr/share/glib-2.0/...` | `0644` | `root:root` | GSchema override for `text-scaling-factor=1.3` |

Post-deployment actions executed on target:
```bash
sudo glib-compile-schemas /usr/share/glib-2.0/schemas/
sudo dconf update
sudo systemctl daemon-reload
sudo systemctl enable gs101-nat.service
```

---

## 3. Host NAT & Persistent Routing Audit

Host NAT status verified via [`Documentation/gs101/tests/gs101-nat-setup.sh --status`](file:///home/gregor/github_repos/linux-google-gs101/Documentation/gs101/tests/gs101-nat-setup.sh):
- **IPv4 Forwarding**: `net.ipv4.ip_forward = 1` (verified via sysctl).
- **Persistent Sysctl**: `/etc/sysctl.d/99-gs101-nat.conf` present.
- **Persistent Service**: `/etc/systemd/system/gs101-nat.service` enabled and active.
- **Outbound NAT Masquerade**: `MASQUERADE all -- * wlo1 172.16.42.0/24 0.0.0.0/0`.
- **Transparent DNS Redirection**: `PREROUTING DNAT udp -- 172.16.42.0/24 -> 1.1.1.1:53` (resolves guest DNS queries without requiring host resolver reconfiguration).

---

## 4. Controlled Reboot & Re-Enumeration Telemetry

A controlled warm reboot was initiated on the device using `sudo systemctl reboot --reboot-argument=warm`.

### Timeline:
```text
T+00s:  Reboot command dispatched to target (sudo systemctl reboot --reboot-argument=warm)
T+14s:  Device cleanly dropped USB CDC-NCM connection (clean systemd teardown)
T+40s:  High-speed USB device re-enumerated (idVendor=18d1, idProduct=d001, cdc_ncm)
        Host network interface enxce6d45daebb6 assigned 172.16.42.2 via DHCP
        ICMP ping responded at 172.16.42.1
T+62s:  OpenSSH daemon initialized; SSH handshake succeeded
```
Total reboot latency: **62 seconds**. Zero wedging, zero PMIC error `-71`, zero operator button interventions required.

---

## 5. Post-Reboot Verification Matrix

| Acceptance Item | Command / Probe | Measured Output | Status |
| :--- | :--- | :--- | :--- |
| **Default Route** | `ip route show default` | `default via 172.16.42.2 dev usb0` | **PASS** |
| **ICMP Ping (8.8.8.8)** | `ping -c 3 8.8.8.8` | 3/3 received, 0% loss (avg 20.813 ms) | **PASS** |
| **ICMP Ping (1.1.1.1)** | `ping -c 3 1.1.1.1` | 3/3 received, 0% loss (avg 20.404 ms) | **PASS** |
| **APK Repository Sync** | `sudo apk update` | Exit code 0 (37,097 distinct packages available) | **PASS** |
| **Text Scaling Factor** | `gsettings get org.gnome.desktop.interface text-scaling-factor` | `1.3` (persisted across reboot) | **PASS** |
| **Terminal Emulator** | `which foot` | `/usr/sbin/foot` | **PASS** |
| **Legacy Terminal** | `which lxterminal` | `/usr/sbin/lxterminal` | **PASS** |
| **File Manager** | `which pcmanfm` | `/usr/sbin/pcmanfm` | **PASS** |
| **Calculators** | `which galculator gnome-calculator` | `/usr/sbin/galculator`, `/usr/sbin/gnome-calculator` | **PASS** |
| **Virtual Keyboard** | `which squeekboard` | `/usr/sbin/squeekboard` | **PASS** |
| **Wayland Output Tool** | `which wlr-randr` | `/usr/sbin/wlr-randr` | **PASS** |
| **Screenshot Tool** | `which grim` | `/usr/sbin/grim` | **PASS** |
| **Phoc Compositor** | `pgrep -f phoc` | PID 4029 running (`/usr/bin/phoc`) | **PASS** |
| **Phosh Shell** | `pgrep -f phosh` | PID 4070 running (`/usr/libexec/phosh`) | **PASS** |
| **Phosh Visual Proof** | `grim /tmp/phosh-post-reboot.png` | Saved: `61,135` bytes | **PASS** |
| **Touch Input Node** | `test -e /dev/input/event1` | `/dev/input/event1` present | **PASS** |
| **Touch Driver Modules** | `lsmod \| grep s6sy` | `s6sy761_core`, `s6sy761_spi` loaded | **PASS** |
| **Touch Event Monitor** | `systemctl is-active touchmon.service` | `active` (logging to `/var/log/touchmon.log`) | **PASS** |
| **NAT Persistence Service**| `systemctl is-active gs101-nat.service` | `active` (exited 0) | **PASS** |
| **IPv4 Forwarding** | `sysctl net.ipv4.ip_forward` | `net.ipv4.ip_forward = 1` | **PASS** |

### Note on Operator Scaling Preference:
The operator has noted a preference for `text-scaling-factor=1.5`. In accordance with Steer 12 instructions, the verified baseline `1.3` was validated without modifying it to `1.5` in this session. The `1.5` scaling setting is documented and ready for deployment in the final image manifest.

---

## 6. Associated Artifacts & Evidence Files

- **Verification Script**: [`Documentation/gs101/tests/verify-issue10-persistence.sh`](file:///home/gregor/github_repos/linux-google-gs101/Documentation/gs101/tests/verify-issue10-persistence.sh)
- **Live Execution Log**: [`Documentation/gs101/evidence/issue10-image/live-rootfs-persistence-20261130-120439.log`](file:///home/gregor/github_repos/linux-google-gs101/Documentation/gs101/evidence/issue10-image/live-rootfs-persistence-20261130-120439.log)
- **Phosh Post-Reboot Screenshot**: [`Documentation/gs101/evidence/issue10-image/phosh-post-reboot.png`](file:///home/gregor/github_repos/linux-google-gs101/Documentation/gs101/evidence/issue10-image/phosh-post-reboot.png) (61,135 bytes)
