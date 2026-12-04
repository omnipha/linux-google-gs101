# Issue #10 End-Image Refresh & Offline Audit (`cand30`, 2026-12-04)

**Date**: 2026-12-04
**Target Hardware**: Google Pixel 6 Pro (`raven`, Tensor GS101 SoC, hostname `mb010`)
**Issues**: [#10](https://github.com/omnipha/linux-google-gs101/issues/10), [#17](https://github.com/omnipha/linux-google-gs101/issues/17), [#18](https://github.com/omnipha/linux-google-gs101/issues/18), [#19](https://github.com/omnipha/linux-google-gs101/issues/19)

---

## 1. `cand30` 4K GPT End-Image & Boot Pair Build

[`Documentation/gs101/tests/repack-endimage-4k.sh`](../../tests/repack-endimage-4k.sh) was updated to build the complete **`cand30`** daily-driver end-image from the untouched Dec 2 snapshot (`endimage-live-20261202.img`):

- **Packages installed natively into `endimage-cand30-4k.img` via `apk.static`**: `wireless-regdb`, `pulseaudio-utils`, `alsa-utils`, `alsa-ucm-conf`, `curl` (`OK: 1390.1 MiB in 767 packages`), plus `sound.target.wants/{alsa-restore,alsa-state}.service`.
- **Kernel modules & firmware**: Full `7.3.0-rc6-gs101` `kernel/` module tree (`snd-usb-audio.ko.zst`, `s6sy761_*.ko.zst`, `max17042_battery.ko.zst`, etc.) + uncompressed `extra/*.ko` (`bcmdhd`, `hci_uart`, `btbcm`, `btqca`, `bluetooth`, `rfcomm`, `hidp`, `panfrost`, `gpu-sched`, `pci-exynos`, `cfg80211`, `rfkill`, `s6sy761_core`, `s6sy761_spi`) + `depmod`, and `regulatory.db` / `regulatory.db.p7s` in `/lib/firmware/`.
- **#18 WLAN/mDNS**: `etc/hostname` (`mb010`), `etc/hosts`, `90-mdns.conf`, `11-wlan0-ssh.nft` (`22, 5353, 5355` on `wlan0`), and `MINDSTORMS.nmconnection` (`cloned-mac-address=00:90:4C:8F:C6:85`, `dhcp-client-id=mac`, `dhcp-hostname=mb010`, `dhcp-send-hostname=1`, `mdns=2`, `llmnr=2`; live PSK preserved cleanly in image and omitted from git).
- **#19 Audio/Display/Keyboard**: `90-gs101-audio.pa` (`module-switch-on-connect`), `90-fb-blank-perm.rules` + `/usr/local/bin/gs101-display`, `02-keyboard-audio` (`xkb us` + `screen-keyboard-enabled=true`) + compiled `etc/dconf/db/local`.
- **#10 Scaling/Session**: `00_org.gnome.desktop.interface.gschema.override` updated to `text-scaling-factor=1.5` + `glib-compile-schemas`, matching `01-text-scaling` (`1.5`), `00-no-lockscreen`, `phoc.ini` (`scale = 2.5`), `phosh-session.service` + linger.

### Artifact Inventory & Audit Results (`cand30`)

- **4K GPT End-Image**: `/home/gregor/phone-second-life-data/mb010/image-snapshots/endimage-cand30-4k.img` (`5,368,709,120` B)
  - SHA256: `f236cd2c463f676752b3baff42c730aaafca146d013577088024b81bf31e23e3`
  - Offline Audit (`audit-endimage.sh` against `cand30-debug-shell/vendor_boot.img`): **`PASS=8 WARN=1 FAIL=0`** (`SIG4K=True`, `SUBPARTS_OK=true`, `E2FSCK_P1=clean`, `E2FSCK_P2=clean`, `OVERLAY_MISSING=0`, `OVERLAY_DIFF=0`, `NM_PSK_PRESENT=true`, `BT_INIT_COMPLETE=true`, `WLAN0_UP_DEVICE_WANT=false`, `MOD_BAD=0`; single warning is historical `1049 MiB` journal).
- **`cand30-debug-shell` Boot Pair** (60 s auto-continue `pmos.debug-shell` escape hatch + `19a559d8d` `soc-gs` ACPM RX-drain port + `8ee59047e` `max77759` charger/DT sync + `7bb4776fb` cold-reboot fix + `samsung,s6sy791` 2-FDT `gs101-raven.dtb` + matched initramfs modules):
  - `boot.img`: `12882bd2c96034536d577869c16fd2122ead828538ec26ebc99938ace352de0d`
  - `vendor_boot.img`: `0cfd8c04888411b85e912e63409d4b8cbfc0174263b543c118719c987e0b5828`
- **`cand30` Overlay Bundle**:
  - `cand30/SHA256SUMS`: `55` entries verified **OK**
  - `cand30-rootfs.tar.gz` (`2,908,712` B): `1ee15d08f0288a68f57231f73414d0dd453be7663a6247887789657bc975621e`
- **Flash & 18d1 Watchdog Script**: [`Documentation/gs101/tests/flash-cand30-all.sh`](../../tests/flash-cand30-all.sh) (`--check` `rc=0`).
