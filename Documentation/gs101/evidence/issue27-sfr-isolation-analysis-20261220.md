# Issue #27 Offline Analysis: Supply Ordering, DSIM Link SFR Isolation, and Run 6f (`blsfr`) Prep (2026-12-20)

Status: **OFFLINE ANALYSIS + PREP ONLY (NO live run, NO module load, NO reboot, NO watchdog arming).**
Awaiting explicit supervisor GO before executing run 6f (`blsfr`).

Context / binding contract:
- Owner review (2026-12-19 11:35 CET): issue `#27` comment `IC_kwDOV3r1l88AAAAB1NGyTg`
- Owner follow-up (2026-12-20): issue `#27` comment `IC_kwDOV3r1l88AAAAB1fyRCQ`
- Closed reset matrix (all NEGATIVE, identical TE-loss signature):
  - 6c `pwrcycle` (`f040f28a6`): [issue27-run6c-pwrcycle-20261220.md](issue27-run6c-pwrcycle-20261220.md)
  - 6d `longpulse` (`c43f54ccf`): [issue27-run6d-longpulse-20261220.md](issue27-run6d-longpulse-20261220.md)
  - 6e `presleep` (`8ee481835`): [issue27-run6e-presleep-20261220.md](issue27-run6e-presleep-20261220.md)
- Prior consolidation and plan section 6.3:
  [issue27-runs-1-6b-consolidated-20261220.md](issue27-runs-1-6b-consolidated-20261220.md),
  [issue27-next-experiment-plan-20261220.md](issue27-next-experiment-plan-20261220.md)

Base commit: `8ee481835` (`main == origin/main`, clean tree). Read-only device checks were run on
`mb010` running kernel `7.3.0-rc6-gs101 #39` under `simpledrm` (`card0`; `card1` is `panfrost`).

A successful compile or ABI check is **not** proof of TE recovery, frame scanout, or backlight
control.

---

## 1. Supply-Ordering Verification (Read-Only)

### 1.1 Modeled Rails and Live Baseline (2026-12-20, `simpledrm` `#39`)

From `arch/arm64/boot/dts/exynos/google/gs101-pixel-common.dtsi`,
`arch/arm64/boot/dts/exynos/google/gs101-raven.dts`, `drivers/regulator/s2mps11.c`, and live
read-only `/sys/class/regulator/regulator.*`:

| Rail | DT regulator | Constraints / flags | Live state (`simpledrm` `#39`) | Consumers in DT |
|---|---|---|---|---|
| `vddi` (IO / MIPI logic) | `s2mpg11_bucka` (`bucka`) | 1.70–2.10 V, `regulator-always-on`, `ramp-delay = 6250` (`gs101-pixel-common.dtsi:550-557`) | `regulator.26`: `enabled`, `1850000 uV`, `num_users=2` | `framebuffer0` (`vddi-supply`), `cs35l41` L/R (`VA-supply`), `s2mpg10` `vinl12m`/`vinl13m` (**not** referenced by `dsi0/panel@0` or `panel-samsung-s6e3hc3.c`) |
| `vci` (analog) | `s2mpg10_ldo22m` (`vci_disp`) | fixed 3.025 V, no `always-on`/`boot-on`, `L22M_CTRL BIT(7)` (`s2mps11.c:854-859,1008`, `gs101-pixel-common.dtsi:400-405`) | `regulator.64`: `enabled`, `3025000 uV`, `num_users=1` | `framebuffer0` (`vci-supply`), `dsi0/panel@0` (`vci-supply`, `gs101-raven.dts:171`) |
| `vddd` (digital core) | `s2mpg10_ldo28m` (`vddd_disp`) | 1.05–1.20 V, `ramp-delay = 1200`, `enable-ramp-delay = 125`, no `always-on`/`boot-on` (`s2mps11.c:1014`, `gs101-raven.dts:94-100`) | `regulator.70`: `enabled`, `1200000 uV`, `num_users=0` (left on by bootloader + `regulator_ignore_unused` on cmdline) | `dsi0/panel@0` (`vddd-supply`, optional in driver, `gs101-raven.dts:172`) |
| `ELVDD` / `ELVSS` | **None in DT or driver** | No `elvdd-supply` / `elvss-supply` / `avdd-supply` / `avee-supply` or external display-bias IC node under `gs101-raven.dts` or `gs101-pixel-common.dtsi` | N/A | Not exposed as Linux regulators; controlled internally by the panel module / DDIC |

### 1.2 Exact Sequence Executed by Our Reset Path (`panel-samsung-s6e3hc3.c`)

1. **`s6e3hc3_probe()`** (`panel-samsung-s6e3hc3.c:684-704`):
   - Acquires `vci` (`devm_regulator_get`) and optional `vddd` (`devm_regulator_get_optional`).
   - Does **not** request `vddi` (`s2mpg11_bucka`).
   - Requests `reset-gpios` (`<&gpp24 1 GPIO_ACTIVE_HIGH>`, `gs101-raven.dts:170`) with
     `GPIOD_OUT_HIGH` (stays deasserted high).
   - Evaluates `ctx->boot_on` while `simpledrm` still holds `vci` (logs
     `probe: bootloader panel powered`).
2. **Aperture eviction (`gs101_drm_drv.c:91`) — subtle `vci` observation:**
   - `simpledrm` acquires `vddi` and `vci` and registers `simpledrm_device_release_regulators()`
     via `devm_add_action_or_reset(&pdev->dev, ...)` (`drivers/gpu/drm/sysfb/simpledrm.c:454-456`).
   - When `gs101_drm_bind()` calls `aperture_remove_all_conflicting_devices()`, `simple-framebuffer`
     is detached and `devm` calls `regulator_disable(vci)` (`num_users` `1 -> 0` for `ldo22m`),
     while `vddi` stays on (`regulator-always-on`) and `vddd` stays on (`num_users=0`, bootloader
     state + `regulator_ignore_unused`).
   - Run 6c confirmed `s6e3hc3`'s reference is the sole consumer of `vci` after eviction: disabling
     it in `s6e3hc3_pwr_cycle()` returned `vci_on=0 vddd_on=0`.
   - Note the `conflicting aperture cleared` -> `prepare:` gap measured across committed logs:
     - Runs 4, 5, 6a, 6c, 6d, 6e: **`~10.0–10.2 s`** (e.g. run 6a `931.741 -> 941.779 s`, run 6e
       `984.535 -> 994.609 s`).
     - Run 6b (`delay120`): **`8 ms`** (`525.710 -> 525.718 s`).
   - Yet in run 6a (`no_reset=1`, `~10.0 s` gap) the very first `tx pre type=0x0a` **already** read
     `ls1=0x4000000` (TE active) and TE remained `360 edges / 3 s` after modeset; and in run 6b
     (`8 ms` gap, `reset=yes`) TE dropped to `0`. So the `~10 s` eviction gap does **not** explain
     the reset-path TE loss (why the panel kept TE during that gap — e.g., `vddi`+`vddd` still up
     or board/PMIC hold-up / un-discharged rail — is not established from software logs alone).
3. **`s6e3hc3_prepare()`** (`panel-samsung-s6e3hc3.c:368-437`):
   - `regulator_enable(vci)` (3.025 V) -> `regulator_set_voltage(vddd, 1.2 V, 1.2 V)` (no-op;
     bootloader already at `1200000 uV`) -> `regulator_enable(vddd)`.
   - `vddi` (`s2mpg11_bucka`) is already continuously enabled at 1.85 V before `vci` and `vddd`.
   - Only when `pwr_cycle_ms > 0` (run 6c only): `reset=0` -> `1 ms` -> `disable(vddd)` ->
     `disable(vci)` -> verify `vci_on=0 vddd_on=0` -> wait `200 ms` -> `enable(vci)` -> `10 ms` ->
     `enable(vddd)` -> `10 ms`. (`vddi` was **never** disabled.)
   - `s6e3hc3_reset()`: `reset=1` (`5 ms`) -> `reset=0` (`5 ms`, or `50 ms` in 6d) -> `reset=1`
     (`10 ms`, or `120 ms` in 6b/6c/6d).
4. **`s6e3hc3_init_sequence()`** (`panel-samsung-s6e3hc3.c:319-366`):
   - Current order:
     1. `mipi_dsi_picture_parameter_set_multi()` (`type=0x0a`, 128 bytes, `s6e3hc3_wqhd_pps`)
     2. `0x9d, 0x01` (`PPS_DSC_EN`)
     3. optional `pre_sleep_out_ms` (`120 ms` in run 6e only)
     4. `0x11` (`EXIT_SLEEP_MODE`) + `120 ms`
     5. `0xf0 5a 5a`, `b0`/`b9` x2, `b0`/`f2`, `c3 00`, `bd 21`, `60 01`, `f7 0f`, `f0 a5 a5`,
        `2a`, `2b`, `53 20`
   - `s6e3hc3_enable()`: `0x29` (`SET_DISPLAY_ON`) -> late `0x35` (`SET_TEAR_ON`) -> `0x51`
     backlight.
   - **Order discrepancy noted (`PPS` vs `0x9d`):**
     [issue27-tear-late-20261219.md](issue27-tear-late-20261219.md#L330) states the downstream
     `raven` driver order is `PPS`, `9d 01`, `11` + `120 ms`. However, public
     `android.googlesource.com` `google-modules/display` snippets for related `s6e3hc3-c10` /
     `s6e3hc4` panels show `0x9D, 0x01` **before** `PPS` (`EXYNOS_DCS_WRITE_SEQ(ctx, 0x9D, 0x01);`
     then `EXYNOS_PPS_WRITE_BUF(...)`, then `0x11` + `120 ms`). Because the exact raw non-c10
     `panel-samsung-s6e3hc3.c` source file is not in this repository, this remains an unverified
     discrepancy and a concrete contingency (`6g`) if DSIM SFR alignment (`6f`) is negative.

### 1.3 Supply-Ordering Verdict (and Constraint from Run 6a)

- **Required standard AMOLED power-up hierarchy:** `vddi` (1.8 V IO) first -> `vci` (3.0 V analog)
  -> `vddd` (1.2 V core) -> reset release -> DCS init (`PPS`/`0x9d`/`0x11` + `120 ms` + `0x29`);
  `ELVDD`/`ELVSS` are enabled internally by the DDIC (not separate kernel regulators on `raven`).
- **Our sequence matches that rail-enable ordering:** `vddi` (`1.85 V`, `always-on`) is already
  stable before `vci` (`3.025 V`), which is enabled `10 ms` before `vddd` (`1.20 V`) in 6c (and
  already enabled in 5/6b/6d/6e).
- **Could an unpower-cycled `vddi` rail hold the panel in a bad state?**
  - **Unlikely as the trigger, though strictly untested:** `vddi` (`s2mpg11_bucka`) is shared with
    `cs35l41` `VA` and PMIC `vinl12m`/`vinl13m` and is `regulator-always-on`, so it **cannot** be
    safely power-cycled in software.
  - **How run 6a (`no_reset=1`) constrains the answer:** Run 6a ran on the **exact same**
    continuously powered `vddi` (`1.85 V`) and `vddd` (`1.20 V`), sent our exact same `PPS -> 0x9d
    -> 0x11 -> ... -> 0x29 -> 0x35` sequence, and **kept 60 Hz TE alive** (`360 edges / 3 s`,
    `ls1=0x4000000`) — and toggling `reset_probe=1` on that live panel immediately dropped TE to
    `0`. That rules out any static bad state sitting on `vddi`/`vci`/`vddd` prior to reset; it
    leaves two narrow possibilities:
    1. A freshly reset `s6e3hc3` strictly requires a different initial DCS/protocol handshake
       (either DSIM link SFR framing / EoTp, or `0x9d`-before-`PPS`, or HS-mode init) that an
       already-initialized bootloader panel in run 6a did not need (note `0x11` LP alone *did*
       wake the unreset panel in run 4, so the panel did not necessarily need to parse `PPS` or
       re-enable DSC in run 6a to keep emitting TE!).
    2. Hardware reset itself leaves the panel in sleep-in waiting for a valid command stream
       that **appears** `tx done` at the DSIM FIFO (`ls1=0x0`) without the panel actually acting
       on it — remember run 4 proved `tx done` (`ret=1`) does **not** prove panel receipt (`0x10`
       HS and `0x11` HS both logged `tx done` and had zero effect!).
- **ELVDD/ELVSS:** No DT/driver rails exist to mis-order.

---

## 2. DSIM Link SFR Isolation (Offline)

### 2.1 Consolidated `dsim_regsnap` Diff vs Bootloader (Runs 5, 6a, 6c, 6d, 6e)

Verified directly from committed logs (`issue27-initlpm-20261219.log`,
`issue27-run6-noreset-20261219.log`) and read-only inspection of
`/home/user/wdt-proof/issue27-run6{c,d,e}-*/kmsg-stream.log`:

- **D-PHY bias/PLL/MC/MD timing registers:** 100% identical between `regsnap[pre_init]` and
  `regsnap[post_init]` in every captured run (only monitor/status `dphy+2e0/2e8/2ec` differ).
- **`post_init` DSIM SFRs:** 100% identical across runs 5, 6a, 6c, 6d, and 6e (`0` diff).
- **`pre_init` minor transient deltas (6e vs 6c/6d):** `dsi+050` (`DSIM_INTSRC`) was `0x61000000`
  in 6a/6e (`SW_RST_RELEASE | SFR_PL_FIFO_EMPTY | FRAME_DONE`) vs `0x61400000` in 5/6c/6d (also
  bit 22 `ABNORMAL_CMD_ST`); `dsi+08c` (`DSIM_CMD_STATUS`) was `0x0` in 6a/6e vs `0x4` in 6c/6d
  vs `0x10` in run 5. Both are cleared/unused by `dsim_reg_start()`.
- **Note on run 6d `cmdst=0x20`:** Only run 6d (`reset_low_ms=50`) logged `cmdst=0x20` (bit 5 of
  `ABNORMAL_CAUSE_ST[7:0]`, unnamed in `regs-dsim.h`) at all 12 `ph_timeout` / `+50ms` dumps;
  runs 5, 6b, 6c, and 6e all logged `cmdst=0x0` (`6a` logged `0x4` after `reset_probe` /
  `IDMA deadlock`).

### 2.2 The Four Non-PHY Link SFR Diffs + `DSIM_ESCMODE_CMD_LPDT`

| Rank | Register (offset) | Bootloader (`pre_init`) | Ours (`post_init`) | Where driver writes it | Origin of bootloader value | Likelihood of killing TE after reset+init |
|---|---|---|---|---|---|---|
| **1** | `DSIM_CONFIG.EOTP_EN` (`dsi+0x04c`, bit 7) | `0x04887cff` (`EOTP_EN=1`) | `0x04887c7f` (`EOTP_EN=0`) | `panel-samsung-s6e3hc3.c:715` sets `MIPI_DSI_MODE_NO_EOT_PACKET`; `gs101_drm_dsim.c:600` maps to `no_eot_packet`; `cal/dsim_reg.c:1612-1614` writes `!no_eot_packet` (changed from hardcoded `1` in commit `3c90eaf5b`). | Original `cal/dsim_reg.c` (pre-`3c90eaf5b`) hardcoded `eotp_en = 1`; Pixel 6 Pro bootloader enables EoTp. | **Highest among the 4 SFR diffs.** Protocol-level framing mismatch directly affects **HS** packet termination (`0x08` EoTp). Fits run 4 (`EOTP_EN=0`: HS `0x10`/`0x11` had 0 effect while LP `0x11` worked). Caveat: EoTp is an HS packet, not used in LP escape mode (`init_lpm=1`), so testing `EOTP_EN=1` requires **HS mode (`init_lpm=0`)** to exercise EoTp on the wire (and directly isolates against run 3). |
| **2** | `DSIM_SFR_CTRL` (`dsi+0x064`) | `0x00000003` (`SHADOW_REG_READ_EN \| SHADOW_EN`) | `0x00000000` | `cal/dsim_reg.c:1562-1563` disables both bits (changed from `shadow_read(1)` + `shadow(1)` after `dsim_reg_set_config_options()` in commit `3c90eaf5b`). | Original Samsung/Google `cal/dsim_reg.c` sets `SHADOW_REG_READ_EN=1` at top of `dsim_reg_set_config()` and `SHADOW_EN=1` right before `VIDEO_MODE`/`CPRS_EN`/`CPRS_CTRL`/`SLICE01`/`CMD_TE_CTRL` (`/* CPSR & VIDEO MODE can be set when shadow enable on */`). | **Low–Medium.** Unlikely alone to stop the panel from outputting TE (run 4 ran 612 frames with `0x0`, and `regsnap[post_init]` shows `CPRS_EN`/`CPRS_CTRL`/`SLICE01` programmed), **but** reverting `3c90eaf5b`'s deviation restores exact Exynos DSIM v3 command-mode shadow state machine behavior (and may interact with `IDMA deadlock` / `CMD_LOCK`). |
| **3** | `DSIM_CMD_TE_CTRL0` (`dsi+0x084`) & `DSIM_CMD_TE_CTRL1` (`dsi+0x088`) | `te0=0x56` (`86`), `te1=0x33eb3b26` (`TE_PROTECT_ON=13291`, `TE_TOUT=15142`) | `te0=0x1c` (`28`), `te1=0x34073c3e` (`TE_PROTECT_ON=13319`, `TE_TOUT=15422`) | `cal/dsim_reg.c:1213-1236` (`dsim_reg_set_cmd_ctrl()` / `dsim_reg_get_cmd_timer()`), called from `dsim_reg_set_config()` (`cal/dsim_reg.c:1658`). | `te0=86 (0x56)` matches `1440 * 2 * 3 / 100 = 86` (the non-DSC branch at `cal/dsim_reg.c:1230` — ~1.02 µs vs ~0.33 µs at 84.125 MHz word clock). `te1` differs by only `-0.21%` (`TE_PROTECT_ON`) and `-1.82%` (`TE_TOUT`) vs `1346 * (100-5|100+10) * 100 / 60 / 16` (likely bootloader rounding/margin difference; exact bootloader formula not in tree). | **Low (NOT causal for 0 TE on `gpp0-3`).** See section 2.3 below. |
| **4** | `DSIM_UNDERRUN_CTRL` (`dsi+0x034`) | `0x00001f09` (`7945`) | `0x00000000` | `cal/dsim_reg.c:1384,1581` writes `config->cmd_underrun_cnt[0]`; `gs101_dsim_configure_default()` (`gs101_drm_dsim.c:250-284`) leaves it `0`. | Pixel 6 Pro bootloader / panel DT `cmd_underrun_cnt` (`7945`) for 1440×3120@60 Hz at 1346 Mbps. | **Very low for TE.** `CM_UNDERRUN_LP_REF` governs DECON→DSIM pixel-FIFO underrun pacing during active frames (`fcnt > 0`). During `prepare()`/`enable()`, DECON is stopped (`fcnt=0`), yet TE is already `0`. Run 4 ran 612 frames with `0x0`. (Still relevant later for frame stability.) |
| **5 (non-static)** | `DSIM_ESCMODE_CMD_LPDT` (`dsi+0x02c`, bit 7 = `0x80`) | `0x01400000` (`CMD_LPDT=0`) | `0x01400000` at `power_on` (matches); **`0x01400080`** after first LP tx (stays sticky) | `gs101_drm_dsim.c:488` calls `dsim_reg_set_cmd_transfer_mode(id, !!(msg->flags & MIPI_DSI_MSG_USE_LPM))` (`cal/dsim_reg.c:2446`) before TX and never clears it afterwards. | Bootloader sends DCS in HS (or clears `CMD_LPDT`), leaving `esc=0x01400000`. | **Ruled out as sole cause of TE loss.** Runs 1b (`tear-late`) and 3 (`tefunc2`, HS) kept `esc=0x1400000` at every `ph_timeout` dump (with `dphy=0x10f`) and still dropped TE `360 -> 0` with `CMD_LOCK`. Conversely, run 6a kept `esc=0x1400080` sticky and preserved `360 edges / 3 s` TE. Still a prime suspect for run 6a's frame-1 **`IDMA deadlock`** (run 4 never sent LP before its 610-frame burst). |

### 2.3 Specific Check: Is `DSIM_CMD_TE_CTRL0/1` (`0x56/0x33eb3b26` vs `0x1c/0x34073c3e`) Causal?

**No.** Three independent facts rule it out as the cause of 0 TE after reset+init:

1. **Direction of control:** `DSIM_CMD_TE_CTRL0/1` are **host-side DSIM TE-gate / timeout timers**.
   They do not drive the panel's `gpp0-3` TE output pin. In runs 1b, 2, 3, 5, 6b, 6c, 6d, and 6e,
   `gpiomon` directly sampled the `gpp0-3` pad and measured `0 edges / 3 s` (`1000/1000 DAT=0`).
2. **Run 6a counterexample:** In run 6a (`no_reset=1`), `dump[power_on]` confirmed our exact
   `te0=0x1c` and `te1=0x34073c3e` were loaded **before** any command was sent, yet `ls1` read
   `0x4000000` (`CMD_MODE_STATUS=1`, `CMD_LOCK_STATUS=0`), late `0x35` and `0x51` succeeded, and
   `gpp0-3` remained at `360 edges / 3 s`.
3. **Mechanism of `CMD_LOCK`:** `0x6000000` = `CMD_MODE_STATUS (bit 26) | CMD_LOCK_STATUS (bit 25)`.
   It latches whenever DSIM transmits `0x35` (`SET_TEAR_ON`) while no TE edges are arriving on the
   muxed pin (also observed in run 1 with `te_defer=1`, where the pin was muxed off). Thus
   `CMD_LOCK` is a **symptom** of missing TE (not the panel ignoring commands because of `te0/te1`).

---

## 3. Proposed Next Single Live Experiment: Run 6f (`blsfr`)

### 3.1 Rationale (One Coherent Group vs Four Reboots)

Rather than spending four separate reboots testing one register at a time (against owner review
`IC_kwDOV3r1l88AAAAB1NGyTg` guidance on minimizing unnecessary reboot churn), `gs101-drm` gains a
single opt-in bitmask parameter **`dsim_bl_sfr`** (default `0`, preserving `cand27j` behavior
100% identically):

- `bit 0 (0x1)` `DSIM_BL_SFR_EOTP`: `DSIM_CONFIG.EOTP_EN = 1` (`0x04887cff`)
- `bit 1 (0x2)` `DSIM_BL_SFR_SHADOW`: `DSIM_SFR_CTRL = 0x3` (`SHADOW_REG_READ_EN | SHADOW_EN`,
  restoring the exact pre-`3c90eaf5b` order in `dsim_reg_set_config()`)
- `bit 2 (0x4)` `DSIM_BL_SFR_UNDERRUN`: `DSIM_UNDERRUN_CTRL = 0x1f09` (`7945`)
- `bit 3 (0x8)` `DSIM_BL_SFR_TE_CTRL`: `DSIM_CMD_TE_CTRL0/1 = 0x56 / 0x33eb3b26`

**Proposed run 6f (`blsfr`):**
- `DRM_ARGS='dsim_dbg=1 te_func=2 dsim_regsnap=1 dsim_bl_sfr=0xf'`
- `PANEL_ARGS='handoff=0 init_lpm=0 tear_on_late=1 post_reset_ms=10'`
- **Why `init_lpm=0` (HS):**
  1. Makes run 6f a **single-group delta vs run 3** (`te_func=2`, `init_lpm=0`, `tear_on_late=1`,
     `post_reset_ms=10`, `dsim_bl_sfr: 0 -> 0xf`), giving a clean negative baseline
     ([issue27-tefunc2-20261219.log](issue27-tefunc2-20261219.log)).
  2. Actually transmits **EoTp (`0x08`) on the wire** (LP escape mode does not emit EoTp).
  3. Keeps `DSIM_ESCMODE = 0x1400000` (no sticky `CMD_LPDT`), matching the bootloader and
     downstream `s6e3hc3` HS init.
- **Exact parity achieved:** In `regsnap[post_init]`, every static non-PHY DSIM link SFR
  (`dsi+034`, `dsi+04c`, `dsi+064`, `dsi+084`, `dsi+088`, plus `esc=0x1400000`) matches the
  bootloader `pre_init` snapshot bit-for-bit (only dynamic status words and `INTMSK` differ).
- Because `dsim_bl_sfr` is a bitmask, any positive result can be bisected (`0x1`, `0x2`, `0x4`,
  `0x8`) using the **same** `cand27k-blsfr` modules with zero rebuild.

### 3.2 Exact Inputs (Launcher Preset `blsfr`)

```sh
Documentation/gs101/tests/run6-isoreset.sh blsfr \
  /home/user/wdt-proof/issue27-run6f-blsfr-$(date +%Y%m%d)
```

- Preserves existing 6a–6e presets (`noreset`, `noinit`, `delay120`, `pwrcycle`, `longpulse`,
  `presleep`) completely untouched in args, staging dir, and hashes.
- Do **not** run until explicit supervisor GO and pre-flight checks (issue `#27` pre-flight
  comment, active-work check, kernel `#39`, `CmaTotal: 98304 kB`, `slot_a`/`slot_b` `successful=1`,
  no display modules, no `wdt-harness.py`, no rollback timer).

### 3.3 Falsifiable Expectations

| Outcome | Required observations | Follow-up (after reporting and returning to `simpledrm`) |
|---|---|---|
| **Positive (hypothesis supported)** | `dsim_bl_sfr: mask=0xf (eotp=1 shadow=1 underrun=1 te_ctrl=1)`; `regsnap[post_init]` shows `dsi+034=00001f09`, `dsi+04c=04887cff`, `dsi+064=00000003`, `dsi+084=00000056`, `dsi+088=33eb3b26`; `esc=0x1400000`; all HS init + `0x29` + late `0x35` + `0x51` log `tx done` with `ls1=0x4000000` (no `CMD_LOCK`); `te-probe after-modeset` reports `gpp0-3` **> 0 edges / 3 s** (~`360`, 60 Hz); `ph_timeout=0`. | Bisect the single causal bit(s) using `dsim_bl_sfr=0x1` (EoTp) / `0x2` (shadow) without rebuilding; inspect whether `decon-fs`/`decon-fd`/`dpp0` complete frames cleanly or hit `IDMA deadlock`. |
| **Negative (all 4 DSIM link SFRs refuted)** | `regsnap[post_init]` confirms all 4 SFRs matched bootloader and `esc=0x1400000`, yet late `0x35` still latches `CMD_LOCK` (`ls1=0x6000000`), `te-probe after-modeset` reports **`0 edges / 3 s`** (`1000/1000 DAT=0`), `6 x ph timeout` / `-110`, `0` DECON/DPP IRQs. | Stop immediately, execute negative-result reboot plan below. All four non-PHY DSIM link SFR diffs are eliminated in one shot; next contingency (`6g`, requires new authorization) tests **`0x9d, 0x01` before `PPS`** (per `s6e3hc3-c10`/`s6e3hc4` discrepancy noted in section 1.2) and/or inspecting `panel-samsung-s6e3hc3` init commands vs stock `raven` capture. |
| **Inconclusive** | `dsim_bl_sfr` log missing or `regsnap[post_init]` does not show `0x1f09`/`0x04887cff`/`0x3`/`0x56`/`0x33eb3b26` (e.g., `SHADOW_EN` readback mismatch), or `te-probe before-modules < 300 edges / 3 s`, or power-key/phosh confounder. | Do not claim confirmed/refuted; report exact lines before retrying. |

### 3.4 Negative-Result Reboot Plan (No `rmmod`, No Unannounced Rollback Timer)

1. Keep `wdt-harness.py` armed and petting (`GETTIMEOUT=87 s`, pet `10 s`, fsynced snapshot `5 s`).
   Do **not** run `rmmod gs101_drm` (froze SoC on 2026-12-19 07:07) and do **not** arm any
   unannounced `systemd-run` rollback timer.
2. After `RUN-DONE`, collect logs, commit and push the raw log + result doc to `origin/main`, and
   post the result comment in issue `#27` **before** rebooting.
3. Issue **one** orderly `sudo -n systemctl reboot` (expected one `10 s` `flip_done`/`commit wait`
   timeout during `drm_atomic_helper_shutdown()`, returning cleanly to quarantined kernel `#39`
   `simpledrm` with `slot_a`/`slot_b` untouched and zero display modules loaded).
4. Post-reboot verify externally: `uname -v` (`#39`), `simpledrm` active, `/proc/modules` free of
   display modules, `gs101-bootctrl status` (`active_slot=_a`, `successful=1`), `/sys/fs/pstore`
   empty, no rollback timer.

---

## 4. Offline Code Change, Build (`cand27k-blsfr`), and ABI Verification

### 4.1 Code Delta (Opt-In, Zero Default Change)

- `drivers/gpu/drm/gs101/cal/dsim_cal.h`: defines `DSIM_BL_SFR_{EOTP,SHADOW,UNDERRUN,TE_CTRL}` and
  adds `u32 bl_sfr_mask` to `struct dsim_reg_config`.
- `drivers/gpu/drm/gs101/cal/dsim_reg.c`: applies bootloader `0x56`/`0x33eb3b26` in
  `dsim_reg_set_cmd_ctrl()` (`bit 3`), `EOTP_EN=1` (`bit 0`), and pre-`3c90eaf5b`
  `shadow_read(1)` / `shadow(1)` ordering (`bit 1`) in `dsim_reg_set_config()`.
- `drivers/gpu/drm/gs101/gs101_drm_dsim.c`: adds `module_param(dsim_bl_sfr, uint, 0444)` (default
  `0`), sets `cfg->bl_sfr_mask` and `cfg->cmd_underrun_cnt[0]` (`0x1f09` if `bit 2`), and logs
  `dsim_bl_sfr: mask=...` once at `power_on` when non-zero.
- `Documentation/gs101/tests/run6-isoreset.sh`: adds `blsfr` preset (run 6f); `noreset`, `noinit`,
  `delay120`, `pwrcycle`, `longpulse`, and `presleep` are untouched.

### 4.2 Build Command & Artifact SHA-256

Build dir cloned from `cand27j` (`/home/user/gs101-build-cand27j` untouched):

```sh
cp -a /home/user/gs101-build-cand27j /home/user/gs101-build-cand27k
PATH=/usr/lib/llvm21/bin:$PATH make -C /home/user/github_repos/linux-google-gs101 \
  O=/home/user/gs101-build-cand27k \
  ARCH=arm64 LLVM=1 LOCALVERSION= W=1 -j4 \
  drivers/gpu/drm/drm_dma_helper.ko \
  drivers/gpu/drm/gs101/gs101-drm.ko \
  drivers/gpu/drm/panel/panel-samsung-s6e3hc3.ko
```

Result: exit `0`, clang 21, **0 warnings**. `drm_dma_helper.ko` and `panel-samsung-s6e3hc3.ko`
rebuilt bit-identical to `cand27b` / `cand27j`.

Staged under `/home/user/cand27k-blsfr/` (alongside existing `cand27b-images`):

| Module | Path | SHA-256 | ABI gate (`verify-module-abi.py`) |
|---|---|---|---|
| `phy-gs101-mipi-dsim.ko` | `/home/user/cand27b-images/phy-gs101-mipi-dsim.ko` | `82f8edf5475acd37891660f4dd0e3af5a40ab2192cd0d65b8ec9f4b154981b97` | `PASS` (`vm_ok=True UND=14 missing=0 kcfi=0 bad_kcfi=0`) |
| `drm_dma_helper.ko` | `/home/user/cand27b-images/drm_dma_helper.ko` | `b411c46d6e5f0cdb0ed575faf820ba2ab6b7869f91926ad670ee960ead311f20` | `PASS` (`vm_ok=True UND=76 missing=0 kcfi=16 bad_kcfi=0`) |
| `panel-samsung-s6e3hc3.ko` | `/home/user/cand27k-blsfr/panel-samsung-s6e3hc3.ko` | `21fab3484f48c75884c7ebd5489eff27463dafb69ac9745c4be3fda36b2228f2` | `PASS` (`vm_ok=True UND=51 missing=0 kcfi=0 bad_kcfi=0`) |
| `gs101-drm.ko` | `/home/user/cand27k-blsfr/gs101-drm.ko` | `930330d88c7900f2afb91c1eafda7da44db13b7fd160411cc7e2eef3a9140369` | `PASS` (`vm_ok=True UND=154 missing=0 kcfi=33 bad_kcfi=0`) |

ABI check context: `build=/home/user/gs101-build-cand27k release=7.3.0-rc6-gs101
vermagic='7.3.0-rc6-gs101 SMP preempt mod_unload aarch64' exports=13126 vmlinux_kcfi=4011`.

`modinfo -F parm /home/user/cand27k-blsfr/gs101-drm.ko` confirms:
`dsim_bl_sfr:Align non-PHY DSIM link SFRs with bootloader bitmask (0x1=eotp 0x2=shadow 0x4=underrun 0x8=te_ctrl, default: 0) (uint)`.
