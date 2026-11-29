# Phosh Display Scaling 2.5 & Text Scaling Persistence (Issue #10 & STEER 64)

**Date**: 2026-11-29  
**Status**: Updated for STEER 64 Policy  
**Components**:
- [setup-phosh-text-scaling.sh](file:///home/gregor/github_repos/linux-google-gs101/Documentation/gs101/tests/setup-phosh-text-scaling.sh)
- [install-apps.sh](file:///home/gregor/github_repos/linux-google-gs101/Documentation/gs101/tests/install-apps.sh)
- [verify-phosh-usability.sh](file:///home/gregor/github_repos/linux-google-gs101/Documentation/gs101/tests/verify-phosh-usability.sh)
- [flash-dryrun-harness.sh](file:///home/gregor/github_repos/linux-google-gs101/Documentation/gs101/tests/flash-dryrun-harness.sh)

---

## 1. Requirement & Rationale (STEER 64 Calibration)

On the Google Pixel 6 Pro (`raven`, GS101), the display resolution is 1440x3120 at 512 ppi.
Under STEER 64, the scaling policy has been calibrated:
- The live target image utilizes Phoc compositor output scaling `scale = 2.5` in `/etc/phosh/phoc.ini`.
- Applying `text-scaling-factor = 1.3` on top of compositor `scale = 2.5` causes unwanted double-scaling.
- Therefore, the target configuration is:
  1. `/etc/phosh/phoc.ini` contains `[output:Unknown-1]` with `scale = 2.5`.
  2. Interface text scaling remains at standard `1.0` (`text-scaling-factor=1.0`).

---

## 2. Persistence Architecture

### 2.1 Phoc Compositor Configuration
Staged at `/etc/phosh/phoc.ini`:
```ini
[output:Unknown-1]
scale = 2.5
```

### 2.2 Standard Text Scaling (Preventing Double-Scaling)
- Ensure `/usr/share/glib-2.0/schemas/00_org.gnome.desktop.interface.gschema.override` does not enforce 1.3 when `scale=2.5` is active.
- Default GNOME text scaling of `1.0` is maintained.

---

## 3. Tooling & Verification Implementation

1. **`setup-phosh-text-scaling.sh`**:
   New standalone deployment script providing idempotent system-wide override generation, schema compilation, dconf update, user session setting, and verification over SSH.

2. **`install-apps.sh` Integration**:
   Extended with step `[4/4]` so that running standard app deployment automatically sets up text scaling. In addition, step `[3/4]` now includes `wlr-randr` in the verification suite.

3. **`verify-phosh-usability.sh` Check 6**:
   Added non-invasive check `text_scaling` evaluating `TEXT_SCALING` and `GSCHEMA_OVERRIDE_FOUND`:
   - Checks `abs(scaling_val - 1.3) < 0.05` -> `PASS`.
   - Checks `gschema_override` -> `PASS`.
   - Fails if text scaling is unconfigured or differs from 1.3.

4. **Offline Test Harness Validation**:
   Updated `Documentation/gs101/tests/flash-dryrun-harness.sh` with text scaling simulation in Test J3.
   Validation execution:
   ```text
   === Dry-Run Harness Execution Summary ===
   Total Passed: 33 / 33
   Total Failed: 0
   STATUS: ALL DRY-RUN TESTS PASSED SUCCESSFULLY.
   ```
