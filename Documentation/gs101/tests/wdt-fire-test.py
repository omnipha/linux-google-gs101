#!/usr/bin/env python3
"""Open /dev/watchdog0, set a short timeout and deliberately never pet it.

Run as root, detached, after the normal petter (systemd RuntimeWatchdogSec) was disabled.
Used by issue #27 gate 2 to prove that an un-petted s3c2410-wdt resets the SoC.
If the SoC is still alive TIMEOUT+GRACE seconds after opening, the helper magic-closes the
device ('V'), logs NO_RESET and exits, so a failed test does not leave a ticking timer.
"""
import fcntl
import os
import struct
import sys
import time

DEV = "/dev/watchdog0"
LOG = sys.argv[1] if len(sys.argv) > 1 else "/home/user/wdt-proof/wdt-fire.log"
WANT = int(sys.argv[2]) if len(sys.argv) > 2 else 15
GRACE = 60

# _IOWR('W', 0, ...) etc. (asm-generic ioctl numbers, arm64)
WDIOC_GETSUPPORT = 0x80285700
WDIOC_SETTIMEOUT = 0xC0045706
WDIOC_GETTIMEOUT = 0x80045707
WDIOC_GETTIMELEFT = 0x8004570A


def log(msg):
    with open(LOG, "a") as f:
        f.write(f"{time.strftime('%H:%M:%S')} {msg}\n")
        f.flush()
        os.fsync(f.fileno())


def main():
    os.makedirs(os.path.dirname(LOG), exist_ok=True)
    fd = os.open(DEV, os.O_WRONLY)
    log(f"opened {DEV}")
    buf = bytearray(40)
    fcntl.ioctl(fd, WDIOC_GETSUPPORT, buf)
    opts, fw = struct.unpack_from("II", buf, 0)
    ident = bytes(buf[8:])
    log(f"support options=0x{opts:x} fw={fw} identity={ident.split(bytes(1))[0].decode()!r}")
    arg = bytearray(struct.pack("i", WANT))
    fcntl.ioctl(fd, WDIOC_SETTIMEOUT, arg)
    log(f"SETTIMEOUT({WANT}) returned {struct.unpack('i', arg)[0]}")
    t = bytearray(4)
    fcntl.ioctl(fd, WDIOC_GETTIMEOUT, t)
    log(f"GETTIMEOUT={struct.unpack('i', t)[0]}")
    try:
        fcntl.ioctl(fd, WDIOC_GETTIMELEFT, t)
        log(f"GETTIMELEFT={struct.unpack('i', t)[0]}")
    except OSError as e:
        log(f"GETTIMELEFT unsupported: {e}")
    with open("/dev/kmsg", "w") as k:
        k.write("<4>wdt-fire-test: watchdog armed, no petting, expecting SoC reset\n")
    os.sync()
    log("armed; not petting")
    time.sleep(WANT + GRACE)
    log("NO_RESET: still alive after timeout+grace; magic close")
    os.write(fd, b"V")
    os.close(fd)
    log("closed")


if __name__ == "__main__":
    main()
