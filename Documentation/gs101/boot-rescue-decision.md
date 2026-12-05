# Decision: permanent initramfs debug shell with 60 s auto-continue

Status: decided by owner, 2026-12-05. Do not remove or shorten.

- Every boot of raven (mb010) stops in the postmarketOS initramfs debug shell (`pmos.debug-shell`) and continues by itself after 60 s (`pmos_continue_boot`). No key press is ever required.
- Purpose: permanent rescue path. A broken rootfs, userdata or userspace image can always be repaired over USB (`172.16.42.1`, ports 22/23, `/dev/ttyACM0`) during these 60 s.
- Consequence: normal boot takes about 60 s longer. This is accepted.
- Rules: keep `pmos.debug-shell` in the cmdline of every boot/vendor_boot image and in the end-image; the auto-continue must never wait for input (including the e2fsck keywait); SSH over USB and WLAN must work in the window and after boot.
