# BCM4389 Boot Probe Race Condition Fix: Late PCIe Endpoint Tolerance (Issue #8)

**Date**: 2026-11-29  
**Status**: Completed, Built & Verified Offline  
**Component**: Broadcom BCM4389 FullMAC Wi-Fi Driver (`bcmdhd.ko`)  
**Target Architecture**: Linux 7.3 (`7.3.0-rc6-gs101`, ARM64, LLVM=1)

---

## 1. Problem Statement & Kernel Boot Forensics

During automated boot testing (kernel #17 at 13:36), `bcmdhd` failed to create `wlan0` at boot despite working cleanly under manual `insmod`.

Kernel log timestamps revealed a ~7.5 ms race condition between parallel module loading and PCIe Root Complex link training:
```text
[4.123057] dhd_wifi_platform_load_pcie: dhd_bus_register failed err=-1 (try cnt 1/0, max retry reached)
[4.130554] exynos-pcie 14520000.pcie: Link UP: LTSSM state L0 in 9 loops
```

### Analysis:
1. `bcmdhd`'s `init_module()` was invoked at `4.123057 s`.
2. In `dhd_pcie_linux.c:1568` (`dhdpcie_bus_register()`), the driver registered with the PCI subsystem via `pci_register_driver(&dhdpcie_driver)`.
3. Immediately following registration, `dhdpcie_bus_register()` traversed the PCI device tree using `bus_for_each_dev(..., dhdpcie_device_scan)`.
4. Because `pci-exynos` had not yet established the physical link (LTSSM L0 training completed at `4.130554 s`, ~7.5 ms later), no `0x14e4` endpoint was present on the bus.
5. `dhdpcie_bus_register()` interpreted the lack of an immediate device as a fatal error:
   ```c
   if (!error) {
       DHD_ERROR(("No Broadcom PCI device enumerated!\n"));
   }
   pci_unregister_driver(&dhdpcie_driver);
   error = BCME_ERROR;
   ```
6. The module unregistered its driver and returned `-1` from `init_module()`.
7. When `pci-exynos` finished link training and added the BCM4389 device to the PCI bus 7.5 ms later, `bcmdhd` was already unloaded, leaving the device unbound and `wlan0` missing.

---

## 2. Solution Implementation: Option (b) Late Endpoint Tolerance

In accordance with standard Linux device driver principles, registering a bus driver (`pci_register_driver()`) must be asynchronous with respect to device presence and hotplug. A driver should not fail module loading simply because an endpoint has not finished powering up or enumerating.

### 2.1 Driver Code Modifications (`dhd_pcie_linux.c`)

1. **Tolerate Asynchronous Endpoint Enumeration**:
   When `bus_for_each_dev` detects zero matching Broadcom devices (`!dev_count`), `dhdpcie_bus_register()` logs an informational message and returns `0` instead of calling `pci_unregister_driver()`:
   ```c
   int
   dhdpcie_bus_register(void)
   {
       int error = 0;
       int dev_count = 0;

       if (!(error = pci_register_driver(&dhdpcie_driver))) {
           bus_for_each_dev(dhdpcie_driver.driver.bus, NULL, &dev_count, dhdpcie_device_scan);
           if (!dev_count) {
               DHD_ERROR(("No Broadcom PCI device enumerated yet (tolerating late PCIe link-up)\n"));
               return 0;
           } else if (!dhdpcie_init_succeeded) {
               DHD_ERROR(("%s: dhdpcie initialize failed.\n", __FUNCTION__));
               pci_unregister_driver(&dhdpcie_driver);
               error = BCME_ERROR;
           } else {
               return 0;
           }
       }

       return error;
   }
   ```

2. **Safe Driver Unregistration on Early Unload**:
   If `bcmdhd` is unloaded before the endpoint probes (i.e. `g_dhd_bus == NULL`), `dhdpcie_bus_unregister()` now explicitly calls `pci_unregister_driver(&dhdpcie_driver)` rather than returning early without unregistering:
   ```c
   void
   dhdpcie_bus_unregister(void)
   {
       unsigned long flags;
       dhd_pub_t *dhdp = NULL;
       if (!g_dhd_bus) {
           DHD_ERROR(("%s: Bus is NULL (unregistering driver)\n", __FUNCTION__));
           pci_unregister_driver(&dhdpcie_driver);
           return;
       }
       ...
       pci_unregister_driver(&dhdpcie_driver);
   }
   ```

### 2.2 Autoload Ordering Reinforcement (Option a)

As an additional defense-in-depth measure, [Documentation/gs101/tests/install-wlan.sh](file:///home/gregor/github_repos/linux-google-gs101/Documentation/gs101/tests/install-wlan.sh) and [Documentation/gs101/image-build-manifest.md](file:///home/gregor/github_repos/linux-google-gs101/Documentation/gs101/image-build-manifest.md) enforce sequential autoloading via `/etc/modules-load.d/gs101-wireless.conf`:
```text
pci-exynos
rfkill
cfg80211
bcmdhd
bluetooth
hci_uart
```

---

## 3. Verification & Artifact Provenance

### 3.1 Kernel Module Build
Built using the GS101 Linux 7.3 toolchain:
```bash
LOCALVERSION="" make -j$(nproc) ARCH=arm64 LLVM=1 -C /home/gregor/github_repos/linux-google-gs101 M=/tmp/opencode/gs101/bcmdhd73 modules
```

- **Vermagic Verification**:
  ```text
  /usr/sbin/modinfo -F vermagic /tmp/opencode/gs101/bcmdhd73/bcmdhd.ko
  7.3.0-rc6-gs101 SMP preempt mod_unload aarch64
  ```
  *(Verified exact match without `+` suffix)*.

- **SHA-256 Checksum**:
  ```text
  4f4917381a8b1758cc3ea3d5a53c215529ac35b138c3c4b7bbeaf27170a4b247  /tmp/opencode/gs101/bcmdhd73/bcmdhd.ko
  ```

### 3.2 Depot & Bundle Synchronization
- Copied updated binary to:
  `/home/gregor/phone-second-life-data/mb010/deploy-harden/modules/bcmdhd.ko` (mode 0644).
- Executed [Documentation/gs101/tests/build-deploy-bundle.sh](file:///home/gregor/github_repos/linux-google-gs101/Documentation/gs101/tests/build-deploy-bundle.sh):
  - Archive: `/home/gregor/phone-second-life-data/mb010/bundles/gs101-prep-bundle-20261128.tar.gz`
  - SHA-256: `71358b7d9882a0d0a3401df3061f7a376cfa45a22e3045803a4f13dea6ccbccb`
  - 52 files verified with internal `sha256sum -c SHA256SUMS`.

### 3.3 Dry-Run Test Harness Safety
Executed [Documentation/gs101/tests/flash-dryrun-harness.sh](file:///home/gregor/github_repos/linux-google-gs101/Documentation/gs101/tests/flash-dryrun-harness.sh):
```text
=== Dry-Run Harness Execution Summary ===
Total Passed: 33 / 33
Total Failed: 0
STATUS: ALL DRY-RUN TESTS PASSED SUCCESSFULLY.
```
