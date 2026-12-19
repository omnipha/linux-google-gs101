# Issue #27 Kernel Build, ABI Verification, and Inactive-Slot Staging (2026-12-17)

Status: **SUPERSEDED / FAILED**: the staged slot_a image never reached userspace (silent freeze, recovered by the operator on 2026-12-19; see `issue27-slot-a-freeze-rca-20261219.md`). Do not re-activate. Original status: staged on inactive `slot_a` (`bBootLunEn=1`, `devinfo` switched); reboot pending to verify live boot on `mb010`.

## 1. Reproducible Kernel Configuration & Build Inputs

- **Source commit**: `2bd40875c` (`main`, clean worktree)
- **Toolchain**: `Alpine clang version 21.1.8`, `LLD 21.1.8`, `ARCH=arm64 LLVM=1 LOCALVERSION="" -j4`
- **Build directory**: `/tmp/gs101-build`
- **Config alignment against running `/proc/config.gz` (`7.3.0-rc6-gs101 #39`)**:
  - Verified `# CONFIG_DETECT_HUNG_TASK is not set` (`CONFIG_DETECT_HUNG_TASK_BLOCKER` absent; `sem_last_holder` returns `0`, 24-byte `struct semaphore` preserved).
  - Verified `LOCALVERSION=""` so `UTS_RELEASE` is `7.3.0-rc6-gs101` (no `+` suffix).
  - `make olddefconfig` produced zero changes.
  - Struct-neutral additions vs `/proc/config.gz`:
    - `CONFIG_DRM_GS101=m`, `CONFIG_DRM_PANEL_SAMSUNG_S6E3HC3=m`, `CONFIG_PHY_GS101_MIPI_DSIM=m`, `CONFIG_DRM_GEM_DMA_HELPER=m`
    - `CONFIG_DRM_MIPI_DSI=y`, `CONFIG_DRM_BRIDGE_CONNECTOR=y`, `CONFIG_DRM_DISPLAY_DSC_HELPER=y`, `CONFIG_DRM_DISPLAY_HDMI_*=y`, `CONFIG_CEC_CORE=y`, `CONFIG_FB_DMAMEM_HELPERS=y`, `CONFIG_FB_DMAMEM_HELPERS_DEFERRED=y`
    - `CONFIG_CMA_SIZE_MBYTES=64`, `CONFIG_THERMAL_DEFAULT_GOV_POWER_ALLOCATOR=y`
    - `CONFIG_LOCKUP_DETECTOR=y`, `CONFIG_SOFTLOCKUP_DETECTOR=y`, `CONFIG_BOOTPARAM_SOFTLOCKUP_PANIC=1`, `CONFIG_PANIC_TIMEOUT=8`

## 2. Artifact Hashes

| Artifact | SHA256 |
|---|---|
| `Image.lz4` | `a675f411a1eeba2bb9b3323c15c72e4f11683968d584f8d56df4d2b4cc4f13d8` |
| `gs101-raven.dtb` | `01a8058216e6698abd6dec0b87f03a64838fe5f6ca1aada1bae6d4331febec0e` |
| `gs101-drm.ko` | `1d751f04204287c7756874aa3ae0f44009f7edf8f4bf0ec5767650e7745fc57e` |
| `panel-samsung-s6e3hc3.ko` | `6149aef8c4e6d18cd32f812a2c61474ccdeea26de997d77247687d70d6922931` |
| `phy-gs101-mipi-dsim.ko` | `82f8edf5475acd37891660f4dd0e3af5a40ab2192cd0d65b8ec9f4b154981b97` |
| `drm_dma_helper.ko` | `b411c46d6e5f0cdb0ed575faf820ba2ab6b7869f91926ad670ee960ead311f20` |
| `boot.img` | `6f133dcf51202333cf1f9013412a1d576d997c0358be284ae105923cee10a3e1` |
| `vendor_boot.img` | `17d77265daed8c7660d19cf3c3293e4bef4aa7c8e4a520a77f2b16ea82ac492f` |

## 3. Prebuilt Module ABI & KCFI Verification

Verified against `/tmp/gs101-build/Module.symvers` (`16640` exports) and `/tmp/gs101-build/vmlinux.unstripped` (`4013` `__kcfi_typeid_*` symbols); `Built vermagic: '7.3.0-rc6-gs101 SMP preempt mod_unload aarch64'`:

- `bcmdhd.ko`: `vm_ok=True`, `UND=300`, `missing=0`, `kcfi=45`, `bad_kcfi=0`
- `cfg80211.ko`: `vm_ok=True`, `UND=201`, `missing=0`, `kcfi=224`, `bad_kcfi=0` (and `rebuilt_kcfi_mismatch=0`)
- `bluetooth.ko`: `vm_ok=True`, `UND=239`, `missing=0`, `kcfi=24`, `bad_kcfi=0` (and `rebuilt_kcfi_mismatch=0`)
- `panfrost.ko`: `vm_ok=True`, `UND=228`, `missing=0`, `kcfi=25`, `bad_kcfi=0` (and `rebuilt_kcfi_mismatch=0`)
- `gpu-sched.ko`: `vm_ok=True`, `UND=88`, `missing=0`, `kcfi=10`, `bad_kcfi=0` (and `rebuilt_kcfi_mismatch=0`)
- `pci-exynos.ko`: `vm_ok=True`, `UND=48`, `missing=0`, `kcfi=0`, `bad_kcfi=0` (and `rebuilt_kcfi_mismatch=0`)
- All remaining `/lib/modules/7.3.0-rc6-gs101/extra/*.ko` (`btbcm`, `btqca`, `hci_uart`, `hidp`, `rfcomm`, `rfkill`, `s6sy761_core`, `s6sy761_spi`) and `/lib/modules/7.3.0-rc6-gs101/sec_touch.ko` also passed `vm_ok=True`, `missing=0`, `bad_kcfi=0`.

## 4. Image Packing, Partition Backups, Staging & Slot Switch

- **Partition backups** (outside git, `/home/user/backup-parts-20261217/`): verified SHA256 match against live `boot_a`, `boot_b`, `vendor_boot_a`, `vendor_boot_b`, and `devinfo` before staging.
- **Initramfs & module safety**:
  - `vendor_boot.img` retains `pmos.debug-shell` (`60s` auto-continue, `while ! iskey` and `Looping forever` absent, `e2fsck -f -y` fallback, `pmOS_init.log` persistence) and embeds dual-FDT `gs101-raven.dtb` plus `etc/modprobe.d/99-gs101-bt-defer.conf` and `etc/modprobe.d/99-gs101-drm-defer.conf`.
  - Rootfs `/etc/modprobe.d/99-gs101-drm-defer.conf` blacklists `gs101_drm`, `phy_gs101_mipi_dsim`, and `panel_samsung_s6e3hc3`; modules installed as `.ko.zst` with `depmod -a 7.3.0-rc6-gs101` after backing up `/lib/modules/7.3.0-rc6-gs101` outside git.
- **Inactive slot (`slot_a`) staging & readback**:
  - `boot_a`: `6f133dcf51202333cf1f9013412a1d576d997c0358be284ae105923cee10a3e1` (readback verified)
  - `vendor_boot_a`: `17d77265daed8c7660d19cf3c3293e4bef4aa7c8e4a520a77f2b16ea82ac492f` (readback verified)
- **UFS `bBootLunEn` & `devinfo` switch**:
  - Transient `gs101_bootlun.ko` (`ufshcd_query_attr` via kprobe) switched `bBootLunEn` `0x00000002 -> 0x00000001` (`ret=0`), verified via sysfs `boot_lun_enabled=0x00000001`, then unloaded and removed.
  - `devinfo` updated: `slot_a=030c0000` (`active=1, retry=3, successful=0, fastboot_ok=1`), `slot_b=030a0000` (`active=0, retry=3, successful=1, fastboot_ok=1`, known-good slot kept bootable).
- **Pre-reboot checks**: Battery `99%` (`> 30%`); prior `#39` boot (`2026-12-17 08:07`, `/var/log/pmOS_init.log`) auto-continued past 60s debug shell without key press.
