# Issue #27 Run 6c (`pwrcycle`) Result: Negative (2026-12-20)

Follow-up to [issue27-runs-1-6b-consolidated-20261220.md](issue27-runs-1-6b-consolidated-20261220.md)
and [issue27-next-experiment-plan-20261220.md](issue27-next-experiment-plan-20261220.md).
Executed under supervisor authorization (2026-12-20 11:45 CET); pre-flight comment posted **before**
arming the watchdog:
[issue #27 comment 7885243746](https://github.com/omnipha/linux-google-gs101/issues/27#issuecomment-7885243746).

**Verdict: NEGATIVE (hypothesis refuted).** Cold power-cycling `vci` (`s2mpg10_ldo22m`) and
`vddd` (`s2mpg10_ldo28m`) off for `200 ms` with reset held low (`vci_on=0 vddd_on=0` confirmed)
before the `5/5/120 ms` reset pulse and LP init does **not** restore 60 Hz TE on `gpp0-3`. No
further variant (`6d`/`6e`) was run in this session.

---

## 1. Run Inputs & Guardrail State

| Item | Value |
|---|---|
| Repo commit at start | `b5d6c8492` (`main == origin/main`, clean tree) |
| Device / boot | `mb010`, `slot_a`, kernel `7.3.0-rc6-gs101 #39`, `CmaTotal: 98304 kB`, boot `017c19f7` (up since 2026-12-20 11:27 CET) |
| `OUTDIR` | `/home/user/wdt-proof/issue27-run6c-pwrcycle-20261220` |
| Launcher | [`Documentation/gs101/tests/run6-isoreset.sh`](../tests/run6-isoreset.sh) `pwrcycle` |
| `phy-gs101-mipi-dsim.ko` | `82f8edf5475acd37891660f4dd0e3af5a40ab2192cd0d65b8ec9f4b154981b97` |
| `drm_dma_helper.ko` | `b411c46d6e5f0cdb0ed575faf820ba2ab6b7869f91926ad670ee960ead311f20` |
| `panel-samsung-s6e3hc3.ko` | `21fab3484f48c75884c7ebd5489eff27463dafb69ac9745c4be3fda36b2228f2` (`cand27j-matrix`, args: `handoff=0 init_lpm=1 tear_on_late=1 pwr_cycle_ms=200 post_reset_ms=120`) |
| `gs101-drm.ko` | `38edc4ef4928b98bb494b6302042fb5e01ea47b46ebf0a770cbb642525f86a2b` (`cand27j-matrix`, args: `dsim_dbg=1 te_func=2 dsim_regsnap=1`) |
| Single variable vs run 6b | `pwr_cycle_ms=200` (run 6b: `0`) |
| Watchdog | `wdt-harness.py` armed `11:46:02` (`SETTIMEOUT(120)` -> `EINVAL`, accepted `GETTIMEOUT=87 s`, pet `10 s`, fsynced snapshot `5 s`) **before** any display module load |
| Confounders | None (no power-key press or phosh restart during window) |
| Raw log (committed) | [issue27-run6-pwrcycle-20261220.log](issue27-run6-pwrcycle-20261220.log) |
| Uncommitted harness streams | `kmsg-stream.log` `b37d4ce904419193152fae2a8fdcccf1c80e558ddb6762d12ca5de251c4b1333`, `dmesg-snap.txt` `6bec593dbefa594095a8bf681694425c5f6c0faa6e8dc6e242664b0975ebb0e2` |

`RUN-DONE` was written at `11:50:30 CET`. The hardware watchdog did not fire and no freeze
occurred during the run.

---

## 2. Measured Results

| Check | Result |
|---|---|
| `te-probe before-modules` (`11:46:03`) | `gpp0-3` `CON(0x2)`, `496 DAT=0x0 / 504 DAT=0x1`, **`360 edges / 3 s`** (60 Hz); `gpp0-4` `1 edge` |
| `prepare:` (`1288.475107 s`) | `vddd 1200000 uV -> 1200000 uV, reset=yes (low 5 ms, post 120 ms, pwr_cycle 200 ms) init=yes (pre_sleep_out 0 ms)` |
| `pwr_cycle:` (`1288.710352 s`) | **`off 200 ms (during off: vci_on=0 vddd_on=0), back on, reset next`** (confirms both rails actually dropped) |
| Reset release -> first DCS (`PPS`) | `1288.710 -> 1288.848 = 138 ms` (5 ms high + 5 ms low + 120 ms post-reset + overhead) |
| Init stream (`0x0a`, `0x9d`, `0x11`, 124 ms, `0xf0`..`0x53`, `0x29`), all LP | Every packet `tx done`, `ls1=0x0` up to and including `0x35` pre-check |
| Late `0x35` (`1288.972845 s`) | `tx done`, **`ls1=0x6000000` (`CMD_LOCK`) immediately** |
| `0x51` in `enable()` + 4 bl-test writes | **6 x `ph timeout`** (2 modeset + 4 bl-test, PH FIFO `1 -> 6`), `te_edges=0`, `cmd_lock=2500/2500`, `failed to enable backlight: -110`, sysfs `rc=1` (`ETIMEDOUT`) |
| `te-probe after-modeset` (`11:49:51`) | `gpp0-3` `CON(0x2)`, `1000 DAT=0x0`, **`0 edges / 3 s`** |
| `run6-steps.txt` (`11:50:08`) | `te[baseline] gpp0-3 3 s: 0 edges` |
| `flush: start` (`1289.515133 s`) | `ret=0 gcon=0x133 trig=0x3061 shd=0x80100000 pend=0x0 fcnt=0` |
| `vblank` / `flip_done` timeouts | `1` / `0` (`[CRTC:61:gs101-decon0] vblank wait timed out` at `1290.516326 s`) |
| DECON / DPP / DSIM IRQs (after modeset / end) | `decon-fs=0`, `decon-fd=0`, `decon-ext=0`, all `dpp=0`, `1c2c0000.dsi=52` (end: `56`) |
| `IDMA deadlock` | Not reached (no frame started) |
| `dsim_regsnap` diff (`pre_init` vs `post_init`) | Identical pattern to runs 5 and 6a: D-PHY bias/PLL/MC/MD timings match bootloader; only `dphy+2e0/2e8/2ec` and `dsi+010/01c/034/04c/050/054/064/084/088/08c` differ (`dsi+08c=0x4` pre-init) |
| Slots (`gs101-bootctrl status`) | Unchanged: `active_slot=_a` (`030e0000`, `successful=1`), `slot_b` (`03020000`, `successful=1`) |

*(Note: `run.log` printed `bl dmesg delta lines: 0` because `dmesg-delta-backlight.txt` was 0 bytes,
mirroring run 5; the 4 bl-test `ph timeout` lines were captured directly in `kmsg-stream.log`.)*

---

## 3. Interpretation

1. **The cold power-cycle hypothesis is refuted.** `vci_on=0 vddd_on=0` proves both modeled panel
   supplies were turned off for `200 ms`, yet the post-reset failure signature is byte-for-byte
   identical to runs 5 (`post_reset_ms=10`) and 6b (`post_reset_ms=120`).
2. **Updated matrix status (runs 1–6c):**
   - Refuted as sole cause: `te_defer` (1), `gpp0-3` mux alone (3), `post_reset_ms=120` (6b),
     `pwr_cycle_ms=200` on `vci`/`vddd` (6c).
   - Proven working: `gpp0-3` at func `0x2` is the real TE line (2), DECON/DSIM run 610+ frames
     when bootloader TE is kept (4), our LP init content does not kill TE (6a).
   - Still untested (requiring separate supervisor start in future sessions): `6d` (`longpulse`:
     `reset_low_ms=50 post_reset_ms=120`), `6e` (`presleep`: `post_reset_ms=10
     pre_sleep_out_ms=120`), `vddi` (`s2mpg11_bucka`) / ELVDD/ELVSS power sequencing, `PPS`-vs-`0x11`
     ordering, and the non-PHY DSIM link SFR diffs (`UNDERRUN_CTRL`, `CONFIG.EOTP_EN`, `SFR_CTRL`,
     `CMD_TE_CTRL0/1`), plus the separate open `IDMA deadlock` bug from run 6a.

---

## 4. Return to `simpledrm` & Session Stop

Per supervisor order step 4 (negative result):
- Display modules are **not** unloaded with `rmmod` (avoiding the 2026-12-19 07:07 freeze).
- This evidence file and raw log are committed, pushed to `origin/main`, and summarized in issue
  `#27` **before** rebooting.
- One orderly `systemctl reboot` is issued immediately afterwards (with `wdt-harness.py` still
  petting at `87 s` and no extra timed rollback unit armed) so `mb010` returns cleanly to
  quarantined kernel `#39` `simpledrm`. Because this CLI session runs on `mb010` itself,
  post-reboot desktop confirmation must be checked externally once boot completes.
- Session ends here; no `6d`/`6e` run is started.
