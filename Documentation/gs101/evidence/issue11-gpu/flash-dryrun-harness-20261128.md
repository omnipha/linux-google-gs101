# Offline Flash-Day Dry-Run Harness & Command Sequence Evidence

**Date**: 2026-11-29 00:01 CET
**Scope**: Host-side offline dry-run test harness verifying safety guards, cryptographic SHA-256 pre-checks, exact hardware flashing sequences, negative safety invariants, and post-cap rollback re-arming guards across `flash-cand22.sh`, `flash-cand23.sh`, `verify-gpu.sh`, `cand14-rollback.sh`, and `rearm-cand14-after-cap.sh`.
**Safety Invariant Compliance**: Purely virtual dry-run. Executed exclusively within sandbox directory `/tmp/opencode/gs101/dryrun-20261129-000102/`. Zero writes to `/tmp/opencode/gs101/evidence/`, zero interference with running service unit `cand14-rollback.service` (PID 1432080).

---

## 1. Harness Architecture & PATH-Shim Isolation

The test harness [flash-dryrun-harness.sh](file:///home/gregor/github_repos/linux-google-gs101/Documentation/gs101/tests/flash-dryrun-harness.sh) constructs an isolated runtime environment using temporary executable shims prepended to `$PATH`:

```mermaid
flowchart TD
    subgraph Harness["Test Harness (flash-dryrun-harness.sh)"]
        Env["Sandbox: /tmp/opencode/gs101/dryrun-<ts>/"]
        Shims["PATH Shims: fastboot, systemctl, systemd-run, pgrep, ssh, sleep, timeout, ping"]
    end
    subgraph Scripts["Scripts Under Audit"]
        C22["flash-cand22.sh"]
        C23["flash-cand23.sh"]
        VGPU["verify-gpu.sh"]
        ROLL["cand14-rollback.sh (sandboxed)"]
        REARM["rearm-cand14-after-cap.sh"]
    end
    subgraph Logs["Audit Telemetry"]
        FLOG["fastboot.log"]
        SLOG["systemctl.log"]
        SRLOG["systemd-run.log"]
        PLOG["pgrep.log"]
        SSHLOG["ssh.log"]
    end
    Harness --> Scripts
    Scripts --> Shims
    Shims --> Logs
```

- **`fastboot` Shim**: Intercepts and logs all fastboot commands and arguments to `fastboot.log`. Emulates immediate device discovery on `fastboot devices` (`FASTBOOT_SIM_DEVICE_001 fastboot`).
- **`systemctl` Shim**: Logs queries to `systemctl.log` and dynamically toggles unit state based on `SHIM_ROLLBACK_STATE` (`active` returns `active` with RC 0; `inactive` returns `inactive` with RC 3). Emulates status query with mock running status.
- **`systemd-run` Shim**: Intercepts service activation, logs exact command to `systemd-run.log`, touches sandbox marker `${SANDBOX_DIR}/systemd-run-executed.marker` and sets simulated running state without invoking real systemd.
- **`pgrep` Shim**: Logs queries to `pgrep.log` and reports active rollback watcher PID (`1432080`) when `SHIM_PGREP_STATE=active` or simulated unit state is active; otherwise exits 1 with empty output.
- **`ssh` Shim**: Logs all network commands to `ssh.log` and returns `ONLINE` for host connectivity checks without attempting external network calls.
- **`sleep` / `timeout` Shims**: Intercept sleep delays and timeout wrappers, executing commands immediately without blocking.

---

## 2. Test Suite Execution & Exit Code Summary

All 16 test cases across Suites A–F and Global Negative Audit were executed and passed (16/16):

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
| **F** | **F1** | `rearm-cand14-after-cap.sh` | `SHIM_PGREP_STATE=active` (process running) | `0` | `0` | `GUARD 1 TRIGGERED`, exits cleanly, **0 systemd-run calls** | **PASS** |
| **F** | **F2** | `rearm-cand14-after-cap.sh` | `SHIM_ROLLBACK_STATE=active` (unit active) | `0` | `0` | `GUARD 2 TRIGGERED`, exits cleanly, **0 systemd-run calls** | **PASS** |
| **F** | **F3** | `rearm-cand14-after-cap.sh` | Latest log unclosed (no TIMEOUT/done) | `0` | `0` | `GUARD 3 TRIGGERED`, exits cleanly, **0 systemd-run calls** | **PASS** |
| **F** | **F4a** | `rearm-cand14-after-cap.sh` | Flash result JSON exists in evidence | `0` | `0` | `GUARD 4 TRIGGERED: Flash result JSON exists`, **0 systemd-run calls** | **PASS** |
| **F** | **F4b** | `rearm-cand14-after-cap.sh` | Rollback execution done in history log | `0` | `0` | `GUARD 4 TRIGGERED: Rollback execution already succeeded`, **0 systemd-run calls** | **PASS** |
| **F** | **F5** | `rearm-cand14-after-cap.sh` | Corrupted `cand14-rollback.sh` script hash | `1` | `1` | `FATAL: Rollback script hash mismatch`, **0 systemd-run calls** | **PASS** |
| **F** | **F6** | `rearm-cand14-after-cap.sh` | Happy-Path & Idempotency Check | `0` | `0` | **Run 1**: exactly 1 `systemd-run` call; **Run 2**: blocked by Guard 1/2 (**0 duplicate calls**) | **PASS** |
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

## 4. Re-Arm Guard Logic & Single-Writer Invariants (Suite F)

Suite F systematically audits each safety guard in [rearm-cand14-after-cap.sh](file:///home/gregor/phone-second-life-data/mb010/flash-scripts/rearm-cand14-after-cap.sh) to ensure that the rollback watcher cannot be re-armed concurrently, duplicate-armed, or armed after flash completion:

```mermaid
flowchart TD
    Start["Supervisor executes rearm-cand14-after-cap.sh"] --> G1{"Guard 1: pgrep cand14-rollback.sh empty?"}
    G1 -- No (F1) --> Abort1["Exit 0: cand14-rollback.sh running"]
    G1 -- Yes --> G2{"Guard 2: systemctl is-active inactive?"}
    G2 -- No (F2) --> Abort2["Exit 0: Service active"]
    G2 -- Yes --> G3{"Guard 3: Latest log closed with TIMEOUT?"}
    G3 -- No (F3) --> Abort3["Exit 0: Unclosed log ambiguity"]
    G3 -- Yes --> G4{"Guard 4: No flash-cand*.json AND no rollback done?"}
    G4 -- No (F4a/F4b) --> Abort4["Exit 0: Flash already completed"]
    G4 -- Yes --> G5{"Guard 5: sha256 cand14-rollback.sh == 7b2ecbbc...?"}
    G5 -- No (F5) --> Fatal["Exit 1: FATAL script hash mismatch"]
    G5 -- Yes (F6 Run 1) --> Arm["systemd-run --user --unit=cand14-rollback.service --collect ..."]
    Arm --> SecondRun["Immediate Run 2 (Idempotency)"]
    SecondRun --> G1Loop{"Guard 1/2 triggers?"}
    G1Loop -- Yes (F6 Run 2) --> Blocked["Exit 0: Duplicate activation blocked (0 duplicate calls)"]
```

### 4.1 Telemetry Verification of Suite F
- **F1 (Guard 1 - Process Guard)**: When `pgrep -f "cand14-rollback\.sh"` returns PID 1432080, `rearm-cand14-after-cap.sh` immediately aborts:
  `GUARD 1 TRIGGERED: cand14-rollback.sh is currently running (PID: 1432080 ).`
- **F2 (Guard 2 - Unit Guard)**: When `systemctl --user is-active cand14-rollback.service` returns `active`, the script aborts:
  `GUARD 2 TRIGGERED: cand14-rollback.service is active.`
- **F3 (Guard 3 - Log Closure Guard)**: When the latest rollback log contains unclosed loop iterations without `TIMEOUT` or `rollback done`:
  `GUARD 3 TRIGGERED: Latest rollback log contains no TIMEOUT or completion record.`
- **F4a (Guard 4a - Flash Completion JSON)**: When `flash-cand23-*.json` is present in evidence:
  `GUARD 4 TRIGGERED: Flash result JSON already exists in evidence. Flash already performed.`
- **F4b (Guard 4b - Rollback Done Guard)**: When history log contains `rollback done flash_rc=0`:
  `GUARD 4 TRIGGERED: Rollback execution already succeeded in log history.`
- **F5 (Guard 5 - Cryptographic Integrity Guard)**: When `cand14-rollback.sh` does not match expected hash `7b2ecbbc56e6683df5409629c69b7dd01e93176355a59b6aa1948c08fcaf7903`:
  `FATAL: Rollback script hash mismatch: ... != 7b2ecbbc...` (Exit 1).
- **F6 (Happy-Path & Idempotency)**:
  - **Run 1**: All guards pass. Exact activation logged to `systemd-run.log`:
    `systemd-run --user --unit=cand14-rollback.service --collect /home/gregor/phone-second-life-data/mb010/flash-scripts/cand14-rollback.sh`
  - **Run 2**: Re-executing immediately in the same state is caught by Guard 1/2. Exactly 1 `systemd-run` command total remains in the log (0 duplicate activations).

---

## 5. Negative Prohibitions & Anti-Tamper Audit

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

## 6. Evidence Isolation & Production Protection Verification

Inspection of the production evidence directory `/tmp/opencode/gs101/evidence/` post-harness execution confirmed:
1. **Zero new files**: Zero `flash-cand*.json` or `flash-cand*.log` were created in production evidence paths.
2. **Zero rollback log mutations**: Existing `rollback-cand14-*.log` timestamps and contents remained 100% unaltered.
3. **Re-Arm Guard Integrity**: Guard 4 of `rearm-cand14-after-cap.sh` remains completely unobstructed for supervisor activation after the 2026-11-29 00:11:03 CET cap.
4. **Service Health**: Real host service unit `cand14-rollback.service` (PID 1432080) continued running uninterrupted without signals or termination.

---

## 7. Extended Deployment & Hardening Test Coverage (Steer 48)

In steer48 (2026-11-29), the harness was extended to cover all remaining deployment scripts (`install-gpu.sh`, `install-wlan.sh`, `install-apps.sh`, `purge-s6sy761.sh`, `remove-s6sy-from-rootfs.sh`, and `verify-recovery.sh`) under Test Suites G, H, and I (bringing the total to 30 test cases, 30/30 PASS). Full documentation and result matrices are recorded in [dryrun-harness-extended-evidence-20261129.md](file:///home/gregor/github_repos/linux-google-gs101/Documentation/gs101/evidence/issue10-image/dryrun-harness-extended-evidence-20261129.md).
