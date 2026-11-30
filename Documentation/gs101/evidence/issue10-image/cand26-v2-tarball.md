# cand26 v2 Rootfs Tarball Evidence & Manifest Section 5 Status

**Date**: 2026-11-30  
**Context**: STEER 84 completion of cand26 image depot with touchscreen driver modules  
**Tarball**: `/home/gregor/phone-second-life-data/mb010/cand-images/cand26-rootfs.tar.gz`  
**Tarball SHA256**: `dad226501527cf6e91833807e859e04dd470f280d99d433a706e1d2302106c98`

---

## 1. Executive Summary

In STEER 84 Task 2, `cand26-rootfs.tar.gz` was updated to version 2 by incorporating the live touchscreen modules `s6sy761_core.ko` and `s6sy761_spi.ko` under `lib/modules/7.3.0-rc6-gs101/extra/`, preserving all 30 existing configuration and module entries.  
The depot `SHA256SUMS` manifests in both `cand26/` and `cand-images/` were updated and verified (10/10 OK).

---

## 2. Integrated Module Artifacts & Checksums

| Module | Location in Tarball | Vermagic | SHA256 |
|:---|:---|:---|:---|
| `s6sy761_core.ko` | `./lib/modules/7.3.0-rc6-gs101/extra/s6sy761_core.ko` | `7.3.0-rc6-gs101 SMP preempt mod_unload aarch64` | `ed8a4358022a8273fa12b947246e2e28cc29e1d4cbd5367d2be2155b2f26c255` |
| `s6sy761_spi.ko` | `./lib/modules/7.3.0-rc6-gs101/extra/s6sy761_spi.ko` | `7.3.0-rc6-gs101 SMP preempt mod_unload aarch64` | `0f0c4ef25a86d3bb9b8ff9d8afafcc344d9c70705d2e6d54898fa3e8b7f716af` |
| `bcmdhd.ko` | `./lib/modules/7.3.0-rc6-gs101/extra/bcmdhd.ko` | `7.3.0-rc6-gs101 SMP preempt mod_unload aarch64` | `6d3dc0a87fc83e1d34b81ec94782a16d80eb3c15e5be2e9733103e2d1b3a01c9` |

---

## 3. Full Tarball Content Manifest (33 Entries)

```
drwx------ gregor/gregor     0 2026-11-30 15:01 ./
drwx------ gregor/gregor     0 2026-11-30 15:01 ./usr/
drwx------ gregor/gregor     0 2026-11-30 15:01 ./usr/share/
drwx------ gregor/gregor     0 2026-11-30 15:01 ./usr/share/glib-2.0/
drwx------ gregor/gregor     0 2026-11-30 15:01 ./usr/share/glib-2.0/schemas/
-rw------- gregor/gregor   200 2026-11-30 04:21 ./usr/share/glib-2.0/schemas/00_org.gnome.desktop.interface.gschema.override
drwx------ gregor/gregor     0 2026-11-30 15:01 ./etc/
drwx------ gregor/gregor     0 2026-11-30 15:01 ./etc/dconf/
drwx------ gregor/gregor     0 2026-11-30 15:01 ./etc/dconf/db/
drwx------ gregor/gregor     0 2026-11-30 15:01 ./etc/dconf/db/local.d/
-rw------- gregor/gregor   152 2026-11-30 04:21 ./etc/dconf/db/local.d/01-text-scaling
drwx------ gregor/gregor     0 2026-11-30 15:01 ./etc/modules-load.d/
-rw------- gregor/gregor   141 2026-11-30 04:21 ./etc/modules-load.d/gs101-touch.conf
drwx------ gregor/gregor     0 2026-11-30 15:01 ./etc/sysctl.d/
-rw------- gregor/gregor   139 2026-11-30 04:20 ./etc/sysctl.d/99-gs101-nat.conf
-rw------- gregor/gregor   167 2026-11-30 15:01 ./etc/sysctl.d/90-mb010-selfreset.conf
drwx------ gregor/gregor     0 2026-11-30 15:01 ./etc/systemd/
drwx------ gregor/gregor     0 2026-11-30 15:01 ./etc/systemd/system/
-rw------- gregor/gregor   749 2026-11-30 13:17 ./etc/systemd/system/gs101-nat.service
drwx------ gregor/gregor     0 2026-11-30 15:01 ./etc/NetworkManager/
drwx------ gregor/gregor     0 2026-11-30 15:01 ./etc/NetworkManager/system-connections/
-rw------- gregor/gregor   261 2026-11-30 15:00 ./etc/NetworkManager/system-connections/MINDSTORMS.nmconnection
drwx------ gregor/gregor     0 2026-11-30 15:01 ./etc/NetworkManager/conf.d/
-rw------- gregor/gregor   245 2026-11-30 15:00 ./etc/NetworkManager/conf.d/90-mb010.conf
drwx------ gregor/gregor     0 2026-11-30 15:01 ./etc/phosh/
-rw------- gregor/gregor   131 2026-11-30 04:21 ./etc/phosh/phoc.ini
drwx------ gregor/gregor     0 2026-11-30 15:01 ./lib/
drwx------ gregor/gregor     0 2026-11-30 15:01 ./lib/modules/
drwx------ gregor/gregor     0 2026-11-30 15:01 ./lib/modules/7.3.0-rc6-gs101/
drwx------ gregor/gregor     0 2026-11-30 16:22 ./lib/modules/7.3.0-rc6-gs101/extra/
-rw------- gregor/gregor 10496 2026-11-30 16:22 ./lib/modules/7.3.0-rc6-gs101/extra/s6sy761_spi.ko
-rw------- gregor/gregor 16776 2026-11-30 16:22 ./lib/modules/7.3.0-rc6-gs101/extra/s6sy761_core.ko
-rw------- gregor/gregor 8398128 2026-11-30 13:53 ./lib/modules/7.3.0-rc6-gs101/extra/bcmdhd.ko
```

---

## 4. Manifest Section 5 Status (Rootfs Hardening)

Per Section 5 of the image build manifest:
1. `touch-bind.service` disabled and removed from `/etc/systemd/system/touch-bind.service`.
2. Symlink `/etc/systemd/system/multi-user.target.wants/touch-bind.service` removed.
3. `/etc/modprobe.d/sec_touch-blacklist.conf` removed.
4. `systemctl daemon-reload` executed.
5. In-tree driver loading via `/etc/modules-load.d/gs101-touch.conf` (`s6sy761_core` + `s6sy761_spi`) verified active.
6. Touchscreen hardware nodes `/dev/input/event0` and `/dev/input/event1` confirmed present and active.
