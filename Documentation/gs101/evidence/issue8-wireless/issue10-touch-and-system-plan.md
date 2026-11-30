# Issue #10 Touchscreen, UI Scaling & Network Persistence Plan

**Date**: 2026-11-30  
**Target**: Google Pixel 6 Pro (`raven`, Tensor GS101)  
**Baseline**: postmarketOS on Linux `7.3.0-rc6-gs101`  
**Scope**: Touch subsystem analysis, Phosh/Phoc UI scaling, and NAT reboot persistence.

---

## 1. Touchscreen Architecture: `samsung,s6sy791` vs `sec,sec_ts` vs `s6sy761_spi`

### 1.1 Comparative Analysis

| Feature / Dimension | In-Tree Mainline (`s6sy761_spi.c` / `s6sy761_core.c`) | Vendor Out-of-Tree (`sec,sec_ts` / `sec_touch.ko`) |
| :--- | :--- | :--- |
| **Compatible String** | `samsung,s6sy791`, `samsung,s6sy761` | `sec,sec_ts` |
| **In-Tree Availability** | Built-in / In-tree module (`drivers/input/touchscreen/`) | Out-of-tree AOSP kernel module (~18,000 lines) |
| **SPI Interface** | Standard Linux SPI master (`spi_device`) | Requires Touch Bus Negotiator (TBN) + AOC hooks |
| **AOC / AP Multiplexing** | Static GPIO hog in DTS (`ts-spi-sel` low = AP mode) | Dynamic runtime IPC with Always-On Core (AOC) |
| **Kernel 7.3 Compatibility** | Native compile, standard input subsystem MT slot protocol | Requires extensive porting from Android 12/13 (5.10) kernel APIs |
| **Firmware Loading** | `request_firmware` (`s6sy79x.bin`) on integrity mismatch | Hardcoded firmware binary interface with sec_debug |

### 1.2 Evaluation & Decision
1. **DTS Compatibility**:
   [`arch/arm64/boot/dts/exynos/google/gs101-raven.dts:124`](file:///home/gregor/github_repos/linux-google-gs101/arch/arm64/boot/dts/exynos/google/gs101-raven.dts#L124) defines:
   ```dts
   touchscreen@0 {
       compatible = "samsung,s6sy791";
       ...
   };
   ```
   This matches [`drivers/input/touchscreen/s6sy761_spi.c:144`](file:///home/gregor/github_repos/linux-google-gs101/drivers/input/touchscreen/s6sy761_spi.c#L144):
   ```c
   static const struct of_device_id s6sy761_of_match[] = {
       { .compatible = "samsung,s6sy791", },
       ...
   };
   ```
2. **Hardware State**:
   Live measurement (STEER 62) verified:
   - Driver `s6sy761` bound successfully to the SPI touchscreen.
   - SPI interrupts were actively received (`s6sy761` IRQ counter reached 295).
3. **Touch Action Plan**:
   - Maintain the in-tree `samsung,s6sy791` binding and `s6sy761_spi.ko` driver.
   - Purge any legacy vendor workarounds from rootfs:
     - Remove stale `touch-bind.service`.
     - Remove any `/etc/modprobe.d/` blacklisting `s6sy761` or attempting to modprobe `sec_touch`.
   - Verify `/lib/firmware/s6sy79x.bin` is in place.
   - Verify libinput recognizes the multitouch device node `/dev/input/eventX` and Phosh processes touch events.

---

## 2. Phosh / Phoc Display Scaling (Scale 2.5 vs Text-Scaling 1.0)

Per supervisor steer 64:
- Do **NOT** set `text-scaling-factor 1.3`.
- Combining `text-scaling-factor 1.3` with compositor scaling causes double-scaling and distorted UI rendering on the high-DPI (1440x3120) display.
- Enforce:
  1. **Compositor Display Scaling** in `/etc/phosh/phoc.ini`:
     ```ini
     [output:DSI-1]
     scale = 2.5
     ```
  2. **GSetting Text Scaling** in `/etc/dconf/db/local.d/00-scaling`:
     ```ini
     [org/gnome/desktop/interface]
     text-scaling-factor=1.0
     ```

---

## 3. Network NAT & IP Forwarding Reboot Persistence

To ensure postmarketOS acts as an internet gateway from `wlan0` to USB clients (`enx...` / `172.16.42.0/24`) without manual iptables intervention across reboots:

### 3.1 Kernel Sysctl (`/etc/sysctl.d/99-ip-forward.conf`)
```ini
net.ipv4.ip_forward = 1
net.ipv6.conf.all.forwarding = 1
```

### 3.2 Firewall Masquerade (`/etc/nftables.nft`)
```text
#!/usr/sbin/nft -f

flush ruleset

table inet filter {
    chain input {
        type filter hook input priority filter; policy accept;
    }
    chain forward {
        type filter hook forward priority filter; policy accept;
    }
    chain output {
        type filter hook output priority filter; policy accept;
    }
}

table inet nat {
    chain postrouting {
        type nat hook postrouting priority srcnat; policy accept;
        oifname "wlan0" masquerade
    }
}
```
Enable the systemd unit:
```bash
systemctl enable nftables.service
```

Alternatively, for legacy iptables:
`/etc/iptables/rules.v4`:
```text
*nat
:PREROUTING ACCEPT [0:0]
:INPUT ACCEPT [0:0]
:OUTPUT ACCEPT [0:0]
:POSTROUTING ACCEPT [0:0]
-A POSTROUTING -o wlan0 -j MASQUERADE
COMMIT
```
