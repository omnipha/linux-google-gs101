# Issue #27 Run 6f (`blsfr`) Result: Negative (2026-12-20)

Follow-up to [issue27-sfr-isolation-analysis-20261220.md](issue27-sfr-isolation-analysis-20261220.md)
(section 3, `cand27k-blsfr`), [issue27-run6e-presleep-20261220.md](issue27-run6e-presleep-20261220.md),
[issue27-run6d-longpulse-20261220.md](issue27-run6d-longpulse-20261220.md), and
[issue27-run6c-pwrcycle-20261220.md](issue27-run6c-pwrcycle-20261220.md). Executed under supervisor
GO (2026-12-20); pre-flight comment posted **before** arming the watchdog:
[issue #27 comment 7886505179](https://github.com/omnipha/linux-google-gs101/issues/27#issuecomment-7886505179).

**Verdict: NEGATIVE (hypothesis refuted).** Aligning all four non-PHY DSIM link SFRs to the
bootloader (`dsim_bl_sfr=0xf`: `EOTP_EN=1`, `SFR_CTRL=0x3`, `UNDERRUN_CTRL=0x1f09`,
`CMD_TE_CTRL0/1=0x56/0x33eb3b26`) in HS mode (`init_lpm=0`, `esc=0x1400000`) with full
`regsnap[post_init]` parity does **not** restore 60 Hz TE on `gpp0-3`. No further variant (`6g`)
was run in this session.

---

## 1. Run Inputs & Guardrail State

| Item | Value |
|---|---|
| Repo commit at start | `42b78fcb3` (`main == origin/main`, clean tree) |
| Device / boot | `mb010`, `slot_a`, kernel `7.3.0-rc6-gs101 #39`, `CmaTotal: 98304 kB` (`CmaFree: 85912 kB`), `simpledrm` on `card0` (`card1` = `panfrost`), boot `36af2c76-5d2d-494b-bbc3-40b2208e2ff6` (up 28 min at launch) |
| `OUTDIR` | `/home/user/wdt-proof/issue27-run6f-blsfr-20261220` |
| Launcher | [`Documentation/gs101/tests/run6-isoreset.sh`](../tests/run6-isoreset.sh) `blsfr` |
| `phy-gs101-mipi-dsim.ko` | `82f8edf5475acd37891660f4dd0e3af5a40ab2192cd0d65b8ec9f4b154981b97` (quarantined staging `.ko.zst`) |
| `drm_dma_helper.ko` | `b411c46d6e5f0cdb0ed575faf820ba2ab6b7869f91926ad670ee960ead311f20` (`/home/user/cand27b-images/`) |
| `panel-samsung-s6e3hc3.ko` | `21fab3484f48c75884c7ebd5489eff27463dafb69ac9745c4be3fda36b2228f2` (`/home/user/cand27k-blsfr/`, args: `handoff=0 init_lpm=0 tear_on_late=1 post_reset_ms=10`) |
| `gs101-drm.ko` | `930330d88c7900f2afb91c1eafda7da44db13b7fd160411cc7e2eef3a9140369` (`/home/user/cand27k-blsfr/`, args: `dsim_dbg=1 te_func=2 dsim_regsnap=1 dsim_bl_sfr=0xf`) |
| Single variable (vs run 3) | `dsim_bl_sfr=0xf` (`0x1=eotp 0x2=shadow 0x4=underrun 0x8=te_ctrl`) with HS `init_lpm=0` (panel args as run 3) |
| ABI verification | `verify-module-abi.py` PASS against `/home/user/gs101-build-cand27k` (`missing=0 bad_kcfi=0`, recorded in `42b78fcb3`) |
| Watchdog | `wdt-harness.py` armed `13:15:20` (`pid=17173`, `SETTIMEOUT(120)` -> `EINVAL`, accepted `GETTIMEOUT=87 s`, pet `10 s`, fsynced snapshot `5 s`) **before** any display module load |
| Confounders | None (`0` matches in `kmsg-stream.log` for `KEY_POWER`/power-key/`phosh`/thermal/overrun/`EPIPE`; `/sys/fs/pstore` empty; `te-probe before-modules` measured `361 edges / 3 s`). |
| Raw log (committed) | [issue27-run6-blsfr-20261220.log](issue27-run6-blsfr-20261220.log) |
| Uncommitted harness streams | `kmsg-stream.log` `72a7bf7d1fee6d24442ccc0b39f87e2bd4b19648d533082c167911ffe2608b3b`, `dmesg-snap.txt` `ed97cfdd624761cc6f86be7374ee6af152df0075d9a1f550fcfaff106aac0e65` |

`RUN-DONE` was written at `13:19:42.622 CET`. The hardware watchdog did not fire and no freeze
occurred during the run.

---

## 2. Measured Results vs Falsifiable Criteria

| Check | Result |
|---|---|
| `te-probe before-modules` (`13:15:21`) | `gpp0-3` `CON(0x2)`, `489 DAT=0x0 / 511 DAT=0x1`, **`361 edges / 3 s`** (60 Hz); `gpp0-4` `0 edges` (`1000 DAT=0x0`) |
| `dsim_bl_sfr` log (`1801.200470 s`) | `dsim_bl_sfr: mask=0xf (eotp=1 shadow=1 underrun=1 te_ctrl=1)` |
| `regsnap[post_init]` parity (72 `pre_init` + 72 `post_init` lines) | **CONFIRMED:** `UNDERRUN_CTRL` (`dsi+034`) = **`0x1f09`**, `DSIM_CONFIG` (`dsi+04c`, `EOTP_EN=1`) = **`0x04887cff`**, `SFR_CTRL` (`dsi+064`) = **`0x3`**, `CMD_TE_CTRL0` (`dsi+084`) = **`0x56`**, `CMD_TE_CTRL1` (`dsi+088`) = **`0x33eb3b26`**, `DSIM_ESCMODE` (`dsi+02c`) = **`0x1400000`**. All 5 SFRs + `ESCMODE` match `regsnap[pre_init]`. Only runtime/PHY/IRQ lines differed vs `pre_init`: `dphy+2e0`, `dsi+010` (`ls2=0x220`, `dphy=0x40f`), `dsi+050` (`intsrc`, `intmsk`), `dsi+080` (`dsi+08c`: `0x4 -> 0x0`). vs run 6e `post_init`: **exact 4 diffs** (`dsi+030`, `dsi+040`, `dsi+060`, `dsi+080`). |
| `quiesced` -> `te_func:` gap | `1791.157082 -> 1801.200453` = `10.04 s` (same class as run 6a's `~10.0 s` gap) |
| `prepare:` (`1801.202316 s`) | `vddd 1200000 uV -> 1200000 uV, reset=yes (low 5 ms, post 10 ms, pwr_cycle 0 ms) init=yes (pre_sleep_out 0 ms)` |
| Timing deltas | `prepare:` -> first DCS (`0x0a` PPS `tx pre`): `1801.202316 -> 1801.222615` = **`20.3 ms`**; `0x11` `tx done` -> `0xf0` `tx pre`: `1801.222719 -> 1801.343404` = **`120.7 ms`** |
| HS init stream (`0x0a`, `0x9d`, `0x11`, `0xf0`..`0x53`, `0x29`) | 18 init packets + `0x29` `tx done` with `ls1=0x0` (19 `tx done` with `ls1=0x0`; 20 `tx done` total including late `0x35`; `tx_pre=22` in modeset / `26` in `kmsg-stream.log`). `dphy=0x40f` on `0x0a` `tx pre`, `dphy=0x10f` from `0x9d` onward; `esc=0x1400000` on every `dump[...]`. |
| Late `0x35` (`1801.343905 s`) | `tx pre` `ls1=0x0` -> `tx done` (`1801.343923 s`) **`ls1=0x6000000` (`CMD_LOCK`) immediately** |
| `0x51` in `enable()` + 4 bl-test writes | **6 x `ph timeout`** (2 modeset + 4 bl-test, PH FIFO `1 -> 6`: `0x15107`..`0x65107`), `te_edges=0`, `te_high=0/2500`, `cmd_lock=2500/2500` on all 6, `failed to enable backlight: -110`, 4 sysfs writes `rc=1` (`Operation timed out`) |
| `DSIM_CMD_STATUS` (`cmdst`, `dsi+0x8c`) | **`0x0`** at all 13 `dump[...]` lines and all 6 `dsim0 ph timeout` lines (`cmd=0x0`) |
| `te-probe after-modeset` (`13:19:03`) | `gpp0-3` `CON(0x2)` (prior to `gpiomon` release), `1000 DAT=0x0`, **`0 edges / 3 s`**; `gpp0-4` `0 edges` |
| `run6-steps.txt` (`13:19:18–13:19:21`) | `te[baseline] gpp0-3 3 s: 0 edges` |
| `flush: start` (`1801.872004 s`) | `ret=0 gcon=0x133 trig=0x3061 shd=0x80100000 pend=0x0 fcnt=0` |
| `vblank` / `flip_done` timeouts | `1` / `0` (`[CRTC:61:gs101-decon0] vblank wait timed out` at `1802.895574 s`) |
| DECON / DPP / DSIM IRQs (after modeset / end) | `decon-fs=0`, `decon-fd=0`, `decon-ext=0`, all 6 DPP pairs `=0`, `1c2c0000.dsi=33` (end: `37`) |
| `IDMA deadlock` | Not reached (`0` mentions) |
| Slots (`gs101-bootctrl status`) | Unchanged: `active_slot=_a` (`030e0000`, `successful=1`), `slot_b` (`03020000`, `successful=1`) |

*(Note: `dmesg-delta-backlight.txt` captured `4` lines from the final bl-test timeout, `fifo=0x65107`, `-110: 0`; all 4 bl-test `ph timeout` sequences were captured in `kmsg-stream.log`, matching the 4 `rc=1` sysfs writes. `dphy+400` and `dphy+410` appear twice identically in each 72-line `regsnap` phase.)*

---

## 3. Interpretation

1. **All four non-PHY DSIM link SFR diffs are eliminated in one shot.** Even with verified
   `regsnap[post_init]` parity (`0x1f09` / `0x04887cff` / `0x3` / `0x56` / `0x33eb3b26`) and
   clean HS framing (`init_lpm=0`, `esc=0x1400000`, EoTp enabled), the reset panel still produces
   `0` TE edges after our init, late `0x35` immediately latches `CMD_LOCK` (`ls1=0x6000000`), and
   `0x51` hits `6 x ph timeout` with `0` DECON/DPP IRQs.
2. **Comparison to run 6e (`presleep`):** `post_init` differs at exactly the 4 expected SFR words
   (`dsi+030`, `dsi+040`, `dsi+060`, `dsi+080`), confirming `dsim_bl_sfr=0xf` took effect cleanly.
   `cmdst` stayed `0x0` (matching runs 5/6b/6c/6e).
3. **Next decision (supervisor, separate authorization):** Do **not** start `6g` in this session.
   Contingency `6g` (`0x9d, 0x01` before `PPS`, per `s6e3hc3-c10`/`s6e3hc4` ordering noted in
   `issue27-sfr-isolation-analysis-20261220.md` section 1.2) and/or inspecting the remaining panel
   init sequence vs stock `raven` capture await a separate GO.

---

## 4. Return to `simpledrm` & Session Stop

Per assignment step 6 (negative result):
- Display modules are **not** unloaded with `rmmod` (avoiding the 2026-12-19 07:07 freeze).
- This evidence file and raw log are committed, pushed to `origin/main`, and posted in issue
  `#27` **before** rebooting.
- Exactly **one** orderly `sudo -n systemctl reboot` is issued immediately afterwards (with
  `wdt-harness.py` still petting at `87 s` and no extra rollback timer/unit armed) so `mb010`
  returns cleanly to quarantined kernel `#39` `simpledrm`.
- Stopping here; no `6g` run started.
