# Host -> Device -> WLAN NAT Forwarding Fix, Acceptance Evidence & `s6sy761` Axis Diagnosis (STEER 92 — Issue #10)

**Date**: 2026-12-01  
**Target Hardware**: Google Pixel 6 Pro (`raven`, Google Tensor GS101 SoC)  
**Booted Kernel**: `Linux mb010 7.3.0-rc6-gs101 #17 SMP PREEMPT Sat Nov 28 06:45:21 CET 2026 aarch64` (`NO_DEBUG_SHELL` in `/proc/cmdline`, uptime `28 min` at `10:16:24 CET`)  
**Scope**: Live `nftables` forwarding & NAT de-duplication over SSH, real Host -> Device -> `wlan0` ICMP/TCP/conntrack NAT acceptance testing, persistent overlay + `cand26-rootfs.tar.gz` v4 packaging, and read-only `s6sy761` touch axis/DT/IRQ142 diagnosis. **Zero flash, zero fastboot/adb, zero kernel builds.**

---

## 1. Honest Verification Hierarchy (Flash != Boot != Visible Display != NAT Acceptance)

| Layer | Status | Empirical Evidence |
| :--- | :---: | :--- |
| **Flash** | **No new flash today** | Prior `steer89` normal `cand26` pair flash (`boot_a` `4c172f54...`, `vendor_boot_a` `1d3f3a7e...`) retained untouched; zero fastboot/partition I/O in STEER 92. |
| **Boot / SSH** | **PASS (verified `10:16:24 CET`)** | `Linux mb010 7.3.0-rc6-gs101 #17`, `/proc/cmdline` free of `pmos.debug-shell`, `0` failed systemd units, `nftables.service` + `gs101-nat.service` + `sshd.service` + `touchmon.service` + `unudhcpd@usb0.service` all `active`, SSH `user@172.16.42.1` healthy before and after `systemctl restart nftables.service`. |
| **Visible Display** | **PASS (supervisor-verified `09:56 CET`)** | Supervisor `grim` capture (`09:56 CET`) confirmed rendered Phosh lockscreen with clock (`09:56, Tuesday, December 1`); `phoc`/`phosh` running. *(Not re-captured in STEER 92.)* |
| **Host -> Device -> `wlan0` NAT Acceptance** | **PASS (verified `10:17:19–10:17:35 CET`)** | Host `172.16.42.2` routed via `172.16.42.1`: ICMP `4/4` (`0%` loss, `ttl=63`, `4.7–10.2 ms`), TCP/80 `HTTP/1.1 200 OK`, and live `/proc/net/nf_conntrack` entries proving `172.16.42.2` masqueraded to `wlan0` (`192.168.178.131`). See Section 3.3 for the `usb0` vs `wlan0` default-route metric note for off-subnet internet targets. |

---

## 2. Root Cause & Live `nftables` Fix (`10:16:24` – `10:17:00 CET`)

### 2.1 Root Cause of Dead Forwarding & Duplicate NAT Rules
1. **Empty `policy drop` forward chain**: `/etc/nftables.nft` defines `table inet filter { chain forward { type filter hook forward priority 0; policy drop; } }` with zero rules. Although `table inet gs101_nat` had a separate `chain forward` with `policy accept` at the same hook/priority, in `nftables` **every base chain on the same hook is evaluated independently** — accepting in `inet gs101_nat forward` does not bypass `inet filter forward`, which dropped all forwarded packets.
2. **Duplicate rules in `table inet gs101_nat`**: `/etc/nftables.nft` runs `include "/etc/nftables.d/*.nft"` during `nftables.service`, and `gs101-nat.service` then ran `nft -f /etc/nftables.d/gs101-nat.nft` a second time without flushing `table inet gs101_nat`, appending duplicate `postrouting` and `forward` rules.

### 2.2 Live Fix Applied (Backup + Clean Modular Ruleset)
- Original `/etc/nftables.d/gs101-nat.nft` backed up on device to `/root/nftables-backup-20261201/gs101-nat.nft.orig`.
- Added `/etc/nftables.d/20-gs101-forward.nft` (`0644 root:root`, SHA256 `e6f600967d2d2ac3fe5013b2999f6c87604cced2fc47660b1b5f7367dc0cd1e1`):
  ```nft
  #!/usr/sbin/nft -f
  # /etc/nftables.d/20-gs101-forward.nft
  # Allow USB gadget (usb0 / 172.16.42.0/24) <-> wlan0 NAT forwarding in inet filter

  table inet filter {
  	chain forward {
  		ct state { established, related } accept comment "Accept established/related forwarded traffic"
  		ct state invalid drop comment "Drop invalid forwarded traffic"
  		iifname "usb0" oifname "wlan0" ip saddr 172.16.42.0/24 accept comment "Forward USB gadget subnet to wlan0"
  	}
  }
  ```
- Updated `/etc/nftables.d/gs101-nat.nft` (`0644 root:root`, SHA256 `ac06224211e949642ee5c2a369c5b450b8da0c647b76bec33230277c4db8e6bc`) to be idempotent (`table inet gs101_nat; flush table inet gs101_nat`), scope masquerade to `oifname "wlan0"`, and remove the redundant `forward` chain:
  ```nft
  #!/usr/sbin/nft -f
  # /etc/nftables.d/gs101-nat.nft
  # Persistent NAT Masquerade rules for Google Tensor GS101 (raven)

  table inet gs101_nat
  flush table inet gs101_nat

  table inet gs101_nat {
  	chain postrouting {
  		type nat hook postrouting priority srcnat; policy accept;
  		# Outbound masquerade for USB gadget subnet over wlan0
  		oifname "wlan0" ip saddr 172.16.42.0/24 masquerade comment "Masquerade USB gadget subnet via wlan0"
  	}
  }
  ```
- `/etc/nftables.nft` (`1a1fac08...`) and `/etc/nftables.d/10-usb0-ssh.nft` (`559cca69...`) preserved untouched.

### 2.3 Validation & Soft Persistence Test (`systemctl restart`)
- Pre-apply syntax validation (`nftables v1.1.7`):
  - `sudo nft -c -f /etc/nftables.d/gs101-nat.nft` -> `rc=0`
  - `sudo nft -c -f /etc/nftables.nft` -> `rc=0`
  - `sudo nft -c 'flush ruleset; include "/etc/nftables.nft"'` -> `rc=0`
- Soft persistence test:
  - `sudo systemctl restart nftables.service` -> `active`
  - `sudo systemctl restart gs101-nat.service` -> `active`
  - Fresh SSH connection immediately after restart: `FRESH_SSH_POST_RESTART_OK 2026-12-01T10:17:00+01:00`.
- Post-restart `sudo nft list ruleset` confirmed **zero duplicate rules**:
  ```nft
  table inet filter {
  	chain input {
  		type filter hook input priority filter; policy drop;
  		iifname "lo" accept comment "Accept any localhost traffic"
  		ct state { established, related } accept comment "Accept traffic originated from us"
  		ct state invalid drop comment "Drop invalid connections"
  		tcp dport 113 reject with tcp reset comment "Reject IDENT connections immediately"
  		ip protocol icmp icmp type { echo-reply, destination-unreachable, echo-request, time-exceeded, parameter-problem } accept comment "Accept ICMP"
  		icmpv6 type { destination-unreachable, packet-too-big, time-exceeded, parameter-problem, echo-request, echo-reply } accept comment "Accept basic IPv6 functionality"
  		icmpv6 type { nd-router-solicit, nd-router-advert, nd-neighbor-solicit, nd-neighbor-advert } ip6 hoplimit 255 accept comment "Allow IPv6 SLAAC"
  		icmpv6 type { mld-listener-query, mld-listener-report, mld-listener-done, mld2-listener-report } ip6 saddr fe80::/10 ip6 hoplimit 1 accept comment "Allow IPv6 multicast listener discovery on link-local"
  		ip6 saddr fe80::/10 udp sport 547 udp dport 546 accept comment "Accept DHCPv6 replies from IPv6 link-local addresses"
  		iifname "usb0" tcp dport 22 accept comment "Accept SSH over USB gadget (usb0)"
  	}

  	chain forward {
  		type filter hook forward priority filter; policy drop;
  		ct state { established, related } accept comment "Accept established/related forwarded traffic"
  		ct state invalid drop comment "Drop invalid forwarded traffic"
  		iifname "usb0" oifname "wlan0" ip saddr 172.16.42.0/24 accept comment "Forward USB gadget subnet to wlan0"
  	}

  	chain output {
  		type filter hook output priority filter; policy accept;
  	}
  }
  table inet gs101_nat {
  	chain postrouting {
  		type nat hook postrouting priority srcnat; policy accept;
  		oifname "wlan0" ip saddr 172.16.42.0/24 masquerade comment "Masquerade USB gadget subnet via wlan0"
  	}
  }
  ```

---

## 3. Host -> Device -> `wlan0` NAT Acceptance Test Evidence (`10:17:19` – `10:17:35 CET`)

From host `vmware007` (`enx8241ed579082` `172.16.42.2/24`), temporary `/32` routes were installed via `172.16.42.1 dev enx8241ed579082` and cleaned up automatically via `trap` immediately after verification.

### 3.1 ICMP & TCP/80 NAT Acceptance Results (`192.168.178.1` via `172.16.42.1`)
- **Route check (`10:17:19 CET`)**: `192.168.178.1 via 172.16.42.1 dev enx8241ed579082 src 172.16.42.2`
- **ICMP (`10:17:19–10:17:22 CET`)**: `ping -c 4 -W 2 192.168.178.1`
  - `4 packets transmitted, 4 received, 0% packet loss, time 3004ms`
  - `ttl=63` (proving 1 routed hop through `mb010`), RTT `min/avg/max/mdev = 4.705/6.576/10.209/2.186 ms` (`5.03`, `10.2`, `4.71`, `6.36 ms`).
- **TCP/80 (`10:17:22 CET`)**: `curl -sS -I --max-time 5 http://192.168.178.1/`
  - **`HTTP/1.1 200 OK`**, `Content-Type: text/html; charset=utf-8`, `Date: Tue, 01 Dec 2026 09:17:22 GMT`.

### 3.2 Device Conntrack Proof (`10:17:35 CET`)
- `net.ipv4.ip_forward = 1`
- `/proc/net/nf_conntrack` entries for `172.16.42.2` (masqueraded to `wlan0` IP `192.168.178.131`):
  ```text
  ipv4     2 icmp     1 17 src=172.16.42.2 dst=192.168.178.1 type=8 code=0 id=1038 src=192.168.178.1 dst=192.168.178.131 type=0 code=0 id=1038 mark=0 use=2
  ipv4     2 tcp      6 107 TIME_WAIT src=172.16.42.2 dst=192.168.178.1 sport=51408 dport=80 src=192.168.178.1 dst=192.168.178.131 sport=80 dport=51408 [ASSURED] mark=0 use=2
  ```
- Temporary host routes removed immediately at `10:17:35 CET` (`ip route show` restored to baseline).

### 3.3 Secondary Routing Observation (Public Internet `1.1.1.1` via Device)
- Routing `1.1.1.1/32` from the host through `172.16.42.1` timed out (`4/4` ICMP loss, TCP/80 timeout) **not** because of `nftables`, but because `/etc/systemd/system/unudhcpd@usb0.service.d/route.conf` installs `default via 172.16.42.2 dev usb0` at **metric `0`**, which outranks NetworkManager's `default via 192.168.178.1 dev wlan0 metric 304`. Consequently, off-subnet packets forwarded from the host to the device loop back toward `usb0`, while `192.168.178.0/24` matches `wlan0`'s connected route and NATs cleanly.
- If full host -> device -> public-internet forwarding via `wlan0` is required later, changing `route.conf` to `ip route replace default via 172.16.42.2 dev usb0 metric 900` (keeping `usb0` as fallback when `wlan0` is down) will resolve the default-route precedence cleanly.

---

## 4. Persistence Packaging (`cand26-rootfs.tar.gz` v4)

Updated repository overlay under `Documentation/gs101/rootfs/etc/nftables.d/`:
- [`10-usb0-ssh.nft`](file:///home/gregor/github_repos/linux-google-gs101/Documentation/gs101/rootfs/etc/nftables.d/10-usb0-ssh.nft): `559cca6941c1bf03e70f61b5ab3aa89708c6c12205830901b44805545e4bcc24` (unchanged)
- [`20-gs101-forward.nft`](file:///home/gregor/github_repos/linux-google-gs101/Documentation/gs101/rootfs/etc/nftables.d/20-gs101-forward.nft): `e6f600967d2d2ac3fe5013b2999f6c87604cced2fc47660b1b5f7367dc0cd1e1` (new)
- [`gs101-nat.nft`](file:///home/gregor/github_repos/linux-google-gs101/Documentation/gs101/rootfs/etc/nftables.d/gs101-nat.nft): `ac06224211e949642ee5c2a369c5b450b8da0c647b76bec33230277c4db8e6bc` (updated idempotent masquerade)

Regenerated staged archive `/home/gregor/phone-second-life-data/mb010/cand-images/cand26-rootfs.tar.gz` (**v4**):
- **Size**: `1,832,270` bytes
- **SHA256**: `27d76eda17f7bce90f76af37fde4b03043ebfb5c3a46ed3a264320aa8a20b7bd`
- **Entry count**: `37` (`diff -rq` against v3 confirmed ONLY `20-gs101-forward.nft` added and `gs101-nat.nft` updated; all other 35 entries byte-identical).
- Updated `/home/gregor/phone-second-life-data/mb010/cand-images/SHA256SUMS` (v4 line appended, old lines preserved), `/home/gregor/phone-second-life-data/mb010/cand-images/cand26/SHA256SUMS` (`17/17 OK`), and [`cand26-deployment-readiness.md`](file:///home/gregor/github_repos/linux-google-gs101/Documentation/gs101/evidence/issue10-image/cand26-deployment-readiness.md).

---

## 5. Secondary Investigation: `s6sy761` Axis Warning & IRQ142 (`gpa9`)

Read-only inspection of [`drivers/input/touchscreen/s6sy761_core.c`](file:///home/gregor/github_repos/linux-google-gs101/drivers/input/touchscreen/s6sy761_core.c#L438-L456), [`arch/arm64/boot/dts/exynos/google/gs101-raven.dts`](file:///home/gregor/github_repos/linux-google-gs101/arch/arm64/boot/dts/exynos/google/gs101-raven.dts#L123-L151), and live `/dev/input/event1` resolved both observations completely:

1. **Why `dmesg` prints `s6sy761 spi0.0: the axis have not been set` (False-Positive Ordering Bug)**:
   - In `s6sy761_probe()` (`s6sy761_core.c:438–454`):
     - Lines 438–439 set `ABS_MT_POSITION_X` and `ABS_MT_POSITION_Y` from hardware `S6SY761_PANEL_INFO` (read over SPI from chip `devid=0x3792`).
     - Line 446 calls `touchscreen_parse_properties(sdata->input, true, &sdata->prop)`, which also populates `ABS_MT_POSITION_X/Y` (not `ABS_X/Y`).
     - **Line 448 checks `!input_abs_get_max(sdata->input, ABS_X) || !input_abs_get_max(sdata->input, ABS_Y)` BEFORE `input_mt_init_slots()` at line 453 copies `ABS_MT_POSITION_X/Y` into `ABS_X/Y`.**
   - **Live `EVIOCGABS` ioctl proof on `/dev/input/event1` (`10:18:55 CET`)**:
     ```text
     ABS_X             : val=0 min=0 max=1440 fuzz=0 flat=0 res=20
     ABS_Y             : val=0 min=0 max=3120 fuzz=0 flat=0 res=20
     ABS_MT_POSITION_X : val=0 min=0 max=1440 fuzz=0 flat=0 res=20
     ABS_MT_POSITION_Y : val=0 min=0 max=3120 fuzz=0 flat=0 res=20
     ABS_MT_SLOT       : val=0 min=0 max=17 fuzz=0 flat=0 res=0
     ABS_MT_TRACKING_ID: val=0 min=0 max=65535 fuzz=0 flat=0 res=0
     ```
   - `/var/log/touchmon.log` confirms `libinput` recognized the panel cleanly at `09:47`:
     `-event1 DEVICE_ADDED s6sy761 seat0 default group1 cap:t size 72x156mm ntouches 18 calib`.
   - **DT note**: The currently flashed `cand26` `vendor_boot_a` DTB still has `compatible = "sec,sec_ts"` + `sec,max_coords = <1440 3120>` (no `touchscreen-size-x`/`y`), which works because hardware `S6SY761_PANEL_INFO` supplies `1440x3120`; `gs101-raven.dts` on `main` already includes `compatible = "samsung,s6sy791"` + `touchscreen-size-x = <1440>; touchscreen-size-y = <3120>`. Future driver cleanup in `s6sy761_core.c`: check `ABS_MT_POSITION_X`/`ABS_MT_POSITION_Y` (or move the check after `input_mt_init_slots()`) and remove duplicate `ABS_MT_TOUCH_MAJOR`/`MINOR` lines 442–443.
2. **Why `IRQ 142` (`gpa9` pin 0, `s6sy761_irq`) stayed at `8`**:
   - Verified hardware/driver liveness: `/sys/bus/spi/devices/spi0.0/devid = 0x3792`, `power/runtime_status = active`, `power/control = on`, `gpp26` gpio-1 (`ts-spi-sel`) = `out lo` (AP owns touch SPI bus), and `/dev/input/event1` is open by `seatd`, `phoc`, and `libinput-debug-events` (`touchmon.service`, which calls `s6sy761_input_open` -> `S6SY761_SENSE_ON`).
   - The `8` interrupts at boot correspond to initial controller boot/status events drained on probe/open; with zero finger contacts since `09:47`, staying at `8` is normal idle touchscreen behavior. *(No owner touch request issued in STEER 92.)*
