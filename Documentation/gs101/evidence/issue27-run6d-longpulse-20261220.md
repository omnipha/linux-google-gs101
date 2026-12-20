# Issue #27 Run 6d (`longpulse`) Result: Negative (2026-12-20)

Follow-up to [issue27-run6c-pwrcycle-20261220.md](issue27-run6c-pwrcycle-20261220.md),
[issue27-runs-1-6b-consolidated-20261220.md](issue27-runs-1-6b-consolidated-20261220.md),
and [issue27-next-experiment-plan-20261220.md](issue27-next-experiment-plan-20261220.md)
(section 6 contingency **6d**). Executed under supervisor authorization (2026-12-20 12:05 CET);
pre-flight comment posted **before** arming the watchdog:
[issue #27 comment 7885595181](https://github.com/omnipha/linux-google-gs101/issues/27#issuecomment-7885595181).

**Verdict: NEGATIVE (hypothesis refuted).** Extending the `gpp24-1` reset-low pulse from `5 ms`
to `50 ms` (`reset_low_ms=50`, `post_reset_ms=120`, `pwr_cycle_ms=0`, no power cycle) before LP
init does **not** restore 60 Hz TE on `gpp0-3`. No further variant (`6e` or later) was run in this
session.

---

## 1. Run Inputs & Guardrail State

| Item | Value |
|---|---|
| Repo commit at start | `f040f28a6` (`main == origin/main`, clean tree) |
| Device / boot | `mb010`, `slot_a`, kernel `7.3.0-rc6-gs101 #39`, `CmaTotal: 98304 kB`, boot `49aa7386-5aa8-4222-bbeb-93a53114b06d` (up since 2026-12-20 11:56:41 CET) |
| `OUTDIR` | `/home/user/wdt-proof/issue27-run6d-longpulse-20261220` |
| Launcher | [`Documentation/gs101/tests/run6-isoreset.sh`](../tests/run6-isoreset.sh) `longpulse` |
| `phy-gs101-mipi-dsim.ko` | `82f8edf5475acd37891660f4dd0e3af5a40ab2192cd0d65b8ec9f4b154981b97` (quarantined staging) |
| `drm_dma_helper.ko` | `b411c46d6e5f0cdb0ed575faf820ba2ab6b7869f91926ad670ee960ead311f20` (`cand27b-images`) |
| `panel-samsung-s6e3hc3.ko` | `21fab3484f48c75884c7ebd5489eff27463dafb69ac9745c4be3fda36b2228f2` (`cand27j-matrix`, args: `handoff=0 init_lpm=1 tear_on_late=1 reset_low_ms=50 post_reset_ms=120`) |
| `gs101-drm.ko` | `38edc4ef4928b98bb494b6302042fb5e01ea47b46ebf0a770cbb642525f86a2b` (`cand27j-matrix`, args: `dsim_dbg=1 te_func=2 dsim_regsnap=1`) |
| Single variable vs run 6b | `reset_low_ms=50` (run 6b: `5 ms`; `pwr_cycle_ms=0` unchanged, no power cycle) |
| Module set vs run 6c | Identical 4 modules and SHA-256 hashes (offline ABI verified PASS against `gs101-build-cand27j`) |
| Watchdog | `wdt-harness.py` armed `12:11:48` (`SETTIMEOUT(120)` -> `EINVAL`, accepted `GETTIMEOUT=87 s`, pet `10 s`, fsynced snapshot `5 s`) **before** any display module load |
| Confounders | None (no power-key press, no phosh restart, no thermal event, no kmsg overrun/`EPIPE`) |
| Raw log (committed) | [issue27-run6-longpulse-20261220.log](issue27-run6-longpulse-20261220.log) |
| Uncommitted harness streams | `kmsg-stream.log` `9872fcf89e1089d7a33b49d28cd2e7dfe07476ad67ee9064346a6ad92dc087fb`, `dmesg-snap.txt` `2307f1a66caca20b1937c5550677afd2e052e25a8bb571acdbf50702c97791c0` |

`RUN-DONE` was written at `12:16:11 CET`. The hardware watchdog did not fire and no freeze
occurred during the run.

---

## 2. Measured Results

| Check | Result |
|---|---|
| `te-probe before-modules` (`12:11:49`) | `gpp0-3` `CON(0x2)`, `509 DAT=0x0 / 491 DAT=0x1`, **`360 edges / 3 s`** (60 Hz); `gpp0-4` `0 edges` (`1000 DAT=0x0`) |
| `prepare:` (`1051.852646 s`) | **`vddd 1200000 uV -> 1200000 uV, reset=yes (low 50 ms, post 120 ms, pwr_cycle 0 ms) init=yes (pre_sleep_out 0 ms)`** |
| `prepare:` -> first DCS (`0x0a` PPS) | `1051.852646 -> 1052.036064 = 183.4 ms` (`5 ms` high + `50 ms` low + `120 ms` post-reset + overhead; +`45 ms` vs run 6c's `138 ms`, matching `50 - 5 ms`) |
| Init stream (`0x0a`, `0x9d`, `0x11`, `123.9 ms`, `0xf0`..`0x53`, `0x29`), all LP | All 19 packets + `0x29` `tx done` with `ls1=0x0` (20 `tx done` total, including late `0x35` completion below) |
| Late `0x35` (`1052.161010 s`) | `tx pre` `ls1=0x0` -> `tx done` **`ls1=0x6000000` (`CMD_LOCK`) immediately** |
| `0x51` in `enable()` + 4 bl-test writes | **6 x `ph timeout`** (2 modeset + 4 bl-test, PH FIFO `1 -> 6`), `te_edges=0`, `te_high=0/2500`, `cmd_lock=2500/2500`, `failed to enable backlight: -110`, sysfs `rc=1` (`ETIMEDOUT`) |
| `DSIM_CMD_STATUS` (`cmdst`, `dsi+0x8c`) | `0x0` at `dump[power_on]`, **`0x20`** at all 12 `ph_timeout` / `ph_timeout+50ms` dumps (note: runs 5, 6b, and 6c logged `cmdst=0x0`; bit 5 is not named in `regs-dsim.h`, which only defines `ABNORMAL_CAUSE_ST_GET` bits `[7:0]`) |
| `te-probe after-modeset` (`12:15:31`) | `gpp0-3` `CON(0x2)`, `1000 DAT=0x0`, **`0 edges / 3 s`**; `gpp0-4` `0 edges` |
| `run6-steps.txt` (`12:15:49`) | `te[baseline] gpp0-3 3 s: 0 edges` |
| `flush: start` (`1052.691307 s`) | `ret=0 gcon=0x133 trig=0x3061 shd=0x80100000 pend=0x0 fcnt=0` |
| `vblank` / `flip_done` timeouts | `1` / `0` (`[CRTC:61:gs101-decon0] vblank wait timed out` at `1053.700535 s`) |
| DECON / DPP / DSIM IRQs (after modeset / end) | `decon-fs=0`, `decon-fd=0`, `decon-ext=0`, all `dpp=0`, `1c2c0000.dsi=48` (end: `52`; vs run 6c `52` / `56`) |
| `IDMA deadlock` | Not reached (no frame started) |
| `dsim_regsnap` (144 lines) | **0 diff vs run 6c**; same `pre_init` vs `post_init` diffs (`dphy+2e0/2e8/2ec`, `dsi+010/01c/034/04c/050/054/064/084/088/08c`, `dsi+08c=0x4` pre-init) |
| Slots (`gs101-bootctrl status`) | Unchanged: `active_slot=_a` (`030e0000`, `successful=1`), `slot_b` (`03020000`, `successful=1`) |

*(Note: `dmesg-delta-backlight.txt` captured only `1` line — the final `ph timeout` — so
`run.log` printed `bl dmesg delta lines: 1, -110: 0`. All 4 bl-test `ph timeout` sequences were
captured directly in `kmsg-stream.log`, matching the 4 `rc=1` sysfs writes.)*

---

## 3. Interpretation

1. **The longer reset-low pulse hypothesis is refuted.** `reset_low_ms=50` (+`45 ms` confirmed in
   the `prepare:` -> `PPS` delta) did not preserve 60 Hz TE after modeset. The failure path matches
   runs 5 (`post_reset_ms=10`), 6b (`post_reset_ms=120`), and 6c (`pwr_cycle_ms=200`): all init
   packets through `0x29` complete with `ls1=0x0`, late `0x35` immediately latches `CMD_LOCK`
   (`ls1=0x6000000`), `0x51` hits `6 x ph timeout` with `te_edges=0`, `vblank wait timed out`, and
   `0` DECON/DPP IRQs.
2. **Minor recorded delta vs runs 5/6b/6c:** `DSIM_CMD_STATUS` (`cmdst`) read `0x20` at all
   `ph_timeout` dumps (vs `0x0` previously), and `1c2c0000.dsi` IRQs were `48 -> 52` (vs
   `52 -> 56` in run 6c). The root-cause significance of bit 5 is unknown from `regs-dsim.h`;
   it is recorded here for completeness.
3. **Updated matrix status (runs 1–6d):**
   - Refuted as sole cause: `te_defer` (1), `gpp0-3` mux alone (3), `post_reset_ms=120` (6b),
     `pwr_cycle_ms=200` on `vci`/`vddd` (6c), `reset_low_ms=50` (6d).
   - Proven working: `gpp0-3` at func `0x2` is the real TE line (2), DECON/DSIM run 610+ frames
     when bootloader TE is kept (4), our LP init content does not kill TE (6a).
   - Remaining untested contingencies (each requiring separate supervisor authorization in a future
     session): `6e` (`presleep`: `post_reset_ms=10 pre_sleep_out_ms=120`), `vddi`
     (`s2mpg11_bucka`) / ELVDD/ELVSS power sequencing, `PPS`-vs-`0x11` ordering, and the non-PHY
     DSIM link SFR diffs (`UNDERRUN_CTRL`, `CONFIG.EOTP_EN`, `SFR_CTRL`, `CMD_TE_CTRL0/1`), plus
     the separate open `IDMA deadlock` bug from run 6a.

---

## 4. Return to `simpledrm` & Session Stop

Per supervisor order step 4 (negative result):
- Display modules are **not** unloaded with `rmmod` (avoiding the 2026-12-19 07:07 freeze).
- This evidence file and raw log are committed, pushed to `origin/main`, and posted in issue
  `#27` **before** rebooting.
- One orderly `systemctl reboot` is issued immediately afterwards (with `wdt-harness.py` still
  petting at `87 s` and no extra timed rollback unit armed) so `mb010` returns cleanly to
  quarantined kernel `#39` `simpledrm`. Post-reboot desktop confirmation is handled externally by
  the supervisor.
- Session ends here; no `6e` or further variant is started.
