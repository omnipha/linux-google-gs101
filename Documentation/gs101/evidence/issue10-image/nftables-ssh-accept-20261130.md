# Permanent `nftables` USB-SSH Accept Rule & Post-Reboot Verification Attempt (STEER 90 — Issue #10)

**Date**: 2026-11-30  
**Target Hardware**: Google Pixel 6 Pro (`raven`, Google Tensor GS101 SoC)  
**Outcome**: `PACKAGE_WAITING_FOR_FASTBOOT` — Permanent `/etc/nftables.d/10-usb0-ssh.nft` rule created, syntax-checked (`nft -c` `rc=0`), additively live-applied (zero `flush ruleset`), verified over fresh SSH + `ping -I usb0 8.8.8.8` (`3/3`), and `nftables.service` re-enabled; however, the single warm reboot (`21:43:50 CET`) entered fastboot (`21:44:12 CET`), triggered the already-armed `steer89-normal-pair-watch.service` flash of the normal `cand26` pair (`21:44:21–21:44:23 CET`), booted USB CDC-NCM `18d1:d001` (`21:44:42 CET`) with no DHCPv4 lease (`ip-config-unavailable`), and disconnected from USB at `21:50:34 CET` without returning SSH within 10 minutes.  
**Prior Evidence**:
- [`cand26-debug-session-findings.md`](file:///home/gregor/github_repos/linux-google-gs101/Documentation/gs101/evidence/issue10-image/cand26-debug-session-findings.md) (`7a0bd0919`)
- [`cand26-normal-pair-prep.md`](file:///home/gregor/github_repos/linux-google-gs101/Documentation/gs101/evidence/issue10-image/cand26-normal-pair-prep.md) (`69f157ce2`)

---

## 1. Honest Verification Hierarchy (Flash != Boot != SSH != Visible Display)

- **Pre-Reboot `nftables` Rule & Live Verification**: **PASS** (`nft -c` `rc=0`, additive live apply `rc=0` without `flush ruleset`, fresh SSH OK, `ping -I usb0 8.8.8.8` `3/3`, `nftables.service` re-enabled).
- **Normal-Pair Flash (triggered by armed `steer89-normal-pair-watch.service` at `21:44:21 CET`)**: **OKAY** (`boot_a` `4c172f54...`, `vendor_boot_a` `1d3f3a7e...`, `fastboot reboot` `OKAY`).
- **Post-Reboot Boot / SSH**: **NOT VERIFIED / FAILED TO RETURN WITHIN 10 MIN** (USB CDC-NCM `18d1:d001` enumerated at `21:44:42 CET`, received zero DHCPv4 leases across 4 consecutive 45s attempts, and disconnected at `21:50:34 CET`; zero `18d1:*` devices present in `lsusb` at `21:56:03 CET`).
- **Post-Reboot Visible Display (`grim`)**: **NOT VERIFIED** (blocked by post-reboot SSH unavailability).

---

## 2. Pre-Reboot `nftables` Configuration & Syntax Validation (`21:41:49` – `21:43:22 CET`)

### 2.1 `nftables.service` Unit Definition (`systemctl cat nftables.service`)
- `ConditionPathExists=/etc/nftables.nft`
- `ExecStart=/usr/sbin/nft 'flush ruleset; include "/etc/nftables.nft"'`
- `[Install] WantedBy=sysinit.target`
- `/etc/nftables.nft` (`2348` B, SHA256 `1a1fac08dfba46f2754fb7de4258fd9f3d68b1e131419bc79d25746bf9aec62c`, preserved untouched) includes `/etc/nftables.d/*.nft` at the end of the file.
- `/etc/nftables.d/gs101-nat.nft` (`659` B, SHA256 `6ba458c4f1284a40e189bb46e9723d243c51da59b6c30da553bce63b95e66618`, preserved untouched).

### 2.2 New Permanent Snippet: `/etc/nftables.d/10-usb0-ssh.nft`
- Permissions: `0644 root:root` (`247` B)
- SHA256: `559cca6941c1bf03e70f61b5ab3aa89708c6c12205830901b44805545e4bcc24`

```nft
#!/usr/sbin/nft -f
# /etc/nftables.d/10-usb0-ssh.nft
# Permanent inbound SSH accept over USB CDC-NCM gadget interface (usb0)

table inet filter {
	chain input {
		iifname "usb0" tcp dport 22 accept comment "Accept SSH over USB gadget (usb0)"
	}
}
```

### 2.3 Pre-Apply `nft -c` Validation (`nftables v1.1.7`)
All three dry-run syntax checks exited `0` before modifying the live kernel ruleset:
- `sudo nft -c -f /etc/nftables.nft` -> `rc=0`
- `sudo nft -c 'flush ruleset; include "/etc/nftables.nft"'` -> `rc=0`
- Additive live payload (from `/etc/nftables.nft` with `flush ruleset` and wildcard include omitted, plus explicit `include "/etc/nftables.d/10-usb0-ssh.nft"`) -> `rc=0`

### 2.4 Live Additive Application (Zero `flush ruleset`) & Pre-Reboot `sudo nft list ruleset`
Applied additively via `sudo nft -f -` (`LIVE_APPLY_RC=0`), keeping `table inet gs101_nat` untouched:

```nft
table inet gs101_nat {
	chain postrouting {
		type nat hook postrouting priority srcnat; policy accept;
		ip saddr 172.16.42.0/24 masquerade
	}

	chain forward {
		type filter hook forward priority filter; policy accept;
		ct state established,related accept
		ip saddr 172.16.42.0/24 accept
	}
}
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
	}

	chain output {
		type filter hook output priority filter; policy accept;
	}
}
```

### 2.5 Pre-Reboot Live Health & Service Re-Enablement (`21:43:22` – `21:43:50 CET`)
- Restored `/root/debug-backup-20261130-190141/nftables.service.wants-symlink` -> `/etc/systemd/system/sysinit.target.wants/nftables.service`, ran `sudo systemctl daemon-reload`, verified `systemctl is-enabled nftables.service` -> `enabled`.
- Fresh SSH connection verified with `table inet filter` (`policy drop`) active live: `FRESH_SSH_AFTER_LIVE_APPLY_OK 2026-11-30T21:43:22+01:00`.
- Outbound ping over `usb0` with `table inet filter` active live: `ping -I usb0 -c 3 -W 3 8.8.8.8` -> `3 packets transmitted, 3 received, 0% packet loss`, `min/avg/max = 24.693/30.402/37.009 ms`.
- Pre-reboot `boot_id`: `1174ae06-6b1b-4801-b33e-80605982fd60`, kernel `#17`, uptime `1:32`, `systemctl --failed` = `0`.

---

## 3. Single Warm Reboot (`21:43:50 CET`), Host `dmesg` & USB Enumeration Diagnostics

Exactly one warm reboot was dispatched (`sudo sync && sudo systemctl reboot --reboot-argument=warm`) at `21:43:50 CET`. No retry was attempted.

### 3.1 Reconstructed Host Timeline (`journalctl -k` & `/tmp/opencode/gs101/steer89-normal-pair-watch.log`)

| Time (CET) | Source | Event |
| :--- | :--- | :--- |
| `21:43:50` | SSH | Dispatched `sudo systemctl reboot --reboot-argument=warm` (single attempt). |
| `21:44:06` | Host kernel | `usb 1-1: USB disconnect, device number 114`; `cdc_ncm` unregistered. |
| `21:44:12` | Host kernel | `usb 1-1: new high-speed USB device number 115`: `idVendor=18d1, idProduct=4ee0` (`Product: Pixel 6 Pro`, fastboot mode; serial redacted). |
| `21:44:21` | `steer89` watcher | Armed `steer89-normal-pair-watch.service` detected fastboot (`18d1:4ee0`), passed all 4 SHA256 gates, ran `set_active a` (`OKAY`), `flash boot_a` (`4c172f54...`, `OKAY`), `flash vendor_boot_a` (`1d3f3a7e...`, `OKAY`), `fastboot reboot` (`OKAY`). |
| `21:44:23` | Host kernel | `usb 1-1: USB disconnect, device number 115` (fastboot reboot). |
| `21:44:42` | Host kernel | `usb 1-1: new high-speed USB device number 116`: `idVendor=18d1, idProduct=d001`, `Product: Google Pixel 6 Pro`, `SerialNumber: postmarketOS`; `cdc_ncm` registered (`enx22a67aaddce4`, carrier connected). |
| `21:44:42 – 21:47:43` | Host NetworkManager | 4 consecutive 45s DHCPv4 transactions on `enx22a67aaddce4` all timed out with `state changed no lease` / `ip-config-unavailable`. Neither TCP/22 nor TCP/23 responded. |
| `21:50:34` | Host kernel | `usb 1-1: USB disconnect, device number 116`; `cdc_ncm` unregistered; zero subsequent USB re-enumeration. |
| `21:54:39 – 21:56:03` | Host probes | `lsusb`: zero `18d1:*` devices present (only root hubs, webcam, ControlVault, Intel BT). `ping 172.16.42.1` 100% loss, TCP/22 & TCP/23 timed out. |

### 3.2 Host `lsusb` Snapshot (`2026-11-30T21:56:03+01:00`)

```text
Bus 001 Device 001: ID 1d6b:0002 Linux Foundation 2.0 root hub
Bus 001 Device 002: ID 0bda:565a Realtek Semiconductor Corp. Integrated_Webcam_HD
Bus 001 Device 003: ID 0a5c:5843 Broadcom Corp. BCM58200 ControlVault 3 (FingerPrint sensor + Contacted SmartCard)
Bus 001 Device 004: ID 8087:0026 Intel Corp. AX201 Bluetooth
Bus 002 Device 001: ID 1d6b:0003 Linux Foundation 3.0 root hub
Bus 003 Device 001: ID 1d6b:0002 Linux Foundation 2.0 root hub
Bus 004 Device 001: ID 1d6b:0003 Linux Foundation 3.0 root hub
```

### 3.3 Post-Reboot Verification Fields (Honest Status)
- **Post-reboot `nft list ruleset`**: Not captured (SSH unreachable after reboot).
- **Post-reboot `uptime` / `systemctl --failed`**: Not captured (SSH unreachable after reboot).
- **Post-reboot `grim` screenshot**: Not captured (SSH unreachable after reboot).
- **Watcher state**: `steer89-normal-pair-watch.service` was NOT touched or stopped; it already executed its single-shot normal-pair flash at `21:44:21 CET` and is completing its bounded post-flash SSH timeout window.

### 3.4 Key Diagnostic Observation for Next Fastboot Window
1. `systemctl reboot --reboot-argument=warm` rebooted into fastboot (`18d1:4ee0`) on `#17`, causing the armed `steer89-normal-pair-watch.service` to flash the normal `cand26` pair (`boot_a` `4c172f54...` + `vendor_boot_a` `1d3f3a7e...`).
2. On the subsequent normal-pair boot (`21:44:42 CET`), `18d1:d001` enumerated cleanly, but host NetworkManager received **zero DHCPv4 leases** (`no lease`) for 5m52s before USB disconnected completely at `21:50:34 CET`.
3. Because normal `vendor_boot_a` (`1d3f3a7e...`) has no `pmos.debug-shell`, diagnosing why `unudhcpd` failed to lease and why USB disconnected at `21:50:34 CET` (e.g., whether `nftables.nft` dropped DHCP UDP/67 or userspace stalled/powered off) requires an owner physical power/fastboot check (`Power + VolDown`).
