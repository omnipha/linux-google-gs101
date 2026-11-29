# Panfrost GL/Render Userland Depot Audit & Precheck Specification (Issue #11)

**Date**: 2026-11-29<br>
**Target Script**: [Documentation/gs101/tests/verify-gpu.sh](file:///home/gregor/github_repos/linux-google-gs101/Documentation/gs101/tests/verify-gpu.sh) (`--precheck`)<br>
**Depot Location**: `/home/gregor/phone-second-life-data/mb010/apk-depot/aarch64/` (279 APKs, 286 files in `SHA256SUMS`)<br>
**Target Hardware**: Google Tensor GS101 (Pixel 6 Pro / Raven, Mali-G78 MP14)<br>
**Status**: PASS (0 missing dependencies across entire GL userland transitive closure)<br>
**Related Issue**: [Issue #11 (Panfrost Hardware GPU Acceleration)](https://github.com/omnipha/linux-google-gs101/issues/11)

---

## 1. Overview & Objectives

In preparation for post-flash Panfrost hardware acceleration validation on Google Tensor GS101, this audit evaluates the offline availability and dependent-completeness of the Mesa/Wayland GL userspace stack in the offline package depot.

Prior to hardware flashing, host-side tools must ensure that:
1. `usr/lib/dri/panfrost_dri.so` is present in the local depot payload.
2. All shared object dependencies (`so:*`) across the Mesa Gallium driver and diagnostic utilities are fully resolvable offline without network access.
3. [verify-gpu.sh](file:///home/gregor/github_repos/linux-google-gs101/Documentation/gs101/tests/verify-gpu.sh) includes an automated host-side precheck guarding against deployment when userspace driver components are incomplete or corrupt.

---

## 2. Systematic GL/Render Chain Audit Results

The direct dependencies and full transitive closure of the GL/Render package stack were parsed and cross-checked against `APKINDEX.classic.tar.gz` and package `.PKGINFO` records:

### 2.1 Primary Evaluated Stack (23 Core Packages)
| Package | Version | Primary Provided Symbols & Binary Nodes | Depot Status |
| :--- | :--- | :--- | :--- |
| `mesa-dri-gallium` | `26.3.1-r0` | `usr/lib/dri/panfrost_dri.so` (Gallium pipe-loader) | **VERIFIED PRESENT** |
| `mesa` | `26.3.1-r0` | Core Mesa library infrastructure | **VERIFIED PRESENT** |
| `mesa-egl` | `26.3.1-r0` | `so:libEGL.so.1` (EGL Wayland display binding) | **VERIFIED PRESENT** |
| `mesa-gbm` | `26.3.1-r0` | `so:libgbm.so.1` (Generic Buffer Management) | **VERIFIED PRESENT** |
| `mesa-gl` | `26.3.1-r0` | `so:libGL.so.1` (Desktop OpenGL runtime) | **VERIFIED PRESENT** |
| `mesa-gles` | `26.3.1-r0` | `so:libGLESv1_CM.so.1`, `so:libGLESv2.so.2` | **VERIFIED PRESENT** |
| `mesa-utils` | `9.0.0-r6` | `cmd:eglinfo`, `cmd:es2_info` | **VERIFIED PRESENT** |
| `mesa-demos` | `9.0.0-r6` | `cmd:es2gears_wayland`, `cmd:eglgears_wayland` | **VERIFIED PRESENT** |
| `libdrm` | `2.4.134-r0` | `so:libdrm.so.2` (Direct Rendering Manager userspace) | **VERIFIED PRESENT** |
| `vulkan-loader` | `1.4.360-r0` | `so:libvulkan.so.1` | **VERIFIED PRESENT** |
| `llvm23-libs` | `23.1.6-r0` | LLVM compiler backend runtime | **VERIFIED PRESENT** |
| `libgcc` | `15.2.0-r9` | `so:libgcc_s.so.1` | **VERIFIED PRESENT** |
| `wayland-libs-client` | `1.26.0-r0` | `so:libwayland-client.so.0` | **VERIFIED PRESENT** |
| `wayland-libs-cursor` | `1.26.0-r0` | `so:libwayland-cursor.so.0` | **VERIFIED PRESENT** |
| `wayland-libs-egl` | `1.26.0-r0` | `so:libwayland-egl.so.1` | **VERIFIED PRESENT** |
| `libglycin` | `2.2.6-r0` | Sandboxed image loader library | **VERIFIED PRESENT** |
| `glycin-image-rs` | `2.2.6-r0` | Rust image loader helper | **VERIFIED PRESENT** |
| `glycin-svg` | `2.2.6-r0` | SVG rendering helper | **VERIFIED PRESENT** |
| `foot` | `1.28.0-r0` | Accelerated Wayland terminal | **VERIFIED PRESENT** |
| `lxterminal` | `0.4.0-r2` | GTK+3 terminal emulator | **VERIFIED PRESENT** |
| `glu` | `9.0.3-r4` | `so:libGLU.so.1` | **VERIFIED PRESENT** |
| `freeglut` | `3.8.0-r0` | `so:libglut.so.3` | **VERIFIED PRESENT** |
| `libdecor` | `0.2.5-r0` | `so:libdecor-0.so.0` | **VERIFIED PRESENT** |

### 2.2 Transitive Dependency Closure
- **Closure Size**: 115 unique packages traversed from the 23 GL root packages.
- **Unresolved Dependencies (`so:*` or package)**: **0 missing**.
- **Result**: Complete offline closure; no external network lookups or additional package downloads required.

---

## 3. Host-Side Precheck Tooling (`verify-gpu.sh --precheck`)

The test script [Documentation/gs101/tests/verify-gpu.sh](file:///home/gregor/github_repos/linux-google-gs101/Documentation/gs101/tests/verify-gpu.sh) was updated with the function `check_gl_depot()`:

```bash
./Documentation/gs101/tests/verify-gpu.sh --precheck
```

### Verified Execution Output:
```text
=== Google Tensor GS101 (raven) Panfrost GPU Verification ===
Target: user@172.16.42.1
Kernel: 7.3.0-rc6-gs101
Module Source: /home/gregor/phone-second-life-data/mb010/deploy-harden/gpu-modules
Depot Source:  /home/gregor/phone-second-life-data/mb010/apk-depot/aarch64
Running host-side offline precheck only (--precheck) ...
--- Host Precheck: Auditing GL/Render Userland Depot Chain ---
  [OK] panfrost_dri.so verified in mesa-dri-gallium-26.3.1-r0.apk
  [OK] Full GL/render userland dependency closure verified in depot
Precheck PASSED: All GL userland components and dependencies consistent.
```

### Safety & Guard Architecture:
1. **Rollback Watcher Guard (Exit 3)**: Unconditionally blocks execution if `cand14-rollback.service` is active.
2. **Host Depot Precheck (Exit 1)**: Confirms `panfrost_dri.so` APK presence and dependency closure before any target hardware interaction.
3. **Target Reachability Guard (Exit 10)**: Aborts if device is offline (ping or SSH handshake failure).
4. **Target Execution (Steps 1–5)**: Loads `gpu-sched.ko`, loads `panfrost.ko`, audits `/dev/dri/renderD128`, evaluates `eglinfo -B`, and captures visual screenshot via `grim`.
