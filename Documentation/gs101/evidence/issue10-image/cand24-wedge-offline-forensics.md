# Candidate 24 Post-Flash Wedge Offline Forensics

**Date**: 2026-11-30  
**Target Hardware**: Google Pixel 6 Pro (`raven`, Tensor GS101 SoC)  
**Execution Timestamp**: 2026-11-30T07:47:25+01:00 to 07:47:49+01:00  
**Investigated Artifacts**:
- `cand24-boot.img` (`5f6f355b867b87e73497ec81e8f464b4d0636409ebe2be7392fa7e6bce0d1fbb`)
- `cand24-vendor_boot.img` (`88174c8d4bd0c95ce13755fec4713ef28c67a2bc0b7a375c3faa4db906491fb1`)
- `cand23-vendor_boot.img` (`1d3f3a7e2fa2759d656651673b2ea0c84d0f92c53ff9d3a2e4766d19f0424c9d`)
- `cand22-boot.img` (`4c172f54ef5280c3bd63337613fd909f6695ab1d2c777f9913e658f05ca3fcf9`)
- `arch/arm64/boot/Image.lz4` (`f374d5937b665396b5f133a779fb86c4a621e5c9f600a213c920fbcf6f83bcd5`)

---

## 1. Host Kernel USB Timeline & Wedge Signature

Host kernel messages captured via `journalctl -k --since "2026-11-30 07:40:00" | grep -i usb`:

```text
Nov 30 07:47:42 vmware007 kernel: usb 1-1: USB disconnect, device number 92
Nov 30 07:47:42 vmware007 kernel: cdc_ncm 1-1:1.0 enx5e00559f434a: unregister 'cdc_ncm' usb-0000:00:14.0-1, CDC NCM (NO ZLP)
Nov 30 07:47:47 vmware007 kernel: usb 1-1: new high-speed USB device number 93 using xhci_hcd
Nov 30 07:47:47 vmware007 kernel: usb 1-1: New USB device found, idVendor=18d1, idProduct=4ee0, bcdDevice= 1.00
Nov 30 07:47:47 vmware007 kernel: usb 1-1: New USB device strings: Mfr=1, Product=2, SerialNumber=3
Nov 30 07:47:47 vmware007 kernel: usb 1-1: Product: Pixel 6 Pro
Nov 30 07:47:47 vmware007 kernel: usb 1-1: Manufacturer: Google
Nov 30 07:47:47 vmware007 kernel: usb 1-1: SerialNumber: 1B021FDEE004XV
Nov 30 07:47:49 vmware007 kernel: usb 1-1: USB disconnect, device number 93
```

### Signature Analysis: cand24 vs. PSCI Warm-Reboot Wedge

| Parameter | Previous PSCI Warm-Reboot Wedge | cand24 Post-Flash Disconnect |
| :--- | :--- | :--- |
| **Trigger Command** | `sudo reboot` (issued from running Linux) | `fastboot reboot` (issued to Google bootloader) |
| **USB Bus Behavior** | Repeating reconnect attempts with `error -71` | Complete silence; zero reconnect attempts |
| **Host Dmesg Logs** | `device descriptor read/64, error -71` | Single clean disconnect at `07:47:49`, zero further logs |
| **Electrical State** | D+/D- pulled up; PHY hung/unresponsive to setup tokens | D+ pullup never asserted; USB controller unclocked/unpowered |
| **Root Mechanism** | Power-hold dropped while VBUS powered (stuck PHY state) | Device halted/crashed prior to USB gadget initialization |

---

## 2. Cryptographic Artifact Verification

### 2.1 Kernel Payload Verification (`cand24-boot.img`)

`cand24-boot.img` was unpacked into `/tmp/opencode/gs101/cand24_forensics/boot/` using `/usr/bin/unpack_bootimg`:
- Boot magic: `ANDROID!`
- Kernel size: `14,511,658` bytes
- Header version: `4`
- Ramdisk size: `0`

```bash
sha256sum /tmp/opencode/gs101/cand24_forensics/boot/kernel arch/arm64/boot/Image.lz4
```

| Artifact | Extracted / Repo Path | SHA256 Checksum | Match Status |
| :--- | :--- | :--- | :--- |
| **cand24 boot kernel** | `/tmp/opencode/gs101/cand24_forensics/boot/kernel` | `f374d5937b665396b5f133a779fb86c4a621e5c9f600a213c920fbcf6f83bcd5` | **EXACT MATCH** |
| **Repo built Image.lz4**| `arch/arm64/boot/Image.lz4` | `f374d5937b665396b5f133a779fb86c4a621e5c9f600a213c920fbcf6f83bcd5` | **EXACT MATCH** |

**Binary Inspection of Commit `7bb4776fb` Inclusion:**
Examination of the compiled object `drivers/power/reset/syscon-reboot.o` (built 2026-11-30 05:45):
```text
Inhalt von Abschnitt ».rodata«:
 0250 00000000 00000000 003a0000 02000000  .........:......
 0260 02000000 01000000 003a0000 02000000  .........:......
```
- Offset `0x0258` corresponds to symbol `gs101_reboot_data`.
- Register `0x3a00` (`SYSTEM_CONFIGURATION`), mask `0x02`, value `0x02` (`SWRESET_SYSTEM`), valid flag `0x01` (`true`).
- **Conclusion**: The kernel payload in `cand24-boot.img` demonstrably contains the cold-reboot fix from commit `7bb4776fb`.

---

### 2.2 Device Tree Verification (`cand24-vendor_boot.img`)

`cand24-vendor_boot.img` was unpacked into `/tmp/opencode/gs101/cand24_forensics/vendor_boot/`:
- Header version: `4`
- DTB size: `536,176` bytes
- Vendor ramdisk size: `23,905,675` bytes

```bash
sha256sum /tmp/opencode/gs101/cand24_forensics/vendor_boot/dtb /tmp/opencode/gs101/cand24/raven-region.dtb
```

| Artifact | Extracted / Repo Path | SHA256 Checksum | Match Status |
| :--- | :--- | :--- | :--- |
| **cand24 vendor DTB** | `/tmp/opencode/gs101/cand24_forensics/vendor_boot/dtb` | `cb893dffd8a2dfd43c566a1b9f7b63d8ae6a3a481242e25029fff763c671ed78` | **EXACT MATCH** |
| **Region DTB** | `/tmp/opencode/gs101/cand24/raven-region.dtb` | `cb893dffd8a2dfd43c566a1b9f7b63d8ae6a3a481242e25029fff763c671ed78` | **EXACT MATCH** |

**Decompiled DTB Node Inspection (`dtc -I dtb -O dts`):**
```dts
touchscreen@0 {
    compatible = "samsung,s6sy791";
    spi-max-frequency = <0x989680>;
    reg = <0x00>;
    pinctrl-names = "default";
    pinctrl-0 = <0x53 0x54 0x55 0x56>;
    vdd-supply = <0x57>;
    reset-gpios = <0x5a 0x00 0x01>;
    touchscreen-size-x = <0x5a0>;
    touchscreen-size-y = <0xc30>;
    sec,irq_gpio = <0x59 0x00 0x01>;
    sec,reset_gpio = <0x5a 0x00 0x01>;
    sec,firmware_name = "s6sy79x.bin";
    sec,max_coords = <0x5a0 0xc30>;
    sec,mm2px = [14];
    sec,mis_cal_check = <0x01>;
    phandle = <0x120>;
};
```
- **Conclusion**: The Raven DTB in `cand24-vendor_boot.img` contains `compatible = "samsung,s6sy791"` as committed in `f02f25cdd`.

---

### 2.3 Delta Analysis: `cand24` vs. `cand23` Vendor Boot

Comparing `cand23-vendor_boot.img` vs `cand24-vendor_boot.img`:
- `cand23-vendor_boot.img` SHA256: `1d3f3a7e2fa2759d656651673b2ea0c84d0f92c53ff9d3a2e4766d19f0424c9d`
- `cand24-vendor_boot.img` SHA256: `88174c8d4bd0c95ce13755fec4713ef28c67a2bc0b7a375c3faa4db906491fb1`

Component Comparison:
1. **Vendor Ramdisk (`vendor_ramdisk00`)**:
   - cand23 vendor ramdisk SHA256: `e8198d3bc7162d2dbe84a145e4f19c011c0bf007ffaf25df3e6ec131628629de`
   - cand24 vendor ramdisk SHA256: `e8198d3bc7162d2dbe84a145e4f19c011c0bf007ffaf25df3e6ec131628629de`
   - **Result**: Byte-for-byte identical.
2. **Device Tree Blob (`dtb`)**:
   - cand23 DTB SHA256: `324d4fdef3d48663fe7717a2595eb37d2834e0490bc3a4bf5b46a26ba0043ba5`
   - cand24 DTB SHA256: `cb893dffd8a2dfd43c566a1b9f7b63d8ae6a3a481242e25029fff763c671ed78`
   - **Diff Analysis**: The difference between the DTBs consists strictly of the `touchscreen@0` node:
     ```diff
     - compatible = "sec,sec_ts";
     + compatible = "samsung,s6sy791";
     + touchscreen-size-x = <0x5a0>;
     + touchscreen-size-y = <0xc30>;
     ```
   - All other 530+ KB of DTB nodes, clocks, PMIC rails, and regulators are identical.

---

## 3. Weighted Hypotheses Evaluation

| Hypothesis | Plausibility | Evidentiary Basis | Limitations / What Remains Open |
| :--- | :--- | :--- | :--- |
| **H1: Early Kernel Crash / Hang Prior to Gadget Init** | **High** | The USB gadget driver (`g_ether` / ConfigFS CDC-NCM) initializes in late userspace or modular boot. If the kernel panics early (e.g. decompression fault, clock tree exception, or `pci-exynos` probe fault), D+ pullup is never asserted, resulting in complete USB silence without descriptor errors. | Unverifiable without serial console, pstore / ramoops, or viewing fbcon text on the physical AMOLED screen. |
| **H2: Bootloader Execution Failure / Rejection** | **Medium** | The disconnect occurred immediately upon `fastboot reboot` at `07:47:49`. If the bootloader encountered an issue parsing the kernel Image or handing off execution, it would halt. However, bootloaders typically fall back or reboot to fastboot on boot failure, which did not occur. | Bootloader log buffer is inaccessible while device is offline. |
| **H3: Hardware Wedge via SWRESET_SYSTEM** | **Low** | At `07:47:49`, the reset was triggered by `fastboot reboot` inside the bootloader, NOT by Linux executing the `syscon-reboot` handler (`7bb4776fb`). `SWRESET_SYSTEM` could only be a factor if Linux booted, crashed, and immediately triggered a reboot handler. | Cannot rule out kernel panic triggering a secondary reboot handler without seeing early boot logs. |
| **H4: Physical Power-Off / Owner Intervention** | **Active Factor** | A device held in force-off state or unpowered has zero USB signaling. | Pending physical recovery confirmation by operator. |

---

## 4. Candidate 25 Readiness

To ensure guarded deployment readiness for the subsequent iteration without performing any build or flash operations:

1. **Guard Script Implemented**:
   - Staged at [`Documentation/gs101/tests/flash-cand25.sh`](file:///home/gregor/github_repos/linux-google-gs101/Documentation/gs101/tests/flash-cand25.sh).
   - Validated via `bash -n` (clean syntax).
   - Enforces:
     * Active concurrency guard against `cand14-rollback.service` (exits 3).
     * Cryptographic SHA256 pre-flash gate on target and rollback images (exits 1 on mismatch).
     * Partitions restricted strictly to `boot_a` and `vendor_boot_a` (zero writes to bootloader, vbmeta, efs, persist, modem).
     * 90s post-reboot SSH health check with explicit manual rollback reference to `cand14` / `cand18`.
2. **Offline Dry-Run Harness Integration**:
   - Added `Test A4 (cand25 active guard)` into [`Documentation/gs101/tests/flash-dryrun-harness.sh`](file:///home/gregor/github_repos/linux-google-gs101/Documentation/gs101/tests/flash-dryrun-harness.sh).
   - Executed full test suite:
     ```text
     === Dry-Run Harness Execution Summary ===
     Total Passed: 39 / 39
     Total Failed: 0
     STATUS: ALL DRY-RUN TESTS PASSED SUCCESSFULLY.
     ```
