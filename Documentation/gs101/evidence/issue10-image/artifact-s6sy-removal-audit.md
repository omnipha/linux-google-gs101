# S6SY761 Artifact Removal Audit & Rootfs Hardening Plan

**Date**: 2026-11-29<br>
**Status**: Verified Offline / Device Unpowered<br>
**Related Issue**: [Issue #10 (Usable Phosh Image)](https://github.com/omnipha/linux-google-gs101/issues/10)<br>
**Parent Investigation**: [touch-driver-audit-s6sy761-20261129.md](file:///home/gregor/github_repos/linux-google-gs101/Documentation/gs101/evidence/issue10-image/touch-driver-audit-s6sy761-20261129.md)

---

## 1. Executive Summary

During steer36, conflicting touchscreen configuration options (`CONFIG_TOUCHSCREEN_S6SY761`, `CONFIG_TOUCHSCREEN_S6SY761_I2C`, `CONFIG_TOUCHSCREEN_S6SY761_SPI`) were disabled in the kernel `.config`, standardizing exclusively on `CONFIG_TOUCHSCREEN_SEC_TS=m` (`sec_touch.ko`) for the Google Tensor GS101 (Pixel 6 Pro / Raven) Samsung S6SY792 panel.

However, **a kernel rebuild alone does NOT automatically purge existing module binaries or dependency mappings from rootfs or ramdisk images**. Forensic inspection shows that legacy `s6sy761` module files, udev aliases, and dependency tables remain present in the prepared postmarketOS rootfs image (`chroot_rootfs_google-raven`).

Until a full, clean rootfs rebuild cycle is performed, the post-flash hardening tool [remove-s6sy-from-rootfs.sh](file:///home/gregor/github_repos/linux-google-gs101/Documentation/gs101/tests/remove-s6sy-from-rootfs.sh) serves as the **mandatory binding safeguard** immediately following initial SSH bring-up.

---

## 2. Independent Verification Evidence (Facts 1–5)

### Fact 1: `cand22` `boot.img` Kernel Image is Clean of S6SY

Inspection of the primary Candidate 22 kernel image:
```bash
unpack_bootimg --boot_img /home/gregor/phone-second-life-data/mb010/cand-images/cand22-boot.img --out /tmp/opencode/gs101/audit_cand22
```

**Verification Output**:
```text
boot magic: ANDROID!
kernel_size: 14511885
ramdisk size: 0
os version: None
os patch level: None
boot image header version: 4
command line args:
boot.img signature size: 0
```

Uncompressing `kernel` (LZ4) to `vmlinux` and searching for `s6sy`:
```bash
unlz4 -c -d /tmp/opencode/gs101/audit_cand22/kernel > /tmp/opencode/gs101/audit_cand22/vmlinux
strings /tmp/opencode/gs101/audit_cand22/vmlinux | grep -i "s6sy" | wc -l
```

**Output**:
```text
0
```

**Finding**: `cand22` `boot.img` has `ramdisk size: 0` and its uncompressed kernel contains exactly 0 matches for `s6sy`. The kernel image carries no built-in `s6sy761` code.

---

### Fact 2: `cand23` `vendor_boot.img` (`vendor_ramdisk00`) Contains Zero Module Binaries

Inspection of Candidate 23 vendor boot ramdisk:
```bash
unpack_bootimg --boot_img /home/gregor/phone-second-life-data/mb010/cand-images/cand23-vendor_boot.img --out /tmp/opencode/gs101/audit_cand23
cd /tmp/opencode/gs101/audit_cand23/ramdisk_extracted
unlz4 -c -d ../vendor_ramdisk00 | cpio -idm 2>&1
find . -name "*s6sy*" -o -name "*fts*"
```

**Output**:
```text
./usr/lib/libfts.so.0.0.0
./usr/lib/libfts.so.0
```
*(Note: `libfts.so` is the standard C library file traversal routine, not a touchscreen driver).*

Grepping strings in the CPIO ramdisk:
```bash
find . -type f | xargs strings | grep -i "s6sy" | wc -l
strings lib/modules/7.3.0-rc6-gs101/modules.builtin.modinfo | grep -i "s6sy"
```

**Output**:
```text
29
s6sy761_core.author=Andi Shyti <andi.shyti@samsung.com>
s6sy761_core.description=Samsung S6SY761 Touch Screen core
s6sy761_core.file=drivers/input/touchscreen/s6sy761_core
s6sy761_core.license=GPL
s6sy761_i2c.import_ns=S6SY761
s6sy761_i2c.author=Andi Shyti <andi.shyti@samsung.com>
s6sy761_i2c.description=Samsung S6SY761 Touch Screen
s6sy761_i2c.file=drivers/input/touchscreen/s6sy761_i2c
s6sy761_i2c.license=GPL
s6sy761_spi.import_ns=S6SY761
s6sy761_spi.author=Lukas Timmermann <foss@timmermann.space>
s6sy761_spi.description=Samsung S6SY791 Touch Screen
s6sy761_spi.file=drivers/input/touchscreen/s6sy761_spi
s6sy761_spi.license=GPL
s6sy761_i2c.alias=of:N*T*Csamsung,s6sy761
s6sy761_i2c.alias=of:N*T*Csamsung,s6sy761C*
s6sy761_i2c.alias=i2c:s6sy761
s6sy761_spi.alias=of:N*T*Csamsung,s6sy791
s6sy761_spi.alias=of:N*T*Csamsung,s6sy791C*
s6sy761_spi.alias=spi:s6sy791
```

**Finding**: `cand23` `vendor_ramdisk00` contains **zero `.ko` driver binaries** for `s6sy` or `fts`. However, `modules.builtin.modinfo` retains informational metadata strings from earlier modular build passes.

---

### Fact 3: Rootfs Image Retains Physical S6SY Modules and Dependency Tables

Inspection of `/home/gregor/phone-second-life-data/mb010/image-build/work-issue1-candidate/chroot_rootfs_google-raven/`:

1. **Module Binaries**:
   ```bash
   ROOTFS="/home/gregor/phone-second-life-data/mb010/image-build/work-issue1-candidate/chroot_rootfs_google-raven"
   ls -lh "$ROOTFS/lib/modules/7.3.0-rc6-gs101/kernel/drivers/input/touchscreen/"
   ```
   **Output**:
   ```text
   total 16K
   -rw-r--r-- 1 root root 5,4K Oct 19 13:39 s6sy761_core.ko.zst
   -rw-r--r-- 1 root root 3,1K Oct 19 13:39 s6sy761_i2c.ko.zst
   -rw-r--r-- 1 root root 3,8K Oct 19 13:39 s6sy761_spi.ko.zst
   ```

2. **Module Aliases**:
   ```bash
   grep -n "s6sy" "$ROOTFS/lib/modules/7.3.0-rc6-gs101/modules.alias"
   ```
   **Output**:
   ```text
   4318:alias of:N*T*Csamsung,s6sy761 s6sy761_i2c
   4319:alias of:N*T*Csamsung,s6sy761C* s6sy761_i2c
   4320:alias i2c:s6sy761 s6sy761_i2c
   4321:alias of:N*T*Csamsung,s6sy791 s6sy761_spi
   4322:alias of:N*T*Csamsung,s6sy791C* s6sy761_spi
   4323:alias spi:s6sy791 s6sy761_spi
   ```

3. **Module Dependencies**:
   ```bash
   grep -n "s6sy" "$ROOTFS/lib/modules/7.3.0-rc6-gs101/modules.dep"
   ```
   **Output**:
   ```text
   198:kernel/drivers/input/touchscreen/s6sy761_core.ko.zst:
   199:kernel/drivers/input/touchscreen/s6sy761_i2c.ko.zst: kernel/drivers/input/touchscreen/s6sy761_core.ko.zst
   200:kernel/drivers/input/touchscreen/s6sy761_spi.ko.zst: kernel/drivers/input/touchscreen/s6sy761_core.ko.zst
   ```

4. **Modprobe Blacklist Status**:
   ```bash
   ls -la "$ROOTFS/etc/modprobe.d"
   ```
   **Output**:
   ```text
   total 20
   -rw-r--r-- 1 root root 1545 Mar 24  2026 aliases.conf
   -rw-r--r-- 1 root root 2247 Mar 24  2026 blacklist.conf
   -rw-r--r-- 1 root root  122 Mar 24  2026 i386.conf
   ```

**Finding**: The deployed rootfs contains real, bootable `s6sy761_*.ko.zst` modules, active udev alias triggers, and dependency links, with zero blacklist entries in `/etc/modprobe.d/`. This creates an immediate risk of bus contention on `spi0.0` if udev attempts auto-loading.

---

### Fact 4: Worktree `.config` Cleaned in steer36

Inspection of kernel configuration:
```bash
grep -E "CONFIG_TOUCHSCREEN_S6SY761|CONFIG_TOUCHSCREEN_SEC_TS" .config
```

**Output**:
```text
# CONFIG_TOUCHSCREEN_S6SY761 is not set
# CONFIG_TOUCHSCREEN_S6SY761_I2C is not set
# CONFIG_TOUCHSCREEN_S6SY761_SPI is not set
CONFIG_TOUCHSCREEN_SEC_TS=m
```

**Finding**: The kernel source configuration is correctly configured for the downstream build. The obsolete `S6SY761` drivers are disabled, and `SEC_TS` is modularized.

---

### Fact 5: Worktree Contains Untracked Build Artifacts

Inspection of repository source tree:
```bash
ls -lh drivers/input/touchscreen/s6sy761* drivers/input/touchscreen/sec_ts/* 2>/dev/null
```

**Output**:
- `drivers/input/touchscreen/s6sy761_core.ko` (17K)
- `drivers/input/touchscreen/s6sy761_i2c.ko` (9.4K)
- `drivers/input/touchscreen/s6sy761_spi.ko` (11K)
- Plus associated `.o`, `.mod`, `.mod.c` build artifacts.
- In `drivers/input/touchscreen/sec_ts/`: `sec_touch.ko` (514K) and object files.

**Finding**: Build residues from earlier builds exist in the untracked workspace (properly ignored by `.gitignore`).

---

## 3. Cleanup & Remediation Matrix

| Artifact / Layer | Residue Type | Removal / Verification Step | Priority |
| :--- | :--- | :--- | :--- |
| **Rootfs Image (`chroot_rootfs_google-raven`)** | Active `.ko.zst` binaries, `modules.alias`, `modules.dep` | Post-flash execution of `remove-s6sy-from-rootfs.sh` or image rebuild | **P0 (Critical)** |
| **Rootfs Configuration (`/etc/modprobe.d/`)** | Missing driver blacklist | Write `gs101-no-s6sy761.conf` with `blacklist` directives | **P0 (Critical)** |
| **Vendor Ramdisk (`cand23-vendor_boot.img`)** | Informational strings in `modules.builtin.modinfo` | Informational only (no `.ko` binaries present); benign for runtime | **P2 (Low)** |
| **Boot Image (`cand22-boot.img`)** | None | Verified clean (`ramdisk size: 0`, 0 `s6sy` matches in kernel) | **Verified (Clean)** |
| **Worktree (`drivers/input/touchscreen/`)** | Untracked `.ko`, `.o`, `.mod` files | Cleaned during `make clean` / covered by `.gitignore` | **P2 (Low)** |

---

## 4. Architectural Invariant & Operational Requirement

> [!IMPORTANT]
> **Rebuild Invariance Principle**:
> A kernel compilation with `# CONFIG_TOUCHSCREEN_S6SY761 is not set` produces clean kernel headers and modules in the build directory, but **does NOT remove pre-existing `.ko.zst` files or update `modules.dep` on a previously generated rootfs image**.
>
> Therefore, until a complete rootfs generation cycle is performed:
> 1. The rootfs image on mb010 permanent storage remains burdened with `s6sy761` module files.
> 2. The post-flash hardening script [Documentation/gs101/tests/remove-s6sy-from-rootfs.sh](file:///home/gregor/github_repos/linux-google-gs101/Documentation/gs101/tests/remove-s6sy-from-rootfs.sh) is **MANDATORY** immediately upon SSH bring-up, executed prior to GPU or WLAN driver staging.
