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

## 4. Run 2 (prepared, executed in section 5): TE at boot + DCS read-back

One narrow question: **does the panel act on our command stream at all?** It is
answered two ways in a single guarded run:

* `TE_PROBE=1` ([te-pin-probe.sh](../tests/te-pin-probe.sh)) records the `gpp0-3`/`gpp0-4` mux,
  level samples and gpiomon edges **before any display module loads**, while the
  bootloader-initialised panel and DECON are still running, and again after the modeset. If
  TE toggles at boot, the wiring and pin are right and our init does not start the panel. If
  TE is silent at boot too, TE comes from a different source or pin function.
* DCS read support in the DSIM host (BTA, `RX_DATA_DONE`, RX FIFO parsing of short/long
  read responses and ack+error reports) plus the panel parameter `rd_diag` (log only). It
  reads `get_power_mode` (0x0A) and `get_signal_mode` (0x0E) after reset, after sleep out and
  after `display_on`, i.e. before the late `0x35`. Expected for a live panel: about `0x08` -> `0x98` -> `0x9c`.

| Item | Value |
|---|---|
| Source | `7e04c2b90` + the rd_diag/RX change (committed next) |
| Build | `cp -a gs101-build-cand27b gs101-build-cand27d`, then `make O=/home/user/gs101-build-cand27d LLVM=1 LOCALVERSION= W=1 -j4 drivers/gpu/drm/drm_dma_helper.ko drivers/gpu/drm/gs101/gs101-drm.ko drivers/gpu/drm/panel/panel-samsung-s6e3hc3.ko`, clang 21 (`PATH=/usr/lib/llvm21/bin`), 0 warnings |
| `gs101-drm.ko` | `c77ce9d78d445e4fd5a4e29bd7f100b86ff398cadbd47560df35c90d120c7acf` (staged `/home/user/cand27d-rddiag/`) |
| `panel-samsung-s6e3hc3.ko` | `fe4897fea0af4906db159821b117acd2fb4839a40ec21d30988c5081501f91c2` (same) |
| `drm_dma_helper.ko` | rebuilt bit-identical to cand27b `b411c46d...`, the cand27b copy is used |

Run after a reboot into a clean slot_a:

```
OUT=/home/user/wdt-proof/live-slota-rddiag-20261219
sudo -n mkdir -m 700 $OUT
sudo -n sh -c "setsid nohup python3 Documentation/gs101/tests/wdt-harness.py $OUT --timeout 120 >$OUT.out 2>&1 </dev/null &"
sudo -n sh -c "TE_PROBE=1 PANEL_KO=/home/user/cand27d-rddiag/panel-samsung-s6e3hc3.ko \
  PANEL_ARGS='tear_on_late=1 rd_diag=1' DRM_ARGS=dsim_dbg=1 setsid nohup \
  Documentation/gs101/tests/live-tedefer-run.sh $OUT /home/user/cand27d-rddiag/gs101-drm.ko \
  >$OUT/run.out 2>&1 </dev/null &"
```

## 5. Run 2 result (08:20-08:25)

Clean boot on slot_a (booted 08:11:49, kernel `#39`, `CmaTotal: 98304 kB`, no display modules,
`gs101-bootctrl`: `active_slot=_a`, slot_a successful=1). The commands from section 4 were run
unchanged (`TE_PROBE=1`, `PANEL_ARGS='tear_on_late=1 rd_diag=1'`, `DRM_ARGS=dsim_dbg=1`).
The harness armed at 08:20:38 in `/home/user/wdt-proof/live-slota-rddiag-20261219/`
(`SETTIMEOUT(120)` was rejected again, so `GETTIMEOUT=87`). Every insmod returned rc=0. There
was no freeze and no reset. The input SHA-256 values matched section 4 and the run 1 table
(`gs101-drm.ko c77ce9d7...`, panel `fe4897fe...`, phy `82f8edf5...`, dma `b411c46d...`).
Raw logs: [issue27-rddiag-20261219.log](issue27-rddiag-20261219.log). Harness streams (not committed):
`kmsg-stream.log` `c239c79fb658f50f12629eb61b8f1dfe647f9ac9be75f12685735bde3466cd79`,
`dmesg-snap.txt` `f7f0215215e4eccc89f0df6e516422989e128328ee2640b4038f0a5fc250f202`.

### 5.1 TE probe

| Probe | before-modules (08:20:47, bootloader panel + DECON) | after-modeset (08:24:28) |
|---|---|---|
| `gpp0-3` mux | **`CON(0x2)`**, pinmux unclaimed | `CON(0xf)` (EINT), claimed by `1c2c0000.dsi` `disp-te-pri-on-pins` |
| `gpp0-3` DAT x1000 | **484 x `0x0` / 516 x `0x1`** | 1000 x `0x0` |
| `gpp0-3` gpiomon 3 s | **360 edges** (falling-to-falling about 16.6 ms, i.e. 60 Hz, about 50 % duty) | 0 edges |
| `gpp0-4` (all probes) | `CON(0x0)`, all `0x0`, 0 edges | same |

### 5.2 DCS read-back (`rd_diag=1`)

```
681.486 dump[power_on] te=on ls1=0x0 dphy=0x40f fifo=0x5507
681.507 tx type=0x06 d0=0x0a -> done; 681.709 rx timeout (cmd=0x0a) ls1=0x0 int=0x0  (dphy now 0x10e)
681.913 rx timeout (cmd=0x0e); rd_diag[reset]     power_mode=0x00 (-110) signal_mode=0x00 (-110)
681.913 PPS (0x0a len 128), 0x9d, exit_sleep 0x11 -> all done, ls1=0x0
682.445 rx timeouts again;     rd_diag[sleep_out] power_mode=0x00 (-110) signal_mode=0x00 (-110)
682.445 tx type=0x39 f0 5a 5a -> 682.655 dsim0 pl timeout; "sending dcs data f0 5a 5a failed: -110"
682.655 decon flush: start ret=0 gcon=0x133 trig=0x3061 fcnt=0
683.662 [CRTC:61:gs101-decon0] vblank wait timed out (WARNING)
```

* No read returned anything: every BTA read timed out after 200 ms with `int=0x0` (no
  `RX_DATA_DONE`, no ack/error report). `DPHY_STATUS` went from `0x40f` to `0x10e` after the
  first BTA and never recovered.
* The init stopped at the first long write after the reads (`pl timeout`, payload FIFO). So
  `display_on` and the late `0x35` were never sent and the `rd_diag[display_on]` point was not
  reached. Run 1 sent the same init without errors, so the BTA attempt broke the link.
* There are no `ph timeout`s, because the `0x35` lock from run 1 never happened. The summary
  shows `dsi_-110: 1` (`f0 5a 5a`), `vblank_timeouts: 1`, and DECON/DPP IRQs are all 0
  (`1c2c0000.dsi` 10).
* bl-test: 4 writes, rc=0, sysfs follows, 0 DSI lines in dmesg (the panel never got to
  `enable()`, so no `0x51` was sent).

### 5.3 Findings

1. **Section 3 candidate (b), wrong TE pin, is ruled out.** The bootloader-initialised panel
   drives a clean 60 Hz TE on `gpp0-3`. The wiring is correct.
2. **The bootloader muxes `gpp0-3` as function `0x2`, not EINT (`0xf`).** Our `disp_te_pri_on`
   (`GS101_PIN_FUNC_EINT`) selects `0xf`. Function `0x2` is probably the hardware TE input that
   routes to DECON/DSIM (`HW_TRIG`). With EINT, a TE pulse could reach the GPIO/EINT block but
   not the display hardware. This does not explain the silent pin in run 1, though: gpiomon
   samples the pad directly and saw 0 edges. Both things are needed: the panel must produce
   TE (finding 3), and the pin must use function `0x2`.
3. **After our modeset the panel produces no TE** (same as run 1). The pin was live seconds
   earlier, so the panel resets (prepare) and our init does not bring TE back. Candidate (a) from
   section 3 stays open. In this run the init itself was cut short by the BTA failure, so run 2
   says nothing new about the full init.
4. **The DCS read path does not work yet.** It got no response from the panel and it breaks the next
   long write (lane/D-PHY state `0x40f` -> `0x10e`, plausibly lane 0 not returned to LP-11/stop
   after BTA). The read-back is inconclusive: a silent panel and a broken host BTA cannot be
   told apart from this data.

Rollback: as in run 1, the modules stay loaded with a stuck commit (no rmmod), and the harness
exits by itself after `--max 3600` s. The rollback is a reboot under the harness.

Next candidates (not run): (i) `disp_te_pri_on` with pin function `0x2` (bootloader mux),
run 1 configuration without `rd_diag`. (ii) Fix BTA/turnaround in the DSIM (check the lane
stop state after the read, timeouts) and test it on the bootloader panel *before* any reset,
for example by reading `0x0A` with the panel still showing the bootloader image.

## 6. Run 3 prepared: TE pin `gpp0-3` at function `0x2` (no `rd_diag`)

Route: **driver-side**, not a dtbo/dtb rebuild. On this device the DT (with the dsim
`hw_te_on` -> `disp_te_pri_on` reference in `gs101.dtsi`) is part of the slot_a boot image, so a
DT change means reflashing the boot partition with a new, untested image. For a single
diagnostic run a module-only change is lower risk and keeps the boot image, slot_b and the
debug shell untouched. The DT state stays as is until the result is known.

`gs101-drm` gets a diagnostic parameter `te_func` (int, default `-1` = DT `hw_te_on` state, as
before). With `te_func=N` (0..0xf) the TE-on step of `gs101_dsim_select_te()` (DSIM power on,
before `phy_power_on`/`dsim_reg_init`) does not select the pinctrl state. Instead it
read-modify-writes the `gpp0-3` field (bits 15:12) of the PERIC0 `gpp0` CON register
(`0x10840000 + 0x0`, bank layout from `gs101_pin_peric0[]`) and logs
`te_func: gpp0 CON <old> -> <new>`. TE off still uses `hw_te_off` (input).

Caveat from the run 1/2 data: `te-pin-probe.sh` uses gpiomon, which samples the pad as an
input. It saw 360 edges at boot and 0 after the modeset, so the mux alone probably does not
explain the silent panel. Run 3 tests whether the panel keeps TE when the host mux matches the
bootloader. Besides the gpiomon edges, it also shows whether `MIPI_STATUS.TE` (`te[te_enable]`
with `dsim_dbg=1`) sees TE once the pin uses function `0x2`. The before-modules probe leaves
the pin at CON=0 (gpiomon), so `te_func=2` sets `0x2` explicitly.

| Item | Value |
| --- | --- |
| Source | `drivers/gpu/drm/gs101/gs101_drm_dsim.c` (`te_func`) |
| Build | `cp -a gs101-build-cand27d gs101-build-cand27e`, then the section 4 `make` with `O=/home/user/gs101-build-cand27e`, clang 21, 0 warnings, only `gs101_drm_dsim.o` recompiled |
| `gs101-drm.ko` | `ad773a0e37ca050c45f5ef9142ef5649ce9502cc5ab012b8b8522f7388d07d04` (staged `/home/user/cand27e-tefunc/`), vermagic `7.3.0-rc6-gs101 SMP preempt mod_unload aarch64` |
| `panel-samsung-s6e3hc3.ko` | `fe4897fea0af4906db159821b117acd2fb4839a40ec21d30988c5081501f91c2`, bit-identical to cand27d (`rd_diag` default N, not set) |
| `drm_dma_helper.ko` | bit-identical to cand27b `b411c46d...` |
| phy | staging `82f8edf5...` |

Launcher (checks the clean state and hashes, arms the harness, then starts the run detached):
[run3-tefunc2.sh](../tests/run3-tefunc2.sh), which amounts to:

```
OUT=/home/user/wdt-proof/live-slota-tefunc2-20261219
sudo -n mkdir -m 700 $OUT
sudo -n sh -c "setsid nohup python3 Documentation/gs101/tests/wdt-harness.py $OUT --timeout 120 >$OUT.out 2>&1 </dev/null &"
sudo -n sh -c "TE_PROBE=1 PANEL_KO=/home/user/cand27e-tefunc/panel-samsung-s6e3hc3.ko \
  PANEL_ARGS='tear_on_late=1' DRM_ARGS='dsim_dbg=1 te_func=2' setsid nohup \
  Documentation/gs101/tests/live-tedefer-run.sh $OUT /home/user/cand27e-tefunc/gs101-drm.ko \
  >$OUT/run.out 2>&1 </dev/null &"
```

What to read: `te-probe.txt` [before-modules] `gpp0-3 CON` (expected `0x2`) and its edges;
`dmesg-delta-gs101-drm.txt` `te_func:` line (pin change) and `te[te_enable]`; `te-probe.txt`
[after-modeset] CON and gpiomon edges (success = >0; run 2 at boot: 360 edges per 3 s = 60 Hz rising+falling); `run.log` bl writes.

State at preparation (08:50): run 2 modules still loaded (stuck commit) and the run 2 harness
still running. Rollback = reboot. `gs101-bootctrl status`: `active_slot=_a`, slot_a
successful=1, slot_b `unbootable=0`.
