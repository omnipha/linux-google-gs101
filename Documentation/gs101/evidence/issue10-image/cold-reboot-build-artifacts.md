# GS101 Cold-Reboot Fix Kernel Build Artifacts (Issue #10)

**Date**: 2026-11-30  
**Target Platform**: Google Pixel 6 Pro (`raven`, Tensor GS101 SoC)  
**Kernel Commit**: `7bb4776fb` (`power: reset: syscon-reboot: fix GS101 cold reboot hang via SWRESET_SYSTEM`)  
**Compiler**: Clang / LLVM=1 aarch64 (`Linux version 7.3.0-rc6-gs101`)  
**Build Log Path**: `/tmp/opencode/gs101/build-cold-reboot-fix.log`

---

## 1. Verified Build Artifact Hashes

| Artifact Path | Format | Size (Bytes) | SHA256 Checksum |
| :--- | :--- | :--- | :--- |
| `arch/arm64/boot/Image.lz4` | LZ4 kernel image | 14,511,658 | `f374d5937b665396b5f133a779fb86c4a621e5c9f600a213c920fbcf6f83bcd5` |
| `arch/arm64/boot/dts/exynos/google/gs101-raven.dtb` | Compiled Device Tree | 96,522 | `8238d1ea2b32bd02ee0234d424ebb5ca85893eb4067dc6420bad68c0de6a8789` |

---

## 2. Build Pipeline & Commands

```bash
# 1. Compile modified driver object
make ARCH=arm64 LLVM=1 -j$(nproc) drivers/power/reset/syscon-reboot.o

# 2. Link vmlinux and generate compressed kernel image
make ARCH=arm64 LLVM=1 -j$(nproc) Image.lz4 exynos/google/gs101-raven.dtb > /tmp/opencode/gs101/build-cold-reboot-fix.log 2>&1
```

## 3. Deployment Notice
In strict accordance with STEER 76 safety rules:
- **NO FLASHING**: These artifacts remain purely host-side build outputs. No device flash or partition writes have been performed.
- A successful compilation is not proof of boot; live verification will test that plain `sudo reboot` returns a reachable device.
