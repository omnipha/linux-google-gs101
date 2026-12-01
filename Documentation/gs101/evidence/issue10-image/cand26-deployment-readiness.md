# Candidate 26 Deployment Readiness Evidence (Issue #10)

**Date**: 2026-11-30  
**Target Hardware**: Google Pixel 6 Pro (`raven`, Tensor GS101 SoC)  
**Execution Status**: PREPARED OFFLINE (Strictly Zero Device Writes / Zero Flash)  
**Package Output Location**: `/home/gregor/phone-second-life-data/mb010/cand-images/`  
**Manifest Hash File**: `/home/gregor/phone-second-life-data/mb010/cand-images/SHA256SUMS`  

---

## 1. Executive Summary & Candidate Composition

Under STEER 75, Candidate 26 (`cand26`) consolidates the live-verified, production-stable hardware state into a reproducible, deployable offline candidate release package.

`cand26` unifies:
1. **Candidate 22 Kernel Payload**: Known-good Linux kernel `7.3.0-rc6-gs101 #17` (`cand22-boot.img`).
2. **Candidate 23 Dual-FDT Vendor Boot Payload**: Production DTB region (`cand23-vendor_boot.img`) with PCIe RC1 and Bluetooth USI/UART serdev bindings.
3. **Broadcom FullMAC Driver Module (`6d3dc0a8`)**: Roam-stabilized, deadlock-free `bcmdhd.ko` (built under STEER 73+74, running live since 13:56 CET with 0 failures, 0 FW traps, and >50 minutes continuous reachability).
4. **NetworkManager Configuration**:
   - Device filter `/etc/NetworkManager/conf.d/90-mb010.conf`: Keeps `usb0`, `wlan1`, `aware_nmi0`, and `radiotap0` unmanaged.
   - Connection profile `/etc/NetworkManager/system-connections/MINDSTORMS.nmconnection`: Pinned to BSSID `04:B4:FE:2A:4B:0E`, 5 GHz band (`band=a`), powersave disabled (`powersave=2`), and **without the WLAN PSK** in compliance with repository secrecy requirements.
5. **Display & Compositor Usability**:
   - `/etc/phosh/phoc.ini`: Output scale `2.5` (`[output:Unknown-1] scale = 2.5`).
   - Interface text scaling: `1.0` (standard) paired with `1.3` GSchema/dconf override.
6. **Self-Reset Sysctl Configuration**:
   - `/etc/sysctl.d/90-mb010-selfreset.conf`: Configured strictly with kernel-supported keys (`kernel.panic = 8`, `kernel.panic_on_rcu_stall = 1`, `kernel.panic_on_oops = 1`), purging the unsupported keys (`softlockup_panic`, `hung_task_panic`, and `hung_task_timeout_secs`) that fail sysctl writes on kernel `#17`.

---

## 2. Cryptographic Checksum & Artifact Matrix

All artifacts are persisted in durable storage at `/home/gregor/phone-second-life-data/mb010/cand-images/` and verified against `SHA256SUMS`:

| Artifact Name | Path | Size (Bytes) | SHA256 Checksum | Architectural Role |
| :--- | :--- | :--- | :--- | :--- |
| `cand26-boot.img` | `cand-images/cand26-boot.img` | 14,516,224 | `4c172f54ef5280c3bd63337613fd909f6695ab1d2c777f9913e658f05ca3fcf9` | Kernel `7.3.0-rc6-gs101 #17` (cand22 baseline) |
| `cand26-vendor_boot.img` | `cand-images/cand26-vendor_boot.img` | 24,449,024 | `1d3f3a7e2fa2759d656651673b2ea0c84d0f92c53ff9d3a2e4766d19f0424c9d` | Vendor boot (dual-FDT region + PCIe/BT DTB) |
| `cand26-bcmdhd.ko` | `cand-images/cand26-bcmdhd.ko` | 8,398,128 | `6d3dc0a87fc83e1d34b81ec94782a16d80eb3c15e5be2e9733103e2d1b3a01c9` | Patched Broadcom Wi-Fi FullMAC driver |
| `cand26-rootfs.tar.gz` | `cand-images/cand26-rootfs.tar.gz` | 1,835,031 | `c381e626b01a8949fd04299f0e716f1fa935f67d702c55f52be71a5234fc493a` | Staged rootfs overlay archive v6 (65 entries: v5 + `etc/dconf/{profile/user,db/local,db/local.d/00-no-lockscreen,db/local.d/locks/00-no-lockscreen}` + 7 systemd `.wants` symlinks; supersedes v5 `313ebaa5...`, v4 `27d76eda...`, v3 `17e86ce7...`, v2 `dad22650...`, v1 `71916934...`) |
| `cand27-boot.img` | `cand-images/cand27-boot.img` | 14,516,224 | `4c172f54ef5280c3bd63337613fd909f6695ab1d2c777f9913e658f05ca3fcf9` | Candidate 27 boot payload (identical to verified `cand26-boot.img`, kernel `#17`) |
| `cand27-vendor_boot.img` | `cand-images/cand27-vendor_boot.img` | 24,449,024 | `1d3f3a7e2fa2759d656651673b2ea0c84d0f92c53ff9d3a2e4766d19f0424c9d` | Candidate 27 vendor_boot payload (identical to verified `cand26-vendor_boot.img`) |
| `cand27-rootfs.tar.gz` | `cand-images/cand27-rootfs.tar.gz` | 1,835,051 | `3b5e69a1c4fec3484be4d40ff0ebe21dcf078de6d9b7238aeaa68846a15e1dc3` | Candidate 27 staged rootfs overlay (65 entries: v6 + `unudhcpd@usb0.service.d/route.conf` `metric 900` for full host->device->Internet NAT) |
| Unpacked Depots | `cand-images/cand26/`, `cand-images/cand27/` | Directories | Verified (`29/29 OK`) | Ready-to-deploy unpacked filesystem trees (NO flash without owner authorization) |

### 2.1 Rollback Reference Anchors
In accordance with system recovery procedures, verified rollback anchors remain registered in `SHA256SUMS`:
- `cand14-boot-rollback.img`: `84323d06a8df3b2cdcc9e05ccba802951e123d4cf2bc28ba781358f69020de36`
- `cand18-vendor_boot-rollback.img`: `8a6840fbbc2035862a46123f5b25539d1085903a16d38a8904bb2966142ac818`

---

## 3. Configuration Payload Inspection

### 3.1 NetworkManager Device Filter (`/etc/NetworkManager/conf.d/90-mb010.conf`)
```ini
[keyfile]
unmanaged-devices=interface-name:usb0;interface-name:wlan1;interface-name:aware_nmi0;interface-name:radiotap0
```

### 3.2 NetworkManager Connection Profile (`/etc/NetworkManager/system-connections/MINDSTORMS.nmconnection`)
Permissions: `0600 root:root`
```ini
[connection]
id=MINDSTORMS
uuid=6b0c2656-11f8-4e89-b541-0b5c102b0c26
type=wifi
interface-name=wlan0

[wifi]
mode=infrastructure
ssid=MINDSTORMS
bssid=04:B4:FE:2A:4B:0E
band=a
powersave=2

[wifi-security]
key-mgmt=wpa-psk

[ipv4]
method=auto

[ipv6]
method=auto
```
*Note: WLAN pre-shared key is excluded from public repository artifacts.*

### 3.3 Hardened Self-Reset Sysctl (`/etc/sysctl.d/90-mb010-selfreset.conf`)
Permissions: `0644 root:root`
```ini
# Reboot into PMIC recovery within 8s on panic / stall
kernel.panic = 8
kernel.panic_on_rcu_stall = 1
kernel.panic_on_oops = 1
```
*Note: Excluded `softlockup_panic`, `hung_task_panic`, and `hung_task_timeout_secs` because kernel `#17` does not have `CONFIG_SOFTLOCKUP_DETECTOR` or `CONFIG_DETECT_HUNG_TASK` compiled in.*

### 3.4 Phoc Compositor Configuration (`/etc/phosh/phoc.ini`)
Permissions: `0644 root:root`
```ini
[output:Unknown-1]
scale = 2.5
```

### 3.5 Reproducible `dconf` Database Compilation & Systemd Enablement (v6)
- **Profile**: `etc/dconf/profile/user` (`user-db:user`, `system-db:local`, `system-db:ibus`; SHA256 `66d019d8...`).
- **Source keyfiles & locks**:
  - `etc/dconf/db/local.d/00-no-lockscreen` (`#9` lockscreen-off persistence; SHA256 `5172d9af...`)
  - `etc/dconf/db/local.d/locks/00-no-lockscreen` (`#9` locks; SHA256 `498593af...`)
  - `etc/dconf/db/local.d/01-text-scaling` (`#10` `text-scaling-factor=1.3`; SHA256 `40a29722...`)
- **Reproducible compile command**:
  ```bash
  dconf compile Documentation/gs101/rootfs/etc/dconf/db/local Documentation/gs101/rootfs/etc/dconf/db/local.d
  ```
  Verified deterministic across repeated offline runs and bit-for-bit identical to live `/etc/dconf/db/local`: `2451` B, SHA256 `999bf484c70bf574b083df2e72ffdbd0f95f3f950253bb62fdef12f139314dbf`.
- **Systemd `.wants` enablement symlinks included in v6**:
  - `etc/systemd/system/multi-user.target.wants/{touch-bind.service,gs101-nat.service,seatd.service,sshd.service,unudhcpd@usb0.service,NetworkManager.service}`
  - `etc/systemd/system/sysinit.target.wants/nftables.service`

---

## 4. Kernel Configuration Support for Future Images (Task 3)

To allow subsequent candidate kernels to compile in the lockup and hung task detectors, the necessary configuration diff is recorded in [`kernel-config-selfreset-panic.diff`](file:///home/gregor/github_repos/linux-google-gs101/Documentation/gs101/evidence/issue10-image/kernel-config-selfreset-panic.diff):

```diff
--- .config
+++ .config
@@ -7923,10 +7923,16 @@
 #
 # CONFIG_PANIC_ON_OOPS is not set
 CONFIG_PANIC_TIMEOUT=0
-# CONFIG_SOFTLOCKUP_DETECTOR is not set
+CONFIG_LOCKUP_DETECTOR=y
+CONFIG_SOFTLOCKUP_DETECTOR=y
+# CONFIG_SOFTLOCKUP_DETECTOR_INTR_STORM is not set
+CONFIG_BOOTPARAM_SOFTLOCKUP_PANIC=1
 CONFIG_HAVE_HARDLOCKUP_DETECTOR_BUDDY=y
 # CONFIG_HARDLOCKUP_DETECTOR is not set
-# CONFIG_DETECT_HUNG_TASK is not set
+CONFIG_DETECT_HUNG_TASK=y
+CONFIG_DEFAULT_HUNG_TASK_TIMEOUT=120
+CONFIG_BOOTPARAM_HUNG_TASK_PANIC=1
+CONFIG_DETECT_HUNG_TASK_BLOCKER=y
 # CONFIG_WQ_WATCHDOG is not set
 # CONFIG_WQ_CPU_INTENSIVE_REPORT is not set
 # CONFIG_TEST_LOCKUP is not set
```

Enabling these symbols compiles in `/proc/sys/kernel/softlockup_panic`, `/proc/sys/kernel/hung_task_panic`, and `/proc/sys/kernel/hung_task_timeout_secs`, permitting full sysctl writes without failure.

---

## 5. Safety & Invariant Compliance

- **No Device Writes**: No fastboot commands, partition flashing, device reboot, or SSH writes were executed.
- **Repository Cleanliness**: No private keys, passwords, or device secrets committed.
- **Reproducibility**: Artifact hashes verified with `sha256sum -c SHA256SUMS`.
