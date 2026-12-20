# Issue #27 Next Experiment Plan: Run 6c (`pwrcycle`) — DO NOT EXECUTE WITHOUT START

Status: **PLAN ONLY (not executed).** Waiting for the supervisor's explicit start authorization
after review of [issue27-runs-1-6b-consolidated-20261220.md](issue27-runs-1-6b-consolidated-20261220.md)
and the binding owner review of 2026-12-19 11:35 CET (issue `#27` comment `7865479758`).

---

## 1. Single Hypothesis Under Test

> **Hypothesis (Run 6c — cold supply power cycle before reset):**
> Our `s6e3hc3_reset()` kills 60 Hz TE because it pulses `gpp24-1` (`LOW -> HIGH`) while the panel
> rails `vci` (`s2mpg10_ldo22m`, 3.025 V) and `vddd` (`s2mpg10_ldo28m`, 1.2 V) remain continuously
> powered from the bootloader. If `vci` and `vddd` are disabled for `200 ms` with reset held low,
> then re-enabled in order (`vci` -> `10 ms` -> `vddd` -> `10 ms`) immediately before the
> `5/5/120 ms` reset pulse, the panel enters a clean cold post-reset state, accepts the LP init
> sequence in `prepare()`, and drives 60 Hz TE on `gpp0-3` after modeset.

**Why this single variable vs run 6b:**
- Run 6a (`no_reset=1`, `init_lpm=1`, `tear_on_late=1`) proved our init content does **not** kill TE.
- Run 6b (`handoff=0`, `post_reset_ms=120`, `init_lpm=1`, `tear_on_late=1`, `pwr_cycle_ms=0`)
  refuted the post-reset wait hypothesis (TE remained `0`).
- Run 6c keeps **every** run 6b parameter identical except one: `pwr_cycle_ms=200` (already built,
  staged at `/home/user/cand27j-matrix/` at commit `bae625fa5`, and offline ABI-verified).

---

## 2. Exact Inputs (Zero Rebuild Needed)

| Item | Value |
|---|---|
| Repo commit | `bae625fa5` (plus this consolidation/plan commit, no driver code delta) |
| Launcher | [`Documentation/gs101/tests/run6-isoreset.sh`](../tests/run6-isoreset.sh) `pwrcycle` |
| `OUTDIR` | `/home/user/wdt-proof/live-slota-run6-pwrcycle-<YYYYMMDD>` (fresh directory, must not exist) |
| `phy-gs101-mipi-dsim.ko` | `/usr/local/lib/gs101-drm-staging/7.3.0-rc6-gs101/phy-gs101-mipi-dsim.ko.zst` (decompressed sha256 `82f8edf5475acd37891660f4dd0e3af5a40ab2192cd0d65b8ec9f4b154981b97`) |
| `drm_dma_helper.ko` | `/home/user/cand27b-images/drm_dma_helper.ko` (sha256 `b411c46d6e5f0cdb0ed575faf820ba2ab6b7869f91926ad670ee960ead311f20`) |
| `panel-samsung-s6e3hc3.ko` | `/home/user/cand27j-matrix/panel-samsung-s6e3hc3.ko` (sha256 `21fab3484f48c75884c7ebd5489eff27463dafb69ac9745c4be3fda36b2228f2`) |
| `gs101-drm.ko` | `/home/user/cand27j-matrix/gs101-drm.ko` (sha256 `38edc4ef4928b98bb494b6302042fb5e01ea47b46ebf0a770cbb642525f86a2b`) |
| Panel args | `handoff=0 init_lpm=1 tear_on_late=1 pwr_cycle_ms=200 post_reset_ms=120` |
| DRM args | `dsim_dbg=1 te_func=2 dsim_regsnap=1` |
| Harness | [`wdt-harness.py`](../tests/wdt-harness.py) (`GETTIMEOUT=87 s`, pet `10 s`, fsynced snapshot `5 s`) |

Command (only after explicit supervisor start and pre-checks pass):

```sh
Documentation/gs101/tests/run6-isoreset.sh pwrcycle \
  /home/user/wdt-proof/live-slota-run6-pwrcycle-$(date +%Y%m%d)
```

---

## 3. Pre-Flight Checklist (Mandatory Before Start)

Per the 2026-12-19 owner review and 2026-12-20 follow-up (issue `#27` comments `7865479758` and
`7885066505`):

1. **Issue coordination:** Post the planned run 6c start in issue `#27` **before** running it,
   stating that `simpledrm` will be replaced until the orderly post-run reboot. **Do not arm any
   `systemd-run` rollback timer without first posting the timer unit name and exact expected
   reboot time in issue `#27`.**
2. **Active-work check (local + remote):** Confirm no competing worker assignment, process, or
   recent journal activity on `mb010` — not just absence of new remote commits.
3. **Device state:** Kernel `#39`, `CmaTotal: 98304 kB`, `active_slot=_a` (`successful=1`),
   `slot_b` `unbootable=0` (`successful=1`), no display modules in `/proc/modules`, `simpledrm`
   active on `card1`, no `wdt-harness.py` running, no `*rollback*` timer active, operator aware
   and fastboot available as fallback.
4. **Input hashes:** `run6-isoreset.sh` automatically verifies `gs101-drm.ko` and
   `panel-samsung-s6e3hc3.ko`, and `live-tedefer-run.sh` verifies `phy` and `drm_dma_helper`.
5. **Pre-check 23:33 reset cause (if operator requests):** Confirm `/sys/fs/pstore` / bootloader
   reset reason before attributing the 2026-12-19 23:33 abrupt log stop to anything.

---

## 4. Expected Outcomes (Falsifiable Criteria)

All checks read `OUTDIR/kmsg-stream.log`, `OUTDIR/te-probe.txt`, `OUTDIR/run6-steps.txt`, and
`OUTDIR/run.log` (do not rely on `dmesg-delta-gs101-drm.txt` alone — it was 0 bytes in runs 5 and
6a):

| Outcome | Required observations | Next action (after returning to `simpledrm` and reporting) |
|---|---|---|
| **Positive (hypothesis supported)** | `pwr_cycle: off 200 ms (during off: vci_on=0 vddd_on=0)`; all LP init + `0x29` + late `0x35` + `0x51` log `tx done` with `ls1=0x4000000` (no `CMD_LOCK`); `te-probe after-modeset` reports `gpp0-3` **> 0 edges / 3 s** (~`360`, 60 Hz); `ph_timeout=0`. | Report success for the reset/init path. Separately inspect `decon-fs`/`decon-fd`/`dpp0` IRQs and whether `IDMA deadlock irq occur` repeats (run 6a showed TE recovery alone does not clear the frame-1 IDMA stall). Do **not** change defaults until verified across a repeat run. |
| **Negative (hypothesis refuted)** | `pwr_cycle:` logs `vci_on=0 vddd_on=0` (rails really cycled); late `0x35` raises `CMD_LOCK` (`ls1=0x6000000`); `te-probe after-modeset` reports **`0 edges / 3 s`** (`0/1000` DAT=1); `0x51` hits `ph timeout` / `-110`; DECON/DPP IRQs = `0`. | Stop immediately, return to `simpledrm`, report in issue `#27`. Only on a new supervisor start proceed to contingency **6d** (`longpulse`: `reset_low_ms=50 post_reset_ms=120`). |
| **Inconclusive** | `pwr_cycle:` logs `vci_on=1` or `vddd_on=1` (another consumer kept a rail enabled, so supplies did not actually cycle), or `te-probe before-modules` is `< 300 edges / 3 s`, or power-key/phosh confounder disrupts the window. | Do not claim refuted/confirmed; report exact log lines and identify the holding consumer before retrying. |

---

## 5. Returning `mb010` to `simpledrm` Without a Hard Reset

Be precise about what is and is not possible today:

1. **Hot return to `simpledrm` within the same boot (zero reboot): NOT currently possible.**
   - `gs101_drm_bind()` (`drivers/gpu/drm/gs101/gs101_drm_drv.c:91`) unconditionally calls
     `aperture_remove_all_conflicting_devices()`, which irreversibly evicts `simpledrm` (`card1`)
     for the lifetime of that boot.
   - `rmmod gs101_drm` while a CRTC commit is stuck **froze the SoC and forced an 87 s hardware
     watchdog reset** on 2026-12-19 07:07 (`live-slota-20261219/`). **Never run `rmmod gs101_drm`
     after a modeset.**
   - Note: returning to `simpledrm` without *any* reboot would require a separate driver change
     (and still could not recover a hung panel/DECON without resetting hardware state); it is not
     part of run 6c.

2. **Clean, orderly return to `simpledrm` without a hard reset (watchdog starve, power-button
   hold, or forced reset):**
   - Because all display modules are quarantined under `/usr/local/lib/gs101-drm-staging/7.3.0-rc6-gs101/`
     and blocked with `install ... /bin/false` in `/etc/modprobe.d/99-gs101-drm-defer.conf`, a
     single **operator-initiated orderly `systemctl reboot`** returns `mb010` to `slot_a` kernel
     `#39` with `simpledrm` on `card1`, Phosh visible, `/sys/class/backlight` empty, and zero
     display modules loaded.
   - **Sequence at end of run 6c (after `RUN-DONE` and copying logs):**
     1. Keep `wdt-harness.py` armed during shutdown (do **not** `rmmod` anything). Do **not**
        write `DEADLINE` (no intentional watchdog starve) and do **not** write `STOP` prematurely
        while `gs101_drm` is still loaded — leave the harness petting the 87 s watchdog so a
        true shutdown hang is caught only as a last resort.
     2. Issue **one** orderly `sudo -n systemctl reboot` (explicit operator/supervisor action —
        no unannounced background timer).
     3. Expected shutdown behavior: if the CRTC commit is stuck (negative outcome),
        `gs101_drm_platform_shutdown()` -> `drm_atomic_helper_shutdown()` logs one `10 s`
        `flip_done timed out` / `commit wait timed out` error and then finishes the reboot cleanly
        (observed in boot `-2` at `11:27:04` -> `11:27:14`, returning to userspace at `11:28:59`;
        contrast with `rmmod`, which froze the pet thread at `07:07`).
     4. Verify post-reboot: `uname -v` (`#39`), `ls /sys/class/drm` (`card0`, `card1`,
        `renderD128`), `lsmod` free of display modules, `gs101-bootctrl status` (`active_slot=_a`,
        `successful=1`), `/sys/fs/pstore` empty, no rollback timers left.
     5. Post the concise result (positive/negative/inconclusive, commit, `OUTDIR`, raw log link)
        to issue `#27` and **stop** — leave `mb010` in stable `simpledrm` before any follow-up run.

3. **Backup emergency path (only if orderly reboot itself fails):**
   - Armed `wdt-harness.py` resets the SoC after 87 s if the pet thread stops.
   - Because `slot_a` holds working kernel `#39` and display modules never auto-load, the next
     boot returns to `simpledrm`. `slot_b` (`successful=1`) remains untouched as Fastboot fallback.

---

## 6. Contingency Decision Tree (Requires Separate Explicit Authorization Each)

Do **not** execute any step below automatically after run 6c:

1. **6d (`longpulse`)**: `run6-isoreset.sh longpulse` (`reset_low_ms=50 post_reset_ms=120`) —
   tests whether a longer reset-low pulse is required.
2. **6e (`presleep`)**: `run6-isoreset.sh presleep` (`post_reset_ms=10 pre_sleep_out_ms=120`) —
   tests moving the 120 ms wait between `PPS_DSC_EN` and `EXIT_SLEEP_MODE`.
3. **If 6c, 6d, and 6e all produce 0 TE:**
   - Obtain/verify the exact `s6e3hc3` supply ordering (including `vddi` `s2mpg11_bucka` and
     ELVDD/ELVSS if applicable) and `PPS` vs `0x11` ordering.
   - Isolate the four non-PHY `DSIM` link SFR diffs vs the bootloader (consolidated doc section 4):
     `DSIM_UNDERRUN_CTRL` (`0x1f09` vs `0x0`), `DSIM_CONFIG.EOTP_EN` (`1` vs `0`),
     `DSIM_SFR_CTRL` (`0x3` vs `0x0`), `DSIM_CMD_TE_CTRL0/1` (`0x56/0x33eb3b26` vs
     `0x1c/0x34073c3e`), plus whether `DSIM_ESCMODE_CMD_LPDT` stays sticky after LP commands.
4. **Separate track once TE survives (from run 6a):**
   - Reproduce and isolate `IDMA deadlock irq occur` (frame 1 stalling at `CMD_TRANSF_CNT=0x42`,
     `FRM_PROCESSING=1`, `cmdst=0x4`), also fixing the `u32` overflow in `p->rcv_num = 0x7fffffff`
     * `51` (`gs101_drm_dpp.c:55`, `cal/dpp_reg.c:958`) and updating `disp_te_pri_on` in
     `gs101-pinctrl.dtsi` (`0xf` -> `0x2`) once DTB changes are authorized.
