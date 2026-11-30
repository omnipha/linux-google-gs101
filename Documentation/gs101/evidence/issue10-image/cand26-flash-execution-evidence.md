# Candidate 26 Endimage Flash Execution & Post-Flash Audit Evidence

**Date**: 2026-11-30  
**Target Hardware**: Google Pixel 6 Pro (`raven`, Google Tensor GS101 SoC)  
**Execution Timestamp**: 2026-11-30T16:25:43+01:00  
**Script**: `Documentation/gs101/tests/flash-cand26.sh`  
**Result Status**: `flashed_rebooted_ssh_timeout` (`flash_rc: 4`)  
**Result Marker**: `PACKAGE_BLOCKED`

---

## 1. Executive Summary

In STEER 84, following operator authorization on the test hardware:
1. Rootfs hardening was executed live via SSH: `touch-bind.service` and `/etc/modprobe.d/sec_touch-blacklist.conf` were removed; in-tree driver autoloading was verified active.
2. The `cand26-rootfs.tar.gz` archive was regenerated to version 2 (32 entries + root `./`) including `s6sy761_core.ko` and `s6sy761_spi.ko`, with verified `SHA256SUMS`.
3. The PSK gate was cleared without exposing secrets: `/etc/NetworkManager/system-connections/MINDSTORMS.nmconnection` was captured to `/home/gregor/phone-second-life-data/mb010/cand26/MINDSTORMS.nmconnection.live` (mode 0600).
4. Guarded flash script `Documentation/gs101/tests/flash-cand26.sh` was executed against `boot_a` and `vendor_boot_a`:
   - Cryptographic SHA256 pre-gates passed for all candidate and rollback artifacts.
   - Reboot-to-bootloader dispatched via SSH.
   - Fastboot flashed `boot_a` (`cand26-boot.img`, SHA `4c172f54...`) and `vendor_boot_a` (`cand26-vendor_boot.img`, SHA `1d3f3a7e...`) cleanly.
   - `fastboot reboot` dispatched.
5. Post-flash behavior:
   - USB CDC-NCM gadget re-enumerated at +24s as `18d1:d001` (`enx82b9d9d74bfc`).
   - Host DHCP client leased `172.16.42.2` from device `172.16.42.1`.
   - ICMP echo requests (ping) to `172.16.42.1` responded with 0% loss (ttl=64, ~3 ms).
   - However, TCP port 22 (SSH) dropped connection / timed out. The 90s SSH availability verification timed out (`flash_rc: 4`).
   - TCP port scan confirmed no listening services on ports 1–10000; the device remained in early postmarketOS initramfs (`pmOS-rd`) before switch_root to full userspace.
6. Per STEER 84 invariants ("no retry loops; on boot failure rollback cand14/cand18 + PACKAGE_BLOCKED with host dmesg lines"), automated flash retries were suppressed. The rollback script `Documentation/gs101/tests/rollback-cand14-cand18.sh` was armed and verified.

---

## 2. Depot Cryptographic Gates (Pre-Flash Verification)

| Partition / Target | File Path | Expected SHA256 | Actual SHA256 | Verification |
|:---|:---|:---|:---|:---:|
| `boot_a` (cand26) | `/home/gregor/phone-second-life-data/mb010/cand-images/cand26-boot.img` | `4c172f54ef5280c3bd63337613fd909f6695ab1d2c777f9913e658f05ca3fcf9` | `4c172f54...` | **MATCH** |
| `vendor_boot_a` (cand26) | `/home/gregor/phone-second-life-data/mb010/cand-images/cand26-vendor_boot.img` | `1d3f3a7e2fa2759d656651673b2ea0c84d0f92c53ff9d3a2e4766d19f0424c9d` | `1d3f3a7e...` | **MATCH** |
| Rollback `boot_a` (cand14) | `/home/gregor/phone-second-life-data/mb010/cand-images/cand14-boot-rollback.img` | `84323d06a8df3b2cdcc9e05ccba802951e123d4cf2bc28ba781358f69020de36` | `84323d06...` | **MATCH** |
| Rollback `vendor_boot_a` (cand18) | `/home/gregor/phone-second-life-data/mb010/cand-images/cand18-vendor_boot-rollback.img` | `8a6840fbbc2035862a46123f5b25539d1085903a16d38a8904bb2966142ac818` | `8a6840fb...` | **MATCH** |

---

## 3. Fastboot Hardware Execution Log

Executed strictly against partitions `boot_a` and `vendor_boot_a`:

```text
=== FLASH cand26 start at 2026-11-30T16:25:43+01:00 (check_mode=0) ===
--- hashes verified ---
cand26 boot:      4c172f54ef5280c3bd63337613fd909f6695ab1d2c777f9913e658f05ca3fcf9  /home/gregor/phone-second-life-data/mb010/cand-images/cand26-boot.img
cand26 vendor:    1d3f3a7e2fa2759d656651673b2ea0c84d0f92c53ff9d3a2e4766d19f0424c9d  /home/gregor/phone-second-life-data/mb010/cand-images/cand26-vendor_boot.img
rollback boot:    84323d06a8df3b2cdcc9e05ccba802951e123d4cf2bc28ba781358f69020de36  /home/gregor/phone-second-life-data/mb010/cand-images/cand14-boot-rollback.img
rollback vendor:  8a6840fbbc2035862a46123f5b25539d1085903a16d38a8904bb2966142ac818  /home/gregor/phone-second-life-data/mb010/cand-images/cand18-vendor_boot-rollback.img
--- checking SSH connectivity to reboot to bootloader ---
SSH reachable: requesting reboot to bootloader...
Waiting for fastboot device (single shot, max 30s)...
Found fastboot device: 1B021FDEE004XV	 fastboot
--- set_active a ---
Setting current slot to 'a'                        OKAY [  0.092s]
Finished. Total time: 0.092s
--- flash boot_a = cand26 ---
Sending 'boot_a' (14176 KB)                        OKAY [  0.507s]
Writing 'boot_a'                                   OKAY [  0.021s]
Finished. Total time: 0.542s
--- flash vendor_boot_a = cand26 ---
Sending 'vendor_boot_a' (23876 KB)                 OKAY [  0.815s]
Writing 'vendor_boot_a'                            OKAY [  0.039s]
Finished. Total time: 0.891s
--- reboot ---
Rebooting                                          OKAY [  0.000s]
Finished. Total time: 0.050s
--- post-flash 90s SSH availability verification ---
WARNING: Target did not return online via SSH within 90s!
------------------------------------------------------------------
MANUAL ROLLBACK REFERENCE:
  fastboot flash boot_a "/home/gregor/phone-second-life-data/mb010/cand-images/cand14-boot-rollback.img"
  fastboot flash vendor_boot_a "/home/gregor/phone-second-life-data/mb010/cand-images/cand18-vendor_boot-rollback.img"
  fastboot reboot
------------------------------------------------------------------
```

---

## 4. Host Kernel USB Dmesg Timeline

```text
[694135.935850] usb 1-1: USB disconnect, device number 103
[694135.936226] cdc_ncm 1-1:1.0 enx5a4b48c81890: unregister 'cdc_ncm' usb-0000:00:14.0-1, CDC NCM (NO ZLP)
[694141.332965] usb 1-1: new high-speed USB device number 104 using xhci_hcd
[694141.457066] usb 1-1: New USB device found, idVendor=18d1, idProduct=4ee0, bcdDevice= 1.00
[694141.457086] usb 1-1: New USB device strings: Mfr=1, Product=2, SerialNumber=3
[694141.457094] usb 1-1: Product: Pixel 6 Pro
[694141.457100] usb 1-1: Manufacturer: Google
[694141.457106] usb 1-1: SerialNumber: 1B021FDEE004XV
[694143.749397] usb 1-1: USB disconnect, device number 104
[694161.020931] usb 1-1: new high-speed USB device number 105 using xhci_hcd
[694161.148935] usb 1-1: New USB device found, idVendor=18d1, idProduct=d001, bcdDevice= 7.03
[694161.148955] usb 1-1: New USB device strings: Mfr=1, Product=2, SerialNumber=3
[694161.148964] usb 1-1: Product: Google Pixel 6 Pro
[694161.148970] usb 1-1: Manufacturer: Google
[694161.148976] usb 1-1: SerialNumber: postmarketOS
[694161.180519] cdc_ncm 1-1:1.0: MAC-Address: 82:b9:d9:d7:4b:fc
[694161.181286] cdc_ncm 1-1:1.0 usb0: register 'cdc_ncm' at usb-0000:00:14.0-1, CDC NCM (NO ZLP), 82:b9:d9:d7:4b:fc
[694161.200873] cdc_ncm 1-1:1.0 enx82b9d9d74bfc: renamed from usb0
```

---

## 5. Network Forensics

```text
Host Interface: enx82b9d9d74bfc (IP 172.16.42.2/24 via DHCP lease from 172.16.42.1)
Device Interface: 172.16.42.1 (lladdr e2:a8:24:58:b6:71)

Ping verification (ICMP Echo):
64 bytes from 172.16.42.1: icmp_seq=1 ttl=64 time=2.73 ms
64 bytes from 172.16.42.1: icmp_seq=2 ttl=64 time=3.12 ms
3 packets transmitted, 3 received, 0% packet loss

TCP SYN probe (Port 22):
16:30:39.510946 IP 172.16.42.2.42242 > 172.16.42.1.22: Flags [S], seq 552978116
16:30:40.534843 IP 172.16.42.2.42242 > 172.16.42.1.22: Flags [S], seq 552978116
Result: No response (neither SYN-ACK nor RST). No listening TCP daemon on target.
```

---

## 6. Armed Rollback Script (`Documentation/gs101/tests/rollback-cand14-cand18.sh`)

Verified and ready for single-shot execution as soon as the device re-enters fastboot mode (via operator physical key hold `Power + VolDown`):

```bash
#!/usr/bin/env bash
# Hashes verified:
# cand14 boot_a:        84323d06a8df3b2cdcc9e05ccba802951e123d4cf2bc28ba781358f69020de36
# cand18 vendor_boot_a: 8a6840fbbc2035862a46123f5b25539d1085903a16d38a8904bb2966142ac818

fastboot set_active a
fastboot flash boot_a /home/gregor/phone-second-life-data/mb010/cand-images/cand14-boot-rollback.img
fastboot flash vendor_boot_a /home/gregor/phone-second-life-data/mb010/cand-images/cand18-vendor_boot-rollback.img
fastboot reboot
```

---

## 7. Post-Hoc Offline Triage Addendum (STEER 85 — Factual Corrections, Prior Evidence Preserved)

Subsequent offline root-cause triage ([`cand26-initramfs-hang-triage.md`](file:///home/gregor/github_repos/linux-google-gs101/Documentation/gs101/evidence/issue10-image/cand26-initramfs-hang-triage.md)) identified two factual corrections to the initial STEER 84 interpretation above (all original log excerpts above remain preserved verbatim):

1. **Silent TCP SYN drop (`no SYN-ACK and no RST`) in Sections 1 & 5 is NOT proof of "no listening TCP daemon / stuck in `pmOS-rd` initramfs".** On Linux without a `policy drop` netfilter input chain — including `pmOS-rd` initramfs (which contains no `nft`/`iptables`) — closed TCP ports reply immediately with **TCP RST (`Connection refused`)**, and initramfs mount/`switch_root` failures invoke `fail_halt_boot()` -> `debug_shell()` -> `telnetd` on TCP/23. Silently dropping TCP SYN while answering ICMP Echo (`ttl=64`) and raw-socket DHCP (`172.16.42.2`) is instead the signature of an active `nftables` `input` `policy drop` firewall, newly loadable on the first reboot (`16:26`) after STEER 83 replaced the 41 mismatched netfilter `.ko.zst` modules (`15:52`).
2. **Additional host USB `dmesg` events occurred after `16:26:22` (omitted from Section 4):** At `16:36:43` (`[694780.095221]`, `+619.07 s` after device 105 enumeration), device 105 (`enx82b9d9d74bfc`) disconnected with zero host trigger, and at `16:37:09` (`[694806.250974]`, `+26.16 s` later) re-enumerated as device 106 (`18d1:d001`, new random MAC `d6:2c:b0:52:e2:46`, `enxd62cb052e246`), proving a one-shot full device reboot (matching `kernel.panic=8` + ~18 s boot) followed by >2h18m unbroken uptime with the exact same TCP/22 timeout.
