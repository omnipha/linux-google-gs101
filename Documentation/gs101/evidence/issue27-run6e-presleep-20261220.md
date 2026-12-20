# Issue #27 Run 6e (`presleep`) Result: Negative (2026-12-20)

Follow-up to [issue27-run6d-longpulse-20261220.md](issue27-run6d-longpulse-20261220.md),
[issue27-run6c-pwrcycle-20261220.md](issue27-run6c-pwrcycle-20261220.md),
[issue27-runs-1-6b-consolidated-20261220.md](issue27-runs-1-6b-consolidated-20261220.md),
and [issue27-next-experiment-plan-20261220.md](issue27-next-experiment-plan-20261220.md)
(section 6 contingency **6e**). Executed under supervisor GO (2026-12-20 ~12:31 CET); pre-flight
comment posted **before** arming the watchdog:
[issue #27 comment 7885970478](https://github.com/omnipha/linux-google-gs101/issues/27#issuecomment-7885970478).

**Verdict: NEGATIVE (hypothesis refuted).** Moving the `120 ms` wait between `PPS_DSC_EN` (`0x9d`)
and `EXIT_SLEEP_MODE` (`0x11`) (`post_reset_ms=10`, `pre_sleep_out_ms=120`, `reset_low_ms=5`,
`pwr_cycle_ms=0`, no power cycle) does **not** restore 60 Hz TE on `gpp0-3`. This completes the
single-variable matrix (`6c`/`6d`/`6e`); no further variant or DSIM SFR edit was run in this
session.

---

## 1. Run Inputs & Guardrail State

| Item | Value |
|---|---|
| Repo commit at start | `c43f54ccf` (`main == origin/main`, clean tree) |
| Device / boot | `mb010`, `slot_a`, kernel `7.3.0-rc6-gs101 #39`, `CmaTotal: 98304 kB` (`CmaFree: 85912 kB`), boot `a1aa2396-1fa8-4433-b20f-4025a5773e7b` (up since 2026-12-20 12:22 CET) |
| `OUTDIR` | `/home/user/wdt-proof/issue27-run6e-presleep-20261220` |
| Launcher | [`Documentation/gs101/tests/run6-isoreset.sh`](../tests/run6-isoreset.sh) `presleep` (preset already existed; no launcher edit and no driver rebuild) |
| `phy-gs101-mipi-dsim.ko` | `82f8edf5475acd37891660f4dd0e3af5a40ab2192cd0d65b8ec9f4b154981b97` (quarantined staging) |
| `drm_dma_helper.ko` | `b411c46d6e5f0cdb0ed575faf820ba2ab6b7869f91926ad670ee960ead311f20` (`cand27b-images`) |
| `panel-samsung-s6e3hc3.ko` | `21fab3484f48c75884c7ebd5489eff27463dafb69ac9745c4be3fda36b2228f2` (`cand27j-matrix`, args: `handoff=0 init_lpm=1 tear_on_late=1 post_reset_ms=10 pre_sleep_out_ms=120`) |
| `gs101-drm.ko` | `38edc4ef4928b98bb494b6302042fb5e01ea47b46ebf0a770cbb642525f86a2b` (`cand27j-matrix`, args: `dsim_dbg=1 te_func=2 dsim_regsnap=1`) |
| Single variable vs run 5 / 6b | `post_reset_ms=10 pre_sleep_out_ms=120` (no power cycle, `pwr_cycle_ms=0`, `reset_low_ms=5`) |
| Module set vs run 6d | Identical 4 modules and SHA-256 hashes (offline ABI verified PASS via `verify-module-abi.py` against `/home/user/gs101-build-cand27j`, `missing=0 bad_kcfi=0`) |
| Watchdog | `wdt-harness.py` armed `12:36:45` (`pid=10918`, `SETTIMEOUT(120)` -> `EINVAL`, accepted `GETTIMEOUT=87 s`, pet `10 s`, fsynced snapshot `5 s`) **before** any display module load |
| Confounders | None (no power-key press, no phosh restart, no thermal event, no kmsg overrun/`EPIPE`). `phoc` idle-blanked `connector Unknown-1` at `12:27:42 CET` prior to the run, while `te-probe before-modules` still measured `357 edges / 3 s` (60 Hz) on `gpp0-3`. |
| Raw log (committed) | [issue27-run6-presleep-20261220.log](issue27-run6-presleep-20261220.log) |
| Uncommitted harness streams | `kmsg-stream.log` `9b103480401640e8f934090f2cb19d81906d51f571b1687004740cee0e3d506b`, `dmesg-snap.txt` `f4cb1d1852bf852e82f979027c69f5c40aaa7c1a3e597bd80497b6d1caaada5e` |

`RUN-DONE` was written at `12:41:08.536 CET`. The hardware watchdog did not fire and no freeze
occurred during the run.

---

## 2. Measured Results

| Check | Result |
|---|---|
| `te-probe before-modules` (`12:36:46`) | `gpp0-3` `CON(0x2)`, `486 DAT=0x0 / 514 DAT=0x1`, **`357 edges / 3 s`** (60 Hz); `gpp0-4` `0 edges` (`1000 DAT=0x0`) |
| `prepare:` (`994.609413 s`) | **`vddd 1200000 uV -> 1200000 uV, reset=yes (low 5 ms, post 10 ms, pwr_cycle 0 ms) init=yes (pre_sleep_out 120 ms)`** |
| Timing deltas | `prepare:` -> first DCS (`0x0a` PPS `tx pre`): `994.609413 -> 994.629801` = **`20.4 ms`** (`5 ms` high + `5 ms` low + `10 ms` post-reset + overhead); `0x9d` `tx done` -> `0x11` `tx pre`: `994.629964 -> 994.750949` = **`121.0 ms`** (confirms `pre_sleep_out_ms=120`); `0x11` `tx done` -> `0xf0` `tx pre`: `994.751030 -> 994.874685` = **`123.7 ms`** |
| Init stream (`0x0a`, `0x9d`, `0x11`, `0xf0`..`0x53`, `0x29`), all LP | 18 init packets + `0x29` `tx done` with `ls1=0x0` (19 `tx done` with `ls1=0x0`; 20 `tx done` total including late `0x35`, `tx_pre=26`, `ph_timeout=6`) |
| Late `0x35` (`994.876084 s`) | `tx pre` `ls1=0x0` -> `tx done` **`ls1=0x6000000` (`CMD_LOCK`) immediately** |
| `0x51` in `enable()` + 4 bl-test writes | **6 x `ph timeout`** (2 modeset + 4 bl-test, PH FIFO `1 -> 6`), `te_edges=0`, `te_high=0/2500`, `cmd_lock=2500/2500`, `failed to enable backlight: -110`, sysfs `rc=1` (`ETIMEDOUT`) |
| `DSIM_CMD_STATUS` (`cmdst`, `dsi+0x8c`) | **`0x0`** at all 13 `dump[...]` lines (`power_on` + 12 `ph_timeout`/`ph_timeout+50ms`) and all 6 `dsim0 ph timeout` lines (matches runs 5/6b/6c; run 6d logged `0x20`) |
| `te-probe after-modeset` (`12:40:28`) | `gpp0-3` `CON(0x2)`, `1000 DAT=0x0`, **`0 edges / 3 s`**; `gpp0-4` `0 edges` |
| `run6-steps.txt` (`12:40:44–12:40:47`) | `te[baseline] gpp0-3 3 s: 0 edges` |
| `flush: start` (`995.405802 s`) | `ret=0 gcon=0x133 trig=0x3061 shd=0x80100000 pend=0x0 fcnt=0` |
| `vblank` / `flip_done` timeouts | `1` / `0` (`[CRTC:61:gs101-decon0] vblank wait timed out` at `996.430736 s`) |
| DECON / DPP / DSIM IRQs (after modeset / end) | `decon-fs=0`, `decon-fd=0`, `decon-ext=0`, all `dpp=0`, `1c2c0000.dsi=48` (end: `52`; matches run 6d) |
| `IDMA deadlock` | Not reached (no frame started) |
| `dsim_regsnap` (72 `pre_init` + 72 `post_init` = 144 lines) | `post_init` **0 diff** vs runs 6c and 6d; `pre_init` differed from 6c/6d at two registers: `dsi+050` (`0x61000000` vs `0x61400000`) and `dsi+08c` (`0x0` vs `0x4`). Same `pre_init` vs `post_init` diffs (`dphy+2e0/2e8/2ec`, `dsi+010/01c/034/04c/050/054/064/084/088`). |
| Slots (`gs101-bootctrl status`) | Unchanged: `active_slot=_a` (`030e0000`, `successful=1`), `slot_b` (`03020000`, `successful=1`) |

*(Note: `dmesg-delta-backlight.txt` was 0 bytes, so `run.log` printed `bl dmesg delta lines: 0, -110: 0`. All 4 bl-test `ph timeout` sequences were captured directly in `kmsg-stream.log`, matching the 4 `rc=1` sysfs writes.)*

---

## 3. Interpretation

1. **The `pre_sleep_out_ms=120` hypothesis is refuted.** Waiting `120 ms` between `PPS_DSC_EN`
   (`0x9d`) and `EXIT_SLEEP_MODE` (`0x11`) (verified at `121.0 ms`, with `prepare:` -> `0x0a` at
   `20.4 ms` and no power cycle) reproduces the exact same failure signature as runs 5, 6b, 6c,
   and 6d: LP init through `0x29` finishes with `ls1=0x0`, late `0x35` immediately latches
   `CMD_LOCK` (`ls1=0x6000000`), `0x51` hits `6 x ph timeout` with `te_edges=0`, `vblank wait
   timed out`, and `0` DECON/DPP IRQs.
2. **Recorded deltas vs run 6d:**
   - `DSIM_CMD_STATUS` (`cmdst`, `dsi+0x8c`) returned to `0x0` at all `ph_timeout` dumps (as in
     runs 5/6b/6c), so run 6d's `0x20` did not repeat here.
   - `regsnap[pre_init]` showed `dsi+050=0x61000000` (vs `0x61400000` in 6c/6d) and
     `dsi+08c=0x0` (vs `0x4` in 6c/6d), while `regsnap[post_init]` remained byte-identical across
     runs 6c, 6d, and 6e (`0` diff).
3. **Single-variable reset matrix closed (runs 1–6e):**
   - Refuted as sole cause: `te_defer` (1), `gpp0-3` mux alone (3), `post_reset_ms=120` (6b),
     `pwr_cycle_ms=200` on `vci`/`vddd` (6c), `reset_low_ms=50` (6d), `pre_sleep_out_ms=120`
     (6e).
   - Proven working: `gpp0-3` at func `0x2` is the real TE line (2), DECON/DSIM run 610+ frames
     when bootloader TE is kept (4), our LP init content does not kill TE (6a).
   - Next decision (supervisor, separate authorization): isolate the remaining non-reset diffs per
     plan section 6.3 (`vddi`/ELVDD/ELVSS supply sequencing, `PPS` vs `0x11` ordering, and the
     four non-PHY DSIM link SFR diffs: `UNDERRUN_CTRL`, `CONFIG.EOTP_EN`, `SFR_CTRL`,
     `CMD_TE_CTRL0/1`), plus the separate open `IDMA deadlock` bug from run 6a once TE survives.

---

## 4. Return to `simpledrm` & Session Stop

Per assignment sequence steps 3–4 (negative result):
- Display modules are **not** unloaded with `rmmod` (avoiding the 2026-12-19 07:07 freeze).
- This evidence file and raw log are committed, pushed to `origin/main`, and posted in issue
  `#27` **before** rebooting.
- Exactly **one** orderly `sudo -n systemctl reboot` is issued immediately afterwards (with
  `wdt-harness.py` still petting at `87 s` and no extra timed rollback unit armed) so `mb010`
  returns cleanly to quarantined kernel `#39` `simpledrm`.
- Session ends after the reboot is issued; no `6f`/`6g`, no further variant, and no DSIM SFR
  edits were performed.
