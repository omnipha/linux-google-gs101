# Mesa G78 product-id fix and phoc on Panfrost (issue #11)

Date: 2026-11-29. Device mb010, kernel 7.3.0-rc6-gs101 #17, Mesa 26.3.1-r0 (Alpine edge).

## Root cause (measured)
- Kernel side was fine: `panfrost: mali-g78 id 0x9202 ... status 0x0`, renderD128 present, all DRM ioctls return 0 (strace).
- Mesa `pan_get_model()` matches `PAN_PROD_ID(arch_major, arch_minor, prod_major)`. For gpu_id `0x92020010` this is `PAN_PROD_ID(9,2,2) = 0x90202`.
- Mesa's table only has the G78 entry `PAN_PROD_ID(9,2,4) = 0x90204`. No match -> `dev->model == NULL` -> "Unsupported model" -> `failed to create dri2 screen` -> llvmpipe.
- Earlier repo analysis (`mesa-panfrost-g78-screen-root-cause.md`) found 0x9202 in the table via a byte search. That was the wrong value: the table stores 0x90204, not 0x9202.

## Fix
Add one table entry in `src/panfrost/model/pan_model.c`:
`VALHALL_MODEL(PAN_PROD_ID(9, 2, 2), 0, "G78", "G78", MODEL_ANISO(ALL), MODEL_TB_SIZES(16384, 8192), MODEL_RATES_X(2, 4, 8, 32, 32, 8))`
Quick path used now: the existing table entry bytes in `libgallium-26.3.1.so` (unique match at file offset 0x2428ab8, min_core=0, required_features=0) were patched from 0x90204 to 0x90202. Installed at `/usr/local/lib/mesa-gs101/libgallium-26.3.1.so` (sha256 prefix 4154939fbc67978e), used only through `LD_LIBRARY_PATH` by phosh-session. System package untouched.
Proper fix = upstream Mesa patch / Alpine package patch (open item).

## Measurements
- `eglinfo`/EGL GBM on renderD128: `Mali-G68 MC20 (Panfrost)` (Mesa name for this G78 entry).
- GLES2 clear to FBO: pixel 255,128,64,255 correct, glGetError 0.
- glmark2-es2-drm offscreen 720x1560: llvmpipe 72 points (build 86 FPS, shading 61 FPS); Panfrost 468 points (build 549 FPS, shading 415 FPS, texture 445 FPS).
- phoc log: `Creating GLES2 renderer`, `GL renderer: Mali-G68 MC20 (Panfrost)`; grim screenshot shows normal lockscreen.

## Persistence
`/home/user/.config/systemd/user/phosh-session.service`: `WLR_RENDERER=gles2`, `WLR_RENDER_DRM_DEVICE=/dev/dri/renderD128`, `MESA_LOADER_DRIVER_OVERRIDE=panfrost`, `LD_LIBRARY_PATH=/usr/local/lib/mesa-gs101`. Backup of the old unit (pixman): `/home/user/phosh-session.service.pixman-backup`.
Reboot test: pending.
