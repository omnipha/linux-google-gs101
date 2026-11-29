# Phosh Text Scaling 1.3 Persistence & Acceptance Verification (Issue #10)

**Date**: 2026-11-29  
**Status**: Completed & Verified Offline  
**Components**:
- [setup-phosh-text-scaling.sh](file:///home/gregor/github_repos/linux-google-gs101/Documentation/gs101/tests/setup-phosh-text-scaling.sh)
- [install-apps.sh](file:///home/gregor/github_repos/linux-google-gs101/Documentation/gs101/tests/install-apps.sh)
- [verify-phosh-usability.sh](file:///home/gregor/github_repos/linux-google-gs101/Documentation/gs101/tests/verify-phosh-usability.sh)
- [flash-dryrun-harness.sh](file:///home/gregor/github_repos/linux-google-gs101/Documentation/gs101/tests/flash-dryrun-harness.sh)

---

## 1. Requirement & Rationale

On the Google Pixel 6 Pro (`raven`, GS101), the display resolution is 1440x3120 at 512 ppi. Under Phosh with simpledrm and wlroots scaling (`scale = 2` in `phoc.ini`), system UI labels, icons, and applications (foot, terminals, calculator) require an interface text scaling factor of `1.3` (`130%`) to achieve comfortable handheld readability and prevent touch mis-selection of small UI targets.

To ensure this setting survives reboots, new user profile generation, and session resets, persistence must be enforced at both the system GLib schema level and dconf system database level.

---

## 2. Persistence Architecture

### 2.1 System-wide GLib Gschema Override
Staged at:
```ini
/usr/share/glib-2.0/schemas/00_org.gnome.desktop.interface.gschema.override
```
Contents:
```ini
[org.gnome.desktop.interface]
text-scaling-factor=1.3
```
Compiled via:
```bash
glib-compile-schemas /usr/share/glib-2.0/schemas/
```
This sets the default value across all applications reading the GLib GSettings schema `org.gnome.desktop.interface`.

### 2.2 System-wide dconf Keyfile
Staged at:
```ini
/etc/dconf/db/local.d/01-text-scaling
```
Contents:
```ini
[org/gnome/desktop/interface]
text-scaling-factor=1.3
```
Compiled into `/etc/dconf/db/local` via `dconf update` with `/etc/dconf/profile/user` referencing `system-db:local`.

### 2.3 User Session Profile
Applied dynamically via:
```bash
sudo -u user dbus-run-session -- gsettings set org.gnome.desktop.interface text-scaling-factor 1.3
```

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
