# Issue #27 Run 7 Phase A: Stock Google `s6e3hc3` / DSIM Diff (Offline, 2026-12-22)

Status: **OFFLINE ANALYSIS ONLY (no code edit, no build, no module load, no watchdog arm, no reboot).**
Awaiting explicit supervisor GO before preparing/running Run 7.

Binding contract & baseline:
- Owner review (2026-12-19 11:35 CET): [issue #27 comment 7865479758](https://github.com/omnipha/linux-google-gs101/issues/27#issuecomment-7865479758)
- Repo base: `d1fade655` (`main == origin/main`, clean tree; Run 6g `sfrorder` negative result, [issue27-run6g-sfrorder-20261222.md](issue27-run6g-sfrorder-20261222.md))
- Prior negative single-variable runs (all post-reset, identical `360 -> 0` edges on `gpp0-3`, `1000/1000 DAT=0`, `CMD_LOCK` `ls1=0x6000000` after late `0x35`, `6 x ph timeout` / `-110`):
  - `6b` `delay120` (`post_reset_ms=120`, LP)
  - `6c` `pwrcycle` (`pwr_cycle_ms=200`, `post_reset_ms=120`, LP)
  - `6d` `longpulse` (`reset_low_ms=50`, `post_reset_ms=120`, LP)
  - `6e` `presleep` (`post_reset_ms=10`, `pre_sleep_out_ms=120`, LP)
  - `6f` `blsfr` (`dsim_bl_sfr=0xf`, HS)
  - `6g` `sfrorder` (`dsc_en_first=1`: `0x9d 0x01` before `PPS`, HS, vanilla DSIM SFRs)
- Anchors: Run 6a (`no_reset=1`, LP init on bootloader-initialized panel) preserved `360 edges / 3 s` TE until `reset_probe=1` killed it; Run 4 (`link_probe=1`, no reset, no init) produced live TE + `612` completed DECON frames and showed LP `0x11` woke the panel while HS `0x10`/`0x11` had zero effect (with `EOTP_EN=0`, `SFR_CTRL=0`).

Analysis alone is **not** proof of hardware recovery, TE restoration, or frame scanout.

---

## 1. Upstream Stock Sources & Exact Revisions

| Repository | Local path / method | Branch | Exact commit hash |
|---|---|---|---|
| `https://android.googlesource.com/kernel/google-modules/display/samsung` | `~/github_repos/gs101-samsung-display` (`git clone --depth 1`) | `android-gs-raviole-6.1-android15-qpr2` (tags `android-15.0.0_r0.90`..`r0.99`) | `7bb530d6f4a3acb7858e73026202739a5fe9a57e` |
| `kernel/google-modules/display/samsung` (cross-check) | `curl` `panel/panel-samsung-s6e3hc3.c?format=TEXT` | `android-gs-raviole-6.1-android16` | `2606e7143f21c4ff9be51d94922c1106a3aec071` (**0-byte diff** vs `android15-qpr2`) |
| `https://android.googlesource.com/kernel/devices/google/raviole` | `curl` `dts/*.dtsi?format=TEXT` | `android-gs-raviole-6.1-android15-qpr2` | `e01b99227127dad599932732c7a8b9f38f1fd141` |
| `https://android.googlesource.com/kernel/devices/google/gs101` | `curl` `dts/*.dtsi?format=TEXT` | `android-gs-raviole-6.1-android15-qpr2` | `c2916541386b519de9969fa5955f123e5daa5817` |

*(No older `android12`/`android13`/`5.10` raviole branch exists in `google-modules/display/samsung`; `android-gs-raviole-6.1-android15-qpr2` and `android-gs-raviole-6.1-android16` are identical on `panel-samsung-s6e3hc3.c`.)*

### 1.1 Which Panel Driver `raven` Binds

- `raviole/dts/gs101-raven-display.dtsi`: binds `samsung_s6e3hc3: panel@0` to `compatible = "samsung,s6e3hc3"` under `&drmdsim0`, adding `vddd-supply = <&m_ldo28_reg>`, `vddd-normal-microvolt = <1200000>`, `vddd-lp-microvolt = <1050000>`, and commenting `/* vddi is from PP1850_SA which is always on */` with `/delete-node/ vddi-supply;` (inherited from `gs101-whitefin-display.dtsi` via `gs101-raviole.dtsi` -> `gs101-raven.dtsi`; note `/delete-node/` instead of `/delete-property/` leaves the property pointing to `m_ldo31_reg`, marked `regulator-always-on`).
- `raviole/dts/gs101-whitefin-display.dtsi`: defines `panel@0` base properties `reset-gpios = <&gpp24 1 GPIO_ACTIVE_HIGH>;` and `vci-supply = <&m_ldo22_reg>;`.
- `raviole/dts/gs101-oriole-display.dtsi`: binds `samsung,s6e3fc3` (`panel@0`) and `samsung,s6e3hc2-fhd` (`panel@2`) — **not** `s6e3hc3`.
- `gs101-samsung-display/panel/panel-samsung-s6e3hc3.c` (`of_match`: `"samsung,s6e3hc3"`) is the exact `raven` driver — **not** `panel-samsung-s6e3hc2.c` (`samsung,s6e3hc2`, `samsung,s6e3hc2-fhd`), `panel-samsung-s6e3hc3-c10.c` (`samsung,s6e3hc3-c10`), or `panel-samsung-s6e3hc4.c` (`samsung,s6e3hc4`).

---

## 2. Verified Matches (False Leads Ruled Out)

| Area | Stock (`7bb530d6f`) | Ours (`d1fade655`, `panel-samsung-s6e3hc3.c`) | Verdict |
|---|---|---|---|
| **PPS arrays** (`WQHD_PPS_SETTING` & `FHD_PPS_SETTING`) | 88 bytes each | `s6e3hc3_wqhd_pps` / `s6e3hc3_fhd_pps`, 88 bytes each | **100% byte-identical** (script-verified `equal=True` for both). |
| **PPS vs `0x9D 0x01` order** | `s6e3hc3_enable()` line 861 sends `PPS`, then line 863 runs `s6e3hc3_init_cmds[0]` = `0x9D, 0x01` | Default `dsc_en_first=0` sends `PPS` then `0x9D, 0x01` | **Default already matched stock `s6e3hc3`!** (`0x9D` before `PPS` in Run 6g came from `s6e3hc3-c10`/`s6e3hc4`, explaining why 6g was negative.) |
| **Reset pulse timing & polarity** | `reset-gpios` `GPIO_ACTIVE_HIGH` on `gpp24-1`; `samsung_s6e3hc3` leaves `reset_timing_ms` zero so `exynos_panel_reset()` (`panel-samsung-drv.c:604-622`) uses defaults: `1` (5 ms) -> `0` (5 ms) -> `1` (10 ms). Probe uses `GPIOD_ASIS`. | `reset-gpios = <&gpp24 1 GPIO_ACTIVE_HIGH>`; `s6e3hc3_reset()` (`:271-279`): `1` (5 ms) -> `0` (5 ms) -> `1` (10 ms). Probe uses `GPIOD_OUT_HIGH`. | **Exact timing & polarity match.** |
| **`0xB0/0xB9/0xF2` block provenance** | `s6e3hc3_init_cmds[]` (`:696-704`): `0xF0 5A 5A`, `0xB0 00 06 B9`, `0xB9 0C 44 0C 44 00 1C` (`TE Setting`, `PANEL_REV_GE(PROTO1_1)`), `0xB0 00 22 B9`, `0xB9 B1 A1` (`SEQ_TSP_SYNC_ON`), `0xB0 00 05 F2`, `0xF2 52` (`SEQ_TSP_SYNC_ON`), `0xF0 A5 A5` | Identical bytes (`:354-360`, `:371`) | **Exact byte-for-byte match** (unconditional in ours; gated on `PANEL_REV_GE(PROTO1_1)` in stock). |
| **Sleep-out delay** | `EXYNOS_DSI_CMD_SEQ_DELAY(120, 0x11)` -> `usleep_range(120000, 120010)` | `0x11` + `mipi_dsi_msleep(120)` | **Match** (measured `124.0 ms` in 6g). |
| **Core panel bytes** | `0x2A 00 00 05 9F`, `0x2B 00 00 0C 2F`, `0xC3 00` (WQHD) / `0x01` (FHD), `0x53 0x20`, `0xBD 0x21`, `0x60 0x01` (60 Hz) / `0x00` (120 Hz), `0xF7 0x0F`, `0x29` | Same bytes (see order/omissions below) | **Match on included packets.** |
| **Brightness (`0x51`)** | `exynos_panel_set_brightness()` (`panel-samsung-drv.c:1230-1232`) byte-swaps `br` and calls `mipi_dsi_dcs_set_display_brightness()` -> 3-byte big-endian `[0x51, hi, lo]` (`type=0x39, len=3`) | `mipi_dsi_dcs_set_display_brightness_large()` -> `[0x51, hi, lo]` (`type=0x39, len=3`) | **Match.** |
| **`vddd` normal voltage** | `gs101-raven-display.dtsi`: `vddd-normal-microvolt = <1200000>`; `exynos_panel_handoff()` sets normal voltage `1.2 V` | `S6E3HC3_VDDD_NORMAL_UV = 1200000` (bootloader already `1200000 uV`) | **Match.** |

---

## 3. Side-by-Side Packet-Level Sequence (1440×3120@60 Hz, Cold/Reset Path)

Stock path: `exynos_panel_prepare()` -> `s6e3hc3_enable()` (`panel-samsung-s6e3hc3.c:840-882`, `needs_reset=true`, `panel_rev >= PROTO1_1`, `idle_vrefresh=0`) -> `exynos_panel_bridge_enable()` (`panel-samsung-drv.c:4199,4208`).
Local path: `s6e3hc3_prepare()` (`panel-samsung-s6e3hc3.c:381-443`) -> `s6e3hc3_init_sequence()` (`:328-379`) -> `s6e3hc3_enable()` (`:453-478`) with default `dsc_en_first=0`, `tear_on_late=1`.

*Note: Stock sends **all** DCS packets in **HS** (`MIPI_DSI_MODE_LPM` is never set; `CMD_LPDT=0`). `Q` in stock Notes column marks `EXYNOS_DSI_MSG_QUEUE` (`PACKETGO` batch).*

| # | Phase | Stock (`type`, `len`, bytes, delay/gate) | Ours (`type`, `len`, bytes, delay/param) | Diff? |
|---|---|---|---|---|
| P1 | Power rails | `enable_gpio` none; `default_ctrl_enable`: `vddi` (`5 ms`) -> `vddd` (`0 ms`) -> `vci` (`0 ms`). (`vddi` is always-on `PP1850_SA` on raven.) | `vci` -> `vddd` (`set_voltage 1.2 V`). `pwr_cycle` (6c only): `vci` -> `10 ms` -> `vddd` -> `10 ms`. `vddi` untouched (always-on `1.85 V`). | Minor order (Rank #8: `vddd -> vci` vs `vci -> vddd`; both rails already on in non-6c runs) |
| P2 | Reset | `reset=1` (`5 ms`) -> `0` (`5 ms`) -> `1` (`10 ms`) | `reset=1` (`5 ms`) -> `0` (`5 ms`) -> `1` (`10 ms`) | Match |
| P3 | Post-reset read / init | `exynos_panel_init()`: reads `0xDA`, `0xDB`, `0xDC`, `0xA1` (1 B each if `panel_extinfo` empty), `exynos_panel_read_id()` (`PANEL_ID_REG` = `0xA1`, 13 B), then `s6e3hc3_panel_init()` (`0xF0 5A 5A`, `0xB0 00 22 D8`, read `0xD8` 5 B, write `0x66` LHBM gamma if supported, `0xF0 A5 A5`) | None (`rd_diag` off; BTA broken in Run 2) | **Stock-only** (BTA reads; Rank #7) |
| 1 | DSC PPS | `0x0a`, `128`, `WQHD_PPS_SETTING` + 40×`0x00` | `0x0a`, `128`, `s6e3hc3_wqhd_pps` + 40×`0x00` | Match (bytes identical) |
| 2 | `PPS_DSC_EN` | `0x15`, `2`, `9D 01` | `0x15`, `2`, `9D 01` (`dsc_en_first=0`; before #1 in 6g) | Match |
| 3 | Sleep out | `0x05`, `1`, `11` + **`120 ms`** | `0x05`, `1`, `11` + **`120 ms`** | Match |
| 4 | **TE ON (stock pos)** | **`0x05`, `1`, `35` (parameterless)** | *(omitted here when `tear_on_late=1`; moved to #25b as `0x15`, `2`, `35 00`)* | **Rank #2 (type/len) + Rank #3 (order)** |
| 5 | Unlock F0 (#1) | `0x39`, `3`, `F0 5A 5A` | `0x39`, `3`, `F0 5A 5A` | Match |
| 6 | TE global para | `0x39`, `4`, `B0 00 06 B9` (`REV >= PROTO1_1`) | `0x39`, `4`, `B0 00 06 B9` | Match |
| 7 | TE setting | `0x39`, `7`, `B9 0C 44 0C 44 00 1C` (`REV >= PROTO1_1`) | `0x39`, `7`, `B9 0C 44 0C 44 00 1C` | Match |
| 8 | TSP sync para | `0x39`, `4`, `B0 00 22 B9` | `0x39`, `4`, `B0 00 22 B9` | Match |
| 9 | TSP sync on | `0x39`, `3`, `B9 B1 A1` | `0x39`, `3`, `B9 B1 A1` | Match |
| 10 | TSP sync para 2 | `0x39`, `4`, `B0 00 05 F2` | `0x39`, `4`, `B0 00 05 F2` | Match |
| 11 | TSP sync on 2 | `0x15`, `2`, `F2 52` | `0x15`, `2`, `F2 52` | Match |
| 12 | Lock F0 (#1) | `0x39`, `3`, `F0 A5 A5` | *(stays unlocked until after `F7 0F`)* | Grouping diff (Rank #6) |
| 13 | CASET | `0x39`, `5`, `2A 00 00 05 9F` | *(sent after `F0 A5 A5` — see #22)* | Order diff (Rank #6) |
| 14 | PASET | `0x39`, `5`, `2B 00 00 0C 2F` | *(sent after `F0 A5 A5` — see #23)* | Order diff (Rank #6) |
| 15 | Unlock F0 (#2) | `0x39`, `3`, `F0 5A 5A` (`Q`) | *(already unlocked from #5)* | Grouping diff (Rank #6) |
| 16 | Res config | `0x15`, `2`, `C3 00` (`Q`, WQHD; `01` FHD) | `0x15`, `2`, `C3 00` (sent after #11, before `2A`/`2B`) | Order diff (Rank #6) |
| 17 | Lock F0 (#2) | `0x39`, `3`, `F0 A5 A5` (flush) | *(stays unlocked)* | Grouping diff (Rank #6) |
| 18 | `WRCTRLD` | `0x15`, `2`, `53 20` | *(sent at end of init — see #24)* | Order diff (Rank #6) |
| 19 | Unlock F0 (#3) | `0x39`, `3`, `F0 5A 5A` | *(already unlocked)* | Grouping diff (Rank #6) |
| **20a** | **Changeable TE** | **`0x15`, `2`, `B9 00` (`Q`, `REV >= PROTO1_1`)** | **MISSING** | **Rank #1 (HIGH)** |
| **20b** | **Early-exit off** | **`0x39`, `3`, `BD 21 82` (`Q`)** | **MISSING (`0x82` omitted; only `BD 21` sent)** | **Rank #1 (HIGH)** |
| **20c** | **EE global para** | **`0x39`, `4`, `B0 00 10 BD` (`Q`)** | **MISSING** | **Rank #1 (HIGH)** |
| **20d** | **EE disable** | **`0x15`, `2`, `BD 00` (`Q`)** | **MISSING** | **Rank #1 (HIGH)** |
| **20e** | **EE step para** | **`0x39`, `4`, `B0 00 21 BD` (`Q`)** | **MISSING** | **Rank #1 (HIGH)** |
| **20f** | **EE step table** | **`0x39`, `30`, `BD 03 00 09 00 21 00 21 00 21 00 21 00 21 00 00 00 03 00 06 00 09 00 0C 00 0F 00 0F 00 0F` (`Q`)** | **MISSING** | **Rank #1 (HIGH)** |
| 21a | Manual mode | `0x15`, `2`, `BD 21` (`Q`, `mode_60_common`) | `0x15`, `2`, `BD 21` | Match (only `BD` write in ours) |
| 21b | 60 Hz select | `0x15`, `2`, `60 01` (`Q`; `00` for 120 Hz) | `0x15`, `2`, `60 01` | Match |
| 21c | Freq update | `0x15`, `2`, `F7 0F` (flush) | `0x15`, `2`, `F7 0F` | Match |
| 21d | Lock F0 (#3) | `0x39`, `3`, `F0 A5 A5` | `0x39`, `3`, `F0 A5 A5` | Match |
| 22 | CASET (ours) | *(sent at #13)* | `0x39`, `5`, `2A 00 00 05 9F` | Order diff (Rank #6) |
| 23 | PASET (ours) | *(sent at #14)* | `0x39`, `5`, `2B 00 00 0C 2F` | Order diff (Rank #6) |
| 24 | `WRCTRLD` (ours) | *(sent at #18)* | `0x15`, `2`, `53 20` | Order diff (Rank #6) |
| 24b | LHBM gamma | `s6e3hc3_lhbm_gamma_write()` if `gamma_para_ready` (`0xF0 5A 5A`, `0xB0 01 59 66`, `0x66 <5 B>`, `0xF0 A5 A5`) | **MISSING** (depends on P3 read) | **Stock-only** (Rank #7) |
| 25 | Display ON | `0x05`, `1`, `29` | `0x05`, `1`, `29` | Match |
| 25b | **TE ON (ours)** | *(sent at #4 as `0x05`, `1`, `35`)* | **`0x15`, `2`, `35 00`** (`tear_on_late=1`) | **Rank #2 (type/len) + Rank #3 (order)** |
| 26 | **TE2 update** | `s6e3hc3_update_te2()`: `F0 5A 5A`, `B0 00 4F F2`, `F2 0D`, `B0 00 01 B9`, `B9 31`, `B0 00 14 B9`, `B9 00 00 00 00 00 30`, `F0 A5 A5` (`Q`) | **MISSING** | **Stock-only** (Rank #5, TE2/`gpp0-4`) |
| 27 | Brightness | `0x39`, `3`, `51 03 FF` (dft `1023`) | `0x39`, `3`, `51 03 FF` (dft `1023`) | Match (stuck behind `CMD_LOCK` in runs 1b–6g) |

*(Every run 1b–6g wire trace confirmed `type=0x15 len=2 d0=0x35` for step #25b and `type=0x15 len=2 d0=0xbd` for step #21a, e.g. `issue27-run6-sfrorder-20261222.log:247,263`, `issue27-run6-noreset-20261219.log:376,392`, and `issue27-te-defer-20261219.log:288`.)*

---

## 4. Ranked List of Concrete Diffs Potentially Explaining TE Loss After Reset

| Rank | Diff | Why it could explain `reset -> 0 TE (DAT=0), CMD_LOCK after 0x35` | Caveat / constraint from existing runs |
|---|---|---|---|
| **1** | **Missing `s6e3hc3_early_exit_disable_cmds[]` (`0xB9 0x00` + `0xBD 0x21 0x82` + `0xB0 00 10 BD`/`0xBD 00` + `0xB0 00 21 BD`/30-byte `0xBD` step table)** — rows #20a–#20f | Largest omitted init block before `0x29`. **`0xB9 0x00`** explicitly writes offset 0 of the TE register (`0xB9`: `0x00` = Changeable TE vs `0x41` = Fixed TE; our init only wrote offsets `6..11` and `0x22..0x23`). After hardware reset, `0xB9[0]` and the `0xBD` early-exit/LTPO state machine revert to power-on defaults; our driver leaves `0xB9[0]` unwritten and omits the second byte `0x82` of `0xBD` plus the `0x10`/`0x21` sub-pages. In Run 6a, the bootloader had already programmed them. | Stock sends `0x35` (#4) before #20a–#20f, though #20a–#20f execute before `0x29`. In our `tear_on_late=1` path, putting #20a–#20f inside `s6e3hc3_init_sequence()` ensures the panel has them before late `0x35`. Also gated on `PANEL_REV_GE(PANEL_REV_PROTO1_1)` in stock (expected true on retail `mb010`, though `0xDB` unread). |
| **2** | **`0x35` packet format: `type=0x15 len=2 {0x35, 0x00}` vs stock `type=0x05 len=1 {0x35}`** — row #4 / #25b | Direct TE-enable packet-type mismatch. Stock `s6e3hc3_init_cmds[]` (`:694`) uses `EXYNOS_DSI_CMD_SEQ(0x35)` -> `MIPI_DSI_DCS_SHORT_WRITE` (`0x05`, 1 byte, no parameter). Ours calls `mipi_dsi_dcs_set_tear_on_multi(..., MIPI_DSI_DCS_TEAR_MODE_VBLANK)` -> `0x15` (2 bytes `{0x35, 0x00}`). Confirmed in all captured logs (Runs 1, 1b, 3, 5, 6a–6g). | In Run 6a, `0x15 {0x35, 0x00}` did not kill TE on a bootloader-initialized panel (but an already-enabled panel could silently ignore a rejected `0x35`, whereas a freshly reset panel would remain TE-off!). Very cheap 1-variable follow-up (`7b`). |
| **3** | **Stock `0x35` order (`tear_on_late=0`: before `0xB0/0xB9/0xF2` and `0x29`)** — row #4 | Stock always sends `0x35` immediately after `0x11`+`120 ms`, before `0xB9`/`0xF2`/`0x29`. | Runs 0 and 1 (`te_defer=1`, no `te_func=2`) immediately hit `CMD_LOCK` right after early `0x35` and timed out on `0xF0`. Untested with `te_func=2`, and if the panel only outputs TE after `0x29` or `0xB9`, early `0x35` will still lock `0xF0`. |
| **4** | **HS framing + `dsim_bl_sfr=0xf` vs LP delivery** | Run 4 proved HS `0x10`/`0x11` had zero effect (with `EOTP_EN=0`, `SFR_CTRL=0`) while LP `0x11` woke the panel. Run 6f tested `dsim_bl_sfr=0xf` in HS only with the incomplete init (missing #1 and #2). Neither `LP + #1` nor `HS + dsim_bl_sfr=0xf + #1` has been tested. | Tested individually in 6f (negative), so DSIM SFRs alone are refuted. Keep Run 7 in **LP (`init_lpm=1`)** where packet delivery is proven; revisit `HS + dsim_bl_sfr=0xf` only if #1 and #2 both fail in LP. |
| **5** | **Missing `s6e3hc3_update_te2()` block (`0xB9 0x31`, `0xF2 0x0D`, TE2 width)** — row #26 | Touches `0xF2` and `0xB9` pages right after `0x29`. | Controls secondary **TE2** (`gpp0-4`, 0 edges in 6g before/after), not primary TE (`gpp0-3`). Low probability for `gpp0-3` = 0. |
| **6** | **`0xF0` lock/unlock grouping, `0xC3` before `0x2A`/`0x2B`, `0x53 0x20` after `0x2B`, no `PACKETGO`** — rows #12–#19, #22–#24 | Stock does 3 separate `F0` unlock/lock scopes, writes `2A`/`2B` before `C3`, writes `53 20` before `change_frequency`, and uses `PACKETGO` batching for `Q` groups. | Very low probability of preventing TE generation, though worth checking if #1/#2/#3b fail. |
| **7** | **Missing `exynos_panel_init()` DCS reads (`0xDA/DB/DC/A1`) & `s6e3hc3_panel_init()` (`0xD8` -> `0x66` LHBM gamma)** — rows P3, #24b | Only remaining post-reset traffic stock sends before `PPS` (and LHBM gamma write before `0x29`). | Read-only OTP queries + local-HBM gamma should not gate TE. **Blocked anyway** until `gs101_drm_dsim` sends `0x37` (`SET_MAXIMUM_RETURN_PACKET_SIZE`) before DCS reads (section 5). |
| **8** | **Regulator enable order (`vddd -> vci` vs `vci -> vddd`)** — row P1 | Stock `default_ctrl_enable` enables `vddi (5 ms) -> vddd -> vci`; our `prepare()` / `pwr_cycle()` enables `vci -> vddd`. | Only differs when `vddd` was actually off (6c only; in 5/6b/6d/6e/6f/6g `vddd` stayed on from bootloader). Unlikely causal. |

---

## 5. Cross-Check: Stock `exynos_drm_dsim.c` / `cal_9845` TE & Link SFRs (Note-Only)

1. **`regs-dsim.h`:** Byte-for-byte identical between `cal_9845/regs-dsim.h` and `drivers/gpu/drm/gs101/cal/regs-dsim.h`.
2. **`dsim_reg.c`:** Only 4 hunks differ from `cal_9845/dsim_reg.c`: the opt-in `bl_sfr_mask` overrides (`TE_CTRL`, `SHADOW`, `EOTP`) and stopping an inherited bootloader PLL before DPHY reset. `dsim_reg_wr_tx_header()`, `dsim_reg_wr_tx_payload()`, and `dsim_reg_set_cmd_transfer_mode()` are identical.
3. **`DSIM_CMD_TE_CTRL0/1`:** Stock `cal_9845/dsim_reg.c:1220-1230` computes `te0=0x1c` (DSC enabled: `1440 * 2 / 100 = 28`) and `te1=0x34073c3e` (`TE_MARGIN=5`) — **exact match** to our defaults. Stock `exynos_drm_dsim.c` does not write `CMD_TE_CTRL0/1` elsewhere. (Bootloader `0x56`/`0x33eb3b26` was already tested and refuted in Run 6f.)
4. **`EOTP_EN` & `DSIM_SFR_CTRL`:** Stock `cal_9845/dsim_reg.c:1556,1605,1610` hardcodes `eotp_en=1` (no `MIPI_DSI_MODE_NO_EOT_PACKET` handling) and `DSIM_SFR_CTRL=0x3` (`SHADOW_REG_READ_EN=1`, `SHADOW_EN=1`). Ours disables both by default (commit `3c90eaf5b`); Run 6f restored both (+ `UNDERRUN_CTRL`/`TE_CTRL`) and still got 0 TE.
5. **TE pinctrl:** Stock `gs101/dts/gs101-drm-dpu.dtsi:192-199` and `gs101-pinctrl.dtsi:511-514` configure `gpp0-3` with **`0xf` (EINT)** — the same as our DT (`dsim_encoder_enable()` calls `dsim_set_te_pinctrl(dsim, 1)` right after `_dsim_enable()`). Our runs 3–6g override to `te_func=2`, matching the bootloader and proven working in Runs 4 and 6a.
6. **Handover path:** Stock `exynos_panel_handoff()` (`panel-samsung-drv.c:805-842`) checks `gpiod_get_raw_value(ctx->reset_gpio) > 0` and skips `exynos_panel_reset()` on boot; `exynos_drm_dsim.c:325-333` uses `DSIM_STATE_HANDOVER` (`skip_init = dsim_reg_is_pll_stable()`).
7. **DCS read bug noted (for future `rd_diag`):** Stock `dsim_req_read_command()` (`exynos_drm_dsim.c:2613`) sends `MIPI_DSI_SET_MAXIMUM_RETURN_PACKET_SIZE` (`0x37`) before every read request; `gs101_dsim_host_transfer()` does not. (Explains why BTA reads failed in Run 2; out of scope for Run 7.)
8. **HS vs LP in stock:** `dsim_reg_set_cmd_transfer_mode()` is only ever called with `0` in `cal_9845/dsim_reg.c:1568`, and `s6e3hc3` never sets `MIPI_DSI_MODE_LPM` -> stock sends everything in HS (`CMD_LPDT=0`).

---

## 6. Proposed Single-Variable Run 7 Spec (Not Built, Not Authorized Yet)

### 6.1 Variable & Module Parameter (Matching `dsc_en_first` Style)

- **Target:** Test **Diff #1** — `s6e3hc3_early_exit_disable_cmds[]` (`0xB9 0x00` + `0xBD 0x21 0x82` + `0xB0 00 10 BD`/`0xBD 00` + `0xB0 00 21 BD`/30-byte `0xBD` step table) right before `0xBD 0x21`, `0x60 0x01`, `0xF7 0x0F` inside the unlocked `0xF0` window in `s6e3hc3_init_sequence()` (default `off`, preserving `cand27j`/`cand27l` behavior byte-for-byte).
- **Panel module param:**
  ```c
  static bool stock_ee_disable;
  module_param(stock_ee_disable, bool, 0444);
  MODULE_PARM_DESC(stock_ee_disable, "Send stock s6e3hc3_early_exit_disable_cmds (0xB9 0x00 + 0xBD block) before manual/mode_set (diagnostic, default: N)");
  ```
- **Why `init_lpm=1` (LP) instead of HS:**
  1. Run 4 **proved** LP packets reach the panel; HS delivery with `EOTP_EN=0` is unproven (HS `0x10`/`0x11` had 0 effect).
  2. Single clean delta vs Run 5 (`handoff=0 init_lpm=1 tear_on_late=1 post_reset_ms=10`, vanilla DSIM SFRs, `dsim_bl_sfr=0`, `dsc_en_first=0`).
- **Strictly single-variable:** Do **not** bundle `0x35` packet-type change (`tear_on_noparam`), `0xF0` splitting, `update_te2()`, or `dsim_bl_sfr=0xf` into Run 7.

### 6.2 Minimal Launcher Extension (`Documentation/gs101/tests/run6-isoreset.sh`)

Fits `run6-isoreset.sh` directly (same pattern as `blsfr` / `sfrorder`), adding one preset `eedisable` pointing at a new `cand27m-eedisable` staging dir (`gs101-drm.ko` unchanged from `cand27j` `38edc4ef4928b98bb494b6302042fb5e01ea47b46ebf0a770cbb642525f86a2b`, new `panel-samsung-s6e3hc3.ko` SHA filled in at Phase B build time):

```sh
eedisable) PARGS='handoff=0 init_lpm=1 tear_on_late=1 post_reset_ms=10 stock_ee_disable=1' ;;
```

`DRM_ARGS` stays `'dsim_dbg=1 te_func=2 dsim_regsnap=1'`. All existing `noreset`–`sfrorder` presets stay untouched.

### 6.3 Falsifiable Criteria

| Outcome | Required evidence | Next step (after reporting + orderly reboot to `simpledrm`) |
|---|---|---|
| **Positive** | Log confirms `stock_ee_disable=1`; `tx pre` shows `0xB9` (len 2), `0xBD` (len 3), `0xB0` (len 4), `0xBD` (len 2), `0xB0` (len 4), `0xBD` (len 30) before `0xBD` (len 2), `0x60`, `0xF7`; late `0x35` + `0x51` complete with `ls1=0x4000000` (no `CMD_LOCK`); `te-probe after-modeset` reports `gpp0-3` **`> 0 edges / 3 s`** (~`360`, 60 Hz); `ph_timeout=0`. | Check whether frames complete or hit Run 6a's `IDMA deadlock`; optionally isolate `0xB9 0x00` alone vs the `0xBD` sub-block. |
| **Negative** | `tx pre` confirms all 6 new packets sent (`tx done`, `ls1=0x0`), yet `te-probe after-modeset` is **`0 edges / 3 s`** (`1000/1000 DAT=0`), late `0x35` latches `CMD_LOCK` (`ls1=0x6000000`), `6 x ph timeout` / `-110`. | Orderly `systemctl reboot` (no `rmmod`, no unannounced timer). Queued **Run 7b** (separate GO): opt-in `tear_on_noparam=1` (send 1-byte `type=0x05 {0x35}` matching stock line 694 instead of `0x15 {0x35, 0x00}`); if 7b also fails, **Run 7c**: combine `stock_ee_disable=1` + `tear_on_noparam=1` + `dsim_bl_sfr=0xf` in HS (`init_lpm=0`). |
| **Inconclusive** | New packets absent from `tx pre`, `te-probe before-modules < 300 edges / 3 s`, or power-key/phosh/thermal confounder. | Report exact log lines before re-running. |

### 6.4 Guardrails for Phase B / Live Run (Unchanged)

- Supervisor issues explicit GO separately.
- Pre-flight comment on issue `#27` before arming `wdt-harness.py` (`87 s`).
- Verify `uname -v` (`#39+`), `CmaTotal: 98304 kB`, `slot_a`/`slot_b` `successful=1`, no display modules, no `wdt-harness.py`, quarantine untouched.
- On negative result: commit/push evidence + comment on issue `#27`, then **one** orderly `sudo -n systemctl reboot` (no `rmmod`).
