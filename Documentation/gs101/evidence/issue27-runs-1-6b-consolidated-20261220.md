# Issue #27 Consolidated Evidence: Runs 1 through 6b (2026-12-19, consolidated 2026-12-20)

This document consolidates all recorded evidence for issue `#27` (native GS101 DPU9840 / MIPI-DSI
and `s6e3hc3` OLED panel with `/sys/class/backlight/panel-s6e3hc3`) across the 2026-12-19 live
matrix runs **1 through 6b**, plus the preceding bring-up context and the 2026-12-20 read-only
baseline check. It was compiled strictly offline from committed logs, source analysis, and
read-only inspection of `mb010` running `simpledrm` on kernel `#39`. No display module was loaded,
no partition was written, no reboot occurred, and no rollback timer was armed during consolidation.

A successful compile, module load, or `tx done` log is **not** proof of working display scanout,
backlight control, or reset recovery.

---

## 1. Key Conclusions

1. **Only run 4 (`link_probe=1`, keep bootloader panel state, no reset) produced live TE *and*
   completed DECON frames** (`610` `decon-fs` / `decon-fd` / `dpp0` / `dsi` IRQs during the
   phoc restart burst, plus `2` more frames after LP `0x11` -> `612` total).
   - Run 6a (`no_reset=1`, full LP init on the unreset bootloader panel) also kept TE alive
     (`360 edges / 3 s`), proving our init content does not kill TE, **but** frame 1 stalled
     mid-transfer (`decon-fs=1`, `decon-fd=0`, `dpp0` DMA IRQ=`1`, `IDMA deadlock irq occur`).
2. **Our reset + init kills TE.** Whenever `s6e3hc3_reset()` ran before init (runs 1, 1b, 2, 3,
   5, and 6b), `gpp0-3` went from `359-360 edges / 3 s` (60 Hz) before module load to `0 edges`
   after modeset, `CMD_LOCK` rose after `0x35`, later DCS writes (`0x51`, `0xf0`) hit
   `ph timeout` / `-110`, and DECON/DPP recorded `0` IRQs. In run 6a stage 2, toggling
   `reset_probe=1` on a live-TE panel immediately dropped TE from `359` to `0` edges.
3. **D-PHY and PLL registers match the bootloader.** `dsim_regsnap=1` in runs 5 and 6a shows
   every `bias+000..010`, PLL `dphy+000..040`, clock-lane `dphy+200..240`, and data-lane
   `dphy+300..6d0` timing/calibration register is bit-for-bit identical between
   `regsnap[pre_init]` (bootloader) and `regsnap[post_init]` (our driver). Only read-only/status
   words (`dphy+2e0/2e8/2ec`) and **DSIM link SFRs** differ (section 4).
4. **The failure is in our reset/init/handoff path, not in the boot partition.** Both `slot_a`
   and `slot_b` carry working kernel `#39` (`cand32-thermal`) with `successful=1`; the initramfs
   debug shell auto-continues and userspace boots cleanly every time. Earlier claims that the
   boot partition was broken were incorrect.
5. **The frame-path bug `idma_reg_print_irqs_msg(#0) IDMA deadlock irq occur` is still open.**
   Observed once in run 6a (`947.286917 s`, `5.385 s` after `flush: start` at `941.901331 s`),
   with `CMD_TRANSF_CNT=0x42` (66), `FRM_PROCESSING=1`, and `DSIM_CMD_STATUS=0x4` while TE on
   `gpp0-3` remained live at 60 Hz. It is distinct from missing TE.

---

## 2. Preceding Context (before Run 1)

| Date / Event | Git commit | OUTDIR / Evidence | Outcome |
|---|---|---|---|
| 2026-12-05 slot_b probe (`#37`) | `ee320ac42` (evidence) | [issue27-drm-probe-20261205.log](issue27-drm-probe-20261205.log) | `phy`/`panel` rc=0; `gs101-drm` panicked in `drm_encoder_init+0x30` (`funcs == NULL`). Fixed in later tree (`3c90eaf5b`). |
| 2026-12-16 WIP DPU fixes (untested at commit) | `3c90eaf5b` | — | Added `gs101_decon_quiesce_bootloader`, `no_eot_packet` (`EOTP_EN = !no_eot_packet`), disabled DSIM shadow enable/read (`DSIM_SFR_CTRL=0`), added bootloader PLL stop before D-PHY reset, `drm_encoder_funcs`. |
| 2026-12-17 slot_a staging & freeze | `e31b1b72e` | [issue27-kernel-staging-20261217.md](issue27-kernel-staging-20261217.md), [issue27-slot-a-freeze-rca-20261219.md](issue27-slot-a-freeze-rca-20261219.md) | First Alpine-built kernel froze silently before userspace (cause unproven; auto-load refuted). Recovered via `fastboot set_active b`. |
| 2026-12-19 gate 2 watchdog proof | `ba3339353` | [issue27-watchdog-proof-20261219.md](issue27-watchdog-proof-20261219.md) | Un-petted `s3c2410-wdt` (driver max `87 s`) resets SoC cleanly; pstore lost on WDT reset. |
| 2026-12-19 gate 3 slot_b load (`#39`, 16 MiB CMA) | `79408cd3e` (harness), `7375510c1` (result) | `/home/user/wdt-proof/live-20261219`, [issue27-live-module-test-20261219.md](issue27-live-module-test-20261219.md) | All 4 modules load/bind rc=0; `fbdev` blocked by 16 MiB CMA (`-ENOMEM`). |
| 2026-12-19 gate 4 slot_a boot (`#39`, `cma=96M`, `wdt90`) | `f82cbb942`..`d317a0ac2` | [issue27-gate4-slot-a-cma-20261219.md](issue27-gate4-slot-a-cma-20261219.md) | `slot_a` booted first attempt (`retry 2 -> 1`, `successful=1`), `CmaTotal=98304 kB`, `boot_lun_enabled=0x1`. |
| 2026-12-19 06:48-06:54 first real modeset (**Run 0**) | `d317a0ac2` (pre), `631c04933` (result) | `/home/user/wdt-proof/live-slota-20261219/run1`, [issue27-slot-a-modeset-20261219.log](issue27-slot-a-modeset-20261219.log) | No freeze on `#39`; fbdev `1440x3120` RG16 OK; `0x0a/0x9d/0x11/0x35` sent, then `f0 5a 5a` `ph timeout` (`ls1=0x6000000`, `fifo=0x15107`, `-110`), 1 `vblank wait timed out`, 0 DECON/DPP IRQs. |
| 2026-12-19 07:06-07:07 `rmmod gs101_drm` freeze | `631c04933` | `/home/user/wdt-proof/live-slota-20261219`, [issue27-te-defer-20261219.md](issue27-te-defer-20261219.md#L9-L29) | `rmmod` triggered `drm_mode_rmfb_work_fn` into stuck CRTC (`flip_done timed out` x2, `vblank wait timed out`); pet thread stopped, 87 s HW watchdog reset SoC at 07:07:24 -> clean boot 07:09:06. **Rule:** never `rmmod gs101_drm` with a stuck commit. |

---

## 3. Master Matrix: Runs 1 through 6b (2026-12-19, `slot_a`, kernel `#39`, `cma=96M`)

Note on run numbering: `issue27-te-defer-20261219.md` holds the `te_defer` run (labelled Run 1 here),
while `issue27-tear-late-20261219.md` section 1 refers to the subsequent `tear_on_late` run as its
"Run 1" (labelled **1b** here to keep both references unambiguous). All runs armed
`wdt-harness.py` (`SETTIMEOUT(120)` rejected with `EINVAL`, accepted max `GETTIMEOUT=87 s`, pet
`10 s`, fsynced snapshot `5 s`). Every run used `phy-gs101-mipi-dsim.ko` (`82f8edf5...`) and
`drm_dma_helper.ko` (`b411c46d...`).

| Run (time CET) | Git commit (code / result) | OUTDIR (under `/home/user/wdt-proof/`) | Modules & key args | TE before -> after (`gpp0-3`, 3 s) | Init / DCS / `ls1` | Timeouts (`ph`/`pl`/`rx`/`vb`/`fd`) & `-110` | IRQs (`fs`/`fd`/`dpp0`/`dsi`) | Backlight `0x51` | Verdict & raw log |
|---|---|---|---|---|---|---|---|---|---|
| **1: `te_defer`** (07:26-07:30) | `631c04933`+WIP (`11b86ece0`) / `c2b1329ac` | `live-slota-tedefer-20261219` | `gs101-drm` `53e20d02...` (`te_defer=1 dsim_dbg=1`); panel `6149aef8...` (HS, early `0x35`) | not probed (`MIPI_STATUS.TE=0` off and on) | `0x0a/0x9d/0x11/0x35` done; `ls1=0x6000000` +224 us after `0x35`; `f0 5a 5a` stuck | `1`/`0`/`0`/`1`/`0`; `failed: -110`=`1` | `0`/`0`/`0`/`6` | sysfs rc=0 (no DCS; `prepared=false`) | **`te_defer` rejected.** Lock tied to `0x35`, not TE pulse. [issue27-te-defer-20261219.log](issue27-te-defer-20261219.log) |
| **1b: `tear_on_late`** (07:54-07:58) | `edd09636f` / `7e04c2b90` | `live-slota-tearlate-20261219` | cand27c: `gs101-drm` `6c21decf...` (`dsim_dbg=1`); panel `08cb0974...` (`tear_on_late=1`, HS) | not probed before -> **`0`** (`CON=0xf`, `0/1000` DAT=1; `gpp24-1` hi) | Full init + `0x29` done (`ls1=0x0`); `ls1=0x6000000` +25 us after late `0x35`; `0x51` stuck | `6`/`0`/`0`/`1`/`0`; `bl_fail -110`=`1` (2 modeset + 4 bl-test `ph timeout`) | `0`/`0`/`0`/`36` | sysfs rc=1 (`ETIMEDOUT`), all `0x51` stuck | **Full init completes before `0x35`.** Panel drives no TE at `gpp0-3`. [issue27-tear-late-20261219.log](issue27-tear-late-20261219.log) |
| **2: `rd_diag`** (08:20-08:25) | `76b097fa1`, `99667e505` / `5675c98bc` | `live-slota-rddiag-20261219` | cand27d: `gs101-drm` `c77ce9d7...` (`dsim_dbg=1`); panel `fe4897fe...` (`tear_on_late=1 rd_diag=1`) | **`360`** (`CON=0x2`, 60 Hz) -> **`0`** (`CON=0xf`) | BTA reads (`0x0a`/`0x0e`) timed out (`int=0x0`, `dphy` `0x40f->0x10e`); `f0 5a 5a` `pl timeout` | `0`/`1`/`8`/`1`/`0`; `failed: -110`=`1` | `0`/`0`/`0`/`10` | sysfs rc=0 (no DCS; `prepared=false`) | **TE pin confirmed (`gpp0-3`, func `0x2` at boot).** BTA breaks link; read-back inconclusive. [issue27-rddiag-20261219.log](issue27-rddiag-20261219.log) |
| **3: `te_func=2`** (08:57-09:02) | `adee43da8` / `3c044151b` | `live-slota-tefunc2-20261219` | cand27e: `gs101-drm` `ad773a0e...` (`dsim_dbg=1 te_func=2`); panel `fe4897fe...` (`tear_on_late=1`, HS) | **`360`** (`CON=0x2`) -> **`0`** (`CON=0x2`, `0/1000` DAT=1) | Full init + `0x29` done (no BTA); `ls1=0x6000000` after late `0x35`; `0x51` stuck | `6`/`0`/`0`/`1`/`0`; `bl_fail -110`=`1` | `0`/`0`/`0`/`42` | sysfs rc=1 (`ETIMEDOUT`), all `0x51` stuck | **Mux-only hypothesis refuted.** Func `0x2` still sees 0 TE after reset+HS init. [issue27-tefunc2-20261219.log](issue27-tefunc2-20261219.log) |
| **4: `link_probe`** (09:41-09:46) | `6a26663fb` / `076b5d6d2` | `live-slota-linkprobe-20261219` | cand27f: `gs101-drm` `ad773a0e...` (`dsim_dbg=1 te_func=2`); panel `911ee5f4...` (`link_probe=1`, no reset/init) | **`359`** (`CON=0x2`) -> **`0`** after burst; **`4` edges / 2 s** on LP `0x11` | **No init sent.** Burst 1092.6-1097.6 s (`fcnt 308->610`, power-key phosh restart). `dcs_probe`: HS `0x10`/`0x11` -> 0; **LP `0x11` -> 4 edges (2 frames)**; `0x35` HS/LP -> `ls1=0x0` (no lock) | `0`/`0`/`0`/`2`/`3` (last 3 `fd` at 1406-1427 post-run phosh blank); `-110`=`0` | **`610`/`610`/`610`/`610`** (end: **`612`/`612`/`612`/`620`**) | sysfs rc=0 (suppressed by `link_probe=1`) | **ONLY run with live TE + completed DECON frames.** LP `0x11` woke panel briefly; HS `0x10/0x11` did not. Confounder: power key 09:43:29/34 restarted phosh. [issue27-linkprobe-20261219.log](issue27-linkprobe-20261219.log) |
| **5: `init_lpm`** (10:27-10:32) | `076b5d6d2` / `bddcc4381` | `live-slota-initlpm-20261219` | cand27g: `gs101-drm` `38edc4ef...` (`dsim_dbg=1 te_func=2 dsim_regsnap=1`); panel `1bdb9525...` (`init_lpm=1 tear_on_late=1`, reset 5/5/10 ms) | **`359`** (`CON=0x2`) -> **`0`** (`CON=0x2`, `0/1000` DAT=1) | All LP init + `0x29` `tx done` (`ls1=0x0`); `ls1=0x6000000` after late `0x35`; `0x51` stuck | `6`/`0`/`0`/`2`/`3`; `bl_fail -110`=`1` | `0`/`0`/`0`/`49` | sysfs rc=1 (`ETIMEDOUT`), all `0x51` stuck | **Reset + LP init kills TE.** `regsnap`: D-PHY/PLL match bootloader; 4 DSIM SFRs differ (sec 4). Confounder: power key 10:28:38 (pre-load). [issue27-initlpm-20261219.log](issue27-initlpm-20261219.log) |
| **6a: `noreset`** (10:52-10:57) | `7b1855727` / `bddcc4381` | `live-slota-run6-noreset-20261219` | cand27h: `gs101-drm` `38edc4ef...` (`dsim_dbg=1 te_func=2 dsim_regsnap=1`); panel `04a8d096...` (`init_lpm=1 tear_on_late=1 no_reset=1`) | **`359`** (`CON=0x2`) -> **`360`** (`CON=0x2`, 60 Hz); stage 2 `reset_probe=1` -> **`0`** | `ls1=0x4000000` (no lock) for full LP init + `0x29` + late `0x35` + `0x51` (all `tx done`). **At 947.287 s: `IDMA deadlock irq occur`.** Stage 2 LP `0x111`/`0x135` blocked (`ls1=0x6000042`, `mipi=0x20000000`, `cmdst=0x4`) | stage 1: `0`/`0`/`0`/`0`/`0`; stage 2 + bl-test: `ph=6`, `idma_dl=1` | `1`/`0`/`1` dma, `0` dpp/`54` (end: `58`) | stage 1 `0x51` tx done; post-`reset_probe` bl-test rc=1 (`ph timeout`) | **Init content does NOT kill TE; panel reset DOES.** Separate open blocker: `IDMA deadlock` mid-frame 1 while TE stayed alive. [issue27-run6-noreset-20261219.log](issue27-run6-noreset-20261219.log) |
| **6b: `delay120`** (11:13-11:18) | `bddcc4381` / `bae625fa5` | `live-slota-run6-delay120-20261219` | cand27i: `gs101-drm` `38edc4ef...` (`dsim_dbg=1 te_func=2 dsim_regsnap=1`); panel `eb64c6c7...` (`handoff=0 init_lpm=1 tear_on_late=1 post_reset_ms=120`) | **`359`** (op) / **`360`** (probe) -> **`0`** (`CON=0x2`, `0/1000` DAT=1) | `prepare` `525.718 s` -> PPS `525.850 s` (`131 ms`); all LP init + `0x29` `tx done` (`ls1=0x0`); `ls1=0x6000000` after late `0x35` | `6`/`0`/`0`/`1`/`0`; `bl_fail -110`=`1` | `0`/`0`/`0`/`28` | sysfs rc=1 (`ETIMEDOUT`), all `0x51` stuck | **120 ms post-reset wait refuted.** Identical failure signature to run 5; IDMA deadlock not reached (no frame started). [issue27-run6-delay120-20261219.log](issue27-run6-delay120-20261219.log) |

**Log-summary discrepancy noted (not an anomaly in hardware):** In runs 5 and 6a,
`dmesg-delta-gs101-drm.txt` inside `OUTDIR` was 0 bytes, so the summary block in `run.log` printed
`0` for `ph_timeout`/`vblank_timeouts`/`flip_done_timeouts`. The table above uses exact counts
from timestamped kernel records (`kmsg-stream.log` excerpts inside each committed `.log` file).

**Note on `run 6b` + `cand27j` staging:** Commit `bae625fa5` also added `pwr_cycle_ms`,
`reset_low_ms`, and `pre_sleep_out_ms` (all default `0`/`5`/`0`, preserving cand27i defaults
`handoff=1 init_lpm=1 tear_on_late=1 post_reset_ms=10`) and staged `cand27j-matrix`. None of 6c
(`pwrcycle`), 6d (`longpulse`), or 6e (`presleep`) has been executed.

### Reboot / Process History Distinction (2026-12-19 to 2026-12-20)

Per the binding owner review (2026-12-19 11:35 CET, issue comment `7865479758`) and the direct
device follow-up (2026-12-20 11:27-11:32 CET, issue comment `7885066505`):

- **Deliberate rollback timer reboots on 2026-12-19 (3 boots, no crash/panic in pstore):**
  - `10:15:29` `gs101-rollback-reboot-run5.service` (boot `-5`, after run 4); boot `-4` (run 5)
    subsequently ended at `10:35:28` without an orderly shutdown line in the journal (recorded in
    [issue27-tear-late-20261219.md](issue27-tear-late-20261219.md) section 11 as the previous agent
    session's rollback reboot).
  - `11:05:17` `gs101-run6a-rollback.service` (boot `-3`, after run 6a).
  - `11:27:04` `gs101-rollback-reboot-run6b.service` (boot `-2`, after run 6b; logged
    `flip_done timed out` / `commit wait timed out` at `11:27:14` during shutdown before reboot).
- **Distinct abrupt event on 2026-12-19 23:33:20 CET (boot `-1`, `aa43644d...`):** After ~12 h 4 m
  uptime, an on-device worker was active on `gs101-issue27-continue-20261219-helium.md` performing
  read-only checks (`dmesg`, pinctrl, regulators, DRM name, `gpiomon --help`). No module load,
  rollback unit, or reboot request is recorded. Logging ended abruptly 3 s later; the cause
  (hang, watchdog reset, or power event) is **unestablished** and distinct from the three timer
  reboots above. Current boot `0` (`017c19f7...`) started `2026-12-20 11:27:05 CET` on kernel
  `#39`, `slot_a` `successful=1`, with `/sys/fs/pstore` empty.

---

## 4. `dsim_regsnap` Diff: Bootloader vs Our Driver (Runs 5 & 6a)

Comparing `regsnap[pre_init]` (bootloader state after clocks enabled, before `phy_power_on` /
`dsim_reg_init`) vs `regsnap[post_init]` (after `dsim_reg_start`) in both
[issue27-initlpm-20261219.log](issue27-initlpm-20261219.log) and
[issue27-run6-noreset-20261219.log](issue27-run6-noreset-20261219.log):

- **Identical (100% match across every dumped word):**
  - `bias+000..010` (`00000010 00000110 00003223 00000000 00000000`)
  - `dphy+000..040` (PLL PMSK `p=0x2 m=0xdb s=0x2 k=0x1355`, lock/stable counts, PLL status)
  - `dphy+200..240` (clock lane GNR/ANA/timing)
  - `dphy+300..360`, `3e0..3f0`, `400..460`, `4c0..4f0`, `500..560`, `5c0..5f0`, `600..640`, `6c0..6d0` (MD0–MD3 timings and analog controls)
  - `dsi+000..00c`, `014..018`, `020..030`, `038..048`, `058..060`, `068..080`, `090..120` (resolution, DSC slices, porch/timing, `DSIM_OPTION_SUITE=0`, `CLK_CTRL=0x6131f05`)
- **Differences (link SFRs and dynamic/status registers only):**

| Offset / register | Bootloader (`pre_init`) | Ours (`post_init`) | Meaning / relevance |
|---|---|---|---|
| `dphy+2e0 / 2e8 / 2ec` | `0x101 / 0x406 / 0x3` | `0x1008 / 0x405 / 0x1b` | MC monitor/status registers (outside `MC_TIME_CON`/`DESKEW_CON`) |
| `dsi+010` `DSIM_LINK_STATUS2` | `0x00000000` | `0x00000220` | Dynamic link status |
| `dsi+01c` `DSIM_DPHY_STATUS` | `0x0000010f` | `0x0000040f` | Bit 10 (`TX_READY_HSCLK`) clears after first transfer (confirmed normal in run 3) |
| `dsi+034` `DSIM_UNDERRUN_CTRL` | **`0x00001f09`** (7945) | **`0x00000000`** | `gs101_dsim_configure_default()` leaves `cfg->cmd_underrun_cnt[0] = 0` |
| `dsi+04c` `DSIM_CONFIG` | **`0x04887cff`** | **`0x04887c7f`** | Bit 7 (`DSIM_CONFIG_EOTP_EN`): bootloader **enables** EoTp (`1`); `panel-samsung-s6e3hc3.c` sets `MIPI_DSI_MODE_NO_EOT_PACKET` (`0`) |
| `dsi+050` `DSIM_INTSRC` | `0x61400000` (5) / `0x61000000` (6a) | `0x00000000` | Pending IRQ flags (cleared by `dsim_reg_start`; run 5 also had bit 22 `ABNORMAL_CMD_ST`) |
| `dsi+054` `DSIM_INTMSK` | `0xffffe447` | `0x8e736447` | Interrupt mask (ours unmasks FIFO/RST/FRAME_DONE/INVALID_SFR/UNDERRUN/RX_DATA_DONE/ERR_RX_ECC) |
| `dsi+064` `DSIM_SFR_CTRL` | **`0x00000003`** | **`0x00000000`** | Bootloader enables `SHADOW_REG_READ_EN \| SHADOW_EN`; commit `3c90eaf5b` disabled both |
| `dsi+084` `DSIM_CMD_TE_CTRL0` | **`0x00000056`** (86) | **`0x0000001c`** (28) | `TIME_STABLE_VFP` differs |
| `dsi+088` `DSIM_CMD_TE_CTRL1` | **`0x33eb3b26`** | **`0x34073c3e`** | `TE_PROTECT_ON` 13291 vs 13319 (~0.2%), `TE_TOUT` 15142 vs 15422 |
| `dsi+08c` `DSIM_CMD_STATUS` | `0x10` (5) / `0x0` (6a) | `0x00000000` | Abnormal cause status snapshot |

These non-PHY DSIM differences were not documented in the earlier summary ("identical"). They do
not by themselves explain why `reset` kills TE (run 6a kept TE alive and run 4 completed 610
frames with our same `DSIM` config), so **no speculative patch was made**, but they remain prime
candidates if the `cand27j` reset matrix (`6c/6d/6e`) stays at 0 TE, and for HS DCS / frame
stability.

---

## 5. Offline Source Audit Findings (No Speculative Patch Applied)

Code reviewed at `bae625fa5`: `panel-samsung-s6e3hc3.c`, `gs101_drm_dsim.c`, `gs101_drm_decon.c`,
`gs101_drm_dpp.c`, `gs101_drm_drv.c`, `phy-gs101-mipi-dsim.c`, `cal/{dsim,decon,dpp}_reg.c`,
`cal/regs-{dsim,dpp}.h`, `gs101-raven.dts`, `gs101-pixel-common.dtsi`, `gs101-pinctrl.dtsi`.

1. **No proven offline fix for the reset/init/handoff path exists yet.**
   - Reset GPIO polarity in `gs101-raven.dts:170` (`<&gpp24 1 GPIO_ACTIVE_HIGH>`) matches
     `s6e3hc3_reset()` (`1 -> 0 -> 1`) and `probe()` (`GPIOD_OUT_HIGH`, which keeps the
     bootloader panel alive in runs 4 and 6a).
   - `s6e3hc3_wqhd_pps` (88 bytes, zero-padded to 128) matches `decon_reg.c`'s DSC math
     (`init_dec=616`, `scl_inc=1478`, `scl_dec=10`, `nfl_bpg=482`, `slice_bpg=376`,
     `final_off=0x10f0`).
   - `post_reset_ms=120` was already refuted in run 6b. The `cand27j` knobs (`pwr_cycle_ms`,
     `reset_low_ms`, `pre_sleep_out_ms`) and the `handoff=1` default path have not been tested
     live yet; patching `s6e3hc3_prepare()` or `DSIM` registers without running the isolating test
     first would be speculative.
   - Error path check: `s6e3hc3_pwr_cycle()` disables `vddd`/`vci` before returning on error, so
     the direct `return ret` in `s6e3hc3_prepare()` does not leak regulator enable counts.
2. **DT pin-function mismatch (`disp_te_pri_on`):**
   `arch/arm64/boot/dts/exynos/google/gs101-pinctrl.dtsi:530-533` defines `gpp0-3` with
   `GS101_PIN_FUNC_EINT` (`0xf`), whereas the bootloader uses `0x2` (`GS101_PIN_FUNC_2`). Fix is
   deferred because `te_func=2` already overrides it at module load, and a DT update requires a
   `vendor_boot` reflash (out of scope here).
3. **IDMA deadlock timer 32-bit overflow (`gs101_drm_dpp.c:55`, `cal/dpp_reg.c:958`):**
   `p->rcv_num = 0x7fffffff;` multiplied by `51` overflows `u32` (`0xffffffcd`), leaving
   `IDMA_DEADLOCK_NUM = 0x7fffffcd` (~`5.37 s` at 400 MHz — matching the observed `5.385 s`
   between `flush: start` and `IDMA deadlock irq occur` in run 6a). This is **not** the cause of
   the deadlock itself (frame 1 genuinely stalled at `CMD_TRANSF_CNT=0x42`, `FRM_PROCESSING=1`,
   `cmdst=0x4` while TE stayed alive).
4. **Sticky `DSIM_ESCMODE_CMD_LPDT` after LP transfers (`gs101_drm_dsim.c:473-474`):**
   `gs101_dsim_host_transfer()` sets `CMD_LPDT` for LP packets and never clears it afterwards
   (`esc=0x1400080` at subsequent dumps in runs 5, 6a, 6b). Worth checking when isolating the
   run 6a frame-1 `IDMA deadlock` (note run 4 never sent LP commands before its 610-frame burst).
5. **Irreversible aperture eviction and shutdown path (`gs101_drm_drv.c:91,171-177`):**
   `gs101_drm_bind()` calls `aperture_remove_all_conflicting_devices()`, permanently removing
   `simpledrm` for the remainder of the boot. `gs101_drm_platform_shutdown()` calls
   `drm_atomic_helper_shutdown()`, which logs a `10 s` `flip_done`/`commit wait` timeout on a
   stuck CRTC during `systemctl reboot` (observed at `11:27:14` in boot `-2`).

---

## 6. Offline Verification Baseline (2026-12-20, Read-Only)

### Live `mb010` state (unchanged)

- Kernel: `7.3.0-rc6-gs101 #39 SMP PREEMPT Wed Dec 16 22:43:23 CET 2026`
- CMA: `CmaTotal: 98304 kB`, `CmaFree: 85912 kB`
- DRM / backlight: `/sys/class/drm`: `card0 card1 card1-Unknown-1 renderD128 version` (`simpledrm` active); `/sys/class/backlight` empty
- Display modules loaded: none (`gs101_drm`, `panel_samsung_s6e3hc3`, `phy_gs101_mipi_dsim`, `drm_dma_helper` absent)
- Slots (`sudo -n gs101-bootctrl status`): `active_slot=_a`, `slot_a: retry=3 successful=1 unbootable=0 active=1 fastboot_ok=1 raw=030e0000`, `slot_b: retry=3 successful=1 unbootable=0 active=0 fastboot_ok=0 raw=03020000`
- `/sys/fs/pstore`: empty; no `wdt-harness.py` / `live-tedefer` / `run6` process; no `*rollback*` / `*run5*` / `*run6*` systemd service loaded.

### Staged `cand27j-matrix` module SHA-256 & offline ABI check

Verified against `/home/user/gs101-build-cand27j` (`release=7.3.0-rc6-gs101`,
`vermagic='7.3.0-rc6-gs101 SMP preempt mod_unload aarch64'`, `exports=13126`, `vmlinux_kcfi=4011`)
using [`verify-module-abi.py`](../tests/verify-module-abi.py):

| Module | Path | SHA-256 | ABI gate |
|---|---|---|---|
| `phy-gs101-mipi-dsim.ko` | `/home/user/cand27b-images/phy-gs101-mipi-dsim.ko` | `82f8edf5475acd37891660f4dd0e3af5a40ab2192cd0d65b8ec9f4b154981b97` | `PASS` (`UND=14 missing=0 kcfi=0 bad_kcfi=0`) |
| `drm_dma_helper.ko` | `/home/user/cand27b-images/drm_dma_helper.ko` | `b411c46d6e5f0cdb0ed575faf820ba2ab6b7869f91926ad670ee960ead311f20` | `PASS` (`UND=76 missing=0 kcfi=16 bad_kcfi=0`) |
| `panel-samsung-s6e3hc3.ko` | `/home/user/cand27j-matrix/panel-samsung-s6e3hc3.ko` | `21fab3484f48c75884c7ebd5489eff27463dafb69ac9745c4be3fda36b2228f2` | `PASS` (`UND=51 missing=0 kcfi=0 bad_kcfi=0`) |
| `gs101-drm.ko` | `/home/user/cand27j-matrix/gs101-drm.ko` | `38edc4ef4928b98bb494b6302042fb5e01ea47b46ebf0a770cbb642525f86a2b` | `PASS` (`UND=153 missing=0 kcfi=33 bad_kcfi=0`) |

All other staged candidate folders (`cand27b` through `cand27i`) match the SHA-256 values recorded
in the per-run evidence files above.

---

## 7. Next Step

See the written, **unexecuted** plan for run 6c (`pwrcycle`):
[issue27-next-experiment-plan-20261220.md](issue27-next-experiment-plan-20261220.md).
Execution waits for the supervisor's explicit start.
