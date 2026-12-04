// SPDX-License-Identifier: GPL-2.0-only
/*
 * gs101_acpm_tmu.c - Google GS101 ACPM TMU thermal sensor driver.
 *
 * Exposes SoC die thermal zones (BIG, MID, LITTLE, G3D, ISP, TPU) via the
 * mainline Exynos ACPM TMU protocol interface.
 */

#include <linux/err.h>
#include <linux/firmware/samsung/exynos-acpm-protocol.h>
#include <linux/module.h>
#include <linux/of.h>
#include <linux/platform_device.h>
#include <linux/pm.h>
#include <linux/slab.h>
#include <linux/thermal.h>
#include <linux/units.h>

#include "../thermal_hwmon.h"

#define GS101_ACPM_TMU_DEFAULT_CHAN	9
#define GS101_ACPM_TMU_MAX_ZONES	6

struct gs101_acpm_tmu_priv {
	struct acpm_handle *acpm;
	u32 chan_id;
};

struct gs101_acpm_tmu_sensor {
	struct acpm_handle *acpm;
	struct thermal_zone_device *tzd;
	u32 chan_id;
	u8 id;
};

static int gs101_acpm_tmu_get_temp(struct thermal_zone_device *tz, int *temp)
{
	struct gs101_acpm_tmu_sensor *sensor = thermal_zone_device_priv(tz);
	int temp_c = 0;
	int ret;

	ret = sensor->acpm->ops->tmu.read_temp(sensor->acpm, sensor->chan_id,
					       sensor->id, &temp_c);
	if (ret)
		return ret;

	*temp = temp_c * MILLIDEGREE_PER_DEGREE;
	return 0;
}

static const struct thermal_zone_device_ops gs101_acpm_tmu_ops = {
	.get_temp = gs101_acpm_tmu_get_temp,
};

static int gs101_acpm_tmu_probe(struct platform_device *pdev)
{
	struct device *dev = &pdev->dev;
	struct gs101_acpm_tmu_priv *priv;
	struct acpm_handle *acpm;
	u32 chan_id = GS101_ACPM_TMU_DEFAULT_CHAN;
	int registered = 0;
	int i, ret;

	acpm = devm_acpm_get_by_phandle(dev);
	if (IS_ERR(acpm))
		return dev_err_probe(dev, PTR_ERR(acpm),
				     "Failed to get ACPM IPC handle\n");

	of_property_read_u32(dev->of_node, "acpm-ipc-channel", &chan_id);

	priv = devm_kzalloc(dev, sizeof(*priv), GFP_KERNEL);
	if (!priv)
		return -ENOMEM;

	priv->acpm = acpm;
	priv->chan_id = chan_id;
	platform_set_drvdata(pdev, priv);

	ret = acpm->ops->tmu.init(acpm, chan_id);
	if (ret)
		return dev_err_probe(dev, ret,
				     "Failed to initialize ACPM TMU on ch %u\n",
				     chan_id);

	for (i = 0; i < GS101_ACPM_TMU_MAX_ZONES; i++) {
		struct gs101_acpm_tmu_sensor *sensor;
		struct thermal_zone_device *tzd;

		sensor = devm_kzalloc(dev, sizeof(*sensor), GFP_KERNEL);
		if (!sensor)
			return -ENOMEM;

		sensor->acpm = acpm;
		sensor->chan_id = chan_id;
		sensor->id = i;

		tzd = devm_thermal_of_zone_register(dev, i, sensor,
						    &gs101_acpm_tmu_ops);
		if (IS_ERR(tzd)) {
			ret = PTR_ERR(tzd);
			devm_kfree(dev, sensor);
			if (ret == -ENODEV)
				continue;
			return dev_err_probe(dev, ret,
					     "Failed to register TMU zone %d\n", i);
		}

		sensor->tzd = tzd;
		devm_thermal_add_hwmon_sysfs(dev, tzd);
		registered++;
	}

	dev_info(dev, "Registered %d GS101 ACPM TMU thermal zones (ch %u)\n",
		 registered, chan_id);
	return 0;
}

static int gs101_acpm_tmu_suspend(struct device *dev)
{
	struct gs101_acpm_tmu_priv *priv = dev_get_drvdata(dev);
	int ret;

	if (!priv->acpm->ops->tmu.suspend)
		return 0;

	ret = priv->acpm->ops->tmu.suspend(priv->acpm, priv->chan_id);
	if (ret)
		dev_warn(dev, "ACPM TMU suspend failed: %d\n", ret);

	return 0;
}

static int gs101_acpm_tmu_resume(struct device *dev)
{
	struct gs101_acpm_tmu_priv *priv = dev_get_drvdata(dev);
	int ret;

	if (!priv->acpm->ops->tmu.resume)
		return 0;

	ret = priv->acpm->ops->tmu.resume(priv->acpm, priv->chan_id);
	if (ret)
		dev_warn(dev, "ACPM TMU resume failed: %d\n", ret);

	return 0;
}

static DEFINE_SIMPLE_DEV_PM_OPS(gs101_acpm_tmu_pm_ops,
				gs101_acpm_tmu_suspend,
				gs101_acpm_tmu_resume);

static const struct of_device_id gs101_acpm_tmu_match[] = {
	{ .compatible = "google,gs101-acpm-tmu" },
	{ }
};
MODULE_DEVICE_TABLE(of, gs101_acpm_tmu_match);

static struct platform_driver gs101_acpm_tmu_driver = {
	.probe = gs101_acpm_tmu_probe,
	.driver = {
		.name = "gs101-acpm-tmu",
		.of_match_table = gs101_acpm_tmu_match,
		.pm = pm_sleep_ptr(&gs101_acpm_tmu_pm_ops),
	},
};
module_platform_driver(gs101_acpm_tmu_driver);

MODULE_DESCRIPTION("Google GS101 ACPM TMU Thermal Driver");
MODULE_LICENSE("GPL");
