# Candidate 22 + Candidate 23 Recovery Flash Preparation (STEER 70)

**Date**: 2026-11-30  
**Target Hardware**: Google Pixel 6 Pro (`raven`, Tensor GS101 SoC)  
**Execution Status**: PREPARED OFFLINE (Dry-Run / Check Mode Only — Zero Hardware Writes)  
**Script**: [`Documentation/gs101/tests/flash-recovery-cand22-cand23.sh`](file:///home/gregor/github_repos/linux-google-gs101/Documentation/gs101/tests/flash-recovery-cand22-cand23.sh)  
**Purpose**: Prepare guarded baseline recovery script to restore known-good Candidate 22 boot (`cand22-boot.img`) and Candidate 23 vendor boot (`cand23-vendor_boot.img`), restoring the live-proven operational state from 07:27–07:33 CET prior to the Candidate 24 flash attempt.

---

## 1. Operating Guardrails & Current Hardware State

- **Current Device State**: Following the Candidate 24 flash at 07:47 CET, the device is physically observed stuck at the Google bootloader logo with zero USB enumeration and unreachable SSH.
- **Strict Operator Directives**:
  - **NO fastboot flash, NO fastboot reboot, NO set_active, NO device writes of any kind** without explicit operator/supervisor authorization in a steer.
  - **NO on-device bisecting** before the phone has successfully booted and returned to a verified online state.
  - All operations in this session are strictly offline (scripting, cryptographic audit, dry-run validation).
  - Wi-Fi fix work (STEER 69) remains offline source work, to be tested only after supervisor loads a module under self-reset.

---

## 2. Recovery Target Cryptographic Checksums

Target recovery images and rollback safety anchors were verified against `/home/gregor/phone-second-life-data/mb010/cand-images/SHA256SUMS`:

| Target Partition | Artifact File | Expected SHA256 Checksum | Actual SHA256 Checksum | Match Status |
| :--- | :--- | :--- | :--- | :--- |
| `boot_a` | `cand22-boot.img` | `4c172f54ef5280c3bd63337613fd909f6695ab1d2c777f9913e658f05ca3fcf9` | `4c172f54...` | **EXACT MATCH** |
| `vendor_boot_a` | `cand23-vendor_boot.img` | `1d3f3a7e2fa2759d656651673b2ea0c84d0f92c53ff9d3a2e4766d19f0424c9d` | `1d3f3a7e...` | **EXACT MATCH** |
| `boot_a` (Rollback) | `cand14-boot-rollback.img` | `84323d06a8df3b2cdcc9e05ccba802951e123d4cf2bc28ba781358f69020de36` | `84323d06...` | **EXACT MATCH** |
| `vendor_boot_a` (Rollback) | `cand18-vendor_boot-rollback.img` | `8a6840fbbc2035862a46123f5b25539d1085903a16d38a8904bb2966142ac818` | `8a6840fb...` | **EXACT MATCH** |

### Verified Subsystem Heritage (cand22 + cand23):
- **Kernel (`cand22-boot.img`)**: Linux kernel `7.3.0-rc6-gs101 #17`.
- **Vendor Boot (`cand23-vendor_boot.img`)**: Includes BCM4389 PCIe host controller bindings (`pcie@14520000`) and Bluetooth UART bindings (`usi16_uart`).
- **Live Verification Evidence**: Verified live on target hardware today at 07:27–07:33 CET (`wlan0` associated with 0% ping loss, `hci0` active).

---

## 3. Recovery Script Architecture (`flash-recovery-cand22-cand23.sh`)

The script implements all standard safety invariants:
1. **Concurrency Lock Guard**: Checks `systemctl --user is-active cand14-rollback.service`. Aborts with exit code 3 if active.
2. **Cryptographic SHA256 Gate**: Computes and checks hashes for all 4 images before initiating any hardware communication. Aborts with exit code 1 on mismatch.
3. **Partition Boundary Enforcement**: Restricts write commands exclusively to `boot_a` and `vendor_boot_a`. Zero operations permitted against `bootloader`, `vbmeta`, `efs`, `persist`, `modem`, or `super`.
4. **Offline Check Mode (`--check` / `-c` / `--dry-run`)**:
   - Executes full hash validation and concurrency checks.
   - Emits verified command sequence without executing `fastboot`.
   - Records structured JSON: `{"timestamp": "...", "flash_rc": 0, "mode": "check_only", "status": "gates_and_sequence_verified"}`.
   - Exits 0.
5. **Post-Reboot SSH Verification (Live Mode)**: 90-second polling loop with fallback manual rollback command reference (`cand14` + `cand18`).

---

## 4. Dry-Run Execution & Test Verification

### 4.1 Standalone Check-Mode Execution
```bash
./Documentation/gs101/tests/flash-recovery-cand22-cand23.sh --check
```
Output:
```text
=== FLASH recovery cand22+cand23 start at 2026-11-30T11:53:33+01:00 (check_mode=1) ===
--- hashes verified ---
cand22 boot:      4c172f54ef5280c3bd63337613fd909f6695ab1d2c777f9913e658f05ca3fcf9  /home/gregor/phone-second-life-data/mb010/cand-images/cand22-boot.img
cand23 vendor:    1d3f3a7e2fa2759d656651673b2ea0c84d0f92c53ff9d3a2e4766d19f0424c9d  /home/gregor/phone-second-life-data/mb010/cand-images/cand23-vendor_boot.img
rollback boot:    84323d06a8df3b2cdcc9e05ccba802951e123d4cf2bc28ba781358f69020de36  /home/gregor/phone-second-life-data/mb010/cand-images/cand14-boot-rollback.img
rollback vendor:  8a6840fbbc2035862a46123f5b25539d1085903a16d38a8904bb2966142ac818  /home/gregor/phone-second-life-data/mb010/cand-images/cand18-vendor_boot-rollback.img
--- CHECK MODE ONLY: Zero device I/O performed ---
Target flash commands that would be executed:
  fastboot set_active a
  fastboot flash boot_a /home/gregor/phone-second-life-data/mb010/cand-images/cand22-boot.img
  fastboot flash vendor_boot_a /home/gregor/phone-second-life-data/mb010/cand-images/cand23-vendor_boot.img
  fastboot reboot
  (wait up to 90s for SSH at user@172.16.42.1)
=== FLASH recovery cand22+cand23 check complete rc=0 at 2026-11-30T11:53:33+01:00 ===
```

### 4.2 Automated Dry-Run Harness Results
Integrated `Test A6` (active rollback guard check) and `Test B6` (check-only mode execution) into [`Documentation/gs101/tests/flash-dryrun-harness.sh`](file:///home/gregor/github_repos/linux-google-gs101/Documentation/gs101/tests/flash-dryrun-harness.sh):
```text
=== Dry-Run Harness Execution Summary ===
Total Passed: 43 / 43
Total Failed: 0
STATUS: ALL DRY-RUN TESTS PASSED SUCCESSFULLY.
```
Negative safety invariants confirmed: 0 fastboot calls to protected partitions or bootloader lock/unlock.
