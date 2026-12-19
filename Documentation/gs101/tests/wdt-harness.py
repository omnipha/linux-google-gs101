#!/usr/bin/env python3
"""Documentation/gs101/tests/wdt-harness.py - hardware-watchdog safety net for live tests.

Issue #27: the gs101 display modules have panicked/frozen the SoC before, and pstore does
not survive a watchdog reset on this device (issue27-watchdog-proof-20261219.md). This
helper turns any freeze during a live test into a bounded hardware reset while keeping
the kernel log on disk.

Run as root, detached:
  sudo -n sh -c 'setsid nohup python3 wdt-harness.py OUTDIR >OUTDIR.out 2>&1 </dev/null &'

What it does:
  * disables systemd's runtime watchdog (RuntimeWatchdogUSec=0) so /dev/watchdog0 is free,
  * opens /dev/watchdog0, WDIOC_SETTIMEOUT(--timeout, default 120 s), verifies GETTIMEOUT,
  * pet thread: pets every --pet s (default 10); checks OUTDIR/STOP and OUTDIR/DEADLINE,
  * snap thread: every --snap s (default 5) appends new /dev/kmsg records to
    OUTDIR/kmsg-stream.log, writes `dmesg` atomically to OUTDIR/dmesg-snap.txt, fsyncs and
    calls sync().
  * OUTDIR/STOP present        -> final snapshot, magic close 'V', RuntimeWatchdogUSec=30s, exit.
  * OUTDIR/DEADLINE (epoch s) exceeded and no STOP -> final snapshot, then stop petting while
    holding the fd: the hardware resets the SoC within --timeout s (bounds a hang in which the
    scheduler is still alive, e.g. insmod stuck in D state).
  * a real freeze stops the pet thread anyway -> hardware reset within --timeout s.
  * --max s (default 3600) without STOP -> clean exit as with STOP (forgotten harness).
  * if this process dies unexpectedly the fd closes without 'V'; the driver keeps the timer
    running ("unexpected close") and the SoC resets: fail-safe direction.
"""
import argparse
import fcntl
import os
import signal
import struct
import subprocess
import sys
import threading
import time

DEV = "/dev/watchdog0"
WDIOC_GETSUPPORT = 0x80285700
WDIOC_SETTIMEOUT = 0xC0045706
WDIOC_GETTIMEOUT = 0x80045707
WDIOC_KEEPALIVE = 0x80045705
SYSTEMD_RESTORE_USEC = 30_000_000

args = None
stop_evt = threading.Event()      # clean shutdown requested
lock = threading.Lock()


def log(msg):
    line = f"{time.strftime('%H:%M:%S')} {msg}\n"
    with lock:
        with open(os.path.join(args.outdir, "harness.log"), "a") as f:
            f.write(line)
            f.flush()
            os.fsync(f.fileno())


def busctl_set_runtime_watchdog(usec):
    subprocess.run(["busctl", "set-property", "org.freedesktop.systemd1",
                    "/org/freedesktop/systemd1", "org.freedesktop.systemd1.Manager",
                    "RuntimeWatchdogUSec", "t", str(usec)], check=True, timeout=20)
    out = subprocess.run(["busctl", "get-property", "org.freedesktop.systemd1",
                          "/org/freedesktop/systemd1", "org.freedesktop.systemd1.Manager",
                          "RuntimeWatchdogUSec"], capture_output=True, text=True, timeout=20)
    return out.stdout.strip()


def fsync_dir(path):
    fd = os.open(path, os.O_RDONLY)
    try:
        os.fsync(fd)
    finally:
        os.close(fd)


class Snapshotter:
    def __init__(self, outdir):
        self.outdir = outdir
        self.kfd = os.open("/dev/kmsg", os.O_RDONLY | os.O_NONBLOCK)
        os.lseek(self.kfd, 0, os.SEEK_END)
        self.stream = open(os.path.join(outdir, "kmsg-stream.log"), "a")
        self.count = 0

    def once(self, tag=""):
        # 1) new kmsg records since last call
        while True:
            try:
                rec = os.read(self.kfd, 8192)
            except BlockingIOError:
                break
            except BrokenPipeError:      # records overwritten before we read them
                self.stream.write("[harness] kmsg overrun (EPIPE)\n")
                continue
            if not rec:
                break
            self.stream.write(rec.decode(errors="replace"))
        if tag:
            self.stream.write(f"[harness {time.strftime('%H:%M:%S')}] {tag}\n")
        self.stream.flush()
        os.fsync(self.stream.fileno())
        # 2) full dmesg, atomically replaced
        tmp = os.path.join(self.outdir, "dmesg-snap.txt.tmp")
        dst = os.path.join(self.outdir, "dmesg-snap.txt")
        with open(tmp, "w") as f:
            subprocess.run(["dmesg"], stdout=f, stderr=subprocess.STDOUT, timeout=20)
            f.write(f"# snapshot {time.strftime('%H:%M:%S')} {tag}\n")
            f.flush()
            os.fsync(f.fileno())
        os.replace(tmp, dst)
        fsync_dir(self.outdir)
        os.sync()
        self.count += 1


def snap_loop(snap):
    while not stop_evt.wait(args.snap):
        try:
            snap.once()
        except Exception as e:  # keep going; the pet thread is independent
            log(f"snapshot error: {e!r}")


def read_deadline():
    try:
        with open(os.path.join(args.outdir, "DEADLINE")) as f:
            v = f.read().strip()
        return int(v) if v else 0
    except (FileNotFoundError, ValueError):
        return 0


def main():
    global args
    p = argparse.ArgumentParser()
    p.add_argument("outdir")
    p.add_argument("--timeout", type=int, default=120)
    p.add_argument("--pet", type=int, default=10)
    p.add_argument("--snap", type=int, default=5)
    p.add_argument("--max", type=int, default=3600)
    p.add_argument("--min-timeout", type=int, default=30)
    args = p.parse_args()
    os.makedirs(args.outdir, exist_ok=True)
    signal.signal(signal.SIGTERM, lambda *_: stop_evt.set())

    log(f"start pid={os.getpid()} timeout={args.timeout} pet={args.pet} snap={args.snap} max={args.max}")
    log(f"systemd RuntimeWatchdogUSec -> 0: {busctl_set_runtime_watchdog(0)}")
    fd = None
    for _ in range(20):
        try:
            fd = os.open(DEV, os.O_WRONLY)
            break
        except OSError as e:
            log(f"open {DEV}: {e}; retry")
            time.sleep(0.5)
    if fd is None:
        log(f"ABORT: cannot open {DEV}; restoring systemd: {busctl_set_runtime_watchdog(SYSTEMD_RESTORE_USEC)}")
        return 2
    buf = bytearray(40)
    fcntl.ioctl(fd, WDIOC_GETSUPPORT, buf)
    log(f"opened {DEV} identity={bytes(buf[8:]).split(bytes(1))[0].decode()!r}")
    def try_set(v):
        a = bytearray(struct.pack("i", v))
        try:
            fcntl.ioctl(fd, WDIOC_SETTIMEOUT, a)
            return True
        except OSError:
            return False

    if not try_set(args.timeout):
        # driver max_timeout is below the request (no sysfs to read it): largest accepted value
        lo, hi = 1, args.timeout - 1
        best = 0
        while lo <= hi:
            mid = (lo + hi) // 2
            if try_set(mid):
                best, lo = mid, mid + 1
            else:
                hi = mid - 1
        if best:
            try_set(best)
        log(f"SETTIMEOUT({args.timeout}) rejected (EINVAL); driver maximum accepted = {best}")
    t = bytearray(4)
    fcntl.ioctl(fd, WDIOC_GETTIMEOUT, t)
    eff = struct.unpack("i", t)[0]
    log(f"GETTIMEOUT={eff}")
    if eff < args.min_timeout:
        os.write(fd, b"V")
        os.close(fd)
        log(f"ABORT: effective timeout {eff} < {args.min_timeout}; magic closed; "
            f"systemd restore: {busctl_set_runtime_watchdog(SYSTEMD_RESTORE_USEC)}")
        return 3
    pet_every = min(args.pet, max(1, eff // 3))

    snap = Snapshotter(args.outdir)
    snap.once("armed")
    with open(os.path.join(args.outdir, "ARMED"), "w") as f:
        f.write(f"{int(time.time())} timeout={eff} pid={os.getpid()}\n")
    fsync_dir(args.outdir)
    th = threading.Thread(target=snap_loop, args=(snap,), daemon=True)
    th.start()
    log(f"ARMED timeout={eff} pet_every={pet_every}")

    t0 = time.monotonic()
    last_pet = 0.0
    starving = False
    while True:
        now = time.monotonic()
        if not starving and (os.path.exists(os.path.join(args.outdir, "STOP")) or stop_evt.is_set()):
            reason = "STOP"
            break
        if not starving and now - t0 > args.max:
            reason = "MAX_RUNTIME"
            break
        dl = read_deadline()
        if dl and time.time() > dl and not starving:
            starving = True
            log(f"DEADLINE_EXCEEDED ({dl}): stop petting, hardware reset expected within {eff} s")
            try:
                snap.once("deadline exceeded, starving watchdog")
            except Exception as e:
                log(f"final snapshot error: {e!r}")
        if not starving and now - last_pet >= pet_every:
            fcntl.ioctl(fd, WDIOC_KEEPALIVE, bytearray(4))
            last_pet = now
        time.sleep(1)

    stop_evt.set()
    try:
        snap.once(f"clean stop ({reason})")
    except Exception as e:
        log(f"final snapshot error: {e!r}")
    os.write(fd, b"V")
    os.close(fd)
    log(f"{reason}: magic closed {DEV}; snapshots={snap.count}")
    log(f"systemd RuntimeWatchdogUSec -> {SYSTEMD_RESTORE_USEC}: "
        f"{busctl_set_runtime_watchdog(SYSTEMD_RESTORE_USEC)}")
    try:
        os.remove(os.path.join(args.outdir, "ARMED"))
    except FileNotFoundError:
        pass
    log("exit 0")
    return 0


if __name__ == "__main__":
    sys.exit(main())
