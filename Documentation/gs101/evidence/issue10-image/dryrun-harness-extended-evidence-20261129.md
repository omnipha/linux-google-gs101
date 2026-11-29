# Offline Dry-Run Harness Extended Evidence: Deployment & Hardening Suites G, H, I

**Date**: 2026-11-29<br>
**Status**: Verified Offline / Device Unpowered<br>
**Target Harness**: [Documentation/gs101/tests/flash-dryrun-harness.sh](file:///home/gregor/github_repos/linux-google-gs101/Documentation/gs101/tests/flash-dryrun-harness.sh)<br>
**Related Issues**: [Issue #10 (Usable Phosh Image)](https://github.com/omnipha/linux-google-gs101/issues/10), [Issue #11 (Panfrost GPU)](https://github.com/omnipha/linux-google-gs101/issues/11), [Issue #8 (Broadcom BCM4389 Wireless)](https://github.com/omnipha/linux-google-gs101/issues/8)

---

## 1. Overview & Extended Scope

In steer48, [flash-dryrun-harness.sh](file:///home/gregor/github_repos/linux-google-gs101/Documentation/gs101/tests/flash-dryrun-harness.sh) was extended from 16 to **30 test cases** by introducing test suites for all previously uncovered host deployment, configuration, hardening, and verification scripts:

1. **Suite G (Deployment Scripts)**: [install-gpu.sh](file:///home/gregor/github_repos/linux-google-gs101/Documentation/gs101/tests/install-gpu.sh), [install-wlan.sh](file:///home/gregor/github_repos/linux-google-gs101/Documentation/gs101/tests/install-wlan.sh), [install-apps.sh](file:///home/gregor/github_repos/linux-google-gs101/Documentation/gs101/tests/install-apps.sh).
2. **Suite H (Touchscreen Hardening & Purge Scripts)**: [purge-s6sy761.sh](file:///home/gregor/github_repos/linux-google-gs101/Documentation/gs101/tests/purge-s6sy761.sh), [remove-s6sy-from-rootfs.sh](file:///home/gregor/github_repos/linux-google-gs101/Documentation/gs101/tests/remove-s6sy-from-rootfs.sh).
3. **Suite I (Consolidated Acceptance Audit)**: [verify-recovery.sh](file:///home/gregor/github_repos/linux-google-gs101/Documentation/gs101/tests/verify-recovery.sh).

All tests execute completely offline within an isolated sandbox directory (`/tmp/opencode/gs101/dryrun-<ts>/`) utilizing mock PATH shims (`fastboot`, `systemctl`, `systemd-run`, `pgrep`, `ssh`, `rsync`, `scp`, `sudo`, `depmod`, `sleep`, `timeout`, `ping`).

---

## 2. Extended Test Results Matrix (Suites G, H, I)

| Test ID | Script Under Audit | Condition / Expectation | Expected Exit | Actual Exit | Verification Result & Assertions | Status |
| :--- | :--- | :--- | :--- | :--- | :--- | :--- |
| **G1** | `install-gpu.sh` | Active Guard: Target unreachable (`SHIM_PING_STATE=down`) | `1` | `1` | Error detected, **0 rsync calls**, **0 SSH commands executed** | **PASS** |
| **G2** | `install-gpu.sh` | Happy-Path: Sideload & sequenced module activation | `0` | `0` | `rsync` verified, `depmod -a` executed **before** `modprobe panfrost` | **PASS** |
| **G3** | `install-wlan.sh` | Active Guard: Target unreachable (`SHIM_PING_STATE=down`) | `1` | `1` | Error detected, **0 rsync calls**, **0 SSH commands executed** | **PASS** |
| **G4** | `install-wlan.sh` | Happy-Path: Sequenced modprobe ordering | `0` | `0` | Exact modprobe order verified: `pci-exynos` -> `cfg80211` -> `bcmdhd` -> `bluetooth` | **PASS** |
| **G5** | `install-apps.sh` | Active Guard: Target unreachable (`SHIM_PING_STATE=down`) | `10` | `10` | Error detected, **0 scp calls**, **0 SSH commands executed** | **PASS** |
| **G6a** | `install-apps.sh` | Happy-Path: Online package deployment | `0` | `0` | Route (`route.conf`) & DNS (`dns.conf`) configured, online `apk add` verified | **PASS** |
| **G6b** | `install-apps.sh` | Happy-Path: Offline fallback & SCP target path | `0` | `0` | Online error caught, exact scp destination `/tmp/apk-depot/` verified | **PASS** |
| **H1** | `purge-s6sy761.sh` | Active Guard: Target unreachable (`SHIM_PING_STATE=down`) | `1` | `1` | Error detected, **0 SSH commands executed** | **PASS** |
| **H2** | `purge-s6sy761.sh` | Happy-Path: Remote bash script execution over SSH | `0` | `0` | `rmmod`, `/etc/modprobe.d/blacklist-s6sy761.conf`, `depmod -a` passed to target | **PASS** |
| **H3** | `remove-s6sy-from-rootfs.sh` | Missing Depmod Guard: `depmod` missing in PATH | `2` | `2` | `rc=2` enforced, refused unindexed partial state without depmod rebuild | **PASS** |
| **H4** | `remove-s6sy-from-rootfs.sh` | Happy-Path: Rootfs purge & depmod rebuild | `0` | `0` | `s6sy761*.ko.zst` purged, blacklist configured, `depmod -b <root>` executed | **PASS** |
| **H5** | `remove-s6sy-from-rootfs.sh` | Whitelist Negative Safety: Non-whitelisted preservation | `0` | `0` | Whitelist enforced: `s6sy761` purged; `sec_touch.ko`, `panfrost.ko`, system files intact | **PASS** |
| **I1** | `verify-recovery.sh` | Active Guard: Target unreachable (`SHIM_PING_STATE=down`) | `10` | `10` | Precondition intercepted, **0 JSON evidence files emitted** | **PASS** |
| **I2** | `verify-recovery.sh` | Happy-Path: Telemetry collection & evaluation | `0` | `0` | Passive telemetry parsed, valid JSON emitted (`fail: 0`), **0 fastboot calls** | **PASS** |
| **Audit** | *All Test Executions* | Prohibited fastboot commands check | `0` | `0` | Zero writes to `bootloader`, `vbmeta`, `efs`, `persist`; zero OEM lock/unlock | **PASS** |

---

## 3. Key Behavioral Properties Verified

### 3.1 Strict Precondition / Active Guard Enforcement
Every script communicating with the physical target contains an active hardware precondition guard (`ping -c 1 -W 2` and `ssh ... true`). Under simulated offline conditions (`SHIM_PING_STATE=down`):
- All scripts cleanly abort with predictable exit codes (`1` or `10`).
- Exactly **0 rsync operations**, **0 scp file transfers**, **0 fastboot commands**, and **0 remote modifications** are attempted.

### 3.2 Modprobe Sequencing & Dependency Tree Rebuilding
- In `install-gpu.sh`: `depmod -a 7.3.0-rc6-gs101` strictly precedes `sudo modprobe panfrost`, ensuring kernel module symbol dependencies (`gpu_sched.ko`) are indexed prior to insertion.
- In `install-wlan.sh`: The required hardware staging sequence is strictly maintained:
  1. `pci-exynos` (PCIe Root Complex 1 bring-up to establish L0 link)
  2. `rfkill && cfg80211` (core wireless framework)
  3. `bcmdhd` (Broadcom FullMAC Wi-Fi driver)
  4. `bluetooth && hci_uart` (Bluetooth serdev driver attached to UART16)

### 3.3 Offline Depot Fallback & SCP Destination Validation
- `install-apps.sh` tests confirm that when network connectivity to Alpine/pmOS mirrors fails (`SHIM_APK_ONLINE=fail`), the script automatically catches the failure and invokes `scp` with the exact target directory `user@172.16.42.1:/tmp/apk-depot/`, followed by `--repository /tmp/apk-depot` package installation.

### 3.4 Touchscreen Purge Whitelist Integrity (Test H5)
- Tested against a simulated rootfs containing both whitelisted target modules (`s6sy761_core.ko.zst`, `s6sy761_i2c.ko.zst`, `s6sy761_spi.ko.zst`) and non-whitelisted sensitive files (`sec_touch.ko`, `goodix.ko`, `panfrost.ko`, `/etc/passwd`).
- Results prove that only the whitelisted `s6sy761` files were deleted; all legitimate touch drivers, GPU drivers, and configuration files remained intact.

---

## 4. Overall Execution Summary

```text
=== Google Tensor GS101 Flash-Day Offline Dry-Run Harness ===
Scripts Tested: 11 (flash-cand22, flash-cand23, verify-gpu, cand14-rollback, rearm-cand14-after-cap,
                install-gpu, install-wlan, install-apps, purge-s6sy761, remove-s6sy-from-rootfs, verify-recovery)
Suites:         A, B, C, D, E, F, G, H, I + Global Negative Prohibitions Audit
Total Passed:   30 / 30
Total Failed:   0
STATUS: ALL DRY-RUN TESTS PASSED SUCCESSFULLY.
```
