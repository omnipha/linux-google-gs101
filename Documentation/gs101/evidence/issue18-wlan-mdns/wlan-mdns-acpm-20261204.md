# Issue #18 WLAN `mb010` Reachability, mDNS, `regulatory.db`, and ACPM Hardening (2026-12-04)

**Date**: 2026-12-04
**Target Hardware**: Google Pixel 6 Pro (`raven`, Tensor GS101 SoC, `mb010`)
**Issue**: [#18](https://github.com/omnipha/linux-google-gs101/issues/18)

## Verified Fixes & Changes

1. **Kernel ACPM + CPUFreq Hardening (`8ee59047e` + `soc-gs` ACPM RX-drain port in `cand29`)**:
   - [`drivers/firmware/samsung/exynos-acpm.c`](../../../drivers/firmware/samsung/exynos-acpm.c#L39): Ported Google `soc-gs/drivers/soc/google/acpm/acpm_ipc.c` `response == false` handling (`rxcnt == 0` transfers like `acpm_dvfs_set_rate` do not spin polling `udelay(20)`), drain completed RX slots under `tx_lock` before allocating a sequence number (`acpm_get_rx(achan, NULL, NULL)`), release `bitmap_seqnum` immediately on RX drain when `rxcnt == 0`, guard `rx_seqnum < ACPM_SEQNUM_MAX`, and raise `ACPM_POLL_TIMEOUT_US` from `100 ms` to `500 ms` (`500 * USEC_PER_MSEC`).
   - `.config`: Switched default CPUFreq governor from `CONFIG_CPU_FREQ_DEFAULT_GOV_ONDEMAND` to `CONFIG_CPU_FREQ_DEFAULT_GOV_PERFORMANCE=y`, and rebuilt `bcmdhd.ko` (`8,398,128` B, clean `7.3.0-rc6-gs101` vermagic) against fresh `Module.symvers`.

2. **`regulatory.db` & WLAN Connectivity + Internet (`mb010` Live + End-Image)**:
   - Installed `wireless-regdb-2025.10.07-r0` on live `mb010` and staged `regulatory.db` (`6,380` B) + `regulatory.db.p7s` (`1,085` B) into `cand29-firmware` / `cand27` / `repack-endimage-4k.sh`.
   - Verified outbound internet over `wlan0`: `curl -I -s -m 5 https://example.com` -> `HTTP/2 200`.
   - Verified WLAN SSH from host: `ssh user@192.168.178.151` -> `mb010`.

3. **mDNS / Hostname / Fixed MAC Overlay (`Documentation/gs101/rootfs/`)**:
   - Enabled `MulticastDNS=yes` and `LLMNR=yes` in [`etc/systemd/resolved.conf.d/90-mdns.conf`](../../rootfs/etc/systemd/resolved.conf.d/90-mdns.conf) (`resolvectl status wlan0` shows `mDNS/IPv4 mDNS/IPv6`, `LLMNR/IPv4 LLMNR/IPv6`).
   - Allowed `udp dport { 5353, 5355 }` alongside `tcp dport 22` on `wlan0` in [`etc/nftables.d/11-wlan0-ssh.nft`](../../rootfs/etc/nftables.d/11-wlan0-ssh.nft).
   - Verified mDNS unicast/multicast response over WLAN from desktop `wlo1`: `mDNS QU reply from ('192.168.178.151', 5353)` returning `192.168.178.151`.
   - Updated sanitized [`MINDSTORMS.nmconnection`](../../rootfs/etc/NetworkManager/system-connections/MINDSTORMS.nmconnection) (`cloned-mac-address=00:90:4C:8F:C6:85`, `dhcp-client-id=mac`, `dhcp-hostname=mb010`, `dhcp-send-hostname=1`, `mdns=2`, `llmnr=2`; PSK omitted from repo and preserved in end-image).

## Remaining Live Check

- Reboot verification with `cand29` + flashed `endimage-live-20261202-4k-fixed.img` (to confirm `0` `regulatory.db` `-2` errors and post-flash WLAN SSH) is queued in [`flash-cand29-all.sh`](../../tests/flash-cand29-all.sh) pending fastboot recovery from `cand28` cold-reboot wedge.
