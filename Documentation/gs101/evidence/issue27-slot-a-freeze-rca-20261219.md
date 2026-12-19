# Issue #27: slot_a freeze after the 2026-12-17 staging, offline root-cause analysis (2026-12-19)

Status: offline analysis only. No partition was written, no slot was flipped and no
reboot was done in this session. The freeze cause is **not proven**. The primary
hypothesis from the recovery brief (boot-time auto-load of `gs101_drm`,
`panel_samsung_s6e3hc3`, `phy_gs101_mipi_dsim`) is **refuted** by the evidence
below. The corrective actions in section 5 reduce the boot-visible delta to the
known-good slot_b kernel; they are not a proof that the next slot_a boot works.

## 1. Facts

| Item | Value |
|---|---|
| Staged slot_a boot.img (2026-12-17) | `6f133dcf51202333cf1f9013412a1d576d997c0358be284ae105923cee10a3e1` (readback of `boot_a` today matches over the image length) |
| Staged slot_a vendor_boot.img | `17d77265daed8c7660d19cf3c3293e4bef4aa7c8e4a520a77f2b16ea82ac492f` (same, `vendor_boot_a` matches) |
| Staged Image.lz4 inside boot.img | `a675f411a1eeba2bb9b3323c15c72e4f11683968d584f8d56df4d2b4cc4f13d8` ("#3", Alpine clang 21.1.8, `user@mb010`, 2026-12-17 20:00) |
| Known-good slot_b Image.lz4 | `31c8cc0c7510735e910a2df4b60283b24e8434c382a33e48ac86e43186c45bc0` ("#39", Ubuntu clang 21.1.8, `gregor@vmware007`, 2026-12-16 22:43; this is the `cand32-thermal` kernel) |
| slot_b boot.img (`boot_b`, 64 MiB partition) | whole-partition sha256 `a8002dff35f42ad6c7701bfde2104c10a555740acf958880476b107b651a1fad`, unchanged since the 2026-12-17 08:37 backup |
| slot_b vendor_boot (`vendor_boot_b`) | whole-partition sha256 `4151d4ef56db67b7d58070a302f8af05d636e8277e8c20360400cbb4feacd2b2`, unchanged since 2026-12-17 08:37 |
| DTB inside both vendor_boot images | identical, sha256 `1a86623f55810d66dafd0a6aa884cc231ac239428a045e40d75f27e5243f9822` (dual-FDT region); single DTB `01a8058216e6698abd6dec0b87f03a64838fe5f6ca1aada1bae6d4331febec0e` |
| Header, cmdline of both vendor_boot images | identical (`pmos.debug-shell`, no `pmos_hold_boot`) |
| devinfo today (was `fa099fee...` on 2026-12-17) | `19d2f0c3e19ca08e5cd911fbbb3f5978e50618b1472283470ca0e5b13c1721a7` (slot_a retry=2 successful=0, slot_b active) |
| Fresh backups of boot_a, boot_b, vendor_boot_a, vendor_boot_b, devinfo (outside git) | `/home/user/backup-parts-20261219/`, `SHA256SUMS` inside |
| pstore | no record of the slot_a attempt |
| `/pmOS_init.log` | none for slot_a |

Reproducibility check: re-packing the slot_b kernel with `build-cand27b-boot.sh`
produces a boot.img with sha256 `e9a7e9c25c2e34d423353c0b0482cd5a3218a2f15eaa8ba818ec5d14e3b199ad`,
which equals the `cand32-thermal` boot.img recorded in
`issue33-thermal-analysis-20261216.md`, i.e. the packing flow is bit-exact.

## 2. Hypothesis 1 (auto-load of the three display modules): refuted

1. `CONFIG_DRM_GS101=m`, `CONFIG_DRM_PANEL_SAMSUNG_S6E3HC3=m`,
   `CONFIG_PHY_GS101_MIPI_DSIM=m`: none of them is built into the staged
   `Image`. The only `=y` additions are generic library code (section 3).
2. The staged initramfs (`vendor_ramdisk00`, 1159 entries) does ship a module tree
   (`/usr/lib/modules/7.3.0-rc6-gs101`, 768 `.ko.zst`, mdev `modprobe -b "$MODALIAS"`
   hook and a second-stage udev), but that tree is the same 768-module set as in the
   slot_b initramfs (identical `modules.dep`) and contains **none** of `gs101-drm`,
   `panel-samsung-s6e3hc3`, `phy-gs101-mipi-dsim` or `drm_dma_helper`: no file, no
   `modules.dep` entry, no `modules.alias` entry (checked with `find` and `grep` on
   both unpacked ramdisks). The GPU-side modules present (`gpu-sched`, `panfrost`,
   `udl`) are the same in both slots.
3. The three modules live only in the rootfs
   (`/lib/modules/7.3.0-rc6-gs101/kernel/...` `.ko.zst`), which is mounted after the
   initramfs `switch_root`. That rootfs is shared by both slots and carries the same
   blacklist since 2026-12-05.
4. Direct evidence: slot_b was booted on 2026-12-19 00:57-01:05 with that same
   rootfs, the same modules, the same `modules.alias` (the 2026-12-17 20:05 install),
   the same DTB and the same cmdline. `lsmod` shows none of the three loaded, and
   the system is stable.
5. The only initramfs difference between the two slots is the file
   `etc/modprobe.d/99-gs101-drm-defer.conf` (present only in the staged one):
   `diff -rq` of the two unpacked ramdisks.
6. A failure at rootfs udev coldplug (the only stage where the modules could be
   loaded) would also have left `/pmOS_init.log` (written before switch_root) and
   pstore pmsg content. Neither exists.

Conclusion: a boot-time auto-load of the three modules is not a possible cause of
a freeze **before** initramfs userspace. It stays prohibited and is hardened
(section 5), but it is not the explanation.

## 3. What actually differs between the two boots

DTB, cmdline, vendor_boot header, initramfs (one extra modprobe.d file), rootfs
and modules are identical or irrelevant. The delta is the **kernel image**.
Config delta between `/proc/config.gz` of the running slot_b kernel
(`gs101-cand32-thermal-running-7.3.0-rc6-gs101-39.config`) and the staged build
(`/home/user/cand27-images/config-cand27`):

| Change | Class | Boot visible? |
|---|---|---|
| `DRM_GS101=m`, `DRM_PANEL_SAMSUNG_S6E3HC3=m`, `PHY_GS101_MIPI_DSIM=m`, `DRM_GEM_DMA_HELPER=m` | modules | no (not loaded) |
| `DRM_MIPI_DSI=y`, `DRM_BRIDGE_CONNECTOR=y`, `DRM_DISPLAY_DSC/HDMI_*_HELPER=y`, `CEC_CORE=y`, `FB_DMAMEM_HELPERS*=y` | built-in libraries and a bus type | initcalls only, no hardware access; required for the modules to link |
| `CMA_SIZE_MBYTES` 16 -> 64 | memory layout | **yes**: global CMA moves from 16 MiB at `0xff000000` to 64 MiB at `0xf4800000-0xf87fffff` and swiotlb moves down (computed from the live memory map; the DT `linux,cma` node is rejected on this device: `OF: reserved mem: invalid alignment property in 'linux,cma' node`, `OVERLAP DETECTED!`) |
| `LOCKUP_DETECTOR=y`, `SOFTLOCKUP_DETECTOR=y`, `BOOTPARAM_SOFTLOCKUP_PANIC=1`, `PANIC_TIMEOUT` 0 -> 8 | behaviour | **yes**: the cmdline already has `softlockup_panic=1`, which was inert on the good kernel. With the detector in, any 20 s stall becomes a panic followed by a firmware reset path that is unproven on this device |
| `THERMAL_DEFAULT_GOV_POWER_ALLOCATOR=y` (instead of step_wise) | behaviour | live zones already report `power_allocator` on the good kernel (DT `sustainable-power`), so unlikely |
| toolchain: `Alpine clang 21.1.8` on mb010 instead of `Ubuntu clang 21.1.8 (6ubuntu1)` on vmware007 | codegen | **yes**: the staged kernel is the first one not built by the Ubuntu toolchain; Image is 67584 bytes smaller despite more built-in code |

None of these can be tied to a freeze with the available evidence (no console, no
pstore, no initramfs log). Ranking by plausibility of causing a silent freeze with
no pstore record and no automatic fallback (retry only went 3 -> 2, so a
panic-reboot loop did not happen):

1. toolchain/codegen difference of the first Alpine-built kernel (cannot be removed on-device),
2. lockup-detector/`softlockup_panic` panic path hanging in firmware instead of resetting,
3. CMA 64 MiB layout change,
4. built-in DRM helper libraries (lowest; no struct layout in `include/` depends on
   any of the new options, grep of `CONFIG_CEC_CORE`, `DRM_MIPI_DSI`, `DRM_BRIDGE_CONNECTOR`,
   `DRM_DISPLAY_*_HELPER`, `FB_DMAMEM_HELPERS*`, `DRM_GEM_DMA_HELPER` finds only function
   declaration/stub guards),
5. kernel/initramfs-module mismatch: the 768 initramfs modules and the rootfs modules were
   built by the Ubuntu toolchain with the running config, the staged kernel by Alpine clang with
   a different config. The offline gate (symbols, vermagic, KCFI) cannot see struct-layout drift;
   the config delta above contains no layout-changing option that was found, so this is low.

## 4. Other facts relevant for the next attempt

- Hardware watchdog: `s3c2410-wdt 10060000.watchdog: watchdog inactive, reset disabled`
  at 0.24 s on slot_b; systemd (`RuntimeWatchdogSec=30s`) first opens
  `/dev/watchdog0` at about 62 s (after the 60 s debug-shell wait). So there is **no
  watchdog coverage** before userspace on any current image. A WDT-triggered reset
  has never been proven on this device (reset-to-bootloader behaviour unknown).
  `CONFIG_WATCHDOG_HANDLE_BOOT_ENABLED=y`, `CONFIG_WATCHDOG_OPEN_TIMEOUT=0`.
- Known earlier stall class (12-05 / 12-06): boots stuck in the pmOS debug shell or
  right after `Continuing boot...` with no cause found
  (`boot-stall-and-poweroff-20261216.md`). The slot_a freeze may be the same class;
  the missing pre-switch_root log persistence is the reason it is invisible.
- `/proc/config.gz` is only available after `modprobe configs` on slot_b.

## 5. Changes in this repository

1. `Documentation/gs101/rootfs/etc/modprobe.d/99-gs101-drm-defer.conf`: `blacklist`
   plus `install <mod> /bin/false` for the three modules (also blocks explicit
   `modprobe` and dependency pulls). Installed to the live rootfs `/etc/modprobe.d`
   (old copy saved in `/home/user/backup-modules-20261217/`). `modprobe -n -v gs101_drm`
   now resolves to `install /bin/false`.
2. `Documentation/gs101/tests/quarantine-drm-modules.sh`: moves the three `.ko.zst` out of
   `/lib/modules/<ver>` into `/usr/local/lib/gs101-drm-staging/<ver>/`, so no alias or
   name exists for them; load only by explicit `insmod`. (A first attempt with a subdirectory
   under `/lib/modules/<ver>` failed: kmod `depmod` indexes the whole tree. Applied live on
   slot_b's rootfs, `--check` reports OK, `modules.dep` has 0 entries for the three modules.)
3. `Documentation/gs101/tests/build-cand27b-boot.sh`: reproducible image packer from a
   known-good vendor_boot dump (keeps `pmos.debug-shell`, 60 s auto-continue, refuses
   `pmos_hold_boot`, injects the modprobe.d file, optional `EXTRA_CMDLINE`).
4. `Documentation/gs101/tests/verify-module-abi.py`: offline vermagic/undefined-symbol/KCFI
   gate for the prebuilt extra modules against a build tree.
5. `Documentation/gs101/kernel-config/`: the exact config of the booting slot_b kernel
   and the 3-line fragment for cand27b. `arch/arm64/configs/defconfig` is **not** the
   config of any booted kernel (it carries CMA 64 MiB and `THERMAL_DEFAULT_GOV_POWER_ALLOCATOR`
   from the untested WIP commit `3c90eaf5b`).

## 6. cand27b build (reduced delta)

Build inputs: source commit `e31b1b72e` plus this change set (docs/scripts only, no source
change in `drivers/`, `arch/`), build dir `/home/user/gs101-build-cand27b`, toolchain
`Alpine clang version 21.1.8` / LLD 21.1.8 from `/usr/lib/llvm21/bin`,
`make O=... ARCH=arm64 LLVM=1 LOCALVERSION="" -j4 Image.lz4 dtbs` under a thermal guard
(pause at 78 C, never triggered, peak 67 C). Config = `gs101-cand32-thermal-running-...-39.config`
+ `gs101-cand27b-drm-modules.fragment` + `make olddefconfig`. The resulting `.config` differs
from the running slot_b config only by: compiler text, `CC_CAN_LINK`, `OPENSSL_SUPPORTS_ML_DSA`
(host openssl), the three `=m` DRM symbols and the layout-neutral DRM/CEC helper options
(section 3). `CMA_SIZE_MBYTES=16`, no lockup detector, `PANIC_TIMEOUT=0` as on slot_b.
`UTS_RELEASE` `7.3.0-rc6-gs101`; the DRM modules were rebuilt (4 objects) and are
byte-identical to the 2026-12-17 ones.

| Artifact | SHA-256 |
|---|---|
| `Image.lz4` | `f478a48e7edb439bf44bfdc7e4393c19b2c8c50911cf8c152a0e5366ceff9149` |
| `gs101-raven.dtb` | `01a8058216e6698abd6dec0b87f03a64838fe5f6ca1aada1bae6d4331febec0e` (same as slot_b) |
| `gs101-drm.ko` | `1d751f04204287c7756874aa3ae0f44009f7edf8f4bf0ec5767650e7745fc57e` |
| `panel-samsung-s6e3hc3.ko` | `6149aef8c4e6d18cd32f812a2c61474ccdeea26de997d77247687d70d6922931` |
| `phy-gs101-mipi-dsim.ko` | `82f8edf5475acd37891660f4dd0e3af5a40ab2192cd0d65b8ec9f4b154981b97` |
| `drm_dma_helper.ko` | `b411c46d6e5f0cdb0ed575faf820ba2ab6b7869f91926ad670ee960ead311f20` |
| `config-cand27b` | `02cd84e6b4561466f3a9bbd581e2c56f91debdf882aed9594c7a34cfacc905e8` |
| `boot.img` (cand27b) | `319f46b3bf4c95bb99a38ad9de857b3e97f45941b6c2372113278b8c427a106c` |
| `vendor_boot.img` (cand27b, cmdline identical to slot_b) | `94756e5663b479de396f84fa3c9f3e4e1c089c5b9b98e0ccf2b4beff84ad4a69` |
| `vendor_boot.img` (cand27b-wdt: + `s3c2410_wdt.tmr_atboot=1 watchdog.open_timeout=300`) | `21f05c52e082acf3d43f00bbfe5e4bd150fae4a2e793537965d510598e153e05` |

Files: `/home/user/cand27b-images/` (and `-wdt/`), outside git, `SHA256SUMS-all` inside.
The previous staged artifacts in `/home/user/cand27-images/` are kept untouched.

ABI gate (`verify-module-abi.py --build /home/user/gs101-build-cand27b`, vermagic
`7.3.0-rc6-gs101 SMP preempt mod_unload aarch64`, `vmlinux.unstripped` 4011 KCFI ids,
`Module.symvers` 13126 exports): PASS with `missing=0 bad_kcfi=0` for `bcmdhd`, `cfg80211`,
`bluetooth` (needs `ecdh_generic` for `crypto_ecdh_*`, which is a module),
`gpu-sched`, `panfrost`, `pci-exynos`, `btbcm`, `btqca`, `hci_uart`, `hidp`, `rfcomm`,
`rfkill`, `s6sy761_core`, `s6sy761_spi`, `sec_touch`. Not a boot test.

## 7. Why slot_a was not re-enabled in this session

Binding rule 1 requires the freeze cause to be understood. It is not: the offered
cause is refuted, the remaining candidates (section 3) cannot be separated offline,
and there is still zero log evidence from the failed boot. So no `bBootLunEn` change,
no `devinfo` change, no partition write and no reboot was done. State at the end:
`gs101-bootctrl`: active `_b`; slot_a retry=2 successful=0 unbootable=0; slot_b retry=3
successful=1. `boot_b`/`vendor_boot_b` sha256 unchanged from the
2026-12-17 backups (`a8002dff...`, `4151d4ef...`); `devinfo` is `19d2f0c3...` (it was
`fa099fee...` before the 2026-12-19 operator recovery). Slot_a still holds the 2026-12-17 staged images.

Rollback route (not exercised): operator `fastboot set_active b` (proven on 2026-12-19, no
partition written); `gs101-bootctrl` + transient `bBootLunEn` module from
`issue31-bt-race-20261205/`; backups in `/home/user/backup-parts-20261219/`
(boot_a/b, vendor_boot_a/b, devinfo, `SHA256SUMS`). Automatic fallback only works if the
bootloader counts retries down, which needs a reset; a silent freeze never resets.

Watchdog state: nothing arms the hardware watchdog before userspace. Systemd opens it at
about 62 s with a 30 s timeout. A WDT reset has never been proven on this device. The
`-wdt` vendor_boot arms `s3c2410-wdt` at probe and lets the watchdog core stop petting it
300 s after boot if userspace never takes over, which would turn a hang into a reset and
a retry countdown. Unproven; it is an added variable.

## 8. Recommendation for the next supervised attempt

1. Operator present with fastboot access, battery above 30 %.
2. First prove the watchdog on slot_b (explicitly authorised): e.g. stop systemd's
   petting (`systemctl` runtime watchdog off then hold `/dev/watchdog0` open without
   writing) and record whether the SoC resets and into which state ABL comes up.
   Without this, do not rely on a watchdog.
3. Write cand27b (`boot.img` `319f46b3...`, `vendor_boot.img` `94756e56...` or the `-wdt`
   variant if step 2 passed) to boot_a/vendor_boot_a, verify bit-for-bit readback, flip
   with the documented route, reboot once.
4. If it boots: read `/pmOS_init.log`, pstore, mark successful, then bisect the remaining
   deltas one at a time via cmdline/vendor_boot only (for example `cma=64M` is a
   cmdline-only change, no rebuild).
5. If it freezes again: the remaining differences are exactly the toolchain and the
   layout-neutral DRM helper built-ins. Next bisect step: rebuild with
   `DRM_GS101` unset (config identical to slot_b) on the same Alpine toolchain; a freeze
   there proves the on-device toolchain is the cause.
