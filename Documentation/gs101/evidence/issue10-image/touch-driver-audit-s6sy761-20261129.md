# Forensic Audit: Touchscreen Driver Cleanup & Legacy `s6sy761` Analysis

**Date**: 2026-11-29 02:30 CET  
**Scope**: In-depth offline audit of planned flash artifacts (`cand22-boot.img`, `cand23-vendor_boot.img`), deployed rootfs (`chroot_rootfs_google-raven`), and worktree build residues regarding legacy `s6sy761` and `fts` touchscreen drivers (Issue #10).  
**Context**: While steer36 disabled `CONFIG_TOUCHSCREEN_S6SY761*` in the worktree `.config`, existing pre-built rootfs images and ramdisk caches retain legacy driver residues. This audit re-verifies all components offline and defines remediation steps.

---

## 1. Executive Summary & Verified Audit Facts

| Component | Target Examined | Findings & Forensic Evidence | Action Required |
| :--- | :--- | :--- | :--- |
| **1. Candidate 22 `boot.img`** | `/home/gregor/.../mb010/cand-images/cand22-boot.img` | `unpack_bootimg` confirms `ramdisk size: 0`. Uncompressed kernel `vmlinux` (29,350,400 B) contains **0 strings matching `s6sy`**. Clean of all legacy touch drivers. Prior assumption refuted. | **None** (verified clean) |
| **2. Candidate 23 `vendor_boot.img`** | `out/vendor_ramdisk00` (in `cand23-vendor_boot.img`) | CPIO contains **0 `s6sy761*.ko` files**. However, module index `usr/lib/modules/7.3.0-rc6-gs101/modules.builtin.modinfo` contains ghost driver metadata from prior builds. `modules.dep` / `modules.alias` have no active bindings. | **Low impact** (modprobe no-op in Stage 1) |
| **3. Rootfs `google-raven`** | `chroot_rootfs_google-raven` (flashed 2026-11-23) | Real module files **exist**: `s6sy761_{core,i2c,spi}.ko.zst` in `lib/modules/7.3.0-rc6-gs101/kernel/drivers/input/touchscreen/`. `modules.alias` contains active aliases (`of:N*T*Csamsung,s6sy761`, `of:N*T*Csamsung,s6sy791`). `/etc/modprobe.d/` has **no blacklist**. | **High impact** (potential `spi0.0` contention in Stage 2) |
| **4. Operational Tooling** | `flash-day-runbook.md`, `recovery-trigger-checklist.md` | Neither document includes a post-flash hardening step to purge/blacklist legacy `s6sy761` drivers on device. | **Remedied** (tool `purge-s6sy761.sh` created) |
| **5. Git Worktree Build Residues** | `drivers/input/touchscreen/` | Untracked build residues (`s6sy761_*.ko`, `sec_touch.ko`, `.o`, `.mod`) exist in worktree but are ignored by `.gitignore`. | **Documentation only** (not tracked in repo) |

---

## 2. Detailed Technical Findings

### 2.1 Candidate 22 `boot.img` Verification
Inspection via `unpack_bootimg` and LZ4 decompression:
```text
boot magic: ANDROID!
kernel_size: 14511885
ramdisk size: 0
os version: None
boot image header version: 4
```
- **Ramdisk**: Byte-size is exactly `0`. No early CPIO ramdisk exists inside `boot.img`.
- **Kernel Image**: Decompressed kernel (`vmlinux`, 29,350,400 bytes) was audited via `strings | grep -i s6sy`, returning **0 matches**.
- **Conclusion**: The planned `cand22-boot.img` is completely clean of any built-in `s6sy761` driver code. The previous conjecture in `config-touch-prep.md` that `cand22` carried built-in `s6sy761` code is formally refuted.

### 2.2 Candidate 23 `vendor_boot.img` & Vendor Ramdisk Verification
Inspection of the LZ4-compressed `vendor_ramdisk00`:
- **File Presence**: CPIO archive extraction reveals **0** module files named `s6sy761_core.ko`, `s6sy761_i2c.ko`, `s6sy761_spi.ko`, or `fts_touch_spi.ko`.
- **Driver Autoloading in Stage 1**: `lib/modules/initramfs.load` loads `sec_touch` directly. Because no `s6sy761` module binaries exist in `vendor_ramdisk00`, no driver competition occurs during initramfs Stage 1.
- **Ghost Metadata**: Legacy build strings exist in `modules.builtin.modinfo` due to cached build metadata from earlier packaging, but cannot cause module loading because no module binary is present.

### 2.3 Deployed Rootfs (`chroot_rootfs_google-raven`) Verification
Inspection of the rootfs deployed to the target device partition:
- **Module Files**:
  ```text
  /lib/modules/7.3.0-rc6-gs101/kernel/drivers/input/touchscreen/s6sy761_core.ko.zst (5,523 B)
  /lib/modules/7.3.0-rc6-gs101/kernel/drivers/input/touchscreen/s6sy761_i2c.ko.zst  (3,107 B)
  /lib/modules/7.3.0-rc6-gs101/kernel/drivers/input/touchscreen/s6sy761_spi.ko.zst  (3,868 B)
  ```
- **Module Aliases (`modules.alias`)**:
  ```text
  alias of:N*T*Csamsung,s6sy761 s6sy761_i2c
  alias of:N*T*Csamsung,s6sy761C* s6sy761_i2c
  alias i2c:s6sy761 s6sy761_i2c
  alias of:N*T*Csamsung,s6sy791 s6sy761_spi
  alias of:N*T*Csamsung,s6sy791C* s6sy761_spi
  alias spi:s6sy791 s6sy761_spi
  ```
- **Module Dependencies (`modules.dep`)**:
  ```text
  kernel/drivers/input/touchscreen/s6sy761_core.ko.zst:
  kernel/drivers/input/touchscreen/s6sy761_i2c.ko.zst: kernel/drivers/input/touchscreen/s6sy761_core.ko.zst
  kernel/drivers/input/touchscreen/s6sy761_spi.ko.zst: kernel/drivers/input/touchscreen/s6sy761_core.ko.zst
  ```
- **Modprobe Blacklists**:
  `/etc/modprobe.d/` contains `aliases.conf`, `blacklist.conf`, `i386.conf`. Zero rules blacklist `s6sy761*`.
- **Risk Assessment**:
  In device tree [gs101-raven.dts](file:///home/gregor/github_repos/linux-google-gs101/arch/arm64/boot/dts/exynos/google/gs101-raven.dts#L124), the touchscreen node specifies:
  `compatible = "sec,sec_ts"; sec,firmware_name = "s6sy79x.bin";`
  During Stage 2 boot, userspace `udev`/`kmod` scanning devices might trigger probing of `s6sy761_spi` or `s6sy761_i2c` if device aliases match, creating driver contention with `sec_touch` on `spi0.0`.

---

## 3. Remediation & Hardening Strategy

To eliminate all risk of driver contention without rebuilding the entire rootfs:
1. **Host-Side Script**: Implement [purge-s6sy761.sh](file:///home/gregor/github_repos/linux-google-gs101/Documentation/gs101/tests/purge-s6sy761.sh) (`0755`) to execute over SSH during post-flash bring-up:
   - Writes `/etc/modprobe.d/blacklist-s6sy761.conf` with `blacklist` and `install /bin/true` directives.
   - Quarantines existing `s6sy761*.ko.zst` files into a disabled backup directory.
   - Executes `depmod -a` to rebuild `modules.dep` and `modules.alias` clean of `s6sy761` entries.
   - Verifies `sec_touch` remains functional and cleanly bound to `spi0.0`.
2. **Runbook Integration**: Add a dedicated "Post-Flash Touch Driver Hardening" step to [flash-day-runbook.md](file:///home/gregor/github_repos/linux-google-gs101/Documentation/gs101/evidence/issue11-gpu/flash-day-runbook.md) and [recovery-trigger-checklist.md](file:///home/gregor/github_repos/linux-google-gs101/Documentation/gs101/evidence/issue11-gpu/recovery-trigger-checklist.md).
