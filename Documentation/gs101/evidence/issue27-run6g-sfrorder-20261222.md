# Issue #27 Run 6g (`sfrorder`) Result: Negative (2026-12-22)

Follow-up to [issue27-run6f-blsfr-20261220.md](issue27-run6f-blsfr-20261220.md) and
[issue27-sfr-isolation-analysis-20261220.md](issue27-sfr-isolation-analysis-20261220.md)
(section 1.2, `0x9d`-before-`PPS` discrepancy). Executed under supervisor GO (2026-12-22);
pre-flight comment posted **before** arming the watchdog:
[issue #27 comment 7958856344](https://github.com/omnipha/linux-google-gs101/issues/27#issuecomment-7958856344).

**Verdict: NEGATIVE (hypothesis refuted).** Sending `0x9d 0x01` (`PPS_DSC_EN`) **before** the
128-byte `PPS` (`0x0a`) — and not repeating it after — in HS mode (`init_lpm=0`,
`esc=0x1400000`) with vanilla `gs101-drm` SFRs (no `dsim_bl_sfr`) does **not** restore 60 Hz TE
on `gpp0-3`. No further variant was run in this session.

---

## 1. Run Inputs & Guardrail State

| Item | Value |
|---|---|
| Repo commit at start | `74c91f020` (`main == origin/main`, clean tree; prep commit on top of `b57d499b4`) |
| Device / boot | `mb010`, `slot_a`, kernel `7.3.0-rc6-gs101 #39`, `CmaTotal: 98304 kB` (`CmaFree: 85912 kB`), `simpledrm` on `card1` (`card0` = `panfrost`), boot `6f78183a-0867-4a0e-a8fb-6bcf672c5840` (up 16 min at launch) |
| `OUTDIR` | `/home/user/wdt-proof/issue27-run6g-sfrorder-20261222` |
| Launcher | [`Documentation/gs101/tests/run6-isoreset.sh`](../tests/run6-isoreset.sh) `sfrorder` |
| `phy-gs101-mipi-dsim.ko` | `82f8edf5475acd37891660f4dd0e3af5a40ab2192cd0d65b8ec9f4b154981b97` (quarantined staging `.ko.zst`, unchanged) |
| `drm_dma_helper.ko` | `b411c46d6e5f0cdb0ed575faf820ba2ab6b7869f91926ad670ee960ead311f20` (`/home/user/cand27b-images/`, unchanged) |
| `panel-samsung-s6e3hc3.ko` | `435f47da455d07f5e99a0b12f2281f655d7dfde5d96649e4f46f941c678e94d1` (`/home/user/cand27l-sfrorder/`, args: `handoff=0 init_lpm=0 tear_on_late=1 post_reset_ms=10 dsc_en_first=1`) |
| `gs101-drm.ko` | `38edc4ef4928b98bb494b6302042fb5e01ea47b46ebf0a770cbb642525f86a2b` (`/home/user/cand27l-sfrorder/`, identical to `cand27j`, args: `dsim_dbg=1 te_func=2 dsim_regsnap=1`) |
| Single variable (vs run 3 / `cand27j` HS baseline) | `dsc_en_first=1` (send `0x9d 0x01` once before `PPS`, not after; everything else byte-identical, vanilla DSIM SFRs, no `dsim_bl_sfr`) |
| Build & ABI verification | `clang` 21, `W=1`, `0` warnings; `verify-module-abi.py` PASS against `/home/user/gs101-build-cand27l` (`exports=13110 vmlinux_kcfi=4011`; all 4 modules `vm_ok=True missing=0 bad_kcfi=0`) |
| Watchdog | `wdt-harness.py` armed `17:30:29` (`pid=11839`, `SETTIMEOUT(120)` -> `EINVAL`, accepted `GETTIMEOUT=87 s`, pet `10 s`, fsynced snapshot `5 s`) **before** any display module load |
| Confounders | None (`0` matches in `kmsg-stream.log` for `KEY_POWER`/`power-key`/`phosh`/thermal/overrun/`EPIPE`; `/sys/fs/pstore` empty; `te-probe before-modules` measured `360 edges / 3 s`). |
| Raw log (committed) | [issue27-run6-sfrorder-20261222.log](issue27-run6-sfrorder-20261222.log) |
| Uncommitted harness streams | `kmsg-stream.log` `fffa5e3cf7f0fbc1d7312656b57cc1b74240d02c7a7bb31b54698107a7630f2d`, `dmesg-snap.txt` `3f3581d053a049cbb378fa2f9f0b299e42c1a072ca256eb1c287e628cb5236a9` |

`RUN-DONE` was written at `17:34:50.659810 CET`. The hardware watchdog did not fire and no freeze
occurred during the run.

---

## 2. Measured Results vs Falsifiable Criteria

| Check | Result |
|---|---|
| `te-probe before-modules` (`17:30:29`) | `gpp0-3` `CON(0x2)`, `495 DAT=0x0 / 505 DAT=0x1`, **`360 edges / 3 s`** (60 Hz); `gpp0-4` `0 edges` (`1000 DAT=0x0`) |
| `dsc_en_first` confirmation (`1030.947103 s`) | `panel-samsung-s6e3hc3 1c2c0000.dsi.0: dsc_en_first=1: will send 0x9d 0x01 before PPS`; `dsim_bl_sfr` appears `0` times in `kmsg-stream.log` |
| `regsnap` pre/post (72 `pre_init` + 72 `post_init` lines) | **CONFIRMED vanilla DSIM SFRs:** `post_init` is **byte-for-byte identical** to run 6e `post_init` (`0` diffs) and differs from run 6f `post_init` at the exact 4 `dsim_bl_sfr=0xf` words (`dsi+030`: `0x1f09 -> 0x0`, `dsi+040`: `0x04887cff -> 0x04887c7f`, `dsi+060`: `0x3 -> 0x0`, `dsi+080`: `0x56/0x33eb3b26 -> 0x1c/0x34073c3e`). `pre_init` shows `dsi+050=0x61000000` and `dsi+08c=0x0` (matching 6a/6e). `DSIM_ESCMODE` (`dsi+02c`) = `0x1400000`. |
| `quiesced` -> `te_func:` gap | `1030.971518 -> 1041.107262` = `10.136 s` (same class as runs 4, 5, 6a, 6c–6f) |
| `prepare:` (`1041.109296 s`) | `vddd 1200000 uV -> 1200000 uV, reset=yes (low 5 ms, post 10 ms, pwr_cycle 0 ms) init=yes (pre_sleep_out 0 ms)` |
| Timing deltas | `prepare:` -> first DCS (`0x9d` `tx pre`): `1041.109296 -> 1041.133856` = **`24.6 ms`**; `0x11` `tx done` -> `0xf0` `tx pre`: `1041.133986 -> 1041.258010` = **`124.0 ms`** |
| Wire packet order (HS) | **CONFIRMED:** 1st `0x9d` (`type=0x15 len=2 d0=0x9d`, `1041.133856`, `dphy=0x40f`), 2nd `PPS` (`type=0x0a len=128 d0=0x11`, `1041.133921`, `dphy=0x10f`), 3rd `0x11` (`type=0x05 len=1 d0=0x11`, `1041.133960`, `dphy=0x10f`), 4th `0xf0` (`1041.258010`). Exact **`1`** occurrence of `0x9d` in `tx pre` (not repeated after `PPS`). |
| HS init stream + `0x29` | 18 init packets + `0x29` `tx done` with `ls1=0x0` (`19` `tx done` with `ls1=0x0`; `20` `tx done` total including late `0x35`; `tx_pre=22` in modeset / `26` in `kmsg-stream.log`; `esc=0x1400000` on every `dump[...]`). |
| Late `0x35` (`1041.259235 s`) | `tx pre` `ls1=0x0` -> `tx done` (`1041.259301 s`) **`ls1=0x6000000` (`CMD_LOCK`) immediately** |
| `0x51` in `enable()` + 4 bl-test writes | **6 x `ph timeout`** (2 modeset + 4 bl-test, PH FIFO `1 -> 6`: `0x15107`..`0x65107`), `te_edges=0`, `te_high=0/2500`, `cmd_lock=2500/2500` on all 6, `failed to enable backlight: -110`, 4 sysfs writes `rc=1` |
| `DSIM_CMD_STATUS` (`cmdst`, `dsi+0x8c`) | **`0x0`** at all dumps and all 6 `dsim0 ph timeout` lines (`cmd=0x0`) |
| `te-probe after-modeset` (`17:34:11`) | `gpp0-3` `CON(0x2)` (prior to `gpiomon` release), `1000/1000 DAT=0x0`, **`0 edges / 3 s`**; `gpp0-4` `0 edges` |
| `run6-steps.txt` (`17:34:26–17:34:29`) | `te[baseline] gpp0-3 3 s: 0 edges` |
| `flush: start` (`1041.785097 s`) | `ret=0 gcon=0x133 trig=0x3061 shd=0x80100000 pend=0x0 fcnt=0` |
| `vblank` / `flip_done` timeouts | `1` / `0` (`[CRTC:61:gs101-decon0] vblank wait timed out` at `1042.798013 s`) |
| DECON / DPP / DSIM IRQs (after modeset / end) | `decon-fs=0`, `decon-fd=0`, `decon-ext=0`, all 6 DPP pairs `=0`, `1c2c0000.dsi=33` (end: `37`) |
| `IDMA deadlock` | Not reached (`0` mentions) |
| Slots (`gs101-bootctrl status`) | Unchanged: `active_slot=_a` (`030e0000`, `successful=1`), `slot_b` (`03020000`, `successful=1`) |

*(Note: `dmesg-delta-backlight.txt` was `0` bytes; all 4 bl-test `ph timeout` sequences were
captured in `kmsg-stream.log`, matching the 4 `rc=1` sysfs writes and `fifo=0x35107`..`0x65107`.)*

---

## 3. Interpretation

1. **The `0x9d`-vs-`PPS` packet order is NOT the blocker** (in HS mode with vanilla DSIM SFRs):
   wire trace confirms `0x9d` went out first (once), followed by 128-byte `PPS`, `0x11`, and a
   `124.0 ms` wait, yet TE still dropped `360 -> 0`, late `0x35` immediately latched `CMD_LOCK`
   (`ls1=0x6000000`), and `0x51` hit `6 x ph timeout` with `0` DECON/DPP IRQs.
2. **Note on scope:** `6g` tested `dsc_en_first=1` as a single delta vs the vanilla HS baseline
   (without `dsim_bl_sfr=0xf`). Combining `dsc_en_first=1` with `dsim_bl_sfr=0xf` or auditing the
   remaining `s6e3hc3` init commands / reset polarity / hardware handshake against the stock
   `raven` panel driver awaits supervisor decision and separate authorization.

---

## 4. Return to `simpledrm` & Session Stop

Per assignment step 8 (negative result):
- Display modules are **not** unloaded with `rmmod`.
- Quarantine (`/usr/local/lib/gs101-drm-staging/7.3.0-rc6-gs101/`), `quarantine-drm-modules.sh`,
  and `/etc/modprobe.d/99-gs101-drm-defer.conf` were not modified.
- This evidence file and raw log are committed, pushed to `origin/main`, and posted in issue
  `#27` **before** rebooting.
- Exactly **one** orderly `sudo -n systemctl reboot` is issued immediately afterwards (with
  `wdt-harness.py` still petting at `87 s` and no extra rollback timer/unit armed) so `mb010`
  returns cleanly to quarantined kernel `#39` `simpledrm`.
- Stopping here; no other variant started.
