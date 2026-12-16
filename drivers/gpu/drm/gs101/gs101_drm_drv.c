// SPDX-License-Identifier: GPL-2.0-only
/*
 * Google GS101 DPU9840 DRM KMS Master Driver
 */

#include <linux/aperture.h>
#include <linux/component.h>
#include <linux/dma-mapping.h>
#include <linux/module.h>
#include <linux/of.h>
#include <linux/platform_device.h>

#include <drm/drm_atomic_helper.h>
#include <drm/clients/drm_client_setup.h>
#include <drm/drm_drv.h>
#include <drm/drm_fbdev_dma.h>
#include <drm/drm_gem_dma_helper.h>
#include <drm/drm_gem_framebuffer_helper.h>
#include <drm/drm_modeset_helper_vtables.h>
#include <drm/drm_probe_helper.h>
#include <drm/drm_vblank.h>

#include "gs101_drm_drv.h"

static struct platform_device *gs101_drm_pdev;

static const struct drm_mode_config_funcs gs101_mode_config_funcs = {
	.fb_create = drm_gem_fb_create,
	.atomic_check = drm_atomic_helper_check,
	.atomic_commit = drm_atomic_helper_commit,
};

static const struct drm_mode_config_helper_funcs gs101_mode_config_helpers = {
	.atomic_commit_tail = drm_atomic_helper_commit_tail_rpm,
};

DEFINE_DRM_GEM_DMA_FOPS(gs101_drm_fops);

static const struct drm_driver gs101_drm_driver = {
	.driver_features = DRIVER_MODESET | DRIVER_GEM | DRIVER_ATOMIC,
	.fops = &gs101_drm_fops,
	.name = "gs101-drm",
	.desc = "Google GS101 DPU9840 DRM KMS",
	.major = 1,
	.minor = 0,
	DRM_GEM_DMA_DRIVER_OPS,
	DRM_FBDEV_DMA_DRIVER_OPS,
};

static int gs101_drm_bind(struct device *dev)
{
	struct gs101_drm_priv *priv;
	struct drm_device *drm;
	int ret;

	/* DPU RDMA/WDMA registers take 32-bit addresses without SysMMU translation */
	ret = dma_coerce_mask_and_coherent(dev, DMA_BIT_MASK(32));
	if (ret)
		return ret;

	priv = devm_drm_dev_alloc(dev, &gs101_drm_driver,
				  struct gs101_drm_priv, drm);
	if (IS_ERR(priv))
		return PTR_ERR(priv);

	drm = &priv->drm;
	dev_set_drvdata(dev, priv);

	drm_mode_config_init(drm);
	drm->mode_config.min_width = 64;
	drm->mode_config.min_height = 64;
	drm->mode_config.max_width = 4096;
	drm->mode_config.max_height = 4096;
	drm->mode_config.preferred_depth = 16;
	drm->mode_config.funcs = &gs101_mode_config_funcs;
	drm->mode_config.helper_private = &gs101_mode_config_helpers;

	/* Bind DPPs first, then DSIM, then DECON CRTC cleanly */
	ret = component_bind_all(dev, drm);
	if (ret)
		goto err_mode_cleanup;
	dev_info(dev, "components bound (dpps=%u)\n", priv->num_dpps);

	ret = drm_vblank_init(drm, drm->mode_config.num_crtc);
	if (ret)
		goto err_unbind;

	drm_mode_config_reset(drm);
	drm_kms_helper_poll_init(drm);

	ret = aperture_remove_all_conflicting_devices(gs101_drm_driver.name);
	if (ret)
		dev_warn(dev, "Failed to remove simpledrm aperture: %d\n", ret);
	dev_info(dev, "conflicting aperture cleared\n");

	if (priv->decon)
		gs101_decon_quiesce_bootloader(priv->decon);

	ret = drm_dev_register(drm, 0);
	if (ret)
		goto err_poll_fini;
	dev_info(dev, "drm device registered, setting up fbdev client\n");

	drm_client_setup(drm, NULL);
	dev_info(dev, "drm client setup complete\n");
	return 0;

err_poll_fini:
	drm_kms_helper_poll_fini(drm);
err_unbind:
	component_unbind_all(dev, drm);
err_mode_cleanup:
	drm_mode_config_cleanup(drm);
	return ret;
}

static void gs101_drm_unbind(struct device *dev)
{
	struct gs101_drm_priv *priv = dev_get_drvdata(dev);
	struct drm_device *drm = &priv->drm;

	drm_dev_unregister(drm);
	drm_kms_helper_poll_fini(drm);
	drm_atomic_helper_shutdown(drm);
	component_unbind_all(dev, drm);
	drm_mode_config_cleanup(drm);
	dev_set_drvdata(dev, NULL);
}

static const struct component_master_ops gs101_drm_master_ops = {
	.bind = gs101_drm_bind,
	.unbind = gs101_drm_unbind,
};

static int gs101_drm_platform_probe(struct platform_device *pdev)
{
	struct device *dev = &pdev->dev;
	struct component_match *match = NULL;
	struct device_node *np;

	for_each_compatible_node(np, NULL, "samsung,exynos-dpp") {
		if (of_device_is_available(np))
			component_match_add_release(dev, &match,
						    component_release_of,
						    component_compare_of, np);
	}
	for_each_compatible_node(np, NULL, "samsung,exynos-dsim") {
		if (of_device_is_available(np))
			component_match_add_release(dev, &match,
						    component_release_of,
						    component_compare_of, np);
	}
	for_each_compatible_node(np, NULL, "samsung,exynos-decon") {
		if (of_device_is_available(np)) {
			u32 id = 0;

			of_property_read_u32(np, "decon,id", &id);
			if (id == 0)
				component_match_add_release(dev, &match,
							    component_release_of,
							    component_compare_of, np);
		}
	}

	if (!match)
		return -ENODEV;

	return component_master_add_with_match(dev, &gs101_drm_master_ops, match);
}

static void gs101_drm_platform_remove(struct platform_device *pdev)
{
	component_master_del(&pdev->dev, &gs101_drm_master_ops);
}

static void gs101_drm_platform_shutdown(struct platform_device *pdev)
{
	struct gs101_drm_priv *priv = dev_get_drvdata(&pdev->dev);

	if (priv)
		drm_atomic_helper_shutdown(&priv->drm);
}

static struct platform_driver gs101_drm_platform_driver = {
	.probe = gs101_drm_platform_probe,
	.remove = gs101_drm_platform_remove,
	.shutdown = gs101_drm_platform_shutdown,
	.driver = {
		.name = "gs101-drm",
	},
};

static int __init gs101_drm_init(void)
{
	int ret;

	ret = platform_driver_register(&gs101_dpp_driver);
	if (ret)
		return ret;

	ret = platform_driver_register(&gs101_dsim_driver);
	if (ret)
		goto err_dpp;

	ret = platform_driver_register(&gs101_decon_driver);
	if (ret)
		goto err_dsim;

	ret = platform_driver_register(&gs101_drm_platform_driver);
	if (ret)
		goto err_decon;

	gs101_drm_pdev = platform_device_register_simple("gs101-drm", -1, NULL, 0);
	if (IS_ERR(gs101_drm_pdev)) {
		ret = PTR_ERR(gs101_drm_pdev);
		gs101_drm_pdev = NULL;
		goto err_master;
	}

	return 0;

err_master:
	platform_driver_unregister(&gs101_drm_platform_driver);
err_decon:
	platform_driver_unregister(&gs101_decon_driver);
err_dsim:
	platform_driver_unregister(&gs101_dsim_driver);
err_dpp:
	platform_driver_unregister(&gs101_dpp_driver);
	return ret;
}

static void __exit gs101_drm_exit(void)
{
	if (gs101_drm_pdev)
		platform_device_unregister(gs101_drm_pdev);
	platform_driver_unregister(&gs101_drm_platform_driver);
	platform_driver_unregister(&gs101_decon_driver);
	platform_driver_unregister(&gs101_dsim_driver);
	platform_driver_unregister(&gs101_dpp_driver);
}

module_init(gs101_drm_init);
module_exit(gs101_drm_exit);

MODULE_DESCRIPTION("Google GS101 DPU9840 / MIPI-DSIM DRM KMS driver");
MODULE_SOFTDEP("pre: phy_gs101_mipi_dsim panel_samsung_s6e3hc3");
MODULE_LICENSE("GPL");
