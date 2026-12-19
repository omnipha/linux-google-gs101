# Issue #27 gate 4: slot_a attempt with the known-good kernel + `cma=96M` (2026-12-19)

Authorised by the supervisor (session 5ffa725b, 06:32 CET) as a revision of gate 4:
slot_a = bit-exact copy of `boot_b` (kernel `#39`, known good) + the gate 3
`wdt90-cma96` vendor_boot. slot_b stays untouched as the rollback slot. Purpose: give the
display pipeline enough CMA (see
[issue27-live-module-test-20261219.md](issue27-live-module-test-20261219.md) section 6)
and then do the first real DSI mode-set under the watchdog harness.

## 1. Backups (before any write, 06:34)

Appended to `/home/user/backup-parts-20261219/SHA256SUMS`:

| File | SHA-256 |
|---|---|
| `boot_a.pre-gate4-0640.bin` (2026-12-17 staged kernel that froze) | `80acb1869678a3a44a588193b8a6e79993a55d75adb47179395c4e209928642f` |
| `vendor_boot_a.pre-gate4-0640.bin` | `a71a42a930641d5ad5a743eaacd57a2cdb3e15c7c85de493aa156fd780082090` |
| `devinfo.pre-gate4-0640.bin` | `19d2f0c3e19ca08e5cd911fbbb3f5978e50618b1472283470ca0e5b13c1721a7` |

## 2. slot_a writes (`dd bs=1M conv=fsync`, then `drop_caches` and readback)

| Partition | Source | Readback |
|---|---|---|
| `boot_a` (64 MiB) | `/dev/disk/by-partlabel/boot_b`, whole partition | whole-partition sha256 `a8002dff35f42ad6c7701bfde2104c10a555740acf958880476b107b651a1fad` == `boot_b` |
| `vendor_boot_a` | `/home/user/cand27b-images-wdt90-cma96/vendor_boot.img` (23 633 920 B) | sha256 of the first 23 633 920 B `d38ab61574e6c79a217a2c189e70654422207290a1e976c3c9753f86b810f667` == image |
| `boot_b`, `vendor_boot_b` | not written | `a8002dff...`, `4151d4ef...` unchanged |

vendor cmdline of slot_a: `... pmos.debug-shell s3c2410_wdt.tmr_atboot=1 watchdog.open_timeout=90 cma=96M`
(60 s debug-shell auto-continue verified by the build script).

## 3. Why devinfo alone is not enough

`bl1_a` selects the slot from UFS `bBootLunEn` (`1` = A, `2` = B) and rewrites devinfo to
match it if the selected slot lacks `ACTIVE`
([issue27-abl-fallback-proof-20261219.md](issue27-abl-fallback-proof-20261219.md) section 2,
`0x1c34..0x1cac`). A devinfo-only flip would be undone by BL1 and slot_b would boot again.
So the flip is: `bBootLunEn 2 -> 1` (proven route from 2026-12-05) **and** devinfo.

## 4. Tools

- [`gs101_bootlun/`](../tests/gs101_bootlun/) (new source; the 2026-12-05 binary and source
  were no longer on the device): transient module that resolves `ufshcd_query_attr` via
  `register_kprobe`/`unregister_kprobe`, checks the KCFI hash in front of it (`-4`) against
  `expect_kcfi` and refuses on mismatch, checks that SCSI host 0 is `ufshcd`, mirrors the
  sysfs read path (`host_sem`, runtime-PM get/put) and reads, optionally writes and reads back
  `QUERY_ATTR_IDN_BOOT_LU_EN`. Built out-of-tree against `/home/user/gs101-build-cand27b`
  (same source and config as the running `#39` apart from the DRM options; the DRM modules
  from that tree already run on `#39`). `gs101_bootlun.ko` sha256
  `4f439933aa9b20dbb35a9ad3832d7ce9cde6c32576a70219e6c7d9d1eab4cece`, vermagic
  `7.3.0-rc6-gs101 SMP preempt mod_unload aarch64`, all undefined symbols exported by `#39`.
  The compiled call site checks `0x8e619c98`, the same KCFI tag as on 2026-12-05.
  Read-only run 06:36 (dmesg 3032 s): `ufshcd_query_attr kcfi@-4=0x8e619c98 expect=0x8e619c98`,
  `READ bBootLunEn ret=0 val=0x00000002`.
- [`gs101-bootctrl`](../rootfs/usr/local/bin/gs101-bootctrl) `set-active _a|_b RETRY`
  (new; `status` and `mark-successful` unchanged): writes only `0x30..0x37`, keeps
  `FASTBOOT_OK`, clears `SUCCESSFUL` on the target, only drops `ACTIVE` on the other slot,
  refuses if the fallback slot is not successful, compares the whole devinfo on readback.
  Self-test on a copy of the backup: `0208000003060000 -> 020c000003020000`, `cmp -l` shows
  only bytes `0x31` and `0x35` changed; the reverse call is refused because slot_a is not
  successful. Installed to `/usr/local/bin` (sha256 `86761315...`).

## 5. Flip plan and expected bound

1. `insmod gs101_bootlun.ko write=1 value=1 expect_kcfi=0x8e619c98` -> readback 1; `rmmod`.
2. `gs101-bootctrl set-active _a 2` -> slot_a `020c0000`, slot_b `03020000`.
3. Commit + push, `sync`, one `systemctl reboot`.

With slot_a `retry=2`, slot_b successful: BL1 pass 1 decrements to 1 and boots slot_a; if
that hangs, the boot-armed watchdog (`tmr_atboot=1`, core pets it until
`open_timeout=90` s, systemd normally takes over at ~62 s) resets; pass 2 decrements to 0;
pass 3 flips back to slot_b (`bBootLunEn=2`) and resets. If slot_a reaches userspace,
`gs101-mark-boot-successful.service` marks it successful.

## 6. Flip executed (06:37 CET, dmesg 3080 s, boot `9a2a5c1d`)

```
gs101_bootlun: ufshcd_query_attr=... kcfi@-4=0x8e619c98 expect=0x8e619c98
gs101_bootlun: READ bBootLunEn ret=0 val=0x00000002
gs101_bootlun: WRITE bBootLunEn=1 ret=0
gs101_bootlun: READBACK bBootLunEn ret=0 val=0x00000001
sysfs boot_lun_enabled: 0x00000001
gs101-bootctrl set-active _a 2: devinfo 0x30..0x37: 0208000003060000 -> 020c000003020000
active_slot=_a
slot_a: retry=2 successful=0 unbootable=0 active=1 fastboot_ok=1 raw=020c0000
slot_b: retry=3 successful=1 unbootable=0 active=0 fastboot_ok=0 raw=03020000
devinfo sha256 29e94cdd45505c941c443aa3fce94ce30d53318bf5b5fcbb54c2d4d95d71c115
```

Next: `sync`, one `systemctl reboot`.

## 7. Results after reboot

### 7.1 slot_a boot: PASS (first attempt)

Re-verified at 06:47 CET by the next session (boot `0f733099-9418-4d53-bca9-c55d22648890`):

| Item | Value | Source |
|---|---|---|
| kernel start | 06:38:31 CET (`btime 1797658711`) | `/proc/stat` |
| journal boot 0 | first entry 06:39:33 (kernel +62 s, after the 60 s debug shell); boot -1 `9a2a5c1d` ended 06:38:10 | `journalctl --list-boots` |
| `uname -v` | `#39 SMP PREEMPT Wed Dec 16 22:43:23 CET 2026` (gregor@vmware007, Ubuntu clang 21.1.8) = slot_b kernel | `uname -a`, dmesg |
| cmdline | contains `pmos.debug-shell s3c2410_wdt.tmr_atboot=1 watchdog.open_timeout=90 cma=96M` (vendor_boot_a) plus `exynos_drm.panel_name=samsung-s6e3hc3 ... console=tty0` (ABL) | `/proc/cmdline` |
| CMA | `cma: Reserved 96 MiB at 0x00000000f2800000`; `CmaTotal 98304 kB`, `CmaFree 85912 kB` (was 16384 kB on slot_b) | dmesg, `/proc/meminfo` |
| `boot_lun_enabled` | `0x00000001` | `/sys/devices/platform/soc@0/14700000.ufs/attributes/` |
| watchdog | `[0.235864] s3c2410-wdt 10060000.watchdog: starting watchdog timer`, `watchdog active, reset enabled`; `[62.089020] systemd: Using hardware watchdog /dev/watchdog0`, `hardware timeout of 30s` | dmesg |
| debug shell | `[62.361181] debug_shell: 60s timeout reached without /tmp/debug_shell_hold; auto-continuing boot` | journal `-b 0` |
| mark-successful | `06:39:35 gs101-bootctrl: slot_a: updated 010c0000 -> 030e0000 (retry=3 successful=1)` | journal `-b 0` |
| `sudo -n gs101-bootctrl status` | `active_slot=_a`; slot_a `retry=3 successful=1 active=1 fastboot_ok=1 raw=030e0000`; slot_b `retry=3 successful=1 active=0 raw=03020000` | |
| devinfo sha256 | `290c97ebaabf1fcf099ac393aed18e3c11929ec70441fe40a57b1f58a44feb2d` | `sha256sum /dev/disk/by-partlabel/devinfo` |
| dmesg | no Oops/BUG/panic (only cmdline/ramoops matches); `/sys/fs/pstore` empty | `dmesg` |
| display modules | none loaded; `/sys/class/backlight` empty; `/sys/class/drm` `card0 card1 card1-Unknown-1 renderD128`; `devices_deferred` empty | |
| battery / thermals | 94 % / 51-53 C | |

slot_a booted on the first pass: raw `010c0000` at mark-successful time shows BL1 consumed
one retry (2 -> 1), as expected for `successful=0`. slot_b is untouched and still
`successful=1`, so it remains a valid fallback.

`gs101-bootctrl status` needs root (`PermissionError` on `/dev/disk/by-partlabel/devinfo` as
user); run it with `sudo -n`.

> [!NOTE]
> With slot_a now `successful=1`, gate 2 finding 2 applies: BL1 does not consume retries for
> a successful slot. A watchdog reset during the module test therefore reboots **slot_a
> again**, not slot_b. That is harmless because the display modules are quarantined and never
> load at boot; the slot_b fallback only engages if slot_a itself stops booting.

### 7.2 Step 5: guarded module sequence: no freeze; first real modeset fails at DSI DCS

Harness [`wdt-harness.py`](../tests/wdt-harness.py) (sha256 `1690d51d...`) armed 06:48:13
(pid 9549, `SETTIMEOUT(120)` rejected, `GETTIMEOUT=87`, pet every 10 s, fsynced
`dmesg-snap.txt`/`kmsg-stream.log` every 5 s), output in
`/home/user/wdt-proof/live-slota-20261219/`. One load per
[`live-insmod-step.sh`](../tests/live-insmod-step.sh) (sha256 `1affe419...`) step, with a
`DEADLINE` armed for every step. Module files are decompressed from the quarantine
`/usr/local/lib/gs101-drm-staging/7.3.0-rc6-gs101/` plus `drm_dma_helper.ko` from
`/home/user/cand27b-images/`. All four SHA-256 values equal the ones in
[issue27-live-module-test-20261219.md](issue27-live-module-test-20261219.md) section 2;
vermagic `7.3.0-rc6-gs101 SMP preempt mod_unload aarch64`. Order as requested:
PHY, then panel, then `drm_dma_helper` (dependency) and `gs101_drm`. Raw step logs and dmesg
deltas: [issue27-slot-a-modeset-20261219.log](issue27-slot-a-modeset-20261219.log)
(sha256 `f3c85f0e...`).

| Step | Time | insmod rc | Settle | dmesg delta | Result |
|---|---|---|---|---|---|
| `phy_gs101_mipi_dsim` | 06:48:27 | 0 | 60 s | own marker only | `phy-phy-mipi-dsim0.3` appears, nothing deferred. **PASS** |
| `panel_samsung_s6e3hc3` | 06:49:32 | 0 | 60 s | own marker only | loaded, not bound yet (no DSI host). **PASS** |
| `drm_dma_helper` | 06:50:38 | 0 | 15 s | own marker only | **PASS** |
| `gs101_drm` | 06:50:53 | 0 | 150 s | 61 lines, 4 "bad markers" (one WARNING splat) | full bind, fbdev OK, modeset ran, panel init **failed**, **no freeze** |

`gs101_drm` delta (abridged; complete in the log):

```
[742.137191] gs101-drm gs101-drm: components bound (dpps=6)
[742.162063] gs101-drm gs101-drm: conflicting aperture cleared
[742.162142] gs101-drm-decon 1c300000.display-controller: quiesced active bootloader DECON0 (ret=0)
[742.162479] [drm] Initialized gs101-drm 1.0.0 for gs101-drm on minor 2
[742.175622] Console: switching to colour frame buffer device 90x97
[742.175661] gs101-drm gs101-drm: [drm] fb0: gs101-drmdrmfb frame buffer device
[752.738825] gs101-drm-dsim 1c2c0000.dsi: dsim0 ph timeout (type=0x39 len=3): ls1=0x6000000 mipi=0x0 dphy=0x10f cfg=0x4887c7f int=0x0 fifo=0x15107 cmd=0x0
[752.738868] panel-samsung-s6e3hc3 1c2c0000.dsi.0: sending dcs data f0 5a 5a failed: -110
[753.761853] [CRTC:61:gs101-decon0] vblank wait timed out
[753.761896] WARNING: drivers/gpu/drm/drm_atomic_helper.c:1928 at drm_atomic_helper_wait_for_vblanks+0x1e8/0x234, CPU#2: kworker/2:1/81
  ... drm_client_modeset_commit -> __drm_fb_helper_restore_fbdev_mode_unlocked -> output_poll_execute
```

State after the step (06:53-06:54):

| Item | Value |
|---|---|
| lsmod | `gs101_drm` 0, `drm_dma_helper` 2, `panel_samsung_s6e3hc3` 1, `phy_gs101_mipi_dsim` 1 |
| `/sys/class/drm` | `card0 card2 card2-DSI-1 renderD128`; `card2-DSI-1 status=connected enabled=enabled` (simpledrm `card1` removed by the aperture takeover) |
| fb0 | `1440,3120`, 16 bpp (RG16, 8 986 624 B GEM DMA buffer at `dma_addr 0xf3500000` in the CMA area) |
| CMA | `CmaFree 77136 kB` of 98304 kB (16 MiB made fbdev fail on slot_b; 96 MiB fixes it) |
| DRM state | `crtc[61] gs101-decon0 enable=1 active=1`, mode `"1440x3120": 60 298620 ...`, `plane[37] gs101-win0 fb=62 allocated by [fbcon]`, `connector[36] DSI-1 crtc=gs101-decon0` |
| IRQs | `1c2c0000.dsi` 5; `decon-fs`, `decon-fd`, `decon-ext` and all `dpp` **0**: DECON never started or finished a frame |
| `devices_deferred` | empty |
| `phoc` | still running (pid 5151) on the removed simpledrm card; screen state not observed (no operator looking at the panel) |

Backlight test (06:53:33-06:53:48, `DEADLINE` armed):

```
write 512  rc=0 brightness=512  actual=512
write 2047 rc=0 brightness=2047 actual=2047
write 1023 rc=0 brightness=1023 actual=1023
bl_power 4 rc=0, bl_power 0 rc=0
dmesg delta: only the "bl-test: start" marker
```

This is **not** proof that backlight control works. `s6e3hc3_bl_update_status()` returns 0
without sending DCS while `!ctx->prepared || !ctx->enabled`
([panel-samsung-s6e3hc3.c](../../../drivers/gpu/drm/panel/panel-samsung-s6e3hc3.c#L316-L330)),
and `s6e3hc3_prepare()` left `prepared=false` because `s6e3hc3_init_sequence()` failed. The
sysfs path works; the DCS brightness path was never exercised.

Harness stopped cleanly at 06:54:42 (`STOP`, 78 snapshots, magic close,
`RuntimeWatchdogUSec` back to `t 30000000`). Uptime 16 min, load 0.3. The modules stay loaded
in this boot; systemd's 30 s hardware watchdog covers a later hard freeze (it would reboot
slot_a, where nothing loads the modules).

### 7.3 Findings

1. **CMA fix confirmed.** With `cma=96M`, fbdev emulation succeeds (`fb0` 1440x3120) and the
   fbdev client sends the **first real atomic modeset** through DECON0 -> DSIM0 -> panel.
2. **The 2026-12-05 freeze does not recur on `#39`.** The same failure signature
   (`-110` on DCS, `vblank wait timed out`) now ends in a WARNING plus an inactive display
   instead of a SoC freeze. The harness never had to reset the SoC.
3. **The blocker is now the DSI command path during panel prepare.** In
   `s6e3hc3_init_sequence()`, the PPS, `0x9d 0x01`, `exit_sleep_mode` and `set_tear_on`
   writes went through: each send waits for the PH FIFO to drain, and there are 5 DSIM
   interrupts. Then the fifth packet (`f0 5a 5a`, the first generic long write `0x39` after
   the 120 ms sleep-out delay) stuck in the header FIFO:
   - `FIFOCTRL=0x15107`: 1 header pending (`[21:16]=1`), `EMPTY_PH_SFR` (bit 10) clear,
     payload FIFO empty (bit 8 set), RX empty.
   - `LINK_STATUS1=0x6000000`: `CMD_MODE_STATUS=1`, `CMD_LOCK_STATUS=1`,
     `CMD_TRANSF_CNT=0`.
4. **Working hypothesis (not proven):** `drm_atomic_helper_commit_modeset_enables()` enables
   the CRTC (DECON command mode) **before** the bridge/panel `pre_enable`. Once `set_tear_on`
   is in place, DSIM holds the command lock for a frame transfer that never starts (0 DECON
   frame IRQs), so later SFR packets cannot be sent. Candidate fixes, in order:
   (a) send the panel init with the DSIM SFR path unlocked / before DECON start
   (`prepare_prev_first` / `pre_enable` ordering in the DSI host bridge);
   (b) move `set_tear_on` to the end of the init sequence;
   (c) dump `DSIM_LINK_STATUS0..3` and the DECON trigger/TE configuration at the timeout.
   Each fix needs a module rebuild and another guarded run on this slot. No kernel or boot
   image change is needed for that: the modules load from files.

Slot flags unchanged after the test (`slot_a raw=030e0000`, `slot_b raw=03020000`).
