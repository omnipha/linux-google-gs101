# Default-Route Metric 900, Host -> Device -> Public Internet NAT Acceptance & `cand27` Bundle (STEER 95 — Issue #10)

**Date**: 2026-12-01  
**Target Hardware**: Google Pixel 6 Pro (`raven`, Google Tensor GS101 SoC)  
**Booted Kernel**: `Linux mb010 7.3.0-rc6-gs101 #17 SMP PREEMPT Sat Nov 28 06:45:21 CET 2026 aarch64`  
**Scope**: Live `usb0` default-route metric change (`metric 900`), end-to-end Host -> Device -> Public Internet NAT acceptance (ICMP, HTTP/80, DNS/UDP53 + conntrack), `s6sy761_core.c` comment verification, and `cand27` bundle staging (**NO flash, NO fastboot/adb, NO kernel build**).

---

## 1. Honest Verification Hierarchy (Flash != Boot != Visible Display != NAT Internet Acceptance)

| Layer | Status | Empirical Evidence |
| :--- | :---: | :--- |
| **Flash (`cand27`)** | **NOT EXECUTED** | `cand27` staged offline in `/home/gregor/phone-second-life-data/mb010/cand-images/` with full SHA256 gates and rollback plan; zero fastboot/partition writes. |
| **Boot / SSH** | **PASS (live `#17`)** | Device running verified `cand26` normal boot (`#17`, no `pmos.debug-shell`); SSH `user@172.16.42.1` survived route metric change (`SSH_SURVIVED_METRIC_900_OK 2026-12-01T11:45:28+01:00`). |
| **Visible Display** | **PASS (prior live boot)** | Unchanged live boot with Phosh/Phoc visible (`grim` verified at `09:56` / `10:46 CET`); not re-captured in STEER 95. |
| **Host -> Device -> Public Internet NAT Acceptance** | **PASS (`11:45:57–11:46:02 CET`)** | ICMP `1.1.1.1` `4/4` (`0%` loss, `ttl=55`, `12.97–19.94 ms`), TCP/80 `http://example.com/` `HTTP/1.1 200 OK`, DNS `github.com` resolved + UDP/53 via `1.1.1.1`, and live `/proc/net/nf_conntrack` entries for all three protocols masqueraded from `172.16.42.2` to `wlan0` (`192.168.178.131`). |

---

## 2. Task A — Live `usb0` Default-Route Metric 900 & Overlay Persistence (`11:45:28 CET`)

### 2.1 Before Snapshot (`ip route show` on device)
```text
default via 172.16.42.2 dev usb0 
default via 192.168.178.1 dev wlan0  metric 304 
default via 192.168.178.1 dev wlan0  src 192.168.178.131  metric 600 
172.16.0.0/16 dev usb0 scope link  src 172.16.42.1 
192.168.178.0/24 dev wlan0 scope link  src 192.168.178.131 
192.168.178.0/24 dev wlan0 scope link  src 192.168.178.131  metric 600 
```
- Original `/etc/systemd/system/unudhcpd@usb0.service.d/route.conf` (`0d2e846f...`) backed up on device to `/root/route-backup-20261201/route.conf.orig`.

### 2.2 Live Change & Persistence
- Applied live: `sudo ip route replace default via 172.16.42.2 dev usb0 metric 900` and removed legacy metric-0 `default via 172.16.42.2 dev usb0` (`172.16.0.0/16` and all `wlan0` routes left untouched).
- Persisted identically on device (`/etc/systemd/system/unudhcpd@usb0.service.d/route.conf`, `systemctl daemon-reload`) and in repo [`Documentation/gs101/rootfs/etc/systemd/system/unudhcpd@usb0.service.d/route.conf`](file:///home/gregor/github_repos/linux-google-gs101/Documentation/gs101/rootfs/etc/systemd/system/unudhcpd@usb0.service.d/route.conf) (`0644`, SHA256 `268cc6300b907aa4eb07bfe2599736857f317ed378a3618cdf84b6b4677c0eed`):
  ```ini
  [Service]
  ExecStartPost=/sbin/ip route replace default via 172.16.42.2 dev usb0 metric 900
  ```

### 2.3 After Snapshot (`ip route show` & `ip route get 1.1.1.1`)
```text
default via 192.168.178.1 dev wlan0  metric 304 
default via 192.168.178.1 dev wlan0  src 192.168.178.131  metric 600 
default via 172.16.42.2 dev usb0  metric 900 
172.16.0.0/16 dev usb0 scope link  src 172.16.42.1 
192.168.178.0/24 dev wlan0 scope link  src 192.168.178.131 
192.168.178.0/24 dev wlan0 scope link  src 192.168.178.131  metric 600 
```
- `ip route get 1.1.1.1` on device: `1.1.1.1 via 192.168.178.1 dev wlan0 src 192.168.178.131`
- Fresh SSH verification: `SSH_SURVIVED_METRIC_900_OK 2026-12-01T11:45:28+01:00`
- **Exact Revert**:
  ```sh
  sudo ip route replace default via 172.16.42.2 dev usb0
  sudo ip route del default via 172.16.42.2 dev usb0 metric 900
  sudo cp -a /root/route-backup-20261201/route.conf.orig /etc/systemd/system/unudhcpd@usb0.service.d/route.conf
  sudo systemctl daemon-reload
  ```

---

## 3. Task B — Host -> Device -> Public Internet NAT Acceptance (`11:45:57` – `11:46:02 CET`)

From host `vmware007` (`enx8241ed579082` `172.16.42.2/24`), temporary `/32` routes were installed via `172.16.42.1` for `1.1.1.1/32` and `104.20.23.154/32` (`example.com` IPv4), with `trap` cleanup restoring host routes on exit:

- **Route verification (`11:45:57 CET`)**:
  - `1.1.1.1 via 172.16.42.1 dev enx8241ed579082 src 172.16.42.2`
  - `104.20.23.154 via 172.16.42.1 dev enx8241ed579082 src 172.16.42.2`
- **ICMP (`ping -c 4 -W 3 1.1.1.1`, `11:45:57–11:46:00 CET`)**:
  - `4 packets transmitted, 4 received, 0% packet loss, time 3006ms`
  - `ttl=55` (public internet hop via Cloudflare, decremented across `mb010`), RTT `min/avg/max/mdev = 12.966/16.256/19.941/2.847 ms` (`18.1`, `14.1`, `19.9`, `13.0 ms`).
- **TCP/80 (`curl -4 -sS -I http://example.com/`, `11:46:00 CET`)**:
  - **`HTTP/1.1 200 OK`** (`Server: cloudflare`, `Content-Type: text/html; charset=utf-8`, `Date: Tue, 01 Dec 2026 10:46:00 GMT`).
- **DNS (`getent hosts github.com` & `dig @1.1.1.1 github.com A`, `11:46:00 CET`)**:
  - `getent hosts github.com` -> `20.250.119.67`
  - `dig +short @1.1.1.1 github.com A` (routed over `172.16.42.1`) -> `140.82.121.4`
- **Device `/proc/net/nf_conntrack` Proof (`11:46:02 CET`, `ip_forward=1`)**:
  ```text
  ipv4     2 icmp     1 29 src=172.16.42.2 dst=1.1.1.1 type=8 code=0 id=1056 src=1.1.1.1 dst=192.168.178.131 type=0 code=0 id=1056 mark=0 use=2
  ipv4     2 tcp      6 119 TIME_WAIT src=172.16.42.2 dst=104.20.23.154 sport=49210 dport=80 src=104.20.23.154 dst=192.168.178.131 sport=80 dport=49210 [ASSURED] mark=0 use=2
  ipv4     2 udp      17 29 src=172.16.42.2 dst=1.1.1.1 sport=59773 dport=53 src=1.1.1.1 dst=192.168.178.131 sport=53 dport=59773 mark=0 use=2
  ```
- **Cleanup verified (`11:46:01 CET`)**: temporary `/32` routes removed cleanly; `ip route show` restored to baseline.

---

## 4. Task C — `s6sy761_core.c` Comment Verification (No Functional Change, Zero Build)

Verified [`drivers/input/touchscreen/s6sy761_core.c`](file:///home/gregor/github_repos/linux-google-gs101/drivers/input/touchscreen/s6sy761_core.c#L448-L463) already carries the comment-only note directly above the `ABS_X`/`ABS_Y` warning documenting that the check executes before `input_mt_init_slots()` copies `ABS_MT_POSITION_X`/`ABS_MT_POSITION_Y` (confirmed false positive via live `EVIOCGABS` `0..1440 x 0..3120`, `res=20`). Zero functional code changes; zero kernel builds performed.

---

## 5. Task D — `cand27` Staged Bundle & Flash / Rollback Plan (NO Flash Executed)

### 5.1 Staged Artifacts (`/home/gregor/phone-second-life-data/mb010/cand-images/`)

| Artifact | Size (Bytes) | Verified SHA256 | Notes |
| :--- | :---: | :--- | :--- |
| `cand27-boot.img` (`cand27/boot.img`) | 14,516,224 | `4c172f54ef5280c3bd63337613fd909f6695ab1d2c777f9913e658f05ca3fcf9` | Matches verified `cand26-boot.img` (`#17`) |
| `cand27-vendor_boot.img` (`cand27/vendor_boot.img`) | 24,449,024 | `1d3f3a7e2fa2759d656651673b2ea0c84d0f92c53ff9d3a2e4766d19f0424c9d` | Matches verified `cand26-vendor_boot.img` |
| `cand27-rootfs.tar.gz` | 1,835,051 | `3b5e69a1c4fec3484be4d40ff0ebe21dcf078de6d9b7238aeaa68846a15e1dc3` | 65 entries: v6 (`c381e626...`) + `route.conf` `metric 900` (`268cc630...`); `-rwxr-xr-x` on `touch-bind.sh`, 7 real `.wants` symlinks preserved |
| `cand27/SHA256SUMS` | — | `29/29 OK` | Covers `boot.img`, `vendor_boot.img`, and all 27 regular rootfs files |

- `cand-images/SHA256SUMS` updated by appending all three `cand27-*` entries while keeping all historical `cand14`/`cand18`/`cand22`/`cand23`/`cand24`/`cand26` lines intact.
- `cand26-rootfs.tar.gz` (v6, `c381e626...`) and `cand26-{boot,vendor_boot}.img` preserved untouched as rollback references.

### 5.2 Owner-Authorized Flash & Rollback Plan (Documentation Only — NOT Executed)

> [!CAUTION]
> **NO flash was executed in STEER 95.** Any device flash requires explicit owner authorization and physical fastboot entry. Never touch `bootloader`, `vbmeta`, `AVB`, `modem`, `efs`, `persist`, or `super`; never relock.

1. **Pre-flash cryptographic verification**:
   ```bash
   cd /home/gregor/phone-second-life-data/mb010/cand-images/cand27 && sha256sum -c SHA256SUMS
   ```
2. **Flash (`boot_a` + `vendor_boot_a` ONLY, owner-triggered fastboot window)**:
   ```bash
   fastboot set_active a
   fastboot flash boot_a /home/gregor/phone-second-life-data/mb010/cand-images/cand27-boot.img
   # SHA256: 4c172f54ef5280c3bd63337613fd909f6695ab1d2c777f9913e658f05ca3fcf9
   fastboot flash vendor_boot_a /home/gregor/phone-second-life-data/mb010/cand-images/cand27-vendor_boot.img
   # SHA256: 1d3f3a7e2fa2759d656651673b2ea0c84d0f92c53ff9d3a2e4766d19f0424c9d
   fastboot reboot
   ```
3. **Rootfs overlay deployment (over verified SSH after boot, preserving live PSK)**:
   Extract `cand27-rootfs.tar.gz` (`3b5e69a1...`) onto `/` (excluding `MINDSTORMS.nmconnection` if live PSK is already provisioned), run `depmod -a 7.3.0-rc6-gs101`, `systemctl daemon-reload`, and verify `nft -c -f /etc/nftables.nft` + `ip route show` + host-to-internet NAT + `grim`.
4. **Rollback Plan (`cand26` pair)**:
   ```bash
   fastboot set_active a
   fastboot flash boot_a /home/gregor/phone-second-life-data/mb010/cand-images/cand26-boot.img
   # SHA256: 4c172f54ef5280c3bd63337613fd909f6695ab1d2c777f9913e658f05ca3fcf9
   fastboot flash vendor_boot_a /home/gregor/phone-second-life-data/mb010/cand-images/cand26-vendor_boot.img
   # SHA256: 1d3f3a7e2fa2759d656651673b2ea0c84d0f92c53ff9d3a2e4766d19f0424c9d
   fastboot reboot
   # Emergency initramfs recovery: cand26-debug-shell/{boot,vendor_boot}.img (4c172f54... / c0fca4c2...)
   ```
