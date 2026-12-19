# Issue #27: te_defer test on slot_a: DSI -110 not fixed, CMD_LOCK rises on set_tear_on (2026-12-19)

Follow-up to [issue27-gate4-slot-a-cma-20261219.md](issue27-gate4-slot-a-cma-20261219.md)
section 7 (first real modeset: `f0 5a 5a` DCS write times out, `-110`). Device: slot_a,
kernel `7.3.0-rc6-gs101 #39`, `cma=96M`. A compile or a module load is not proof of display
support; the success criteria (0 DSI `-110`, DECON frame IRQs > 0, fbdev on the panel,
backlight DCS reaching the panel) are **not met** by this run.

## 1. Unplanned watchdog reset at 07:07 (previous session, old modules)

The previous session armed the harness at 07:06:39 (`live-slota-20261219/`) to unload the
modules still loaded from the first modeset (06:50). `unbind vtcon1` returned 0 at 07:06:52,
then `rmmod gs101_drm` ran the fbdev `rmfb` commit into the stuck CRTC:

```
07:07:03 gs101-drm: [drm] *ERROR* flip_done timed out
07:07:03 gs101-drm: [drm] *ERROR* [CRTC:61:gs101-decon0] commit wait timed out
07:07:14 [CRTC:61:gs101-decon0] vblank wait timed out   (WARNING, drm_mode_rmfb_work_fn)
07:07:24 gs101-drm: [drm] *ERROR* flip_done timed out   (last journal line of boot -1)
```

The last fsynced harness snapshot is 07:07:29; the `DEADLINE` (07:09:52) never expired, so
this was a real freeze: the pet thread stopped and the hardware watchdog (87 s) reset the SoC.
`journalctl --list-boots`: boot -1 ends 07:07:24, boot 0 starts 07:09:06, slot_a again
(`slot_a raw=030e0000 successful=1`, `slot_b raw=03020000`). Nothing loads the display
modules at boot, so the device came back clean.

**Rule from this:** never `rmmod gs101_drm` while its commit is stuck. Rollback is a reboot
with the harness still armed. [live-tedefer-run.sh](../tests/live-tedefer-run.sh) never rmmods.

## 2. Build

| Item | Value |
|---|---|
| Source | `631c04933` + te_defer/dsim_dbg working-tree change (`git diff` sha256 `30a5a678...`) |
| Build | `make O=/home/user/gs101-build-cand27b LLVM=1 LOCALVERSION= W=1 drivers/gpu/drm/drm_dma_helper.ko drivers/gpu/drm/gs101/gs101-drm.ko`, clang 21.1.8 (`PATH=/usr/lib/llvm21/bin`), 0 warnings |
| `gs101-drm.ko` | sha256 `53e20d023ae112f0e8c69a0ded9bcee55745067760600f78a00aa1a4c192cb5d`, vermagic `7.3.0-rc6-gs101 SMP preempt mod_unload aarch64`, parms `te_defer` (default Y in this build), `dsim_dbg` |
| PHY, panel, `drm_dma_helper` | unchanged staging/cand27b files, sha256 `82f8edf5...`, `6149aef8...`, `b411c46d...` (checked by the run script) |

Build notes: without `LLVM=1` kbuild re-runs Kconfig with gcc (new `GCC_PLUGINS` prompt);
without `LOCALVERSION=` the dirty tree gives vermagic `7.3.0-rc6-gs101+` (insmod would refuse);
`drm_dma_helper.ko` must be in the same make call or modpost reports its symbols undefined.

## 3. Guarded run (07:26-07:30)

Harness [wdt-harness.py](../tests/wdt-harness.py) (sha256 `1690d51d...`) armed 07:26:40
(`GETTIMEOUT=87`, pet 10 s, fsynced snapshots every 5 s) in
`/home/user/wdt-proof/live-slota-tedefer-20261219/`. Sequence by
[live-tedefer-run.sh](../tests/live-tedefer-run.sh) through
[live-insmod-step.sh](../tests/live-insmod-step.sh) (now takes `INSMOD_ARGS`), one `DEADLINE`
per step: PHY (20 s settle) -> panel (20 s) -> `drm_dma_helper` (15 s) -> `gs101_drm dsim_dbg=1`
(150 s) -> backlight writes (DEADLINE 120 s). All insmod rc=0, no freeze, no reset. Raw logs:
[issue27-te-defer-20261219.log](issue27-te-defer-20261219.log) (sha256 `5b48809c...`).

DSIM transfers of the panel init (`dsim_dbg=1`, abridged):

```
1193.206 dump[power_on] te=off ls1=0x0 dphy=0x40f fifo=0x5507 te0=0x1c te1=0x34073c3e opt=0x0
1193.227 tx type=0x0a len=128 (PPS)            ls1=0x0       -> done ls1=0x0
1193.227 tx type=0x15 d0=0x9d (PPS_DSC_EN)     ls1=0x0       -> done ls1=0x0
1193.227 tx type=0x05 d0=0x11 (exit_sleep)     ls1=0x0       -> done ls1=0x0
         (120 ms)
1193.349 tx type=0x15 d0=0x35 (set_tear_on)    ls1=0x0       -> done ls1=0x6000000
1193.349 tx type=0x39 d0=0xf0 (f0 5a 5a)       ls1=0x6000000 int=0x20000000
1193.559 dump[ph_timeout] te=off ls1=0x6000000 fifo=0x15107 cmdst=0x0
1193.613 te[ph_timeout] te=off 50 ms: te_edges=0 te_high=0/2500 cmd_lock=2500/2500
1193.613 dsim0 ph timeout (type=0x39 len=3) ... panel: sending dcs data f0 5a 5a failed: -110
1193.613 dump[te_enable] te=on ls1=0x6000000 fifo=0x15107
1193.667 te[te_enable] te=on 50 ms: te_edges=0 te_high=0/2500 cmd_lock=2500/2500
1193.667 decon flush: start ret=0 gcon=0x133 trig=0x3061 shd=0x80100000 pend=0x0 fcnt=0
1194.678 [CRTC:61:gs101-decon0] vblank wait timed out (WARNING, fbdev modeset)
```

| Metric | Result |
|---|---|
| DSI `-110` | **1** (`f0 5a 5a`, the packet after `set_tear_on`, as before) |
| `ph timeout` | 1, `FIFOCTRL=0x15107` (1 header pending), `CMD_STATUS=0` |
| `LINK_STATUS1` | `0x0` up to and including the `set_tear_on` pre-check, `0x6000000` (`CMD_MODE_STATUS=1`, `CMD_LOCK=1`, `CMD_TRANSF_CNT=0`) within 224 us after `set_tear_on` went out; `LINK_STATUS0/2/3=0` at the timeout |
| CMD_LOCK samples | 2500/2500 in both 50 ms windows (timeout, after TE mux) |
| TE (DSIM `MIPI_STATUS.TE`) | 0 edges, 0 high samples, pin muxed off **and** on |
| DECON | started by the flush (`ret=0`), `FRAME_COUNT=0`; IRQs `decon-fs/fd/ext` and all `dpp` **0**, `1c2c0000.dsi` 6 |
| vblank waits | 1 `vblank wait timed out`, 0 `flip_done` timeouts within the window |
| DRM state | `crtc[61] enable=1 active=1`, `plane[37] fb=62`, `connector[36] DSI-1` |
| Backlight | writes 200/2047/600/1023 rc=0, `actual` follows, dmesg delta only the marker: still no DCS (panel `prepared=false`) |
| Panel visibly on / brightness change | not observed (no operator at the panel); with `prepared=false` not expected |

## 4. Findings

1. **te_defer hypothesis rejected.** With the TE pin muxed off from DSIM power-on until the
   CRTC flush, the lock appears at exactly the same packet. CMD_LOCK is not caused by a TE
   pulse reaching DSIM. te_defer is kept only as an opt-in diagnostic (default now N).
2. **The lock is tied to `set_tear_on` itself.** The DSIM sat idle (`LINK_STATUS1=0`) for
   120 ms after `exit_sleep_mode`, then entered command-mode-active + lock within 224 us of
   transmitting DCS `0x35`. A timer is unlikely in such a narrow window. Most likely the DSIM
   (or the panel/DSIM handshake) switches to TE-synchronised command scheduling once tear-on
   is sent and then holds SFR packets until a frame from DECON completes, which never
   happens during panel prepare.
3. `MIPI_STATUS.TE` stayed 0 also with the pin muxed on after `set_tear_on` was sent; on this
   SoC the TE pin presumably feeds DECON (`TRIG_CON` HW trigger from DDI0), not this DSIM
   bit. The sampler's `te_edges` is therefore inconclusive (noted in the driver).
4. DECON started but produced no frame (`FRAME_COUNT=0`, no IRQ). Whether that is because the
   DSIM still holds a stuck header, because no TE reaches DECON, or a DECON trigger issue is
   open.

## 5. Next experiment (run 07:54, see [issue27-tear-late-20261219.md](issue27-tear-late-20261219.md))

Panel module parameter `tear_on_late` (new, default N): skip `set_tear_on` in the init
sequence and send it in `enable()` after `display_on`. Expected if finding 2 holds: the full
init sequence and `display_on` go through (`prepared=true`), CMD_LOCK rises after the late
`0x35`, and the outcome of the DECON start (frame IRQs, lock release, backlight DCS) shows
whether TE-synchronised operation works once DECON runs.

| Module | sha256 | Staged at |
|---|---|---|
| `gs101-drm.ko` (te_defer default N) | `6c21decfab6d11406dc2926903cb9cf66e0c03ae4c0f90cd13476efc1fefa83a` | `/home/user/cand27c-tearlate/` |
| `panel-samsung-s6e3hc3.ko` (`tear_on_late`) | `08cb09740168b3c135d85c9012c3935b8c31b57c4a74d581082b1e959d294e68` | same |

Run after a reboot into a clean slot_a (the current boot holds a stuck commit; no rmmod):

```
OUT=/home/user/wdt-proof/live-slota-tearlate-20261219
sudo -n mkdir -m 700 $OUT
sudo -n sh -c "setsid nohup python3 Documentation/gs101/tests/wdt-harness.py $OUT >$OUT.out 2>&1 </dev/null &"
sudo -n sh -c "PANEL_KO=/home/user/cand27c-tearlate/panel-samsung-s6e3hc3.ko PANEL_ARGS=tear_on_late=1 \
  DRM_ARGS=dsim_dbg=1 setsid nohup Documentation/gs101/tests/live-tedefer-run.sh $OUT \
  /home/user/cand27c-tearlate/gs101-drm.ko >$OUT/run.out 2>&1 </dev/null &"
```

Fallback hypotheses if the late tear-on still blocks: CMD_TE_CTRL0/1 (TE protect/timeout,
`te1=0x34073c3e`) and `OPTION_SUITE` (`opt=0`, e.g. `OPT_CM_EXT_CMD_ALLOW`) versus the
panel's tear-on timing; DECON trigger unmask versus TE edge count.
