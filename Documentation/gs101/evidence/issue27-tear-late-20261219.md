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

## 7. Run 3 result (08:57-09:02): pin function `0x2` does not bring TE back

Clean boot on slot_a (up since about 08:48 after the run 2 rollback reboot, kernel `#39`,
`CmaTotal: 98304 kB`, no display modules, no stray harness, `gs101-bootctrl`: `active_slot=_a`,
slot_a successful=1, slot_b `unbootable=0`). [run3-tefunc2.sh](../tests/run3-tefunc2.sh) was run
unchanged from the repo root at `adee43da8`. The harness armed at 08:57:33 in
`/home/user/wdt-proof/live-slota-tefunc2-20261219/` (`SETTIMEOUT(120)` rejected, `GETTIMEOUT=87`).
Every insmod returned rc=0. No freeze, no reset. Input SHA-256 values matched section 6
(`gs101-drm.ko ad773a0e...`, panel `fe4897fe...` with `tear_on_late=1`, phy `82f8edf5...`,
dma `b411c46d...`). Raw logs: [issue27-tefunc2-20261219.log](issue27-tefunc2-20261219.log).
Harness streams (not committed): `kmsg-stream.log`
`0c1aa569dc510dc80be04a88e5844d5fff2ed336270bb309106aaf2759617709`, `dmesg-snap.txt` (09:04
snapshot) `a1d5f4480e36ab2a6daab5742f44a1574cb95964496eaf808cd27b89909716a6`.

### 7.1 TE pin

| Point | `gpp0-3` function | TE |
|---|---|---|
| before-modules (08:57:34, bootloader panel + DECON) | **`CON(0x2)`**, pinmux unclaimed | DAT x1000: 496 x `0x0` / 504 x `0x1`; gpiomon 3 s: **360 edges** (60 Hz) |
| after the probe (gpiomon released the line) | `CON(0x0)` | - |
| our pin change at DSIM power on (`622.931`) | `te_func: gpp0 CON 0x10 -> 0x2010 (gpp0-3 func 0x2)` | - |
| DSIM after `0x35` (`623.35`, `623.63`) | `0x2` | `te[ph_timeout] 50 ms: te_edges=0 te_high=0/2500 cmd_lock=2500/2500`, `MIPI_STATUS=0x0` |
| after-modeset probe (09:01:16) | **`CON(0x2)`** (raw write, so pinmux shows unclaimed) | DAT x1000: **1000 x `0x0`**; gpiomon 3 s: **0 edges** |

The mux now matches the bootloader exactly, and the pad still stays low. The DAT samples were
taken while the pin was at `0x2`, which is the same condition where the bootloader panel showed
a toggling DAT. So the host side reads the pad correctly and the panel drives no TE.

### 7.2 DSI / backlight

```
622.932 dump[power_on] te=on ls1=0x0 dphy=0x40f fifo=0x5507
622.958 PPS 0x0a len 128 -> done (dphy now 0x10f), 0x9d, exit_sleep 0x11, f0 5a 5a, b0/b9/f2/c3/bd/60/f7 ..., 0x53, display_on 0x29 -> all done
623.083 0x15 0x35 (tear_on, late) -> done, ls1=0x6000000 (command lock waits for TE)
623.083 0x39 0x51 -> ph timeout (x2), "failed to enable backlight: -110"
623.626 decon flush: start ret=0 gcon=0x133 trig=0x3061 fcnt=0
624.657 [CRTC:61:gs101-decon0] vblank wait timed out (WARNING)
778-794 bl-test: 4 x 0x51 -> ph timeout each, sysfs write "Operation timed out"
```

* The full init went out without errors (no BTA this time; `dsi_-110: 0`). This is the run 1
  pattern: everything works until `0x35`. After `0x35` the DSIM holds the command path until a TE
  edge arrives (`ls1=0x6000000`, `cmd_lock=2500/2500`), none arrives, and every later write ends
  in a header-FIFO timeout.
* Summary: `ph_timeout: 2`, `vblank_timeouts: 1`, `flip_done_timeouts: 0`. DECON/DPP IRQs all
  0, `1c2c0000.dsi` 38 after the modeset and 42 at run end.
* **Backlight control does not respond.** The sysfs `brightness`/`actual_brightness` values
  follow the writes (200, 2047, 600, 1023), but each write returns `ETIMEDOUT` and 0 of the 4
  `0x51` writes reached the panel (`ph timeout`).

### 7.3 Findings

1. **The hypothesis is refuted: the `gpp0-3` mux is not the cause.** With function `0x2` (the
   bootloader value) set before `phy_power_on`/`dsim_reg_init` and still in place after the
   modeset, the panel drives no TE (0 edges in gpiomon, 0 edges in the DSIM sampler, DAT stuck
   low). The run 2 finding 2 (`0xf` vs `0x2`) can still matter for DECON `HW_TRIG` routing later.
   It does not explain the silent panel.
2. Candidate (a) from section 3 is now the main open question: after our reset/prepare and init
   (all writes acknowledged by the host FIFO, `display_on` sent), the panel does not start
   scanning or producing TE. Things to check next, without `rd_diag`:
   - Compare our init sequence and timings (reset pulse, power rails, delays between `0x11`
     and the first command, PPS vs `0x9d` order) with the downstream s6e3hc3 driver.
   - Skip the panel reset/prepare entirely and send only `0x35` to the bootloader-initialised
     panel (where TE is live). This shows whether the DSIM link itself can reach the panel.
   - Do not send `0x35` (or use `tear_on_late=0` with the command lock disabled) so that the
     later writes (`0x51`) do not depend on TE, and check whether the backlight reacts. That
     shows whether the panel receives commands at all.
3. Here the D-PHY status also goes from `0x40f` to `0x10f` after the first transfer (PPS),
   with no BTA. Bit 10 clearing is therefore normal after the first transfer. Of the run 2
   change (`0x40f` -> `0x10e`), only bit 0 (`0x10f` vs `0x10e`) can be blamed on the read.

Rollback: the modules stay loaded with a stuck commit (no rmmod). The harness keeps petting the
watchdog and exits by itself after `--max 3600` s (about 09:57). The rollback is a reboot under
the harness. State after the run (09:05): `gs101-bootctrl` unchanged (`active_slot=_a`, slot_a
successful=1, slot_b `unbootable=0`). Nothing was flashed, relocked or erased.

## 8. Run 4 prepared: does the panel receive our packets at all? (link probe)

Post-reboot state (09:36, boot `72f2d6b6`, up since 09:26 after the supervisor's run 3 rollback
reboot): no `gs101_drm`/`panel_samsung_s6e3hc3`/`phy_gs101_mipi_dsim`/`drm_dma_helper` loaded,
kernel `#39`, `CmaTotal: 98304 kB`, `gs101-bootctrl`: `active_slot=_a`, slot_a successful=1,
slot_b `unbootable=0`, no `wdt-harness` process, `/dev/watchdog0` held only by systemd (runtime
watchdog 30 s, which the harness disables while armed). `journalctl --list-boots` shows a
single boot after the 09:24 reboot, so there is no boot loop.

**Why this step and not another init variant.** Our init byte stream already matches the
downstream raven driver (`google-modules/display` `samsung/panel/panel-samsung-s6e3hc3.c`,
`s6e3hc3_enable()` and `s6e3hc3_init_cmds`). The order there is reset (same 5/5/10 ms pulse),
PPS, `9d 01`, `11` + 120 ms, `35`, `f0 5a 5a`, `b0 00 06 b9` / `b9 0c 44 0c 44 00 1c`, the TSP
sync pairs, `2a`/`2b`, then `53`, frequency and `29`. The one difference that matters is that
downstream sends `0x35` straight after sleep out, which is the run 1 position (`tear_on_late=0`).
Everything the panel does after our init fits a panel that is still in its post-reset state
(sleep in, TE off): no TE, no BTA response. The DSIM reports every packet as sent, but nothing
shows that the panel received one. All our packets go out in **HS** (the panel sets no
`MIPI_DSI_MODE_LPM`). So the next question to answer is the link, not the init.

**Method.** The bootloader panel is the only panel state with a known-good observable (60 Hz
TE on `gpp0-3`), and run 4 keeps that state. The panel gets `link_probe=1`: `prepare()` takes only
the (already enabled) regulator references and neither toggles reset nor sends the init,
`enable()` sends nothing, and the backlight sends no DCS. After the modeset,
[link-probe-steps.sh](../tests/link-probe-steps.sh) injects single DCS short writes through the
new writable parameter `dcs_probe` (value = DCS command, `| 0x100` = LP/escape mode; only
`10 11 28 29 34 35` are allowed, and only with `link_probe=1`). After each write it counts TE
edges on `gpp0-3` with gpiomon for 2 s:

| Step | Expect if the panel receives it |
|---|---|
| baseline (after modeset, no DCS) | about 240 edges / 2 s (TE survives the DSIM/DECON init) |
| `0x10` HS (sleep in) -\> `0x11` HS (+2 s) | 0 edges -\> TE back |
| `0x110` LP -\> `0x111` LP (+2 s) | 0 edges -\> TE back |
| `0x34` HS, `0x134` LP (tear off) | 0 edges |
| `0x35` HS, `0x135` LP (tear on, last because of CMD_LOCK) | TE back; `dsim_dbg` shows whether `ls1` locks |

How to read it: if baseline is dead, the DSIM/DECON/PHY bring-up itself knocks the panel
out, and the next step is the host power-on path. If HS sleep in stops TE, the HS link works
and the fault is in our reset/init path (the `prepare` order: regulators, reset, PPS before
DSC is enabled). If only LP works, the HS configuration (PLL/timings/lane setup) is broken
and the init must go out in LP, or the D-PHY settings must be fixed. If neither works, the
DSIM-to-panel link is broken in both modes.

| Item | Value |
| --- | --- |
| Source | `panel-samsung-s6e3hc3.c` (`link_probe`, `dcs_probe`), `live-tedefer-run.sh` (`POST_MODESET` hook) |
| Build | `cp -a gs101-build-cand27e gs101-build-cand27f`, then the section 4 `make` with `O=/home/user/gs101-build-cand27f`, clang 21, 0 warnings, only the panel module recompiled |
| `panel-samsung-s6e3hc3.ko` | `911ee5f48a2770a6e5b9c72cc1922b326671d46e7b2b5c20578ff78b197ce36a` (staged `/home/user/cand27f-linkprobe/`), vermagic `7.3.0-rc6-gs101 SMP preempt mod_unload aarch64` |
| `gs101-drm.ko` | bit-identical to cand27e `ad773a0e...` (run with `dsim_dbg=1 te_func=2`) |
| `drm_dma_helper.ko` / phy | cand27b `b411c46d...` / staging `82f8edf5...` |

Launcher: [run4-linkprobe.sh](../tests/run4-linkprobe.sh) (the same checks and harness arming as
run 3, with `PANEL_ARGS='link_probe=1'` and `POST_MODESET=link-probe-steps.sh`).

## 9. Run 4 result (09:41-09:46): DECON runs frames on the bootloader panel's TE; LP sleep out reaches the panel, HS does not

[run4-linkprobe.sh](../tests/run4-linkprobe.sh) was run unchanged at `6a26663fb`, starting from the clean
state in section 8. The harness armed at 09:41:14 (`SETTIMEOUT(120)` rejected, `GETTIMEOUT=87`).
Every insmod returned rc=0. There was no freeze and no reset. The input SHA-256 values matched section 8
(panel `911ee5f4...` with `link_probe=1`, `gs101-drm.ko ad773a0e...` with `dsim_dbg=1 te_func=2`,
phy `82f8edf5...`, dma `b411c46d...`). Raw logs:
[issue27-linkprobe-20261219.log](issue27-linkprobe-20261219.log). Harness streams (not committed):
`kmsg-stream.log` `9c96398fd8cd93cf52488a23033e98bcd3d84a65e47c0aa8f25c16991b60800f`,
`dmesg-snap.txt` `0a9b6dba621047eee186c420b9d694e60dad73ac08ca2d96a1d4c1202707c316`.

**Confounder:** someone pressed the power key during the run (`systemd-logind: Power key pressed
short` at 09:43:29 and twice at 09:43:34). phosh crashed at 09:43:32 and `gs101-phosh.service`
restarted phoc/phosh on our DRM device at 09:43:35. That restart is what produced the 60 Hz
commit burst below.

### 9.1 Timeline (kernel time; insmod gs101-drm at 1026.67 = 09:42:27)

| t | Event |
|---|---|
| 1036.86 | DSIM power on (`te_func` 0x2), `link_probe: prepare/enable` without reset/init/DCS, first DECON flush (`fcnt=0`) |
| 1092.6 | next flush (phoc restart) shows **`fcnt=308`** |
| 1092.6-1097.63 | 141 flushes, `fcnt` 308 -\> 610 (about 60 frames/s), every commit completes |
| 1098.65 | first `vblank wait timed out`: no frame after 1097.63 |
| 09:44:57 | after-modeset probe: `gpp0-3` still `CON(0x2)`, **0 edges** in 3 s |
| 1194-1215 | `dcs_probe` matrix, see 9.2 |
| 1203.94/1203.96 | **two more frames** (`fcnt` 611, 612), 0.24 s after the LP sleep out |

At the end of the run, `decon-fs`, `decon-fd`, `1c0b0000.dpp` and `1c2c0000.dsi` show **610 IRQs each**.
In runs 1-3 they were 0.

### 9.2 DCS -\> TE matrix (`link-probe.txt`)

| Step | `dcs_probe` rc / DSIM | TE edges / 2 s |
|---|---|---|
| baseline (09:45:13) | - | 0 (TE already dead since about 1097.6) |
| `0x10` HS, `0x11` HS, +2 s | `ret=1`, `ls1=0x0` | 0, 0, 0 |
| `0x10` LP | `ret=1` | 0 |
| **`0x11` LP** | `ret=1` | **4** (two pulses; DECON completed 2 frames), then 0 at +2 s |
| `0x34` HS, `0x34` LP | `ret=1` | 0, 0 |
| `0x35` HS, `0x35` LP | `ret=1`, **no `CMD_LOCK`** (`ls1=0x0`) | 0, 0 |

### 9.3 Findings

1. **The DECON/DSIM frame path works when the panel provides TE.** Without our reset/init, the
   bootloader panel kept TE on `gpp0-3` (pin function `0x2` from `te_func=2`). DECON (`HW_TRIG`)
   then started and completed frames, about 60 per second during the phoc burst, and 610
   frame-done IRQs fired on DECON, DPP and DSIM. In runs 1-3 there was no TE and DECON never
   started a single frame. **The vblank/flush blocker of #27 is therefore a consequence of the
   missing TE, not a separate DPU bug** (to be confirmed with a panel that our own init brings up).
2. **TE stops after a few hundred frames without any DCS from us** (0 `tx` lines between 1036.86 and
   1194). After the LP sleep out it stopped again after 2 frames. Two readings fit the data: the panel
   drops out when it receives our HS frame data (for example a DSC/PPS mismatch with what the bootloader
   programmed, or a broken HS link that the panel's error handling reacts to), or the panel was
   disturbed by the phosh restart and the power key. The `fcnt=308` that had accumulated by 1092.6
   with only one flush is not explained yet (the frame-done IRQs carry no timestamps).
3. **LP reaches the panel, HS does not (single trial).** The sequence `0x10`/`0x11` in HS left
   the dead TE dead. The same pair in LP produced TE pulses and 2 frames. All our init commands so
   far went out in HS, which fits every run 1-3 symptom: after reset the panel stays in its
   post-reset state (sleep in, TE off) and no BTA response comes back. Downstream sends commands in HS
   (`dsim_reg_set_cmd_transfer_mode(id, 0)`, no `MIPI_DSI_MODE_LPM` for s6e3hc3), so HS should
   work and our HS setup (PLL/PMSK, D-PHY timings, clock lane) is the suspect.
4. `0x35` did **not** raise `CMD_LOCK` here (`ls1=0x0` after both tear-on writes), unlike runs 1-3.
   The lock therefore depends on DSIM/DECON state (DECON running with `te_func=2`, or DECON
   already started), not on the opcode alone.

State after the run: the run itself sent no disable. At 1406-1427, after the run, phosh blanked the
display (3 x `flip_done timed out`, then `0x28`/`0x10` and unprepare). The panel reset `gpp24-1` is now
low (`DAT(0x0)`), so the panel is held in reset. The modules stay loaded (no rmmod). The
harness exits by itself after `--max 3600` s (about 10:41). **The rollback is a reboot.**
`gs101-bootctrl` is unchanged: `active_slot=_a`, slot_a successful=1, slot_b `unbootable=0`.
Nothing was flashed, relocked or erased.

## 10. Run 5 prepared: our full init with every DCS in LP, plus DSIM/D-PHY register snapshot

Run 5 asks one question: **does our own reset + init bring TE up when the commands go out in LP?**
At the same time it captures the data for the HS fix.

* Panel `init_lpm=1`: `MIPI_DSI_MODE_LPM`, so PPS, the init, `display_on`, tear on and backlight
  all go out in LP (escape mode). Frame data stays HS. `tear_on_late=1` keeps the whole init in front
  of `0x35`, so the init completes even if TE stays dead.
* gs101-drm `dsim_regsnap=1`: at DSIM power on, right after the clocks are enabled and before
  `phy_power_on`/`dsim_reg_init`, it dumps the DSIM link SFRs (0x000-0x123) and the D-PHY bias, PLL,
  MC and MD0-3 ranges. These are exactly the ranges that the downstream `__dsim_dump()`/`__dphy_dump()`
  reads, and at that point they still hold the **bootloader's** HS setup. The same dump runs again
  after `dsim_reg_start`. The diff of the two snapshots gives the PLL/PMSK/timing values that the
  bootloader uses for the HS link that works.
* `te_func=2`, `dsim_dbg=1`, `TE_PROBE=1` as before.

Success criteria: after-modeset `gpp0-3` edges \> 0, DECON frame IRQs \> 0, backlight `0x51`
without `ph timeout`. If TE stays dead even with LP, the regsnap diff is the next lead.

| Item | Value |
| --- | --- |
| Source | `panel-samsung-s6e3hc3.c` (`init_lpm`), `gs101_drm_dsim.c` (`dsim_regsnap`) |
| Build | `cp -a gs101-build-cand27f gs101-build-cand27g`, section 4 `make` with `O=/home/user/gs101-build-cand27g`, clang 21, 0 warnings |
| `gs101-drm.ko` | `38edc4ef4928b98bb494b6302042fb5e01ea47b46ebf0a770cbb642525f86a2b` (staged `/home/user/cand27g-lpm/`) |
| `panel-samsung-s6e3hc3.ko` | `1bdb95251b4306bb7846fbe878d25cae54e78d8dcef3d389b4eecbe3634ed8dc` (same) |
| `drm_dma_helper.ko` / phy | cand27b `b411c46d...` / staging `82f8edf5...` |

Launcher: [run5-initlpm.sh](../tests/run5-initlpm.sh). It needs a clean boot first; the run 4
modules are still loaded.

## 11. Run 5 result (10:27:50-10:32:07): our reset + LP init kills TE

OUTDIR `/home/user/wdt-proof/live-slota-initlpm-20261219` (root-owned). Raw logs (text only):
[issue27-initlpm-20261219.log](issue27-initlpm-20261219.log). The harness was armed before the first
module load (`SETTIMEOUT(120)` rejected with EINVAL, driver maximum 87 s used, as usual). `RUN-DONE` was
written. No freeze happened during the run. The boot ended at 10:35:28 without a shutdown in the
journal, while the harness was still taking snapshots (last `dmesg-snap.txt` 10:35:28). This was the
previous agent session's rollback reboot, which also ended that session. Clean boot at 10:39.

| Probe | Result |
| --- | --- |
| TE `gpp0-3` before modules (bootloader panel) | 359 edges / 3 s (60 Hz) |
| TE `gpp0-3` after reset + init (`init_lpm=1 tear_on_late=1`) + modeset | **0 edges** |
| Init DCS stream (PPS, `0x9d`, `0x11`, 120 ms, `0xf0`...`0x53`, `0x29`) | every packet `tx done`, `ls1=0x0` |
| Late `0x35` | `tx done`, then `ls1=0x6000000` (CMD_MODE active + **CMD_LOCK**) |
| Backlight `0x51` in enable and in the bl test | `ph timeout`, `failed to enable backlight: -110`, `te_edges=0 cmd_lock=2500/2500` |
| DECON/DPP IRQs after modeset | 0; vblank wait and `flip_done` timeouts |
| `regsnap` D-PHY PLL / lane timings vs bootloader | identical (the PHY is not the problem) |

Correction to the first reading: our packets did leave the DSIM. The whole init went out
(`tx done`, no lock) **before** the DECON started. The lock only came after `0x35`, once the DECON
waited for a TE that never arrived. The panel took the packets in and did not wake up.

Confounder logged: `systemd-logind: Power key pressed short` at 10:28:38, together with a burst of
`gsd-media-keys` events, 30 s before the first display module load (`phy` insmod at 10:29:06). That
was the operator, not us (same as 09:43:29). The panel state at the before-modules TE probe (10:28:04)
was unaffected.

## 12. Run 6a result (10:52:27-10:57:02): the reset is the killer

`run6-isoreset.sh noreset`: panel `init_lpm=1 tear_on_late=1 no_reset=1`. This is run 5 exactly,
minus `s6e3hc3_reset()`. cand27h panel `04a8d096eff5f333f2749fd9825fe633e6350833bc0ca2807c2bc6b163a098e7`
(commit `7b1855727`). `gs101-drm.ko` `38edc4ef...` is bit-identical to cand27g. OUTDIR
`/home/user/wdt-proof/live-slota-run6-noreset-20261219`, raw logs
[issue27-run6-noreset-20261219.log](issue27-run6-noreset-20261219.log). The harness was armed, `RUN-DONE`
was written, and there was no freeze or reset.

| Probe | Result |
| --- | --- |
| `prepare:` log | `vddd 1200000 uV -> 1200000 uV, reset=skip init=yes` (bootloader already at 1.2 V; set_voltage is a no-op) |
| TE before modules | 359 edges / 3 s |
| Init + `display_on` + late `0x35` + backlight `0x51`, all LP | every packet `tx done`, `ls1=0x4000000` (CMD_MODE active, **no lock**), 0 `ph timeout`, 0 `-110` |
| **TE after modeset** | **360 edges / 3 s**. The panel keeps its 60 Hz TE through our full init sequence |
| vblank / flip_done timeouts | 0 / 0 |
| DECON / DPP IRQs after modeset | `decon-fs` 1, `dpp0` 1, `dsi` 54. At 947.29 s: `idma_reg_print_irqs_msg(#0) IDMA deadlock irq occur` |
| Backlight writes 200/2047/600/1023 | rc ok, no `-110` |

Stage 2 (`run6-steps.sh`, TE alive, so the reset was isolated on the working panel):

| Step | Result |
| --- | --- |
| baseline | 359 edges |
| `reset_probe=1` (5/5/10 ms pulse, reset GPIO `gpp24-1` ends `out hi` = released) | **0 edges** |
| `dcs_probe 0x111` (LP sleep out) | `-110`, `ls1=0x6000042` (CMD_LOCK, transfer count 0x42) |
| `dcs_probe 0x135` (LP tear on) | `-110`; 0 edges after 3 s and 6 s |

Findings:

1. **The reset kills TE, and the init sequence content does not.** Our whole init in LP on the
   unreset bootloader panel keeps TE. The same panel loses TE on our reset pulse. Run 5 vs 6a differs
   in exactly that one call.
2. After a reset, the panel needs sleep out + tear on before it drives TE again. Once TE stops while
   the DECON runs in TE mode, the DSIM raises CMD_LOCK and blocks every further command. So the
   recovery attempt in stage 2 never left the host. It says nothing about whether the panel would
   have recovered. A post-reset test therefore has to send its DCS in `prepare()`, before the DECON
   starts, as run 5 did.
3. In run 5 that post-reset init did go out (`tx done`). Its PPS and sleep out left **10 ms** after
   reset release (`s6e3hc3_reset()` 5/5/10 ms), and the panel ignored them. The prime suspect is
   therefore a panel that is not ready 10 ms after reset. Polarity is ruled out: the GPIO ends
   released-high, and the run 4/6a bootloader handoff with `GPIOD_OUT_HIGH` keeps the panel running.
4. New, separate blocker for the frame path: even with a live TE, the DECON produced one frame IRQ and
   then `IDMA deadlock` (DPP0). This is the next item after the panel. Run 4 had 610 frame IRQs on the
   bootloader panel without our init, so it may depend on the commit/plane state (to be compared).

## 13. Default changed (handoff) and run 6b prepared: post-reset delay

The working path is now the default in `panel-samsung-s6e3hc3` (cand27i, panel
`eb64c6c778776f292ef620e9f82f2ce3b5de5c184d4122ecfdfb95096f1c830d`, `gs101-drm.ko` unchanged
`38edc4ef...`, staged `/home/user/cand27i-postreset/`, build `cp -a gs101-build-cand27h
gs101-build-cand27i` + the section 4 `make` with `O=/home/user/gs101-build-cand27i`, clang 21, 0 warnings):

* `handoff=1` (default): probe logs whether vci and vddd are already on (`probe: bootloader panel
  powered`). If they are, the **first** `prepare()` skips the reset and sends only the init. Every later
  prepare (after `unprepare()` put the panel in reset and dropped its supplies) still does the full
  reset. That path stays broken until run 6b or a follow-up fixes the reset timing.
* `init_lpm=1`, `tear_on_late=1` are now the defaults (the run 6a configuration).
* `post_reset_ms` (default 10 = unchanged): the wait after reset release before the first DCS.
* Diagnostics kept: `no_reset`, `no_init`, `reset_probe`, `dcs_probe`, `link_probe`.

There is no downstream s6e3hc3 source or bootloader panel trace in the repo or under
`gs101-reference`, so the byte-by-byte comparison of the init against the bootloader is not possible
locally. The 6a result makes it unnecessary for the init. The panel accepts our init content as is.

Run 6b (`run6-isoreset.sh delay120`) is run 5 again (`handoff=0`, our reset, full LP init in prepare
before the DECON starts) with `post_reset_ms=120`. TE after the modeset means the post-reset wait was
the bug: make 120 ms (or the smallest working value) the default, so that DPMS off/on works too.
Still 0 means a minimal matrix follows, one boot each: power-cycle vci/vddd around the reset, longer
reset-low time, and a 120 ms wait before sleep out instead of after reset. Run 6b needs a clean boot,
because the run 6a modules are still loaded and the only rollback is a reboot.

## 14. Run 6b result (`delay120`): a 120 ms post-reset wait does not bring TE back

Run 11:13-11:18 on slot_a after the clean 11:05 boot (kernel #39, CmaTotal 98304 kB, slot_b
bootable), `run6-isoreset.sh delay120`, OUTDIR `/home/user/wdt-proof/live-slota-run6-delay120-20261219`,
raw logs [issue27-run6-delay120-20261219.log](issue27-run6-delay120-20261219.log). Modules: cand27i
panel `eb64c6c7...`, `gs101-drm.ko` `38edc4ef...`, panel args `handoff=0 init_lpm=1 tear_on_late=1
post_reset_ms=120`, drm args `dsim_dbg=1 te_func=2 dsim_regsnap=1`. `wdt-harness.py` armed before the
first module load (`SETTIMEOUT(120)` rejected with EINVAL, driver maximum accepted 87 s, armed at 87 s,
pet every 10 s). The watchdog did not fire; the SoC stayed up and no rollback was needed.

| Check | Result |
| --- | --- |
| TE precheck (operator, 11:13:37, bootloader panel, no modules) | 359 edges / 3 s |
| TE before modules (harness `te-probe`) | 360 edges / 3 s |
| `prepare:` log | `reset=yes (post 120 ms) init=yes`; vddd already 1.2 V |
| Reset release -> first DCS (PPS) | 525.718 -> 525.850 = **131 ms** |
| Init sequence (PPS, `0x9d`, sleep out, 120 ms, `0xf0`...`0x53`, `display_on`, late `0x35`), all LP | every packet `tx done`, `ls1=0x0` until the `0x35` |
| After the late tear on | `ls1=0x6000000` (CMD_LOCK) immediately; the next packet (`0x51`) `ph timeout`, `te_edges=0 cmd_lock=2500/2500` |
| **TE after modeset** | **0 edges / 3 s** (gpp0-3 DAT stuck at 0, 1000/1000 samples) |
| Backlight in `enable()` | `failed to enable backlight: -110` |
| vblank / flip_done timeouts | 1 / 0 (`[CRTC:61:gs101-decon0] vblank wait timed out`, WARN in `drm_atomic_helper_wait_for_vblanks`) |
| DECON / DPP IRQs after modeset and at the end | `decon-fs` 0, all `dpp` 0, `dsi` 28 |
| DSIM `ph timeout` total / `-110` | 6 / 1 |
| Backlight writes 200/2047/600/1023 (sysfs) | sysfs rc ok, but each DCS `0x51` hits `ph timeout` (CMD_LOCK); nothing reaches the panel |
| IDMA deadlock | not reached (no frame was started) |

Findings:

1. The post-reset wait is not the bug. With 131 ms between reset release and the PPS (run 5: 10 ms),
   the panel still produces no TE after our reset + init. The decision tree of section 13 therefore goes
   to the minimal matrix.
2. Same signature as run 5: the host sends everything (`tx done`), CMD_LOCK sets right after tear on
   (the DSIM then waits for a TE that never comes), every later command times out. Because 6a showed the
   same init content working on an unreset panel, the remaining suspects are what the reset does to the
   panel state: supply/reset sequencing (bootloader powers the panel from cold, we pulse reset with the
   rails up), the reset pulse length, or the timing of sleep out relative to PPS.

## 15. Minimal matrix prepared (cand27j): pwrcycle, longpulse, presleep

cand27j adds three panel parameters, all with defaults that keep the cand27i behaviour (`handoff=1
init_lpm=1 tear_on_late=1 post_reset_ms=10` stay the defaults):

* `pwr_cycle_ms` (default 0): before the reset in `prepare()`: reset asserted, vddd and vci disabled (the
  panel is the only consumer, `num_users=1` each; `regulator_ignore_unused` only affects late-init
  cleanup, so dropping our reference really turns the LDOs off; the log reports `regulator_is_enabled`
  during the off phase), wait, vci on, 10 ms, vddd on, 10 ms, then the reset pulse.
* `reset_low_ms` (default 5): the reset-asserted phase of the pulse.
* `pre_sleep_out_ms` (default 0): an extra wait between `PPS_DSC_EN` and sleep out.

| Item | Value |
| --- | --- |
| Build | `cp -a gs101-build-cand27i gs101-build-cand27j`, section 4 `make` with `O=/home/user/gs101-build-cand27j`, clang 21, 0 warnings, only the panel recompiled; checkpatch: no new warnings |
| `panel-samsung-s6e3hc3.ko` | `21fab3484f48c75884c7ebd5489eff27463dafb69ac9745c4be3fda36b2228f2` (staged `/home/user/cand27j-matrix/`) |
| `gs101-drm.ko` | `38edc4ef...` (bit-identical, also staged there); `drm_dma_helper.ko` bit-identical `b411c46d...` |

One boot each, after a clean reboot into slot_a (the display modules cannot be unloaded), all with
`handoff=0 init_lpm=1 tear_on_late=1` and the run 6b harness (watchdog armed before the first module):

| Run | `run6-isoreset.sh` variant | Panel args beyond run 5 |
| --- | --- | --- |
| 6c | `pwrcycle` | `pwr_cycle_ms=200 post_reset_ms=120` |
| 6d | `longpulse` | `reset_low_ms=50 post_reset_ms=120` |
| 6e | `presleep` | `post_reset_ms=10 pre_sleep_out_ms=120` |

TE after the modeset in any of them identifies the fix; that setting becomes the default for every
prepare after the first, with `handoff=1` kept for the first one. If all three stay at 0, the next step is a
reference for the bootloader power-on sequence (vddi/ELVDD ordering, which this driver does not model).
