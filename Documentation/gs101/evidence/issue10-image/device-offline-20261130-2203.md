# GS101 Device Offline After Warm Reboot — 2026-11-30 22:03 CET

**Status**: `PACKAGE_WAITING_FOR_FASTBOOT` — physical owner action required (Power / Power+VolDown).

## Timeline

| Time (CET) | Event |
| :--- | :--- |
| 21:43:50 | Warm reboot dispatched (`sudo systemctl reboot --reboot-argument=warm`), STEER 90. Pre-reboot state verified: permanent `/etc/nftables.d/10-usb0-ssh.nft`, `nft -c` rc=0, live ruleset OK, `ping -I usb0 8.8.8.8` 3/3. |
| 21:44:12 | Reboot entered fastboot (`18d1:4ee0`, Pixel 6 Pro). |
| 21:44:21-23 | Armed `steer89-normal-pair-watch.service` flashed normal cand26 pair: `boot_a` `4c172f54…`, `vendor_boot_a` `1d3f3a7e…` (all SHA256 gates OK), then `fastboot reboot`. |
| 21:44:42 | Boot: USB enumerated cleanly (`18d1:d001`, `cdc_ncm` registered, carrier connected). |
| 21:44:42 - 21:47:43 | Host NetworkManager: 4 DHCPv4 attempts, all timed out (`no lease`, `ip-config-unavailable`). No TCP/22, no TCP/23. |
| 21:50:34 | USB disconnect (`18d1:d001` gone, `cdc_ncm` unregistered). |
| 21:54:39 - 21:56:03 | Host probes: zero `18d1:*` devices in `lsusb`; ping 172.16.42.1 100% loss; TCP/22 + TCP/23 timed out. |
| 21:57:44 | `flash-cand26.sh rc=4` (post-flash SSH verification window of 600s elapsed without SSH). |
| 21:57:44 | Watcher started its own bounded post-reboot SSH verification (40 x 15s poll, until ~22:07:44). |
| 22:02-22:03 | Supervisor re-check: `lsusb` -> no `18d1:*`; ping 172.16.42.1 -> 100% loss; TCP/22 closed. No fastboot endpoint present. |

## Supervisor Findings

1. The STEER 90 objective itself was met **before** the reboot: permanent usb0/tcp-22 accept rule created, syntax-checked (`nft -c` rc=0), applied additively (no `flush ruleset`), `gs101_nat` table untouched, `nftables.service` re-enabled, `ping -I usb0 8.8.8.8` 3/3 over a fresh SSH session.
2. The device did **not** stay in fastboot — the already-armed watcher consumed the fastboot window at 21:44:21 and flashed the normal pair. So no fastboot endpoint exists to play back `cand14-boot-rollback` / `cand18-vendor_boot-rollback`; rollback is impossible from the host without the owner entering fastboot physically.
3. The normal-pair boot enumerated USB CDC-NCM but the host never obtained a DHCPv4 lease and the device dropped off USB after ~6 min. The `cand26-debug-shell` pair (with `pmos.debug-shell` in the cmdline) booted reliably before; the normal `vendor_boot_a` (`1d3f3a7e…`) has no debug shell, so diagnosing the missing lease requires an owner power/fastboot check.
4. Hypotheses to test once fastboot is reachable (not yet verified, no host-side access): nftables input rules dropping DHCP (UDP/67) on the new interface, `unudhcpd` stall, or USB gadget power-state loss.

## Actions taken by Supervisor

- No flash, no fastboot, no adb, no partition writes performed by the supervisor in this window.
- No worker or build stopped. The armed `steer89-normal-pair-watch.service` / watcher process was left untouched (it completed its single-shot flash itself and is finishing its bounded verification window).
- One report sent to the owner group (Telegram -5375529077, messageId 2820) requesting a physical power / Power+VolDown to fastboot.
- Repo state: `b78b670c1` (STEER 90 evidence), pushed on `main`, worktree clean.

## Safety invariants upheld

No writes to bootloader / radio / modem / efs / persist / userdata / super; no vbmeta or AVB changes; no relock; USB-SSH rescue path preserved (images and flash tooling unchanged on disk).
