# Candidate 25 Bisect Deployment Readiness

**Date**: 2026-11-30  
**Target Hardware**: Google Pixel 6 Pro (`raven`, Tensor GS101 SoC)  
**Execution Status**: PREPARED OFFLINE (Zero Flash / Zero Device Operations)  
**Bisect Depot**: `/tmp/opencode/gs101/cand25-bisect/`  
**Purpose**: Maximize boot probability for the first authorized flash deployment following owner physical recovery by isolating the kernel delta from the device-tree delta.

---

## 1. Bisect Depot Composition & Cryptographic Checksums

The `cand25-bisect` package isolates the variables introduced in Candidate 24 by pairing the known, boot-verified Candidate 22 kernel with the updated Candidate 24 vendor boot DTB:

| Partition Target | Artifact | Origin | Size (Bytes) | SHA256 Checksum |
| :--- | :--- | :--- | :--- | :--- |
| `boot_a` | `boot.img` | `cand22-boot.img` | 14,516,224 | `4c172f54ef5280c3bd63337613fd909f6695ab1d2c777f9913e658f05ca3fcf9` |
| `vendor_boot_a` | `vendor_boot.img` | `cand24-vendor_boot.img` | 24,449,024 | `88174c8d4bd0c95ce13755fec4713ef28c67a2bc0b7a375c3faa4db906491fb1` |

### 1.1 Source Heritage & Verification:
1. **`boot.img` (Candidate 22 Kernel)**:
   - Linux kernel `7.3.0-rc6-gs101 #17`.
   - Verified live in production hardware sessions today (e.g., 07:27–07:33 CET) with full SSH responsiveness, `wlan0` Wi-Fi association, and `hci0` Bluetooth controller active.
   - Byte-for-byte identical copy of `/home/gregor/phone-second-life-data/mb010/cand-images/cand22-boot.img`.
2. **`vendor_boot.img` (Candidate 24 Vendor Boot)**:
   - Vendor Ramdisk (`vendor_ramdisk00`, 23,905,675 bytes) is byte-for-byte identical to Candidate 23 (`e8198d3bc7162d2dbe84a145e4f19c011c0bf007ffaf25df3e6ec131628629de`).
   - The sole verified delta relative to Candidate 23 is the Raven DTB touchscreen node update:
     * `compatible = "samsung,s6sy791"` (commit `f02f25cdd`)
     * `touchscreen-size-x = <0x5a0>` (1440)
     * `touchscreen-size-y = <0xc30>` (3120)
   - Byte-for-byte identical copy of `/home/gregor/phone-second-life-data/mb010/cand-images/cand24-vendor_boot.img`.

---

## 2. Hypothesis & Bisect Rationale

In the Candidate 24 wedge forensics ([cand24-wedge-offline-forensics.md](file:///home/gregor/github_repos/linux-google-gs101/Documentation/gs101/evidence/issue10-image/cand24-wedge-offline-forensics.md)), Hypothesis **H1 ("Früher Kernel-Crash / Hang vor Gadget-Init")** was evaluated as the highest-probability root cause.

Candidate 24 deployed two architectural deltas simultaneously against the boot-proven baseline:
1. **Kernel Delta**: Commit `7bb4776fb` (syscon-reboot rewrite to `SWRESET_SYSTEM`), built-in PCIe host controller updates, and Bluetooth serdev modifications.
2. **Device Tree Delta**: Commit `f02f25cdd` (`samsung,s6sy791` compatible string and dimension properties on SPI0).

### Bisect Isolation Matrix:

```
                   cand22/23 Baseline      cand24 Deployment       cand25-bisect
Kernel Payload:    Kernel #17 (cand22)     cand24 (7bb4776fb)      Kernel #17 (cand22) [KNOWN GOOD]
Vendor Ramdisk:    Proven Ramdisk          Proven Ramdisk          Proven Ramdisk      [IDENTICAL]
Device Tree:       sec,sec_ts (cand23)     s6sy791 (cand24)        s6sy791 (cand24)    [TEST TARGET]
Live Boot Status:  100% Boot Proven        Wedge / SSH Timeout     PENDING FIRST POST-RECOVERY FLASH
```

### Inferential Value:
- **If `cand25-bisect` boots and returns online via SSH**:
  - Proves conclusively that the DT touchscreen change (`f02f25cdd`) is 100% boot-safe and does not hang the bootloader or early SPI probe.
  - Formally isolates the Candidate 24 failure to the kernel payload delta (commit `7bb4776fb` or compiler/linker differences).
  - Enables immediate continuation of Issue #10 rootfs persistence testing (touch module probing, display scaling, app suite).
- **If `cand25-bisect` fails to boot**:
  - Directly isolates the failure to the DT change on SPI0 (e.g. bootloader DTB parser exception or early SPI pin conflict).

---

## 3. Deployment Safety Protocol

- **Zero Flash Execution in This Session**: The bisect package is staged offline; flashing requires explicit operator authorization once the device re-enumerates.
- **Rollback Invariant**: Standard rollback reference remains intact:
  - `boot_a`: `cand14-boot-rollback.img` (`84323d06a8df3b2cdcc9e05ccba802951e123d4cf2bc28ba781358f69020de36`)
  - `vendor_boot_a`: `cand18-vendor_boot-rollback.img` (`8a6840fbbc2035862a46123f5b25539d1085903a16d38a8904bb2966142ac818`)
- **Guard Enforcement**: Managed strictly by [flash-cand25-bisect.sh](file:///home/gregor/github_repos/linux-google-gs101/Documentation/gs101/tests/flash-cand25-bisect.sh).
