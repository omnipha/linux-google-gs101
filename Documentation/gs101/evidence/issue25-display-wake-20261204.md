# Issue #25 — Display Blank/Wake Reliability, Power-Button Inhibit, DRM Selection, Gamma & Wallpaper (2026-12-04)

## 1. Root-Cause Findings (Prior Boot `boot -1` & Cold-Boot Diagnostics)

1. **Why the screen went black before the 22:22 hard reset (`journalctl -b -1`)**:
   - `pstore` (`/sys/fs/pstore`) was empty; no `phoc` crash or kernel oops occurred.
   - `/sys/class/backlight` has no standalone backlight device (`simpledrm` leaves panel illuminated/on).
   - The final entry in `boot -1` (`4ac8a1ab48e747f98e1e18b8baba17a6`) at `22:07:43` was `sudo[6150]: user : PWD=/home/user ; USER=root ; COMMAND=/usr/sbin/rtcwake -m freeze -s 5`, which entered `s2idle` (Issue `#24`) and froze the device until hard-reset at `22:22`.
   - Meanwhile, `dconf` previously left `sleep-inactive-ac-type='suspend'` and `sleep-inactive-battery-type='suspend'` at defaults, and `systemd-logind` left `HandlePowerKey=poweroff` and `IdleAction` at defaults.

2. **Why power-button inhibit failed & `KEY_POWER` wake failed on cold boot**:
   - Phosh originally started under `systemd --user` (`user@10000.service`) with no active `seat0` graphical `logind` session (`loginctl show-seat seat0` -> `Sessions=` empty).
   - Because `/usr/share/polkit-1/actions/org.freedesktop.login1.policy` specifies `<allow_any>no</allow_any>` for `org.freedesktop.login1.inhibit-handle-power-key`, Phosh hit `AccessDenied` (`Failed to inhibit power button`) and `Skipping power key grab`, while `gsd-power` logged `No logind found`.
   - Even with polkit permission granted, `phosh` started under `user@10000.service` without a `seat0` session failed to wake `Unknown-1` on subsequent `KEY_POWER` presses after blanking (`CYCLE 1: Off->Off`) until a `class=user` PAM session existed.
   - `/etc/pam.d/phosh` previously ended with `session sufficient pam_permit.so` and lacked `pam_systemd.so`, and `getty@tty1` `override.conf` shadowed `autologin.conf`.

3. **Gamma, DRM probe ordering, and missing GNOME `.jxl` background**:
   - `drivers/gpu/drm/sysfb/simpledrm.c` did not advertise `GAMMA_LUT` (`crtc->gamma_size == 0`), causing `wlroots` / Phosh to fail with `Failed to set gamma for Unknown-1`.
   - DRM minor numbering (`card0` vs `card1`) flipped between `simpledrm` and `panfrost` across reboots (observed `card1 = simple-framebuffer` on one reboot and `card0 = simple-framebuffer` on the next).
   - `gnome-desktop` defaults pointed to missing `/usr/share/backgrounds/gnome/adwaita-l.jxl` and `adwaita-timed.xml`.

---

## 2. Implemented Fixes (`main`, Commit `391eed5b9` + Seat0 PAM Follow-Up)

- **Kernel (`drivers/gpu/drm/sysfb/simpledrm.c`)**: enabled `sysfb->fb_gamma_lut_size = 256` with `drm_mode_crtc_set_gamma_size()` and `drm_crtc_enable_color_mgmt(crtc, 0, false, 256)` matching sibling `sysfb` drivers (`ofdrm` / `vesadrm`). Built cleanly (`ARCH=arm64 LLVM=1 LOCALVERSION=`, `7.3.0-rc6-gs101 #26 SMP PREEMPT`), packed into `cand30-debug-shell/boot.img` (`e1e187429078eeb0f7b3c2d32f82be3215eb188455c5afd1bdfc7f6c2ac32f58`), and flashed/verified byte-for-byte to `/dev/disk/by-partlabel/boot_a` (`/dev/sda13`).
- **`seat0` PAM Graphical Session**:
  - Updated `Documentation/gs101/rootfs/etc/pam.d/phosh` (`required` rules + `-session optional pam_systemd.so class=user type=wayland`).
  - Added `Documentation/gs101/rootfs/etc/systemd/system/gs101-phosh.service` (`PAMName=phosh`, `TTYPath=/dev/tty1`, `XDG_SEAT=seat0`, `XDG_VTNR=1`, `XDG_SESSION_TYPE=wayland`), replacing `user` `phosh-session.service` autostart and conflicting with `getty@tty1.service`.
- **Polkit & Logind**:
  - Added `Documentation/gs101/rootfs/etc/polkit-1/rules.d/50-gs101-phosh-inhibit.rules` granting user `user` `logind` inhibit permissions (`inhibit-handle-power-key`, `suspend-key`, `hibernate-key`, `lid-switch`).
  - Added `Documentation/gs101/rootfs/etc/systemd/logind.conf.d/90-gs101-power.conf` (`HandlePowerKey=ignore`, `HandlePowerKeyLongPress=ignore`, `HandleSuspendKey=ignore`, `HandleHibernateKey=ignore`, `HandleLidSwitch=ignore`, `IdleAction=ignore`).
- **No Idle Blank/Suspend & SVG Wallpaper (`dconf`)**:
  - Added `Documentation/gs101/rootfs/usr/share/backgrounds/gs101-wallpaper.svg` (rendered natively via `gdk-pixbuf` SVG support).
  - Updated & locked `00-no-lockscreen` (`sleep-inactive-ac-type='nothing'`, `sleep-inactive-battery-type='nothing'`, `idle-delay=0`, `enable-suspend=false`, `night-light-enabled=false`, SVG background URIs).
- **Dynamic DRM Mapping (`gs101-phosh-launch`)**:
  - Matches `DRIVER=simple-framebuffer` for `WLR_DRM_DEVICES` and `DRIVER=panfrost` for `WLR_RENDER_DRM_DEVICE`, polling up to 5 s during late module probe.

---

## 3. Unattended Cold-Boot & Live Wake Verification (`7.3.0-rc6-gs101 #26`)

Verified after a full unattended cold reboot (`sudo reboot`, 110 s settle window, no restarts):
- `loginctl`: `c1 10000 user seat0 4987 user tty1` (`ActiveSession=c1`, `Sessions=c1`).
- Boot journal error counts:
  - `Failed to set gamma`: **`0`**
  - `Failed to inhibit power button`: **`0`**
  - `Failed to load background image`: **`0`**
  - `PolKit failed to properly get our session`: **`0`**
  - `No logind found` (`gsd-power`): **`0`**
- `busctl ListInhibitors`: `"handle-power-key" "user" "Phosh handling power key" "block" 10000 5046`.
- Compositor & GPU: `WLR_DRM_DEVICES: /dev/dri/card0` (`simpledrm`), `WLR_RENDER_DRM_DEVICE: /dev/dri/renderD128`, `GL renderer: Mali-G68 MC20 (Panfrost)`, `Phosh ready after 1.12s`.
- **3-Cycle Power Button (`KEY_POWER` / `/dev/input/event0`) Blank -> Wake Test**:
  - `CYCLE 1: Off->On`
  - `CYCLE 2: Off->On`
  - `CYCLE 3: Off->On`
- Visual confirmation (`grim`): `Documentation/gs101/evidence/issue25-phosh-wake-20261204.png` (unlocked Phosh home with slate SVG wallpaper, 1.5x text scale, Wi-Fi/BT/battery icons).
- Thermal guard (`verify-thermal-guard.sh --no-wait`): `PASS` — 7 zones `<= 65C` (`49-52C` idle, `22C` battery, all CPUs `schedutil`).
- Secondary boot messages noted in #25: `Bluetooth: hci0: Opcode 0x140c failed: -16` occurs transiently before `gs101-bt-init` streams BCM4389 patchram (`hci0` later initializes BlueZ + A2DP endpoints); `bpf-restrict-fs` fails due to kernel missing `CONFIG_BPF_LSM` in this defconfig (harmless to systemd service startup).
- Remaining #25 acceptance item: **60-minute continuous AC idle soak** (Issue `#25` remains OPEN until 60-minute soak completes).

---

## 4. Charger / AC Power State & UPower Evidence (`up 4 min`, `22:56:07 CET`)

Because `UPower` treats `tcpm-source-psy-1-0025` (`online=1`) as external line power (`on-battery: no`), GNOME `gsd-power` previously evaluated the **AC idle profile** (`sleep-inactive-ac-type='suspend'` before our fix) whenever plugged in:

| Power Supply / Daemon | Observed State (`172.16.42.1`) |
|---|---|
| `tcpm-source-psy-1-0025` | `type=USB`, `online=1`, `usb_type=[C] PD PD_PPS PD_SPR_AVS PD_PPS_SPR_AVS`, `voltage_now=5000000` (5.0 V), `current_now=1500000` (1.5 A), `current_max=1500000` |
| `max77759-charger` | `type=USB`, `status=Full`, `present=0`, `online=0`, `input_current_limit=1500000`, `health=Good` |
| `max170xx_battery` | `capacity=97` (97.33%), `status=Discharging` (at ~97% hold), `voltage_now=4285781` (4.285 V), `current_now=-2500`, `temp=220` (`22.0 C`), `health=Good` |
| `upower -d` (`1.91.0`) | `on-battery: no`, `line_power_tcpm_source_psy_1_0025 online: yes`, `percentage: 97%` |
| Thermal (`up 4 min`) | `big=49C`, `mid=50C`, `little=50C`, `g3d=49C`, `isp=47C`, `tpu=48C`, `max170xx_battery=22C` (`schedutil`) |
