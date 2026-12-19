#!/usr/bin/env python3
"""Documentation/gs101/tests/verify-module-abi.py

Offline ABI gate for prebuilt out-of-tree/extra modules against a freshly built
kernel (no device access). For every module it checks:
  1. vermagic equals the vermagic implied by the build (UTS_RELEASE + flags),
  2. every undefined (non-KCFI) symbol is exported by Module.symvers
     (or defined by a sibling module in the checked set),
  3. every __kcfi_typeid_* the module defines has the same value in
     vmlinux (when vmlinux defines it) -> no KCFI hash mismatch.

Usage:
  verify-module-abi.py --build /home/user/gs101-build-cand27b \
      /lib/modules/7.3.0-rc6-gs101/extra/*.ko /lib/modules/7.3.0-rc6-gs101/sec_touch.ko
Exit 0 only if every module passes.
"""
import argparse
import os
import re
import subprocess
import sys

NM = os.environ.get("LLVM_NM", "/usr/lib/llvm21/bin/llvm-nm")


def run(cmd):
    return subprocess.run(cmd, check=True, capture_output=True, text=True).stdout


def exported(symvers):
    out = set()
    with open(symvers) as f:
        for line in f:
            p = line.split("\t")
            if len(p) >= 2:
                out.add(p[1])
    return out


def kcfi_table(path):
    tab = {}
    for line in run([NM, path]).splitlines():
        m = re.match(r"([0-9a-fA-F]+)\s+\w\s+(__kcfi_typeid_\S+)", line)
        if m:
            tab[m.group(2)] = int(m.group(1), 16)
    return tab


def main():
    ap = argparse.ArgumentParser()
    ap.add_argument("--build", required=True)
    ap.add_argument("--vermagic", default=None)
    ap.add_argument("modules", nargs="+")
    a = ap.parse_args()

    symvers = os.path.join(a.build, "Module.symvers")
    vmlinux = os.path.join(a.build, "vmlinux.unstripped")
    if not os.path.exists(vmlinux):
        vmlinux = os.path.join(a.build, "vmlinux")
    rel = open(os.path.join(a.build, "include/config/kernel.release")).read().strip()
    want = a.vermagic or f"{rel} SMP preempt mod_unload aarch64"
    exp = exported(symvers)
    vm_kcfi = kcfi_table(vmlinux)
    print(f"build={a.build} release={rel} vermagic='{want}' exports={len(exp)} vmlinux_kcfi={len(vm_kcfi)}")

    defined_by_set = set()
    for m in a.modules:
        for line in run([NM, "--defined-only", m]).splitlines():
            p = line.split()
            if len(p) == 3:
                defined_by_set.add(p[2])

    bad = 0
    for m in a.modules:
        vm = ""
        for line in subprocess.run(["strings", "-a", m], capture_output=True, text=True).stdout.splitlines():
            if line.startswith("vermagic="):
                vm = line[len("vermagic="):]
                break
        vm_ok = vm.strip() == want
        und = []
        for line in run([NM, "-u", m]).splitlines():
            s = line.split()[-1]
            if s.startswith("__kcfi_typeid_") or s.startswith("_GLOBAL_OFFSET"):
                continue
            und.append(s)
        missing = [s for s in und if s not in exp and s not in defined_by_set]
        mk = kcfi_table(m)
        bad_k = [k for k, v in mk.items() if k in vm_kcfi and vm_kcfi[k] != v]
        ok = vm_ok and not missing and not bad_k
        bad += 0 if ok else 1
        print(f"{'PASS' if ok else 'FAIL'} {os.path.basename(m)} vm_ok={vm_ok} UND={len(und)} "
              f"missing={len(missing)} kcfi={len(mk)} bad_kcfi={len(bad_k)}")
        for s in missing[:20]:
            print("   missing:", s)
        for k in bad_k[:20]:
            print(f"   kcfi mismatch: {k} module={mk[k]:#x} vmlinux={vm_kcfi[k]:#x}")
        if not vm_ok:
            print(f"   vermagic: '{vm}'")
    sys.exit(1 if bad else 0)


if __name__ == "__main__":
    main()
