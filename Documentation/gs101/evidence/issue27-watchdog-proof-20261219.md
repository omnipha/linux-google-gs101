# Issue #27 gate 2: hardware watchdog reset proof on slot_b (2026-12-19)

Status: **PASS, executed 2026-12-19 05:45 CET** (sections 1-4 were committed before the test in
`2f384f993`; results in section 5). Device `mb010`, slot_b `cand31-final` (kernel
`7.3.0-rc6-gs101 #39`), up since 00:59, battery 94 %, 50-51 C.

Purpose: prove that an un-petted `s3c2410-wdt` (`10060000.watchdog`) resets the SoC and that
BL1/ABL then boots slot_b again with exactly one retry consumed. Without that, a frozen
slot_a attempt is unbounded (see
[issue27-abl-fallback-proof-20261219.md](issue27-abl-fallback-proof-20261219.md)).

## 1. Who pets the watchdog

| Fact | Evidence |
|---|---|
| Holder of `/dev/watchdog0` | `/proc/1` (`systemd`), the only process with an fd on `/dev/watchdog*` (scan of `/proc/*/fd`) |
| Config | `/etc/systemd/system.conf.d/watchdog.conf`: `RuntimeWatchdogSec=30s`, `RebootWatchdogSec=10min`; no other `system.conf` drop-in |
| Open time | journal `01:00:34 systemd[1]: Using hardware watchdog /dev/watchdog0: 'S3C2410 Watchdog', version 0` / `Watchdog running with a hardware timeout of 30s`, i.e. about 62 s after kernel start (systemd starts only after the 60 s pmOS debug-shell wait) |
| Driver state at probe | `s3c2410-wdt 10060000.watchdog: watchdog inactive, reset disabled, irq disabled` (so nothing arms it before userspace) |
| DT | `google,gs101-wdt`, `samsung,cluster-index = 0`, `samsung,syscon-phandle`, `timeout-sec = 30`, no `status` override |
| Kernel | `CONFIG_S3C2410_WATCHDOG=y`, `CONFIG_WATCHDOG_NOWAYOUT` not set, `CONFIG_WATCHDOG_HANDLE_BOOT_ENABLED=y` |
| Persistent store | `ramoops@fd3ff000` 4 MiB registered (`console-ramoops` expected after a reset if DRAM is preserved) |

## 2. Pre-state

| Item | Value |
|---|---|
| `gs101-bootctrl status` | `active_slot=_b`; slot_a `retry=2 successful=0 raw=02080000`; slot_b `retry=3 successful=1 raw=03060000` |
| devinfo sha256 (whole partition) | `19d2f0c3e19ca08e5cd911fbbb3f5978e50618b1472283470ca0e5b13c1721a7` |
| devinfo bytes `0x30..0x37` | `02080000 03060000` |
| boot_id | `6e1bf8ad-a712-4981-8a47-939648341129` |
| `/sys/fs/pstore` | empty |
| Observation supporting gate 1 | the boot at 00:59 consumed one retry on slot_b (`gs101-mark-boot-successful` log: `slot_b: updated 02040000 -> 03060000 (retry=3 successful=1)`, i.e. BL1 had decremented 3 -> 2 and set no successful bit before the heal) |

## 3. Test plan

1. Commit and push this document (done before step 2).
2. Stop the petter cleanly: `busctl set-property org.freedesktop.systemd1
   /org/freedesktop/systemd1 org.freedesktop.systemd1.Manager RuntimeWatchdogUSec t 0`
   (systemd disables the card and closes the device). Verify with a `/proc/*/fd` scan that
   nobody holds `/dev/watchdog0`.
3. A detached helper (`setsid`, root) opens `/dev/watchdog0`, issues `WDIOC_GETSUPPORT`,
   `WDIOC_SETTIMEOUT` = 15 s (reads back `WDIOC_GETTIMEOUT`), writes a marker to `/dev/kmsg`,
   `sync`s and logs to `/home/user/wdt-proof/`. It never writes to the device again and does
   not close it (no magic close).
4. Expected: reset about 15 s later; BL1 runs, slot_b boots, retry decremented once and
   healed by `gs101-mark-boot-successful.service`.
5. Safety net inside the helper: if the SoC is still running 60 s after the timeout it writes
   the magic close `V`, restores `RuntimeWatchdogUSec=30s` and logs `NO_RESET`
   (=> PACKAGE_BLOCKED, slot_a stays forbidden).
6. After the reset: collect `journalctl -b -1`, `/sys/fs/pstore`, devinfo before/after,
   boot_id change, and complete this document.

## 4. Known risk (accepted by the supervisor)

No fastboot host is attached. If a watchdog reset makes the ABL stop in fastboot/upload mode
instead of continuing the boot, the device needs the operator. That is part of what the test
establishes; the retry bytes show only a slot_b boot, which has no downside on its own.

## 5. Results (gate 2 PASS)

Helper: [`wdt-fire-test.py`](../tests/wdt-fire-test.py), launched 05:45:04 CET as
`sudo -n sh -c 'setsid nohup python3 /home/user/wdt-proof/wdt-fire-test.py /home/user/wdt-proof/wdt-fire.log 15 >/home/user/wdt-proof/helper.out 2>&1 </dev/null &'`
after `busctl set-property ... RuntimeWatchdogUSec t 0` (05:44:52) and a `/proc/*/fd`
scan with no holder (05:44:53).

`/home/user/wdt-proof/wdt-fire.log` (complete; `helper.out` is 0 bytes, i.e. no traceback):

```
05:45:04 opened /dev/watchdog0
05:45:04 support options=0x8180 fw=0 identity='S3C2410 Watchdog'
05:45:04 SETTIMEOUT(15) returned 15
05:45:04 GETTIMEOUT=15
05:45:04 GETTIMELEFT=14
05:45:04 armed; not petting
```

The `NO_RESET` line (written 75 s after arming if the SoC survives) never appeared.

Timeline (CET):

| Time | Event | Source |
|---|---|---|
| 05:44:52 | systemd runtime watchdog disabled (`RuntimeWatchdogUSec t 0`) | journal `-b -1` (sudo log) |
| 05:45:04 | helper armed `/dev/watchdog0`, 15 s, kmsg marker `wdt-fire-test: watchdog armed, no petting, expecting SoC reset` | `wdt-fire.log`, journal `-b -1` |
| 05:45:13 | last journal entry of boot `6e1bf8ad` (sshd, 9 s after arming) | `journalctl --list-boots` |
| ~05:45:19 | expected watchdog expiry (arming + 15 s) | computed |
| 05:45:41 | kernel start of the new boot: `/proc/stat` `btime 1797655541` (`date -d @1797655541`) | `/proc/stat` |
| 05:46:44 | systemd: `Using hardware watchdog /dev/watchdog0` / `hardware timeout of 30s` (btime + 63 s, same 60 s debug-shell pattern as before the test) | journal `-b 0` |
| 05:46:45 | `gs101-bootctrl: slot_b: already marked successful (retry=3); no write needed` | journal `-b 0` |

Kernel start is 37 s after arming, i.e. ~22 s after the expected expiry, which fits
reset + BL1/ABL + kernel load. (A supervisor note gave 05:46:21 for btime; converting the
raw value gives 05:45:41. Either way the reset falls inside the window
[05:45:13, 05:45:41] after the 15 s expiry and well before the 75 s `NO_RESET` fallback.)
The previous boot had been up since 01:00 (4 h 45 min), so this is a single watchdog
reset, not a crash loop.

Post-state:

| Item | Value |
|---|---|
| boot_id | `9a2a5c1d-dda4-4ec9-94b2-9dd76ab35c70` (changed) |
| kernel | `7.3.0-rc6-gs101 #39` (gregor@vmware007, Ubuntu clang 21.1.8), same slot_b image |
| `gs101-bootctrl status` | `active_slot=_b`; slot_a `retry=2 successful=0 raw=02080000`; slot_b `retry=3 successful=1 raw=03060000` (unchanged) |
| devinfo sha256 | `19d2f0c3e19ca08e5cd911fbbb3f5978e50618b1472283470ca0e5b13c1721a7` (unchanged) |
| `/sys/fs/pstore` | **empty** although `ramoops@fd3ff000` registered again (`printk: legacy console [ramoops-1] enabled`) |
| battery / thermals | 94 % / 52-55 C |
| SSH, OpenClaw, systemd watchdog (30 s) | back up without intervention |

Findings:

1. **The un-petted s3c2410 watchdog resets the SoC**, and ABL comes back up on its own
   and boots the active slot (no fastboot/upload-mode stop). Gate 2 precondition proven.
2. slot_b retry stayed at 3: BL1 did not consume a retry for a slot already marked
   `successful=1`. This complements gate 1 (the 00:59 boot, after `set_active b` had
   cleared `successful`, went 3 -> 2). Bounded fallback therefore requires the attempt slot
   to be written with `successful=0`, which is the planned slot_a state.
3. **pstore does not survive a watchdog reset** on this device (the 2026-12-05 kernel panic
   did leave a `dmesg-ramoops` record, see `issue27-drm-probe-20261205.log`). dmesg from the
   moment of a WDT reset is lost. Any freeze test must therefore snapshot `dmesg` to disk
   and `sync` periodically from a helper; see section 6.

## 6. Consequence: live-test harness

Display-module tests (the three modules froze/panicked the SoC on 2026-12-05) run only under
[`wdt-harness.py`](../tests/wdt-harness.py), a root helper that takes over
`/dev/watchdog0` with the longest accepted timeout (120 s requested, driver maximum 87 s), pets every 10 s and writes `dmesg` to disk with
`fsync` every 5 s. A frozen SoC stops scheduling it, so the hardware resets within <=87 s
while the last snapshot survives. Results go to
[issue27-live-module-test-20261219.md](issue27-live-module-test-20261219.md).
