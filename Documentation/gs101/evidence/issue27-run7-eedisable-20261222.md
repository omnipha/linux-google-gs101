# Issue #27 Run 7 (`eedisable`) Result: INCONCLUSIVE (2026-12-22)

Follow-up to [issue27-run7-stockdiff-20261222.md](issue27-run7-stockdiff-20261222.md) (Phase A,
`5d3fbc330`). Executed under supervisor GO (2026-12-22); pre-flight comment posted **before**
arming the watchdog:
[issue #27 comment 7960870956](https://github.com/omnipha/linux-google-gs101/issues/27#issuecomment-7960870956).

**Verdict: INCONCLUSIVE (per pre-registered section 6.3 criterion: `te-probe before-modules < 300 edges / 3 s`).**

`te-probe before-modules` (`18:30:14 CET`, uptime ~49 min) measured **`0 edges / 3 s`** on
`gpp0-3` (`CON(0x2)`, `1000 DAT=0x0`). Every prior run (`rddiag`, `tefunc2`, `linkprobe`, Run 5
`initlpm`, `6a`–`6g`) measured `357`–`361 edges / 3 s` before any display module loaded.

Although all **6** new `stock_ee_disable` packets transmitted cleanly in LP (`tx done`, `ls1=0x0`)
inside the unlocked `0xF0` window and TE remained `0 edges / 3 s` after reset/modeset (with late
`0x35` latching `CMD_LOCK` `ls1=0x6000000` and `6 x ph timeout`), the pre-existing `0`-edge
baseline means this run **cannot** be recorded as a clean negative or used to advance to 7b/7c
without a fresh supervisor decision.

---

## 1. Run Inputs & Guardrail State

| Item | Value |
|---|---|
| Repo commit at start | `a08ca1ef5` (`main == origin/main`, clean tree; prep commit on top of `5d3fbc330`) |
| Device / boot | `mb010`, `slot_a`, kernel `7.3.0-rc6-gs101 #39`, `CmaTotal: 98304 kB` (`CmaFree: 85912 kB`), `simpledrm` on `card1` (`card0` = `panfrost`), boot `9d98937c-1633-44e7-95fd-513ade374f2c` (up `49 min` at launch, `18:30:13 CET`) |
| `OUTDIR` | `/home/user/wdt-proof/issue27-run7-eedisable-20261222` |
| Launcher | [`Documentation/gs101/tests/run6-isoreset.sh`](../tests/run6-isoreset.sh) `eedisable` |
| `phy-gs101-mipi-dsim.ko` | `82f8edf5475acd37891660f4dd0e3af5a40ab2192cd0d65b8ec9f4b154981b97` (quarantined staging `.ko.zst`, unchanged) |
| `drm_dma_helper.ko` | `b411c46d6e5f0cdb0ed575faf820ba2ab6b7869f91926ad670ee960ead311f20` (`/home/user/cand27b-images/`, unchanged) |
| `panel-samsung-s6e3hc3.ko` | `821c2b768326e42c5daf78f3af99be195879073be9f61e8031788a137ee0c74c` (`/home/user/cand27m-eedisable/`, args: `handoff=0 init_lpm=1 tear_on_late=1 post_reset_ms=10 stock_ee_disable=1`) |
| `gs101-drm.ko` | `38edc4ef4928b98bb494b6302042fb5e01ea47b46ebf0a770cbb642525f86a2b` (`/home/user/cand27m-eedisable/`, identical to `cand27j`, args: `dsim_dbg=1 te_func=2 dsim_regsnap=1`) |
| Single variable (vs Run 5) | `stock_ee_disable=1` (6 byte-exact packets from stock `7bb530d6f` `s6e3hc3_early_exit_disable_cmds[]` before `0xBD 0x21`/`0x60 0x01`/`0xF7 0x0F`; `0xB9 0x00` sent unconditionally since this driver has no `panel_rev`/`0xDB` read, matching existing `0xB0 00 06 B9`/`0xB9 0C 44 ...`) |
| Build & ABI verification | `clang` 21, `W=1`, `0` warnings (`KERNELRELEASE=7.3.0-rc6-gs101`); `vermagic='7.3.0-rc6-gs101 SMP preempt mod_unload aarch64'`; `verify-module-abi.py` PASS against `/home/user/gs101-build-cand27m` (`exports=13110 vmlinux_kcfi=4011`; all 4 modules `vm_ok=True missing=0 bad_kcfi=0`) |
| Watchdog | `wdt-harness.py` armed `18:30:13` (`pid=23718`, `SETTIMEOUT(120)` -> `EINVAL`, accepted `GETTIMEOUT=87 s`, pet `10 s`, fsynced snapshot `5 s`) **before** any display module load |
| Confounders | **`te-probe before-modules` = `0 edges / 3 s`** (`1000 DAT=0x0`, `CON(0x2)`) — **INCONCLUSIVE trigger**. `phoc[5125]` logged `connector Unknown-1: Turning off` at `17:46:34 CET` (`43 min 40 s` before the run). `0` matches in `kmsg-stream.log` for `KEY_POWER`/`power-key`/`phosh`/`phoc`/thermal/overrun/`EPIPE`; `/sys/fs/pstore` empty; thermals `49-52 C` (battery `22 C`). |
| Raw log (committed) | [issue27-run7-eedisable-20261222.log](issue27-run7-eedisable-20261222.log) |
| Uncommitted harness streams | `kmsg-stream.log` `35f907e584623afec916c820102eefb169321436759a72a18c3d8523147f9749`, `dmesg-snap.txt` `d4f0e5de0483f222aeca71cdb8261bdc386e15d04768626448e1dccefff383e4` |

`RUN-DONE` was written at `18:34:34.858272870 CET`. The hardware watchdog did not fire and no
freeze occurred.

---

## 2. Anomaly Details & Measured Results vs Falsifiable Criteria

| Check | Result |
|---|---|
| **`te-probe before-modules` (`18:30:14`)** | **`gpp0-3` `CON(0x2)`, `1000 DAT=0x0`, `0 edges / 3 s`** (INCONCLUSIVE — expected `~360`); `gpp0-4` `CON(0x0)`, `1000 DAT=0x0`, `0 edges / 3 s` |
| `stock_ee_disable` confirmation (`3058.374165 s`) | `panel-samsung-s6e3hc3 1c2c0000.dsi.0: stock_ee_disable=1: will send stock early_exit_disable block (0xB9 0x00 + 0xBD sub-pages)`; `dsim_bl_sfr`=`0` and `dsc_en_first`=`0` matches in `kmsg-stream.log` |
| `regsnap` pre/post (72 `pre_init` + 72 `post_init` lines) | **`pre_init`:** `dsi+050=0x61400000` (`DSIM_INTSRC_ABNORMAL_CMD_ST` bit 22 set, as in Run 5 `0x10` and Run 6f `0x04`), `dsi+08c=0x00000020` (`DSIM_CMD_STATUS_ABNORMAL_CAUSE_ST_GET=0x20`, vs `0x10` in Run 5, `0x04` in Run 6f, `0x0` in Run 6a/6g). **`post_init`:** vanilla DSIM SFRs confirmed (`0` diffs vs Run 6g across the 8 shared lines; `dsi+034=0x0`, `dsi+04c=0x04887c7f`, `dsi+064=0x0`, `dsi+084=0x1c`, `dsi+088=0x34073c3e`, `dsi+08c=0x0`). `DSIM_ESCMODE` (`dsi+02c`) = `0x1400000` at `dump[power_on]`, `0x1400080` at `dump[ph_timeout]` (matches Run 5 LP mode). |
| `quiesced` -> `te_func:` gap | `3058.397389 -> 3058.420386` = `0.023 s` (fast path, same class as Run 6b `delay120`'s `0.0066 s`) |
| `prepare:` (`3058.426101 s`) | `vddd 1200000 uV -> 1200000 uV, reset=yes (low 5 ms, post 10 ms, pwr_cycle 0 ms) init=yes (pre_sleep_out 0 ms)` |
| Timing deltas | `prepare:` -> `PPS` `tx pre`: `3058.426101 -> 3058.446558` = `20.5 ms`; `0x11` `tx done` -> `0xf0` `tx pre`: `3058.446766 -> 3058.569793` = `123.0 ms` |
| **6 new packets on wire (LP)** | **ALL 6 sent cleanly in exact order (`tx done`, `ls1=0x0`):** `0x15 len=2 d0=0xb9` (`3058.570088`), `0x39 len=3 d0=0xbd` (`3058.570122`), `0x39 len=4 d0=0xb0` (`3058.570159`), `0x15 len=2 d0=0xbd` (`3058.570195`), `0x39 len=4 d0=0xb0` (`3058.570233`), `0x39 len=30 d0=0xbd` (`3058.570272`), followed by `0xbd` (len 2), `0x60` (len 2), `0xf7` (len 2), `0xf0` (len 3), `0x2a`, `0x2b`, `0x53`, `0x29` (all `tx done`, `ls1=0x0`). |
| Late `0x35` (`3058.570605 s`) | `tx pre type=0x15 len=2 d0=0x35 te=on ls1=0x0` -> `tx done` (`3058.570625 s`) **`ls1=0x6000000` (`CMD_LOCK`) immediately** |
| `0x51` in `enable()` + 4 bl-test writes | **6 x `ph timeout`** (2 modeset + 4 bl-test, PH FIFO `0x15107`..`0x65107`), `te_edges=0`, `te_high=0/2500`, `cmd_lock=2500/2500`, `cmdst=0x0`/`cmd=0x0` on all 6, `failed to enable backlight: -110`, 4 sysfs writes `rc=1` |
| `te-probe after-modeset` (`18:33:54`) | `gpp0-3` `CON(0x2)`, `1000/1000 DAT=0x0`, **`0 edges / 3 s`**; `gpp0-4` `0 edges` |
| `run6-steps.txt` (`18:34:10–18:34:13`) | `te[baseline] gpp0-3 3 s: 0 edges` |
| `flush: start` (`3059.097349 s`) | `ret=0 gcon=0x133 trig=0x3061 shd=0x80100000 pend=0x0 fcnt=0` |
| `vblank` / `flip_done` timeouts | `1` / `0` (`[CRTC:61:gs101-decon0] vblank wait timed out` at `3060.106098 s`) |
| DECON / DPP / DSIM IRQs (after modeset / end) | `decon-fs=0`, `decon-fd=0`, `decon-ext=0`, all 6 DPP pairs `=0`, `1c2c0000.dsi=65` (end: `69`) |
| `IDMA deadlock` | Not reached (`0` mentions) |
| Slots (`gs101-bootctrl status`) | Unchanged: `active_slot=_a` (`030e0000`, `successful=1`), `slot_b` (`03020000`, `successful=1`) |

*(Note: `dmesg-delta-backlight.txt` was `0` bytes; all 4 bl-test `ph timeout` sequences were
captured in `kmsg-stream.log` and appended to `issue27-run7-eedisable-20261222.log`.)*

---

## 3. Exact `before-modules` Anomaly Lines

From `te-probe.txt` (`18:30:14 CET`, before any display module was loaded):
```
=== te-pin-probe [before-modules] 18:30:14
/sys/kernel/debug/pinctrl/10840000.pinctrl-samsung-pinctrl/pins:pin 3 (gpp0-3) 3:gpp0  CON(0x2) DAT(0x0) PUD(0x1) DRV(0x0) CON_PDN(0x2) PUD_PDN(0x1)
/sys/kernel/debug/pinctrl/10840000.pinctrl-samsung-pinctrl/pins:pin 4 (gpp0-4) 4:gpp0  CON(0x0) DAT(0x0) PUD(0x1) DRV(0x0) CON_PDN(0x2) PUD_PDN(0x1)
--- gpp0-3 DAT samples x1000
   1000 DAT=0x0
--- gpiomon gpp0-3 3 s: 0 edges
```

And from `journalctl -b`:
```
Dec 22 17:46:34 mb010 phoc[5125]: [backend/drm/drm.c:984] connector Unknown-1: Turning off
```
Note: in Run 6e (`presleep`), `phoc` idle-blanked `Unknown-1` at `12:27:42 CET` (~9 min before
`te-probe before-modules` at `12:36:46`), yet `before-modules` still measured `357 edges / 3 s`.
Here the gap was `43 min 40 s` (`17:46:34` -> `18:30:14`), and `dsi+08c=0x20` (`dsi+050=0x61400000`)
was present in `pre_init` (though `dsi+08c=0x10`/`0x04` appeared in Run 5 / Run 6f with live TE).
Whether long idle or another pre-load condition stopped TE on `gpp0-3` is **not** determined here.

*(Also note the hardware caveat: `prepare()` still ran a hardware reset + full init with all 6
`stock_ee_disable` packets, so if a cold hardware reset recovers a silent panel then observing `0`
edges afterwards is notable — but per the pre-registered criterion this run stays strictly
**INCONCLUSIVE** until re-run on a fresh boot with confirmed `~360 edges / 3 s` before modules.)*

---

## 4. Safety Handling & Current Device State

Per assignment step 7 (inconclusive) **and** the 2026-12-19 `07:07` freeze RCA
([issue27-te-defer-20261219.md](issue27-te-defer-20261219.md#L9-L29),
[live-tedefer-run.sh](../tests/live-tedefer-run.sh)):
- **`rmmod` was NOT executed:** `gs101_drm` (`refcnt=0`, holding `panel_samsung_s6e3hc3`
  `refcnt=1`) is in the exact stuck-commit state (`CMD_LOCK ls1=0x6000000`, `6 x ph timeout`,
  `vblank wait timed out` on `[CRTC:61:gs101-decon0]`) where `rmmod gs101_drm` previously froze
  the SoC and stopped the watchdog pet thread, causing an unplanned hardware watchdog reset.
- **No reboot executed yet:** `mb010` remains up and healthy (`load`/thermals `49-52 C`,
  `wdt-harness.py` `pid=23718` still petting `/dev/watchdog0` at `87 s`, `/sys/fs/pstore` empty,
  quarantine and `/etc/modprobe.d/99-gs101-drm-defer.conf` untouched) pending supervisor decision
  (inspect live state vs authorize one orderly `sudo -n systemctl reboot` and decide whether to
  retry Run 7 on a fresh boot with confirmed `before-modules ~360 edges / 3 s`).
- Stopping here; 7b/7c NOT started.
