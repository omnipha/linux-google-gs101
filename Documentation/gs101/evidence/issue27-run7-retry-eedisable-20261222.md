# Issue #27 Run 7 Retry (`eedisable`) Result: NEGATIVE (2026-12-22)

Valid retry of Run 7 ([issue27-run7-eedisable-20261222.md](issue27-run7-eedisable-20261222.md),
which was INCONCLUSIVE due to a `0`-edge `before-modules` TE baseline), executed under the
standing supervisor GO (`go-run7-retry-20261222-1845.md`) on a fresh boot of kernel `#39` with a
confirmed live TE baseline. Pre-flight comment posted **before** arming the watchdog:
[issue #27 comment 7961850796](https://github.com/omnipha/linux-google-gs101/issues/27#issuecomment-7961850796).

**Verdict: NEGATIVE (`stock_ee_disable=1` does not restore TE after panel reset/init).**

Before any display module loaded, `gpp0-3` showed a healthy 60 Hz TE signal:
- Manual gate probe (`18:59:04 CET`, uptime `471.65 s`): `CON(0x2)`, `490 DAT=0x0` / `510 DAT=0x1`,
  **`359 edges / 3 s`**.
- Launcher `te-probe before-modules` (`19:00:01 CET`, uptime `~528 s`): `500 DAT=0x0` /
  `500 DAT=0x1`, **`360 edges / 3 s`** (`CON(0x0)` only because `gpiomon` from the manual gate probe
  had left `gpp0-3` as input; DSIM re-selected `CON(0x2)` on power on).

All **6** new `stock_ee_disable` packets transmitted cleanly in LP (`tx done`, `ls1=0x0`) in exact
order inside the unlocked `0xF0` window. Late `0x35` immediately latched `CMD_LOCK`
(`ls1=0x6000000`), all **6** subsequent `0x51` writes (2 modeset + 4 bl-test) hit `ph timeout`
with `te_edges=0`, `te_high=0/2500`, `cmd_lock=2500/2500`, and `te-probe after-modeset`
(`19:03:41 CET`) measured **`0 edges / 3 s`** (`CON(0x2)`, `1000 DAT=0x0`).

This is a clean negative for the single variable `stock_ee_disable=1` (LP, vanilla DSIM SFRs)
vs Run 5 (`initlpm`). Per GO step 6, **no** 7b/7c or further variant is started; one orderly
recovery reboot back to `simpledrm` follows the commit and issue comment.

---

## 1. Run Inputs & Guardrail State

| Item | Value |
|---|---|
| Repo commit at start | `bf3b9abb2` (`main == origin/main`, clean tree) |
| Device / boot | `mb010`, `slot_a`, kernel `7.3.0-rc6-gs101 #39`, `CmaTotal: 98304 kB` (`CmaFree: 85912 kB`), `simpledrm` on `card1` (`card0` = `panfrost`), boot `7b97e030-066d-48c9-8d12-e2f5b06600b0` (up `8 min` at launch, `18:59:58 CET`) |
| `OUTDIR` | `/home/user/wdt-proof/issue27-run7-retry-eedisable-20261222` |
| Launcher | [`Documentation/gs101/tests/run6-isoreset.sh`](../tests/run6-isoreset.sh) `eedisable` |
| `phy-gs101-mipi-dsim.ko` | `82f8edf5475acd37891660f4dd0e3af5a40ab2192cd0d65b8ec9f4b154981b97` (quarantined staging `.ko.zst`, re-verified) |
| `drm_dma_helper.ko` | `b411c46d6e5f0cdb0ed575faf820ba2ab6b7869f91926ad670ee960ead311f20` (`/home/user/cand27b-images/`, re-verified) |
| `panel-samsung-s6e3hc3.ko` | `821c2b768326e42c5daf78f3af99be195879073be9f61e8031788a137ee0c74c` (`/home/user/cand27m-eedisable/`, re-verified; args: `handoff=0 init_lpm=1 tear_on_late=1 post_reset_ms=10 stock_ee_disable=1`) |
| `gs101-drm.ko` | `38edc4ef4928b98bb494b6302042fb5e01ea47b46ebf0a770cbb642525f86a2b` (`/home/user/cand27m-eedisable/`, re-verified; args: `dsim_dbg=1 te_func=2 dsim_regsnap=1`) |
| Single variable (vs Run 5) | `stock_ee_disable=1` (unchanged `cand27m` binary from Run 7; ABI verification recorded in [issue27-run7-eedisable-20261222.md](issue27-run7-eedisable-20261222.md)) |
| Watchdog | `wdt-harness.py` armed `19:00:00` (`pid=11079`, `SETTIMEOUT(120)` -> `EINVAL`, accepted `GETTIMEOUT=87 s`, pet `10 s`, fsynced snapshot `5 s`) **before** any display module load |
| Confounders | None observed. `phoc[5138]` logged `connector Unknown-1: Turning off` at `18:57:22 CET` (`1 min 42 s` before the manual probe; TE remained `359` / `360 edges / 3 s`) and `Destroying DRM backend for /dev/dri/card1` at `19:01:11 CET`. `0` matches in `kmsg-stream.log` for `KEY_POWER`/`power-key`/`phosh`/`phoc`/thermal/overrun/`EPIPE`; `/sys/fs/pstore` empty; thermals `52-56 C` pre-run / `50-54 C` post-run (battery `22 C`). |
| Raw log (committed) | [issue27-run7-retry-eedisable-20261222.log](issue27-run7-retry-eedisable-20261222.log) |
| Uncommitted harness streams | `kmsg-stream.log` `53fb6263354c7785709d200ae34618ecb39b22a06c6b450d2461310b7388b799`, `dmesg-snap.txt` `4e2ae9b741cf1c1aa6bc06d23019d665361c46fcf411a219eab136fd0a582904` |

`RUN-DONE` was written at `19:04:21 CET`. The hardware watchdog did not fire and no freeze
occurred.

---

## 2. Measured Results vs Falsifiable Criteria

| Check | Result |
|---|---|
| Manual TE gate probe (`18:59:04`) | `gpp0-3` `CON(0x2) DAT(0x1) PUD(0x1) DRV(0x0) CON_PDN(0x2) PUD_PDN(0x1)`, `490 DAT=0x0` / `510 DAT=0x1`, **`359 edges / 3 s`**; `gpp0-4` `CON(0x0)`, `1000 DAT=0x0`, `0 edges` |
| `te-probe before-modules` (`19:00:01`) | `gpp0-3` `CON(0x0)` (post-`gpiomon` from gate probe), `500 DAT=0x0` / `500 DAT=0x1`, **`360 edges / 3 s`**; `gpp0-4` `0 edges` |
| `stock_ee_disable` confirmation (`597.988261 s`) | `panel-samsung-s6e3hc3 1c2c0000.dsi.0: stock_ee_disable=1: will send stock early_exit_disable block (0xB9 0x00 + 0xBD sub-pages)`; `dsim_bl_sfr`=`0` and `dsc_en_first`=`0` matches in `kmsg-stream.log` |
| `regsnap` pre/post (72 `pre_init` + 72 `post_init` lines) | **Diff vs Run 7:** single register word changed: `pre_init` `dsi+08c` `0x00000020` -> `0x00000004` (matches Run 6f `blsfr`, where TE was also live before modules); `dsi+050=0x61400000` unchanged. **`post_init`:** byte-for-byte identical to Run 7 (`0` diffs vs Run 6g across the 8 shared lines; `dsi+034=0x0`, `dsi+04c=0x04887c7f`, `dsi+064=0x0`, `dsi+084=0x1c`, `dsi+088=0x34073c3e`, `dsi+08c=0x0`). `DSIM_ESCMODE` (`dsi+02c`) = `0x1400000` at `dump[power_on]`, `0x1400080` at `dump[ph_timeout]` (LP mode). |
| `quiesced` -> `te_func:` gap | `598.011875 -> 608.231919` = `10.220 s` (matches prior live-TE runs: `initlpm`, `linkprobe`, `tefunc2`, `6a`, `6c`–`6g`; vs Run 7's `0.023 s` and Run 6b's `0.0066 s`) |
| `te_func:` (`608.231919 s`) | `gpp0 CON 0x10 -> 0x2010 (gpp0-3 func 0x2)` |
| `prepare:` (`608.233715 s`) | `vddd 1200000 uV -> 1200000 uV, reset=yes (low 5 ms, post 10 ms, pwr_cycle 0 ms) init=yes (pre_sleep_out 0 ms)` |
| Timing deltas | `prepare:` -> `PPS` `tx pre`: `608.233715 -> 608.258536` = `24.8 ms`; `0x11` `tx done` -> `0xf0` `tx pre`: `608.258842 -> 608.382553` = `123.7 ms` |
| **6 new packets on wire (LP)** | **ALL 6 sent cleanly in exact order (`tx done`, `ls1=0x0`):** `0x15 len=2 d0=0xb9` (`608.383271`), `0x39 len=3 d0=0xbd` (`608.383350`), `0x39 len=4 d0=0xb0` (`608.383435`), `0x15 len=2 d0=0xbd` (`608.383519`), `0x39 len=4 d0=0xb0` (`608.383599`), `0x39 len=30 d0=0xbd` (`608.383685`), followed by `0xbd` (len 2), `0x60` (len 2), `0xf7` (len 2), `0xf0` (len 3), `0x2a`, `0x2b`, `0x53`, `0x29` (all `tx done`, `ls1=0x0`). |
| Late `0x35` (`608.384420 s`) | `tx pre type=0x15 len=2 d0=0x35 te=on ls1=0x0` -> `tx done` (`608.384485 s`) **`ls1=0x6000000` (`CMD_LOCK`) immediately** |
| `0x51` in `enable()` + 4 bl-test writes | **6 x `ph timeout`** (2 modeset + 4 bl-test, PH FIFO `0x15107`..`0x65107`), `te_edges=0`, `te_high=0/2500`, `cmd_lock=2500/2500`, `cmdst=0x0`/`cmd=0x0` on all 6, `failed to enable backlight: -110`, 4 sysfs writes `rc=1` (`Operation timed out`) |
| `te-probe after-modeset` (`19:03:41`) | `gpp0-3` `CON(0x2)`, `1000 DAT=0x0`, **`0 edges / 3 s`**; `gpp0-4` `0 edges` |
| `run6-steps.txt` (`19:03:59`) | `te[baseline] gpp0-3 3 s: 0 edges` |
| `flush: start` (`608.915039 s`) | `ret=0 gcon=0x133 trig=0x3061 shd=0x80100000 pend=0x0 fcnt=0` |
| `vblank` / `flip_done` timeouts | `1` / `0` (`[CRTC:61:gs101-decon0] vblank wait timed out` at `609.926559 s`) |
| DECON / DPP / DSIM IRQs (after modeset / end) | `decon-fs=0`, `decon-fd=0`, `decon-ext=0`, all 6 DPP pairs `=0`, `1c2c0000.dsi=30` (end: `34`) |
| `IDMA deadlock` | Not reached (`0` mentions) |
| Slots (`gs101-bootctrl status`) | Unchanged: `active_slot=_a` (`030e0000`, `successful=1`), `slot_b` (`03020000`, `successful=1`) |

*(Note: `dmesg-delta-backlight.txt` was `0` bytes; all 4 bl-test `ph timeout` sequences were
captured in `kmsg-stream.log` and appended to `issue27-run7-retry-eedisable-20261222.log`.)*

---

## 3. Comparison vs Run 7 (INCONCLUSIVE)

| Field | Run 7 (`bf3b9abb2`) | Run 7 retry (this run) |
|---|---|---|
| Uptime at launch | `49 min` (`43 min 40 s` after `phoc` off) | `8 min` (`1 min 42 s` after `phoc` off at gate probe) |
| `before-modules` TE (`gpp0-3`) | **`0 edges / 3 s`** (`INCONCLUSIVE`) | **`359` / `360 edges / 3 s`** (valid gate) |
| `regsnap[pre_init] dsi+08c` | `0x00000020` | `0x00000004` |
| `quiesced` -> `te_func:` gap | `0.023 s` | `10.220 s` |
| `after-modeset` TE (`gpp0-3`) | `0 edges / 3 s` | `0 edges / 3 s` |
| `1c2c0000.dsi` IRQs (after modeset / end) | `65` / `69` | `30` / `34` |
| Verdict | `INCONCLUSIVE` | **`NEGATIVE`** |

*(The `dsi+08c` value `0x20` vs `0x04` and the `43 min 40 s` vs `1 min 42 s` idle gap are
recorded as observations only; causality for Run 7's `0`-edge baseline is not proven here.)*

---

## 4. Safety Handling & Recovery Reboot

- **`rmmod` was NOT executed** (`gs101_drm` `refcnt=0` is in the stuck-commit state that froze
  the SoC on 2026-12-19 `07:07`).
- `wdt-harness.py` (`pid=11079`) kept petting `/dev/watchdog0` (`87 s`) through evidence capture.
- Per GO step 6 (NEGATIVE): committing and pushing this evidence, posting the result + reboot
  notice comment on issue #27, then executing **ONE** orderly `sudo -n systemctl reboot` back to
  `simpledrm` (slot `_a`, quarantine and `/etc/modprobe.d/99-gs101-drm-defer.conf` untouched).
- Stopping after reboot; **no** 7b/7c or further variant started.
