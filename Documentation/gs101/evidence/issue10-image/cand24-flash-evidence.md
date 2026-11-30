# Candidate 24 Flashing and Post-Flash Health Evidence

**Date**: 2026-11-30  
**Target Hardware**: Google Pixel 6 Pro (`raven`, Tensor GS101)  
**Execution Timestamp**: 2026-11-30T07:47:25+01:00  
**Flashing Script**: `Documentation/gs101/tests/flash-cand24.sh`  
**Result Status**: `flashed_rebooted_ssh_timeout` (`flash_rc: 4`)  

---

## 1. Principles & Explicit Disclaimer

- **Flash != Boot**: A bit-perfect write to partition `boot_a` or `vendor_boot_a` verifies only that NAND flash accepted blocks; it does not guarantee the bootloader executes or the kernel boots.
- **Boot != Function**: A booting kernel does not prove display, networking, or driver stability until live measurements are verified.

---

## 2. Depot Cryptographic Checksums (Pre-Flash Verification)

All images were verified against expected hashes before any hardware operations:

| Artifact | File Path | Expected SHA256 | Actual SHA256 | Verification |
|---|---|---|---|---|
| **cand24 boot.img** | `/home/gregor/phone-second-life-data/mb010/cand-images/cand24-boot.img` | `5f6f355b867b87e73497ec81e8f464b4d0636409ebe2be7392fa7e6bce0d1fbb` | `5f6f355b...` | **MATCH** |
| **cand24 vendor_boot.img** | `/home/gregor/phone-second-life-data/mb010/cand-images/cand24-vendor_boot.img` | `88174c8d4bd0c95ce13755fec4713ef28c67a2bc0b7a375c3faa4db906491fb1` | `88174c8d...` | **MATCH** |
| **cand14 rollback boot** | `/home/gregor/phone-second-life-data/mb010/cand-images/cand14-boot-rollback.img` | `84323d06a8df3b2cdcc9e05ccba802951e123d4cf2bc28ba781358f69020de36` | `84323d06...` | **MATCH** |
| **cand18 rollback vendor** | `/home/gregor/phone-second-life-data/mb010/cand-images/cand18-vendor_boot-rollback.img` | `8a6840fbbc2035862a46123f5b25539d1085903a16d38a8904bb2966142ac818` | `8a6840fb...` | **MATCH** |

---

## 3. Fastboot Hardware Execution Log

Executed strictly against partitions `boot_a` and `vendor_boot_a`. Zero modifications made to bootloader, vbmeta, efs, persist, modem, or super partitions.

```text
=== FLASH cand24 start at 2026-11-30T07:47:25+01:00 (check_mode=0) ===
--- hashes verified ---
cand24 boot:      5f6f355b867b87e73497ec81e8f464b4d0636409ebe2be7392fa7e6bce0d1fbb  /home/gregor/phone-second-life-data/mb010/cand-images/cand24-boot.img
cand24 vendor:    88174c8d4bd0c95ce13755fec4713ef28c67a2bc0b7a375c3faa4db906491fb1  /home/gregor/phone-second-life-data/mb010/cand-images/cand24-vendor_boot.img
rollback boot:    84323d06a8df3b2cdcc9e05ccba802951e123d4cf2bc28ba781358f69020de36  /home/gregor/phone-second-life-data/mb010/cand-images/cand14-boot-rollback.img
rollback vendor:  8a6840fbbc2035862a46123f5b25539d1085903a16d38a8904bb2966142ac818  /home/gregor/phone-second-life-data/mb010/cand-images/cand18-vendor_boot-rollback.img
--- checking SSH connectivity to reboot to bootloader ---
SSH reachable: requesting reboot to bootloader...
Connection to 172.16.42.1 closed by remote host.
Waiting for fastboot device (single shot, max 30s)...
Found fastboot device: 1B021FDEE004XV	 fastboot
--- set_active a ---
Setting current slot to 'a'                        OKAY [  0.080s]
Finished. Total time: 0.081s
--- flash boot_a = cand24 ---
Sending 'boot_a' (14176 KB)                        OKAY [  0.354s]
Writing 'boot_a'                                   OKAY [  0.020s]
Finished. Total time: 0.399s
--- flash vendor_boot_a = cand24 ---
Sending 'vendor_boot_a' (23876 KB)                 OKAY [  0.619s]
Writing 'vendor_boot_a'                            OKAY [  0.040s]
Finished. Total time: 0.672s
--- reboot ---
Rebooting                                          OKAY [  0.000s]
Finished. Total time: 0.051s
--- post-flash 90s SSH availability verification ---
WARNING: Target did not return online via SSH within 90s!
------------------------------------------------------------------
MANUAL ROLLBACK REFERENCE (DO NOT execute automatically):
  fastboot flash boot_a "/home/gregor/phone-second-life-data/mb010/cand-images/cand14-boot-rollback.img"
  fastboot flash vendor_boot_a "/home/gregor/phone-second-life-data/mb010/cand-images/cand18-vendor_boot-rollback.img"
  fastboot reboot
------------------------------------------------------------------
```

---

## 4. Host Kernel USB Dmesg Timeline

```text
[07:47:40] usb 1-1: USB disconnect, device number 92
[07:47:40] cdc_ncm 1-1:1.0 enx5e00559f434a: unregister 'cdc_ncm' usb-0000:00:14.0-1, CDC NCM (NO ZLP)
[07:47:45] usb 1-1: new high-speed USB device number 93 using xhci_hcd
[07:47:45] usb 1-1: New USB device found, idVendor=18d1, idProduct=4ee0, bcdDevice= 1.00
[07:47:45] usb 1-1: Product: Pixel 6 Pro
[07:47:45] usb 1-1: Manufacturer: Google
[07:47:45] usb 1-1: SerialNumber: 1B021FDEE004XV
[07:47:47] usb 1-1: USB disconnect, device number 93
```

Following the USB disconnect at `07:47:47` upon `fastboot reboot`, the device did not re-enumerate on the USB bus:
- USB NCM device (`18d1:d001`): Not present.
- Fastboot endpoint (`18d1:4ee0`): Not present.
- ADB endpoint (`18d1:4ee7`): Not present.
- Network ping (`172.16.42.1`): 100% packet loss.

---

## 5. Result JSON Record

From `flash-cand24-20261130-074725.json`:
```json
{"timestamp": "2026-11-30T07:49:55+01:00", "flash_rc": 4, "target": "boot_a+vendor_boot_a", "status": "flashed_rebooted_ssh_timeout", "rollback_boot": "/home/gregor/phone-second-life-data/mb010/cand-images/cand14-boot-rollback.img", "rollback_vendor": "/home/gregor/phone-second-life-data/mb010/cand-images/cand18-vendor_boot-rollback.img"}
```

---

## 6. Diagnosis & Next Action

1. Flashing of Candidate 24 succeeded cleanly at the fastboot level (`boot_a` + `vendor_boot_a`).
2. Post-flash reboot timed out after 90 s without USB enumeration or SSH response.
3. Automated rollback loops are strictly suppressed per supervisor safety instructions.
4. Physical recovery (power button reset into bootloader) by the device operator is required to either re-enter fastboot or re-examine boot behavior.
