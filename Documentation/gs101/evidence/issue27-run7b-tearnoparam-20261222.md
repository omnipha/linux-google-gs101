# Issue #27 Run 7b (`tearnoparam`) Result: INCONCLUSIVE / Split Result (2026-12-22)

Single-variable follow-up to Run 7 retry (`eedisable`, NEGATIVE, commit `6be1c0a93`,
[issue27-run7-retry-eedisable-20261222.md](issue27-run7-retry-eedisable-20261222.md)), testing
the queued Run 7b hypothesis from
[issue27-run7-stockdiff-20261222.md](issue27-run7-stockdiff-20261222.md) section 6.3: replace the
2-byte tear packet `0x15 {0x35, 0x00}` with the 1-byte DCS short write `type=0x05 {0x35}`
matching stock `android-gs-raviole-6.1-android15-qpr2` (`7bb530d6f`) `panel-samsung-s6e3hc3.c`
line 694 (`EXYNOS_DSI_CMD_SEQ(0x35)`).

Prep commit `b461e163f` (`cand27n-tearnoparam`) was committed and pushed before any live work.
Pre-flight comment was posted **before** arming the watchdog:
[issue #27 comment 7962710510](https://github.com/omnipha/linux-google-gs101/issues/27#issuecomment-7962710510).

**Verdict: INCONCLUSIVE (split result — matches neither the pre-registered POSITIVE nor the
pre-registered NEGATIVE definition).**

- **TE outcome (negative):** despite a healthy 60 Hz baseline (`360 edges / 3 s` before modules on
  both manual gate and launcher probes), `te-probe after-modeset` (`19:30:37 CET`) and
  `run6-steps` (`19:30:55 CET`) both measured **`0 edges / 3 s`** (`CON(0x2)`, `1000 DAT=0x0`).
  `[CRTC:61:gs101-decon0] vblank wait timed out` fired once (`1075.763779 s`); `decon-fs=0`,
  `decon-fd=0`, `decon-ext=0`, all 6 DPP pairs `=0`.
- **DSIM `CMD_LOCK` outcome (changed dramatically):** unlike every prior post-reset
  `0x15 {0x35, 0x00}` run (where `tx done` of `0x35` immediately latched `ls1=0x6000000` and
  caused `6 x ph timeout` / `-110`), sending `type=0x05 len=1 d0=0x35` left **`ls1=0x0`** (neither
  `CMD_MODE_STATUS` bit 26 nor `CMD_LOCK_STATUS` bit 25 latched). Both modeset `0x51` writes and
  all **4** `bl-test` `0x51` writes completed with `tx done`, `ls1=0x0`, `dsi_-110=0`,
  `ph_timeout=0`, and `4/4` sysfs `rc=0`.

Per GO step 6 (`INCONCLUSIVE -> report exact log lines, no reboot unless modules misbehave, STOP`),
**no** reboot and **no** `rmmod` were executed, and **no** Run 7c or second variant was started.
`mb010` remains up and healthy (`wdt-harness.py` `pid=13933` petting `/dev/watchdog0` at `87 s`,
thermals `51-55 C`, battery `22 C`, `/sys/fs/pstore` empty) awaiting supervisor direction.

---

## 1. Run Inputs & Guardrail State

| Item | Value |
|---|---|
| Repo commit at start | `b461e163f` (`main == origin/main`, clean tree; prep commit on top of `6be1c0a93`) |
| Device / boot | `mb010`, `slot_a`, kernel `7.3.0-rc6-gs101 #39`, `CmaTotal: 98304 kB` (`CmaFree: 85912 kB`), boot `6d326fa6-8b36-498e-ae43-54a79ddc128d` (up `16 min` at launch, `19:26:55 CET`) |
| `OUTDIR` | `/home/user/wdt-proof/issue27-run7b-tearnoparam-20261222` |
| Launcher | [`Documentation/gs101/tests/run6-isoreset.sh`](../tests/run6-isoreset.sh) `tearnoparam` |
| `phy-gs101-mipi-dsim.ko` | `82f8edf5475acd37891660f4dd0e3af5a40ab2192cd0d65b8ec9f4b154981b97` (quarantined staging `.ko.zst`, verified) |
| `drm_dma_helper.ko` | `b411c46d6e5f0cdb0ed575faf820ba2ab6b7869f91926ad670ee960ead311f20` (`/home/user/cand27b-images/`, verified) |
| `panel-samsung-s6e3hc3.ko` | `a95bafb9c82e8a76271c1d21a9728bfd837624b60653d824f0262bc56a9c22c5` (`/home/user/cand27n-tearnoparam/`, verified; args: `handoff=0 init_lpm=1 tear_on_late=1 post_reset_ms=10 tear_on_noparam=1`) |
| `gs101-drm.ko` | `38edc4ef4928b98bb494b6302042fb5e01ea47b46ebf0a770cbb642525f86a2b` (`/home/user/cand27n-tearnoparam/`, unchanged vs `cand27j`/`cand27m`, verified; args: `dsim_dbg=1 te_func=2 dsim_regsnap=1`) |
| Single variable (vs `cand27m` base / Run 5) | `tear_on_noparam=1` (`stock_ee_disable=0`, `dsc_en_first=0`, vanilla DSIM SFRs, `dsim_bl_sfr=0`, LP `init_lpm=1`) |
| Build & ABI verification | Alpine `clang` 21.1.8, `ARCH=arm64 LLVM=1 W=1 KERNELRELEASE=7.3.0-rc6-gs101`, `0` warnings; `vermagic='7.3.0-rc6-gs101 SMP preempt mod_unload aarch64'`; `tear_on_noparam` confirmed bool `0444` (`__param` perm `0x0124`) and `.rodata` byte `0x35` length `1` in `s6e3hc3_enable`; `verify-module-abi.py` PASS all 4 modules (`exports=13110 vmlinux_kcfi=4011`, `missing=0`, `bad_kcfi=0`) |
| Watchdog | `wdt-harness.py` armed `19:26:55` (`pid=13933`, `SETTIMEOUT(120)` -> `EINVAL`, accepted `GETTIMEOUT=87 s`, pet `10 s`, fsynced snapshot `5 s`) **before** any display module load |
| Confounders | None observed. `phoc[5132]` logged `connector Unknown-1: Turning off` at `19:16:31 CET` (`~9 min 44 s` before manual gate probe; TE remained `360` / `360 edges / 3 s`). `0` matches in `kmsg-stream.log` for `KEY_POWER`/`power-key`/`phosh`/`phoc`/thermal/overrun/`EPIPE`; `/sys/fs/pstore` empty; thermals `53-56 C` pre-run / `51-55 C` post-run (battery `22 C`, `74%` charging). |
| Raw log (committed) | [issue27-run7b-tearnoparam-20261222.log](issue27-run7b-tearnoparam-20261222.log) |
| Uncommitted harness streams | `kmsg-stream.log` `c33c24e98cacdb86555a4285fa50b4edb331d16dc1cd345e019b89f417f73bca`, `dmesg-snap.txt` `a91ad4c16bc9d8335f58b4cb6cb149952166b160ef938e63505634756f10b130` |

`RUN-DONE` was written at `19:31:15.290818433 +0100`. The hardware watchdog did not fire and
no freeze occurred.

---

## 2. Measured Results vs Pre-Registered Criteria

| Check | Result |
|---|---|
| Manual TE gate probe (`19:26:15`) | `gpp0-3` `CON(0x2) DAT(0x1) PUD(0x1) DRV(0x0) CON_PDN(0x2) PUD_PDN(0x1)`, `496 DAT=0x0` / `504 DAT=0x1`, **`360 edges / 3 s`**; `gpp0-4` `CON(0x0)`, `1000 DAT=0x0`, `0 edges` |
| `te-probe before-modules` (`19:26:56`) | `gpp0-3` `CON(0x0)` (post-`gpiomon` from gate probe), `488 DAT=0x0` / `512 DAT=0x1`, **`360 edges / 3 s`**; `gpp0-4` `0 edges` |
| `tear_on_noparam` confirmation (`1064.393402 s`) | `panel-samsung-s6e3hc3 1c2c0000.dsi.0: tear_on_noparam=1: will send 1-byte DCS SET_TEAR_ON (0x05 {0x35}) when tear_on_late=1 (tear_on_late=1)` |
| `regsnap` pre/post | **0 diffs vs Run 7 retry** in both `pre_init` and `post_init` (72 + 72 lines; `pre_init` `dsi+08c=0x00000004`, `post_init` vanilla DSIM SFRs with `dsi+08c=0x0`). `dump[power_on]` `esc=0x1400000` (identical to Run 7 retry; `dump[ph_timeout]` was not emitted because `ph_timeout=0`). |
| `quiesced` -> `te_func:` gap | `1064.416064 -> 1074.612917` = `10.197 s` (matches prior live-TE runs) |
| `te_func:` (`1074.612917 s`) | `gpp0 CON 0x10 -> 0x2010 (gpp0-3 func 0x2)` |
| `prepare:` (`1074.614652 s`) | `vddd 1200000 uV -> 1200000 uV, reset=yes (low 5 ms, post 10 ms, pwr_cycle 0 ms) init=yes (pre_sleep_out 0 ms)` |
| Timing deltas | `prepare:` -> `PPS` `tx pre`: `1074.614652 -> 1074.635170` = `20.5 ms`; `0x11` `tx done` -> `0xf0` `tx pre`: `1074.635420 -> 1074.755830` = `120.4 ms` |
| Init sequence (`PPS`..`0x29`) | Clean `tx done`, `ls1=0x0` on all packets (no `stock_ee_disable` packets, matching `cand27m` base / Run 5) |
| **Late `0x35` (`1074.757290 s`)** | **`tx pre type=0x05 len=1 d0=0x35 te=on ls1=0x0` -> `tx done type=0x05 ls1=0x0` (`73 us`; NO `CMD_LOCK`, NO `CMD_MODE_STATUS`)** |
| **Modeset `0x51` x2 (`1074.757385`, `1074.757430`)** | **Both `tx done type=0x39 ls1=0x0` (`28 us`, `30 us`; `dsi_-110=0`, `ph_timeout=0`)** |
| **Backlight `bl-test` `0x51` x4 (`1232.722`–`1247.803`)** | **All 4 `tx done type=0x39 ls1=0x0`, `rc=0` (`brightness` = `actual` = `200`, `2047`, `600`, `1023`), `bl dmesg delta lines: 9, -110: 0`** |
| `flush: start` (`1074.757523 s`) | `ret=0 gcon=0x133 trig=0x3061 shd=0x80100000 pend=0x0 fcnt=0` |
| `vblank` / `flip_done` timeouts | `1` / `0` (`[CRTC:61:gs101-decon0] vblank wait timed out` at `1075.763779 s`) |
| `te-probe after-modeset` (`19:30:37`) | `gpp0-3` `CON(0x2)`, `1000 DAT=0x0`, **`0 edges / 3 s`**; `gpp0-4` `0 edges` |
| `run6-steps.txt` (`19:30:55`) | `te[baseline] gpp0-3 3 s: 0 edges` |
| DECON / DPP / DSIM IRQs (after modeset / end) | `decon-fs=0`, `decon-fd=0`, `decon-ext=0`, all 6 DPP pairs `=0`, `1c2c0000.dsi=52` (end: `62`) |
| `IDMA deadlock` | Not reached (`0` mentions) |
| Slots (`gs101-bootctrl status`) | Unchanged: `active_slot=_a` (`030e0000`, `successful=1`), `slot_b` (`03020000`, `successful=1`) |

---

## 3. Exact Discriminating Log Lines & `DSIM_LINK_STATUS1` Comparison

From Run 7b (`dmesg-delta-gs101-drm.txt` & `dmesg-delta-backlight.txt`):
```
[ 1074.757196] gs101-drm-dsim 1c2c0000.dsi: tx pre  type=0x05 len=1 d0=0x29 te=on ls1=0x0 mipi=0x0 dphy=0x40f fifo=0x5507 int=0x0
[ 1074.757270] gs101-drm-dsim 1c2c0000.dsi: tx done type=0x05 ls1=0x0 fifo=0x5507 int=0x0
[ 1074.757290] gs101-drm-dsim 1c2c0000.dsi: tx pre  type=0x05 len=1 d0=0x35 te=on ls1=0x0 mipi=0x0 dphy=0x40f fifo=0x5507 int=0x0
[ 1074.757363] gs101-drm-dsim 1c2c0000.dsi: tx done type=0x05 ls1=0x0 fifo=0x5507 int=0x0
[ 1074.757385] gs101-drm-dsim 1c2c0000.dsi: tx pre  type=0x39 len=3 d0=0x51 te=on ls1=0x0 mipi=0x0 dphy=0x40f fifo=0x5507 int=0x20000000
[ 1074.757413] gs101-drm-dsim 1c2c0000.dsi: tx done type=0x39 ls1=0x0 fifo=0x5507 int=0x0
[ 1074.757430] gs101-drm-dsim 1c2c0000.dsi: tx pre  type=0x39 len=3 d0=0x51 te=on ls1=0x0 mipi=0x0 dphy=0x40f fifo=0x5507 int=0x20000000
[ 1074.757460] gs101-drm-dsim 1c2c0000.dsi: tx done type=0x39 ls1=0x0 fifo=0x5507 int=0x10000000
[ 1074.757523] gs101-drm-decon 1c300000.display-controller: flush: start ret=0 gcon=0x133 trig=0x3061 shd=0x80100000 pend=0x0 fcnt=0
[ 1075.763779] [CRTC:61:gs101-decon0] vblank wait timed out
```

`DSIM_LINK_STATUS1` (`0x000C`: bit 26 `0x4000000` = `CMD_MODE_STATUS`, bit 25 `0x2000000` =
`CMD_LOCK_STATUS`):

| Run | Panel state before `0x35` | `0x35` packet | `ls1` before `0x35` | `ls1` after `0x35` | `0x51` / `ph_timeout` | `after-modeset` TE |
|---|---|---|---|---|---|---|
| `6a` (`no_reset=1`) | Bootloader TE alive | `0x15 {0x35, 0x00}` | `0x4000000` (from first `tx done`) | `0x4000000` | `tx done` / `0` | `360 edges / 3 s` |
| `6g`, `7`, `7 retry` | Post-reset TE dead | `0x15 {0x35, 0x00}` | `0x0` | `0x6000000` (`CMD_LOCK`) | `6 x ph timeout` / `-110` | `0 edges / 3 s` |
| **`7b` (this run)** | **Post-reset TE dead** | **`0x05 {0x35}`** | **`0x0`** | **`0x0` (no `CMD_LOCK`)** | **`6/6 tx done` / `0`** | **`0 edges / 3 s`** |

Key factual observations (no overclaiming):
1. `gs101-drm` has **no** software check on `0x35` / `SET_TEAR_ON`; the difference between
   `ls1=0x6000000` (with `0x15 {0x35, 0x00}`) and `ls1=0x0` (with `0x05 {0x35}`) occurred purely in
   DSIM hardware (and/or its interpretation of `type=0x15` vs `type=0x05`).
2. In Run 6a, `ls1=0x4000000` (`CMD_MODE_STATUS=1`, `CMD_LOCK=0`) was already set on the very
   first `tx done` (`0x9d`), **before** `0x35`, whereas in every post-reset run (`6g`, `7`,
   `7 retry`, `7b`) `ls1` stayed `0x0` until `0x35` — consistent with TE already being absent
   after reset/init before `0x35` is transmitted.
3. Sending `0x05 {0x35}` alone (with `stock_ee_disable=0`, LP, vanilla DSIM SFRs) **did not
   restore TE** after reset/init (`0 edges / 3 s`, `1000 DAT=0x0`). It did eliminate DSIM
   `CMD_LOCK` and allowed all 6 `0x51` writes to drain cleanly. Whether the panel ignored
   `0x05 {0x35}` or TE is dead for an earlier reason (e.g., reset/init or missing
   `stock_ee_disable` / HS SFRs) is **not** determined by this single run.

---

## 4. Safety Handling & Current Device State

- **`rmmod` was NOT executed** (`gs101_drm` has a `vblank wait timed out` on
  `[CRTC:61:gs101-decon0]`).
- **No reboot executed:** per GO step 6 (`INCONCLUSIVE`), `mb010` stays up and healthy
  (`wdt-harness.py` `pid=13933` petting `/dev/watchdog0` at `87 s`, thermals `51-55 C`, battery
  `22 C`, `/sys/fs/pstore` empty, quarantine dir and `/etc/modprobe.d/99-gs101-drm-defer.conf`
  untouched, `slot_a` and `slot_b` `successful=1`).
- Stopping here awaiting supervisor decision (e.g., authorize orderly reboot vs inspect live
  state, and whether to authorize Run 7c — `stock_ee_disable=1` + `tear_on_noparam=1` +
  `dsim_bl_sfr=0xf` in HS — or another experiment).
