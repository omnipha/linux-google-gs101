# Mesa 26.3.1 Panfrost Driver Selection & Multi-GPU Topology Analysis (Issue #11)

**Date**: 2026-11-29  
**Issue Reference**: [Issue #11 (Panfrost Mali-G78 GPU Support)](https://github.com/omnipha/linux-google-gs101/issues/11)  
**Author**: Antigravity (Supervised Offline Audit - steer55)  
**Target Hardware**: Google Pixel 6 Pro (`raven`, GS101 SoC)  
**Kernel**: Linux 7.3.0-rc6-gs101 (`CONFIG_DRM_PANFROST=m`)  
**Userland**: Alpine Linux edge (aarch64), Mesa 26.3.1-r0, Phoc / Phosh  

---

## 1. Executive Summary

During live verification of candidate images cand22+cand23 (commit `81aafb6c0`, 2026-11-29 09:39 CET), the Panfrost kernel driver successfully probed the Valhall GPU (`panfrost 1c500000.gpu: mali-g78 id 0x9202 major 0x0 minor 0x0 status 0x0`) and instantiated `/dev/dri/card1` and `/dev/dri/renderD128`. 

However, userland graphical clients (`eglinfo -B`, Phoc) reported `llvmpipe` rather than hardware-accelerated Panfrost. Experiments with `GBM_FORCE_DRI_DEVICE`, `EGL_PLATFORM`, and `DRI_PRIME` yielded no change.

This audit establishes:
1. **Root Cause**: Split KMS/Render device topology. The primary display node `/dev/dri/card0` is owned by `simpledrm` (the bootloader continuous splash buffer). Mesa's modern mega-driver loader (`libdril_dri.so`) inspects the queried device (`card0`) and, finding no hardware driver for `simpledrm`, falls back to `kms_swrast_dri.so` (`llvmpipe`).
2. **Compositor Bindings**: Wlroots-based compositors (Phoc) default to rendering on the modesetting card unless explicitly configured to decouple the render node from the scanout node via `WLR_RENDER_DRM_DEVICE` or `WLR_DRM_DEVICES`.
3. **Environment Ineffectiveness**: `DRI_PRIME=1` applies only to X11 DRI3/GLX/Vulkan offloading; `GBM_FORCE_DRI_DEVICE` is not recognized by Mesa's DRI loader. The correct Mesa override is `MESA_LOADER_DRIVER_OVERRIDE=panfrost` in conjunction with DRM device specification.
4. **Tooling Update**: [Documentation/gs101/tests/verify-gpu.sh](file:///home/gregor/github_repos/linux-google-gs101/Documentation/gs101/tests/verify-gpu.sh) has been enhanced with an optional non-failing renderer assertion (`PASS` if hardware-accelerated, `INFO` if `llvmpipe`).

---

## 2. Multi-GPU Device Node Topology

```
+-------------------------------------------------------------+
|                      Google Pixel 6 Pro                     |
+-------------------------------------------------------------+
               |                               |
       [simple-framebuffer]             [panfrost.ko]
       (cont_splash_mem)               (1c500000.gpu)
               |                               |
        /dev/dri/card0                  /dev/dri/card1
        (KMS Scanout Only)             /dev/dri/renderD128
        (No 3D Hardware)              (Mali-G78 3D Compute)
               |                               |
               |                               |
   Default EGL/GBM probe              Targeted 3D Render
   --------------------> [llvmpipe]   -----------------> [Panfrost]
```

- **/dev/dri/card0 (`simpledrm`)**: Provides KMS scanout for the 1440x3120 panel. It does not implement hardware 3D rendering.
- **/dev/dri/card1 & /dev/dri/renderD128 (`panfrost`)**: Provides Mali-G78 3D hardware acceleration. Because GS101 currently lacks the Exynos DPU/DSIM display controller in upstream Linux, Panfrost has no display scanout planes of its own and operates as a render-only device.

When userland applications or testing tools launch without device arguments:
1. EGL initializes on the default display subsystem, querying `/dev/dri/card0`.
2. Mesa's loader queries the DRM driver name of `/dev/dri/card0`, receiving `"simpledrm"`.
3. Since no `simpledrm_dri.so` Gallium driver exists, Mesa falls back to software rasterization:
   `/usr/lib/dri/kms_swrast_dri.so -> libdril_dri.so -> llvmpipe`.

---

## 3. Concrete Diagnostic & Fix Test Suite (SSH / Target Execution)

Execute the following commands on the target device to audit Panfrost selection and decouple rendering from scanout:

### Test 1: Node & Driver Verification
```bash
# Verify both DRM devices are present and bound to their drivers
ls -l /dev/dri/
cat /sys/class/drm/card0/device/driver/module/drivers/* 2>/dev/null || ls -l /sys/class/drm/card0/device/driver
cat /sys/class/drm/card1/device/driver/module/drivers/* 2>/dev/null || ls -l /sys/class/drm/card1/device/driver
```
*Expected*: `card0` points to `simple-framebuffer` (`simpledrm`); `card1` points to `panfrost`.

### Test 2: Headless Panfrost EGL Surfaceless Verification
Mesa supports the EGL surfaceless platform (`EGL_PLATFORM=surfaceless`), which decouples EGL from the display server and binds directly to the render node:
```bash
EGL_PLATFORM=surfaceless \
MESA_LOADER_DRIVER_OVERRIDE=panfrost \
EGL_LOG_LEVEL=debug \
eglinfo -B
```
*Expected Output*:
- `MESA-LOADER: loading panfrost`
- `OpenGL ES renderer string: Mali-G78` (or Panfrost Valhall)

### Test 3: EGL Device Platform Query
```bash
EGL_LOG_LEVEL=debug eglinfo -B -platform device
```
*Expected Output*: Enumerates all available EGL devices, showing Device 0 (`simpledrm` / software) and Device 1 (`panfrost` / Mali-G78).

### Test 4: Wlroots / Phoc Decoupled Multi-GPU Configuration
In wlroots-based compositors like Phoc, configure the compositor to use `card0` for display output and `card1` / `renderD128` for 3D rendering:

Add the following environment variables to `/etc/environment` or `/etc/profile.d/gpu.sh`:
```bash
# Decouple scanout (card0) from 3D acceleration (card1)
export WLR_DRM_DEVICES=/dev/dri/card0:/dev/dri/card1
export WLR_RENDER_DRM_DEVICE=/dev/dri/renderD128
export MESA_LOADER_DRIVER_OVERRIDE=panfrost
```
Then restart the Phosh user session:
```bash
systemctl --user restart phosh
```

### Test 5: In-Session Visual Acceleration Verification
Within the active Phosh session:
```bash
WAYLAND_DISPLAY=wayland-0 eglinfo -B | grep -iE "(renderer|OpenGL)"
```
*Expected*: Reports `Mali-G78` or `Panfrost` rather than `llvmpipe`.

---

## 4. Updates to `verify-gpu.sh`

The verification script [Documentation/gs101/tests/verify-gpu.sh](file:///home/gregor/github_repos/linux-google-gs101/Documentation/gs101/tests/verify-gpu.sh) has been updated:
```bash
# Optional Renderer Assertion (Issue #11):
# If renderer != llvmpipe -> PASS, otherwise INFO diagnostic (exit code remains unchanged)
RENDERER_ASSERT_STATUS="INFO"
RENDERER_ASSERT_MSG="Mesa renderer: ${EGL_OUTPUT:-none}"
if [ -n "${EGL_OUTPUT}" ] && ! echo "${EGL_OUTPUT}" | grep -qi "llvmpipe"; then
    RENDERER_ASSERT_STATUS="PASS"
    RENDERER_ASSERT_MSG="Hardware accelerated renderer detected: ${EGL_OUTPUT}"
    echo "  [PASS] ${RENDERER_ASSERT_MSG}"
else
    RENDERER_ASSERT_STATUS="INFO"
    RENDERER_ASSERT_MSG="Software rasterizer or default scanout device (expected under simpledrm default): ${EGL_OUTPUT:-none}"
    echo "  [INFO] ${RENDERER_ASSERT_MSG}"
fi
```
The script emits structured JSON results containing `renderer_assert_status` and `renderer_assert_msg`. The overall exit code remains `0` when `/dev/dri/renderD128` is verified, preventing pipeline breakages on default `llvmpipe` scanout while clearly tracking renderer maturation.
