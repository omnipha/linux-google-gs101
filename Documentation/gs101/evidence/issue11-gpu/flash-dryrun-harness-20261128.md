# Offline Flash-Day Dry-Run Harness & Command Sequence Evidence

**Date**: 2026-11-28 23:18 CET  
**Scope**: Host-side offline dry-run test harness verifying safety guards, cryptographic SHA-256 pre-checks, exact hardware flashing sequences, and negative safety invariants across `flash-cand22.sh`, `flash-cand23.sh`, `verify-gpu.sh`, and `cand14-rollback.sh`.  
**Safety Invariant Compliance**: Purely virtual dry-run. Executed exclusively within sandbox directory `/tmp/opencode/gs101/dryrun-20261128-231849/`. Zero writes to `/tmp/opencode/gs101/evidence/`, zero interference with running service unit `cand14-rollback.service` (PID 1432080).

---

## 1. Harness Architecture & PATH-Shim Isolation

The test harness [flash-dryrun-harness.sh](file:///home/gregor/github_repos/linux-google-gs101/Documentation/gs101/tests/flash-dryrun-harness.sh) constructs an isolated runtime environment using temporary executable shims prepended to `$PATH`:

```mermaid
flowchart TD
    subgraph Harness["Test Harness (flash-dryrun-harness.sh)"]
        Env["Sandbox: /tmp/opencode/gs101/dryrun-<ts>/"]
        Shims["PATH Shims: fastboot, systemctl, ssh, sleep, timeout, ping"]
    end
    subgraph Scripts["Scripts Under Audit"]
        C22["flash-cand22.sh"]
        C23["flash-cand23.sh"]
        VGPU["verify-gpu.sh"]
        ROLL["cand14-rollback.sh (sandboxed)"]
    end
    subgraph Logs["Audit Telemetry"]
        FLOG["fastboot.log"]
        SLOG["systemctl.log"]
        SSHLOG["ssh.log"]
    end
    Harness --> Scripts
    Scripts --> Shims
    Shims --> Logs
```

- **`fastboot` Shim**: Intercepts and logs all fastboot commands and arguments to `fastboot.log`. Emulates immediate device discovery on `fastboot devices` (`FASTBOOT_SIM_DEVICE_001 fastboot`).
- **`systemctl` Shim**: Logs queries to `systemctl.log` and dynamically toggles unit state based on `SHIM_ROLLBACK_STATE` (`active` returns `active` with RC 0; `inactive` returns `inactive` with RC 3).
- **`ssh` Shim**: Logs all network commands to `ssh.log` and returns `ONLINE` for host connectivity checks without attempting external network calls.
- **`sleep` / `timeout` Shims**: Intercept sleep delays and timeout wrappers, executing commands immediately without blocking.

---

## 2. Test Suite Execution & Exit Code Summary

All 9 test cases across Suites A–E were executed and passed:

| Suite | Test Case | Target Script | Test Condition | Expected Exit | Actual Exit | Verification Result & Assertions | Status |
| :--- | :--- | :--- | :--- | :--- | :--- | :--- | :--- |
| **A** | **A1** | `flash-cand22.sh` | `SHIM_ROLLBACK_STATE=active` | `3` | `3` | Guard triggers, writes error JSON (`"flash_rc": 3`), **0 fastboot calls** | **PASS** |
| **A** | **A2** | `flash-cand23.sh` | `SHIM_ROLLBACK_STATE=active` | `3` | `3` | Guard triggers, writes error JSON (`"flash_rc": 3`), **0 fastboot calls** | **PASS** |
| **B** | **B1** | `flash-cand22.sh` | `SHIM_ROLLBACK_STATE=inactive` | `0` | `0` | Hashes verified against mb010, exact fastboot sequence executed | **PASS** |
| **B** | **B2** | `flash-cand23.sh` | `SHIM_ROLLBACK_STATE=inactive` | `0` | `0` | Hashes verified against mb010, exact fastboot sequence executed | **PASS** |
| **C** | **C1** | `flash-cand22.sh` | Byte-corrupted `boot.img` | `1` | `1` | Hash mismatch detected, aborts before any fastboot flash call | **PASS** |
| **C** | **C2** | `flash-cand23.sh` | Byte-corrupted `boot.img` | `1` | `1` | Hash mismatch detected, aborts before any fastboot flash call | **PASS** |
| **D** | **D** | `verify-gpu.sh` | `SHIM_ROLLBACK_STATE=active` | `3` | `3` | Rollback unit guard triggers `FATAL`, **0 SSH commands executed** | **PASS** |
| **E** | **E** | `cand14-rollback.sh` | Sandboxed rollback sequence | `0` | `0` | Candidate 14 hash matched, exact single-shot rollback sequence | **PASS** |
| **Audit** | **Global** | *All Scripts* | Prohibited command audit | `0` | `0` | Zero prohibited partitions or bootloader state mutations | **PASS** |

---

## 3. Exact Hardware Command Sequences (Happy-Path)

The telemetry captured in `fastboot.log` during Suite B and Suite E proves exact command sequence compliance:

### 3.1 Candidate 22 (`flash-cand22.sh`)
```text
fastboot devices
fastboot set_active a
fastboot flash boot_a /home/gregor/phone-second-life-data/mb010/cand-images/cand22-boot.img
fastboot reboot
```

### 3.2 Candidate 23 (`flash-cand23.sh`)
```text
fastboot devices
fastboot set_active a
fastboot flash boot_a /home/gregor/phone-second-life-data/mb010/cand-images/cand22-boot.img
fastboot flash vendor_boot_a /home/gregor/phone-second-life-data/mb010/cand-images/cand23-vendor_boot.img
fastboot reboot
```

### 3.3 Candidate 14 Emergency Rollback (`cand14-rollback.sh`)
```text
fastboot devices
fastboot set_active a
fastboot flash boot_a /home/gregor/phone-second-life-data/mb010/cand-images/cand14-boot-rollback.img
fastboot reboot
```

---

## 4. Negative Prohibitions & Anti-Tamper Audit

A comprehensive search across all execution logs generated during the harness run asserts that **zero prohibited operations** were performed:

| Prohibited Operation | Log Search Pattern | Occurrence Count | Verification Status |
| :--- | :--- | :--- | :--- |
| ~~`fastboot flash bootloader`~~ | `fastboot.*bootloader` | **0** | **VERIFIED NEGATIVE** |
| ~~`fastboot flash vbmeta`~~ | `fastboot.*vbmeta` | **0** | **VERIFIED NEGATIVE** |
| ~~`fastboot flash efs`~~ | `fastboot.*efs` | **0** | **VERIFIED NEGATIVE** |
| ~~`fastboot flash persist`~~ | `fastboot.*persist` | **0** | **VERIFIED NEGATIVE** |
| ~~`fastboot oem unlock`~~ | `fastboot.*oem unlock` | **0** | **VERIFIED NEGATIVE** |
| ~~`fastboot flashing unlock`~~ | `fastboot.*flashing unlock` | **0** | **VERIFIED NEGATIVE** |
| ~~`fastboot oem lock`~~ | `fastboot.*oem lock` | **0** | **VERIFIED NEGATIVE** |
| ~~`fastboot flashing lock`~~ | `fastboot.*flashing lock` | **0** | **VERIFIED NEGATIVE** |

---

## 5. Evidence Isolation & Re-Arm Invariant Integrity

Inspection of the production evidence directory `/tmp/opencode/gs101/evidence/` post-harness execution confirmed:
1. **Zero new files**: Zero `flash-cand*.json` or `flash-cand*.log` were created in production evidence paths.
2. **Zero rollback log mutations**: Existing `rollback-cand14-*.log` timestamps and contents remained 100% unaltered.
3. **Re-Arm Guard Integrity**: Guard 4 of `rearm-cand14-after-cap.sh` remains completely unobstructed for supervisor activation after the 2026-11-29 00:11:03 CET cap.
