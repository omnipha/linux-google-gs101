# Candidate 24 (Cold-Reboot Fix & Unified DTB) Preparation Evidence

**Date**: 2026-11-30  
**Target Platform**: Google Pixel 6 Pro (`raven`, Tensor GS101 SoC)  
**Kernel Commit**: `7bb4776fb` (`power: reset: syscon-reboot: fix GS101 cold reboot hang via SWRESET_SYSTEM`)  
**Status**: cand24 Images Assembled, Reverse-Verified, and Staged in Depot

---

## 1. Executive Summary

Under **STEER 77**, Candidate 24 (`cand24`) packages the verified in-tree cold-reboot fix from commit `7bb4776fb` into deployable Android v4 boot and vendor_boot images. Packaging was performed entirely offline using the proven steer76 build artifacts (`Image.lz4` and `gs101-raven.dtb`) without requiring any kernel recompilation.

Both images have been reverse-verified via `unpack_bootimg`, inspected with `dtc` and `strings`, copied to the persistent image depot, and indexed into `SHA256SUMS`.

---

## 2. Artifact Hashes & Image Depot

### 2.1 Candidate 24 Images

| Image | Format | Size (Bytes) | SHA-256 Checksum | Target Partition |
| :--- | :--- | :--- | :--- | :--- |
| **cand24-boot.img** | Android Boot v4 | 14,516,224 | `5f6f355b867b87e73497ec81e8f464b4d0636409ebe2be7392fa7e6bce0d1fbb` | `boot_a` |
| **cand24-vendor_boot.img** | Android Vendor Boot v4 | 24,449,024 | `88174c8d4bd0c95ce13755fec4713ef28c67a2bc0b7a375c3faa4db906491fb1` | `vendor_boot_a` |
| **raven-region.dtb** | Dual-FDT DTB Region | 536,176 | `9756041c2c2f7035ebdaee48ef89a1f2fc3da370a2fe7e4e0839e99a8ea8d35d` | Staged in `vendor_boot` |

### 2.2 Depot Verification (`/home/gregor/phone-second-life-data/mb010/cand-images/SHA256SUMS`)

```text
cand14-boot-rollback.img: OK
cand18-vendor_boot-rollback.img: OK
cand22-boot.img: OK
cand23-vendor_boot.img: OK
cand24-boot.img: OK
cand24-vendor_boot.img: OK
```

---

## 3. Assembly Recipes

### 3.1 `cand24-boot.img` Assembly Recipe
```bash
mkbootimg \
  --header_version 4 \
  --kernel arch/arm64/boot/Image.lz4 \
  --output /tmp/opencode/gs101/cand24/boot.img
```
- Inputs:
  - Kernel: `arch/arm64/boot/Image.lz4` (14,511,658 B, sha256: `f374d5937b665396b5f133a779fb86c4a621e5c9f600a213c920fbcf6f83bcd5`)
  - Ramdisk: None (0 bytes)
  - Cmdline: None

### 3.2 Dual-FDT DTB Region Generation
```bash
python3 /tmp/opencode/gs101/build_dtb_region.py \
  arch/arm64/boot/dts/exynos/google/gs101-raven.dtb \
  /tmp/opencode/gs101/cand24/raven-region.dtb
```
- Output:
  - FDT #0: offset `0x000000`, size `268,095` bytes
  - FDT #1: offset `0x04173f`, size `268,081` bytes
  - Total Region Size: `536,176` bytes (exact stock split and size matching bootloader expectations).

### 3.3 `cand24-vendor_boot.img` Assembly Recipe
```bash
mkbootimg \
  --header_version 4 \
  --pagesize 0x00000800 \
  --base 0x00000000 \
  --kernel_offset 0x10008000 \
  --ramdisk_offset 0x11000000 \
  --tags_offset 0x10000100 \
  --dtb_offset 0x0000000011f00000 \
  --vendor_cmdline 'loglevel=8 clk_ignore_unused regulator_ignore_unused loop.max_part=7 printk.devkmsg=on console=tty0 fbcon=font:TER16x32 consoleblank=0 pmos_boot_uuid=dcca49fa-fc71-498e-9f4f-09f2b80edaf1 pmos_root_uuid=0bcaadf4-9a11-4422-9a03-e297f1e97aaf pmos_rootfsopts=defaults' \
  --board '' \
  --dtb /tmp/opencode/gs101/cand24/raven-region.dtb \
  --vendor_bootconfig /tmp/opencode/gs101/cand23/bootconfig \
  --ramdisk_type 1 \
  --ramdisk_name '' \
  --vendor_ramdisk_fragment /tmp/opencode/gs101/cand23/vendor_ramdisk00 \
  --vendor_boot /tmp/opencode/gs101/cand24/vendor_boot.img
```

---

## 4. Decompiled DTB Comparison (`cand23` vs `cand24`)

Decompilation via `dtc -I dtb -O dts` of the dual-FDT region confirmed the exact expected delta:

```diff
--- cand23-fdt0.dts
+++ cand24-fdt0.dts
@@ -3009,7 +3009,7 @@
 				phandle = <0x11f>;
 
 				touchscreen@0 {
-					compatible = "sec,sec_ts";
+					compatible = "samsung,s6sy791";
 					spi-max-frequency = <0x989680>;
 					reg = <0x00>;
 					pinctrl-names = "default";
@@ -3020,9 +3020,11 @@
 					spi-cpha;
 					interrupt-parent = <0x59>;
 					interrupts = <0x00 0x08>;
+					reset-gpios = <0x5a 0x00 0x01>;
+					touchscreen-size-x = <0x5a0>;
+					touchscreen-size-y = <0xc30>;
 					sec,irq_gpio = <0x59 0x00 0x01>;
 					sec,reset_gpio = <0x5a 0x00 0x01>;
-					reset-gpios = <0x5a 0x00 0x01>;
 					sec,firmware_name = "s6sy79x.bin";
 					sec,max_coords = <0x5a0 0xc30>;
 					sec,mm2px = [14];
```

All other peripheral nodes remain identical:
- `/soc@0/pcie@14520000`: `status = "okay"` with child `wifi@0,0` (`pci14e4,4389`).
- `/soc@0/usi@175b00c0`: `status = "okay"` with child `serial@175b0000` (`brcm,bcm4349-bt`).

---

## 5. Reverse Verification Telemetry

### 5.1 `cand24-boot.img` (`unpack_bootimg`)
```text
boot magic: ANDROID!
kernel_size: 14511658
ramdisk size: 0
os version: None
os patch level: None
boot image header version: 4
command line args: 
boot.img signature size: 0
```
- Kernel Payload Identity: `cmp arch/arm64/boot/Image.lz4 unpack/kernel` returned identical (0 diff bytes).

### 5.2 `cand24-vendor_boot.img` (`unpack_bootimg`)
```text
boot magic: VNDRBOOT
vendor boot image header version: 4
page size: 0x00000800
kernel load address: 0x10008000
ramdisk load address: 0x11000000
vendor ramdisk total size: 23905675
vendor command line args: loglevel=8 clk_ignore_unused regulator_ignore_unused loop.max_part=7 printk.devkmsg=on console=tty0 fbcon=font:TER16x32 consoleblank=0 pmos_boot_uuid=dcca49fa-fc71-498e-9f4f-09f2b80edaf1 pmos_root_uuid=0bcaadf4-9a11-4422-9a03-e297f1e97aaf pmos_rootfsopts=defaults
kernel tags load address: 0x10000100
product name: 
vendor boot image header size: 2128
dtb size: 536176
dtb address: 0x0000000011f00000
vendor ramdisk table size: 108
vendor ramdisk table: [
    vendor_ramdisk00: {
        size: 23905675
        offset: 0
        type: 0x1
        name: 
        board_id: [
            0x00000000, 0x00000000, 0x00000000, 0x00000000,
            0x00000000, 0x00000000, 0x00000000, 0x00000000,
            0x00000000, 0x00000000, 0x00000000, 0x00000000,
            0x00000000, 0x00000000, 0x00000000, 0x00000000,
        ]
    }
]
vendor bootconfig size: 0
```

### 5.3 String Audit of Extracted DTB
```bash
strings unpack/dtb | grep -E "samsung,s6sy791|android,bcmdhd_wlan|brcm,bcm4349-bt"
```
Output:
```text
samsung,s6sy791
android,bcmdhd_wlan
brcm,bcm4349-bt
samsung,s6sy791
android,bcmdhd_wlan
brcm,bcm4349-bt
```
Both FDT entries in the packaged DTB region match `samsung,s6sy791` for the mainline touch driver.

---

## 6. Deployment & Live Verification Plan

### 6.1 Execution Sequence (Post-Owner Recovery)
1. **Initial Post-Recovery Verification**:
   - Confirm phone returns to Linux over USB NCM (`172.16.42.1`).
   - Run [`verify-post-reboot-wireless.sh`](file:///home/gregor/github_repos/linux-google-gs101/Documentation/gs101/evidence/issue8-wireless/verify-post-reboot-wireless.sh) to record baseline acceptance for Issue #8.
2. **Flash Candidate 24**:
   - Re-enter fastboot mode (`fastboot reboot bootloader` or authorized reboot sequence).
   - Flash `cand24-boot.img` to `boot_a`:
     ```bash
     fastboot flash boot_a /tmp/opencode/gs101/cand24/boot.img
     ```
   - Flash `cand24-vendor_boot.img` to `vendor_boot_a`:
     ```bash
     fastboot flash vendor_boot_a /tmp/opencode/gs101/cand24/vendor_boot.img
     ```
   - Rollback safeguards remain active: `cand14` (`boot`) and `cand18` (`vendor_boot`).
3. **The Live Cold-Reboot Test**:
   - Boot into `cand24`:
     ```bash
     fastboot reboot
     ```
   - Once online via SSH at `172.16.42.1`, execute a plain cold reboot:
     ```bash
     sync; sudo reboot
     ```
   - **Acceptance Gate**:
     - *A flash is NOT proof of boot.*
     - Only an unattended reboot that successfully resets the SoC, cycles USB without host `error -71`, and returns reachable via SSH proves that the `syscon-reboot` fix operates correctly on live hardware.
