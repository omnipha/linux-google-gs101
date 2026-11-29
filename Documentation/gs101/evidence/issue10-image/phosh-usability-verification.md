# Phosh Usability Acceptance Verification Specification (Issue #10)

**Date**: 2026-11-29<br>
**Target Script**: [Documentation/gs101/tests/verify-phosh-usability.sh](file:///home/gregor/github_repos/linux-google-gs101/Documentation/gs101/tests/verify-phosh-usability.sh) (`chmod 0755`)<br>
**Status**: Offline Verified / Hardware Offline (Gerät AUS seit 26.11 04:04 CET)<br>
**Related Issue**: [Issue #10 (Usable Phosh Image)](https://github.com/omnipha/linux-google-gs101/issues/10)

---

## 1. Purpose & Scope

The usability acceptance script [verify-phosh-usability.sh](file:///home/gregor/github_repos/linux-google-gs101/Documentation/gs101/tests/verify-phosh-usability.sh) establishes a passive, read-only audit suite for post-flash Phosh graphical environment validation on Google Tensor GS101 (Pixel 6 Pro / Raven).

Following network persistence and application staging via [install-apps.sh](file:///home/gregor/github_repos/linux-google-gs101/Documentation/gs101/tests/install-apps.sh), this script evaluates user-facing capabilities:
1. **On-Screen Keyboard**: Verifies `squeekboard` binary presence in `PATH` and active process state within the Phosh session.
2. **Backlight**: Audits `/sys/class/backlight/*` node presence and readability (`brightness`, `max_brightness`).
3. **Display Rotation**: Queries `wlr-randr` transform status and `phoc`/`phosh` orientation logs.
4. **Blank/Wake & Power-Key**: Audits framebuffer blank control `/sys/class/graphics/fb0/blank` and verifies `gpio-keys` power button event handling.
5. **Application Suite**: Audits package registration (`apk info -e`) and binary executable presence (`which`) for `foot`, `lxterminal`, `pcmanfm`, `galculator`, and `gnome-calculator`.

---

## 2. Safety Guards & Exit Codes

The tool strictly conforms to repository non-destructive safety invariants (no fastboot, no partition flashing, no system modifications):

| Guard | Trigger Condition | Enforcement Action | Exit Code |
| :--- | :--- | :--- | :--- |
| **Guard 1 (Rollback Service)** | `cand14-rollback.service` is active or running | Aborts immediately prior to any SSH execution | **`3`** |
| **Guard 2 (Target Reachability)** | Host `172.16.42.1` fails ping or SSH handshake (`ConnectTimeout=3`) | Aborts immediately with diagnostic error | **`10`** |
| **Pass Invariant** | All 5 checks report `PASS` or permitted `SKIP` (`FAIL == 0`) | Emits JSON evidence report to `${EVIDENCE_DIR}` | **`0`** |
| **Check Failure** | One or more audited checks evaluate to `FAIL` | Emits structured JSON failure evidence | **`1`** |

---

## 3. Check Verification Matrix

| Check ID | Evaluated Subsystem | Verification Criterion & Expected Behavior | Offline Status (Gerät AUS) |
| :--- | :--- | :--- | :--- |
| `squeekboard` | On-Screen Keyboard | Binary in `PATH` (`which squeekboard`) AND active process running (`pgrep -x squeekboard`). If missing: reports `FAIL` with guidance to stage via updated `install-apps.sh` (offline fallback is fully depot-covered with transitive closures in `apk-depot`). | **Offline (Nicht ausführbar / Gerät AUS)** |
| `backlight` | Display Brightness | 3-state evaluation: (a) `/sys/class/backlight` empty -> `SKIP` (expected baseline under simpledrm, see [raven-display-console.md](file:///home/gregor/github_repos/linux-google-gs101/Documentation/gs101/raven-display-console.md) and [backlight-readiness-20261129.md](file:///home/gregor/github_repos/linux-google-gs101/Documentation/gs101/evidence/issue10-image/backlight-readiness-20261129.md)); (b) Node present but `brightness`/`max_brightness` unreadable -> `FAIL`; (c) Node present and readable -> `PASS`. | **Offline (Nicht ausführbar / Gerät AUS)** |
| `rotation` | Display Orientation | `wlr-randr` reports active transform OR `phoc` journal reports orientation. If unavailable: reports `SKIP` (`wlr-randr` rotation tool is offline depot-covered via `install-apps.sh`). | **Offline (Nicht ausführbar / Gerät AUS)** |
| `blank_wake_power_key` | Display Power / Sleep | `/sys/class/graphics/fb0/blank` readable AND `gpio-keys` power button registered in `/proc/bus/input/devices`. | **Offline (Nicht ausführbar / Gerät AUS)** |
| `app_set` | Minimal Core Apps | All 5 applications (`foot`, `lxterminal`, `pcmanfm`, `galculator`, `gnome-calculator`) registered via `apk info -e` and accessible via `which`. | **Offline (Nicht ausführbar / Gerät AUS)** |

---

## 4. Post-Flash OSK Manual Acceptance

Following device boot, Phosh startup, and the touchscreen finger test:
- **Procedure**: The operator focuses an interactive text input field on the graphical display (e.g. launching and tapping into the `foot` terminal).
- **Expected Behavior**: The `squeekboard` virtual keyboard slides up automatically. Tapping keys yields text input on the terminal, and keypress touches register corresponding touch events in `touchmon` / `libinput debug-events`.
- **Scope**: Documented manual verification step for the operator during interactive post-flash acceptance; programmatic validation remains handled by the non-interactive checks in [verify-phosh-usability.sh](file:///home/gregor/github_repos/linux-google-gs101/Documentation/gs101/tests/verify-phosh-usability.sh).

---

## 5. Dry-Run Test Harness Validation

The script is permanently audited in [Documentation/gs101/tests/flash-dryrun-harness.sh](file:///home/gregor/github_repos/linux-google-gs101/Documentation/gs101/tests/flash-dryrun-harness.sh) under **Test Suite J**:
- **Test J1**: Verified active rollback unit guard aborts execution with `rc=3` (0 SSH calls).
- **Test J2**: Verified offline target guard aborts execution with `rc=10` (0 remote operations).
- **Test J3**: Verified happy-path passive audit parses telemetry, validates 4 PASS + 1 SKIP, generates JSON report, and exits cleanly with `rc=0` (0 fastboot calls).
