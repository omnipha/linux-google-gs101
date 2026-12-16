# mb010 boot stalls and unrequested poweroffs, 2026-12-05 .. 2026-12-16

Status: evidence log. Root cause of the initramfs stall: UNPROVEN.

## Facts

| Time | Event | Evidence |
|---|---|---|
| 12-05 18:04-18:05:39 | Live load of gs101_drm, panel_samsung_s6e3hc3, phy_gs101_mipi_dsim; DCS SET_DISPLAY_ON -110, flip_done timeout; journal ends 18:05:39 | journal boot 4db132e2; no pstore panic record |
| 12-05 after 18:05 | Next boot stayed in pmOS debug shell; ext4 journal on loop0p2 still unrecovered afterwards | stage stopped before init_2nd.sh mounted root |
| 12-05 19:45:20 | poweroff requested by `poweroff` PID 12029 | systemd-logind |
| 12-05 22:09:05 | reboot requested by gnome-session-s PID 5070 (user@10000) | systemd-logind |
| 12-05 22:48:32 | poweroff requested by `poweroff` PID 10510 | systemd-logind |
| 12-06 14:37:09 | poweroff requested by upowerd PID 5127, 20 s after upower start | systemd-logind |
| 12-06 14:38:07 | poweroff requested by upowerd PID 5124, 21 s after upower start | systemd-logind |
| 12-06 16:40 | cand30-debug-shell flashed to boot_b/vendor_boot_b; boot stopped in debug shell at kernel t=1.5 s | photo; typed `pmos_continue_boot` printed "Continuing boot..." and nothing followed |
| 12-16 20:52:51 | Clean poweroff during gateway startup; requester not logged | journal boot -1 ends "Shutting down" |
| 12-16 20:54 | Boot in debug shell at uptime 46 s; serial console /dev/ttyACM0 usable as root; USB gadget 18d1:d001 (NCM+ACM), SSH on 172.16.42.1 closed | host observation |
| 12-16 20:54-20:55 | Same boot continued: auto-continue at 61.1 s, e2fsck clean, resize2fs no-op, root mounted at 62.7 s, userspace, WLAN SSH up | pstore pmsg/console-ramoops-0, dmesg |

## Not proven

- Why the 12-05 and 12-06 boots stayed in the debug shell.
- Who or what requested the 12-16 20:52:51 poweroff.
- Battery level at each poweroff (not logged). Battery at 21:21 on 12-16: 16 %, charging.
- Why upowerd requested poweroff 20 s after start (06.12.).

## Ruled out by evidence

- Worker commands: run.jsonl of sprintcx-agy-gs101-run contains no reboot, poweroff, systemctl reboot or dd-to-block-device commands (only journalctl/grep queries mentioning those words).
- Supervisor prompt files: no reboot/poweroff/shutdown strings.
- OpenClaw agent sessions on mb010: none containing reboot/poweroff commands (agents/main/sessions is empty).
- Image flashed from the host at 12-06 16:40 matched gate hashes: boot 942c0551c9f7..., vendor_boot 5400e318390a....

## Configuration facts

- /etc/UPower/UPower.conf: UsePercentageForPolicy=true, PercentageLow=20, PercentageCritical=5, PercentageAction=2, CriticalPowerAction=HybridSleep (suspend is forbidden on this device).
- initramfs (cand30-debug-shell): debug_shell 60 s auto-continue present; check_filesystem() may block on iskey KEY_LEFTSHIFT/KEY_VOLUMEUP; fail_halt_boot() loops forever.
- pstore holds console-ramoops-0 (12-16 20:53), dmesg-ramoops-1 (12-05 17:26), pmsg-ramoops-0.
- Partition prefix hashes (first 14518272 bytes, not image-size aligned): boot_a == boot_b = 8b7b7277cad51ff9, vendor_boot_a == vendor_boot_b = 705c0b292a99a517.

## State at 2026-12-16 21:25

- Worker: absent. Supervisor gs101-supervisor (e21f3d9e-2f19-498c-8598-060de97432b7): disabled.
- Worktree dirty: WIP for #27 uncommitted (14 files + this evidence file); git stash list empty. Patch backup: ~/.config/sprintcx/agy/backup/gs101-wip-20261216-2125.patch.
- HEAD ee320ac42, no new commits since 2026-12-05.

## Required before next live test

- Persistent initramfs log before switch_root (pmOS_init.log copied to rootfs and pmsg).
- Log requester and battery level on every poweroff/reboot (journal `logind` + `upower -d` snapshot at shutdown).
- No live load of gs101_drm, panel_samsung_s6e3hc3, phy_gs101_mipi_dsim without watchdog or timed rollback.
