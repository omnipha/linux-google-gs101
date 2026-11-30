# Issue #10 Rootfs Persistence - Steer12 Session Status

**Date**: 2026-11-30  
**Timestamp**: 2026-11-30T08:06:30+01:00  
**Platform**: Google Pixel 6 Pro (`raven` / Tensor GS101)  
**Baseline Commit**: `1fc98af2b`  
**Status**: `PACKAGE_WAITING` (Awaiting Owner Physical Recovery & Supervisor Rollback)

---

## 1. Verified Device Status at Session Start

At session start (07:59–08:06), independent host verification was conducted:

1. **Network Reachability**:
   - `ping -c 2 -W 2 172.16.42.1`: 100% packet loss (0 received).
   - `ssh -o ConnectTimeout=2 user@172.16.42.1 'echo ONLINE'`: Connection timed out (`port 22: Connection timed out`).
2. **USB Bus Inspection**:
   - `lsusb`: GS101 SoC endpoints (`18d1:d001` CDC-NCM, `18d1:4ee0` fastboot, `18d1:4ee7` ADB) not present.
   - Host interface `usb0`/`enx*`: Not present in `ip addr`.
3. **Recovery Watcher Telemetry**:
   - Supervisor watcher process active: PID 1799299 (`bash /tmp/opencode/gs101/cand24-recover-watch.sh`).
   - Log `/tmp/opencode/gs101/cand24-recover-watch.log`: Started at `2026-11-30T07:58:46+01:00`.
   - Armed action: Rolls back to `cand14-boot-rollback.img` + `cand18-vendor_boot-rollback.img` immediately upon fastboot appearance.
4. **Safety Compliance**:
   - In strict compliance with supervisor instructions, **zero device operations**, **zero fastboot commands**, and **zero device reboot attempts** were performed.

---

## 2. Completed Offline Deliverables

In accordance with supervisor instructions ("Wenn Geraet nicht via SSH erreichbar: nur Offline-Anteile erledigen, dann PACKAGE_WAITING mit kurzem Stand statt PACKAGE_BLOCKED"), all host-side offline preparations were completed:

### 2.1 Host NAT & DNS Persistence Hardening (Task 1.b)
- **Script Update**: Updated [`Documentation/gs101/tests/gs101-nat-setup.sh`](file:///home/gregor/github_repos/linux-google-gs101/Documentation/gs101/tests/gs101-nat-setup.sh) with transparent DNS PREROUTING DNAT:
  ```bash
  iptables -t nat -A PREROUTING -s 172.16.42.0/24 -p udp --dport 53 -j DNAT --to-destination 1.1.1.1:53
  ```
- **Service Status**:
  - `systemctl status gs101-nat.service`: `Active: active (exited)`.
  - Service enabled in `multi-user.target`.
- **Kernel Routing & Forwarding**:
  - `net.ipv4.ip_forward = 1` active and persisted in `/etc/sysctl.d/99-gs101-nat.conf`.
  - POSTROUTING MASQUERADE for `172.16.42.0/24` out `wlo1` verified active.
  - Bidirectional FORWARD rules verified active.
- **Audit Documentation**: Updated [`Documentation/gs101/evidence/issue10-image/persistent-host-nat-audit.md`](file:///home/gregor/github_repos/linux-google-gs101/Documentation/gs101/evidence/issue10-image/persistent-host-nat-audit.md) with latest telemetry.
- **Regression Safety**: Executed [`Documentation/gs101/tests/flash-dryrun-harness.sh`](file:///home/gregor/github_repos/linux-google-gs101/Documentation/gs101/tests/flash-dryrun-harness.sh):
  ```text
  === Dry-Run Harness Execution Summary ===
  Total Passed: 38 / 38
  Total Failed: 0
  STATUS: ALL DRY-RUN TESTS PASSED SUCCESSFULLY.
  ```

### 2.2 Rootfs Persistence Files Pre-Validation (Task 1.a Prep)
All 7 persistence configuration files staged in [`Documentation/gs101/rootfs/etc/`](file:///home/gregor/github_repos/linux-google-gs101/Documentation/gs101/rootfs/etc/) are fully validated and ready for deployment via SSH/SCP as soon as the device returns:
1. `/etc/systemd/system/gs101-nat.service` (mode 0644, `systemd-analyze verify` PASS)
2. `/etc/nftables.d/gs101-nat.nft` (mode 0644, static syntax PASS)
3. `/etc/iptables/rules.v4` (mode 0644, `iptables-restore --test` PASS)
4. `/etc/init.d/gs101-nat` (mode 0755, OpenRC syntax PASS)
5. `/etc/sysctl.d/99-gs101-nat.conf` (mode 0644, syntax PASS)
6. `/etc/dconf/db/local.d/01-text-scaling` & `/usr/share/glib-2.0/schemas/00_org.gnome.desktop.interface.gschema.override` (text scaling 1.3 PASS)
7. `/etc/modules-load.d/gs101-touch.conf` (mode 0644, touchscreen module names PASS)

---

## 3. Pending Actions Upon Device Return

Once the owner completes the physical force-off -> fastboot cycle and the supervisor watcher successfully executes the rollback to cand14/cand18 (#17):

1. **Step 6 Deployment**: Deploy persistence configuration files from `Documentation/gs101/rootfs/etc/` to live rootfs via SCP.
2. **Reboot Verification**: Execute `sudo reboot` and verify:
   - Default route via `172.16.42.2` active.
   - Outward ping (`8.8.8.8` / `1.1.1.1`) operational.
   - `apk update` succeeds.
   - `gsettings text-scaling-factor=1.3` persists (documenting owner request 1.5 without applying).
   - Core application suite (`foot`, `lxterminal`, `pcmanfm`, `galculator`/`gnome-calculator`, `squeekboard`, `wlr-randr`) intact.
   - Graphical desktop Phosh visible (`grim` capture).
   - Touch input operational (`touchmon` + `/dev/input/event1`).
3. **Deliverables & Evidence**: Record live measurements in `Documentation/gs101/evidence/issue10-image/` and post Issue #10 update.
