# #27 tear_on_late guarded run (2026-12-19)

This is the follow-up to [issue27-te-defer-20261219.md](issue27-te-defer-20261219.md) section 5.
The device is the host itself (Pixel 6 Pro "raven", postmarketOS) on slot_a, kernel
`7.3.0-rc6-gs101 #39`, `cma=96M`. The run started from a clean boot (boot `f8ce8d13`, started 07:47:11 CET,
no display modules loaded). Raw logs:
[issue27-tear-late-20261219.log](issue27-tear-late-20261219.log).

## 1. Run 1: tear_on_late=1 (07:54-07:58)

| Input | sha256 |
|---|---|
| `gs101-drm.ko` (cand27c, te_defer default N, `dsim_dbg=1`) | `6c21decfab6d11406dc2926903cb9cf66e0c03ae4c0f90cd13476efc1fefa83a` |
| `panel-samsung-s6e3hc3.ko` (cand27c, `tear_on_late=1`) | `08cb09740168b3c135d85c9012c3935b8c31b57c4a74d581082b1e959d294e68` |
| `phy-gs101-mipi-dsim.ko` (staging) | `82f8edf5475acd37891660f4dd0e3af5a40ab2192cd0d65b8ec9f4b154981b97` |
| `drm_dma_helper.ko` (cand27b) | `b411c46d6e5f0cdb0ed575faf820ba2ab6b7869f91926ad670ee960ead311f20` |

Harness: [wdt-harness.py](../tests/wdt-harness.py) armed at 07:54:13 in
`/home/user/wdt-proof/live-slota-tearlate-20261219/`. `SETTIMEOUT(120)` was rejected, so the
driver maximum `GETTIMEOUT=87` was used. The sequence ran via [live-tedefer-run.sh](../tests/live-tedefer-run.sh)
exactly as in te-defer section 5 (`PANEL_ARGS=tear_on_late=1 DRM_ARGS=dsim_dbg=1`). Every insmod
returned rc=0. There was no freeze and no reset.

DSIM transfers (`dsim_dbg=1`, abridged):

```
552.234 dump[power_on] te=on ls1=0x0 dphy=0x40f fifo=0x5507 te0=0x1c te1=0x34073c3e opt=0x0
552.257 PPS, 0x9d, exit_sleep (0x11)                       all done, ls1=0x0
552.379 f0 5a 5a ... f0 a5 a5, 2a, 2b, 53 (full init)     all done, ls1=0x0
552.380 tx type=0x05 d0=0x29 (display_on)   ls1=0x0       -> done ls1=0x0
552.380 tx type=0x15 d0=0x35 (LATE tear_on) ls1=0x0       -> done ls1=0x6000000   (+25 us)
552.380 tx type=0x39 d0=0x51 (backlight)    ls1=0x6000000 -> ph timeout, fifo=0x15107
552.643 retry 0x51                                        -> ph timeout, fifo=0x25107
552.906 drm_panel_enable: failed to enable backlight: -110
552.906 decon flush: start ret=0 gcon=0x133 trig=0x3061 shd=0x80100000 pend=0x0 fcnt=0
553.911 [CRTC:61:gs101-decon0] vblank wait timed out (WARNING)
702.9-719.1 bl-test: 4 x 0x51, each ph timeout, PH FIFO count 3 -> 6
```

| Criterion | Result |
|---|---|
| 0 DSI `-110` in the init | **met**: the whole init sequence and `display_on` went through (no `ph timeout` before `0x35`) |
| `prepared=true` (init + `display_on` done) | **met** (`prepare()` returned 0 and `enable()` reached `set_tear_on`) |
| CMD_LOCK only after the late `0x35` | **met**: `LINK_STATUS1=0x0` before every packet up to and including `0x35`, then `0x6000000` within 25 us |
| DECON frame IRQs > 0 | **not met**: `decon-fs/fd/ext` = 0, `FRAME_COUNT=0`, all `dpp` 0 (`1c2c0000.dsi` 36) |
| Backlight DCS reaches the panel | **not met**: every `0x51` stuck in the PH FIFO (`-110` from `drm_panel_enable` + 4 bl-test writes; sysfs `brightness`/`actual` still follow) |
| `ph timeout` total | 2 in the modeset + 4 in bl-test (summary counter `dsi_-110: 0` only counts `failed: -110` lines, the message is now `failed to enable backlight: -110`) |

## 2. TE line measurement (08:00-08:05, same boot, after the run)

The panel TE goes to `gpp0-3` (`disp_te_pri_on`: `GS101_PIN_FUNC_EINT`, `disp_te_pri_off`: input).
Measurements taken after `display_on` and the late `set_tear_on`:

| Probe | Result |
|---|---|
| debugfs `pinctrl/10840000.../pins` x2000 (pin muxed `CON=0xf` EINT) | all `DAT(0x0)`, `PUD(0x1)` (pull-down) |
| `gpiomon -c gpiochip0 3` (gpp0-3, both edges, 3 s) | **0 edges** (afterwards the pin is `CON(0x0)` input) |
| debugfs x1000 (pin `CON=0x0`, plain input) | all `DAT(0x0)` |
| panel reset `gpp24-1` (ACTIVE_HIGH) | `out hi` (deasserted) |
| `vci` (ldo22m) / `vddd` (ldo28m, 1200 mV) | both enabled by the panel consumer |

## 3. Findings

1. **Finding 2 of te-defer is confirmed.** Moving `set_tear_on` behind `display_on` lets the
   complete init sequence through. The SFR path locks exactly when DCS `0x35` has been
   transmitted, wherever it sits in the sequence. The DSIM appears to switch to
   TE-synchronised command scheduling on tear-on and then holds every SFR packet.
2. **No TE pulse exists at the SoC pin.** After `display_on` + `set_tear_on`, `gpp0-3` stays low
   (0 edges in 3 s, 3000 level samples, measured both as EINT and as plain input). With no TE
   pulse, DECON (`HW_TRIG` from DDI0) cannot start a frame and the DSIM never gets a TE window,
   so both locks are explained by the missing TE.
3. It is open why the panel produces no TE. Candidates: (a) the panel does not act on our HS
   command stream (link/DSC config), even though every packet completes on the DSIM side
   (there are no ACKs, and the host has no DCS read support yet); (b) TE is wired to a
   different pin or needs a different pin function. The next step separates (a) from (b)
   with the panel the bootloader initialised: is TE visible on `gpp0-3` before any module
   loads, and which pin function does the bootloader use?

Rollback: the current boot keeps the stuck commit and the modules stay loaded (no rmmod).
Reboot under the harness.
