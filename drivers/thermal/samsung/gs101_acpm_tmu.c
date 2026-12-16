// SPDX-License-Identifier: GPL-2.0-only
/*
 * gs101_acpm_tmu.c - Google GS101 ACPM TMU thermal sensor driver.
 *
 * Exposes SoC die thermal zones (BIG, MID, LITTLE, G3D, ISP, TPU) via the
 * mainline Exynos ACPM TMU protocol interface.
 *
 * Note on Linux thermal_zoneN sysfs numbering: sensor 0 is always big-thermal,
 * but thermal_zone0 vs thermal_zone1 can shift across boots depending on async
 * probe order between gs101-acpm-tmu and max170xx_battery.
 */

#include <linux/cleanup.h>
#include <linux/delay.h>
#include <linux/err.h>
#include <linux/firmware/samsung/exynos-acpm-protocol.h>
#include <linux/ktime.h>
#include <linux/math.h>
#include <linux/minmax.h>
#include <linux/module.h>
#include <linux/mutex.h>
#include <linux/of.h>
#include <linux/platform_device.h>
#include <linux/pm.h>
#include <linux/slab.h>
#include <linux/thermal.h>
#include <linux/units.h>

#include "../thermal_hwmon.h"

#define GS101_ACPM_TMU_DEFAULT_CHAN		9
#define GS101_ACPM_TMU_MAX_ZONES		6

#define GS101_TMU_MIN_TEMP_C			0
#define GS101_TMU_MAX_TEMP_C			125
#define GS101_TMU_MAX_JUMP_RATE_MC_PER_S	30000
#define GS101_TMU_MIN_JUMP_WINDOW_MS		1000
#define GS101_TMU_MAX_JUMP_WINDOW_MS		1500
#define GS101_TMU_RECHECK_TOLERANCE_MC		10000
#define GS101_TMU_CONFIRM_POLLS			2
#define GS101_TMU_FIRST_HIGH_MC			95000

struct gs101_acpm_tmu_sensor {
	struct device *dev;
	struct acpm_handle *acpm;
	struct thermal_zone_device *tzd;
	struct mutex lock;
	ktime_t last_ts;
	int last_temp_mc;
	u8 spike_count;
	bool has_last_temp;
	u32 chan_id;
	u8 id;
};

struct gs101_acpm_tmu_priv {
	struct acpm_handle *acpm;
	struct gs101_acpm_tmu_sensor *sensors[GS101_ACPM_TMU_MAX_ZONES];
	u32 chan_id;
};

static int gs101_acpm_tmu_read_valid_mc(struct gs101_acpm_tmu_sensor *sensor,
					int *temp_mc)
{
	int temp_c = 0;
	int ret;

	ret = sensor->acpm->ops->tmu.read_temp(sensor->acpm, sensor->chan_id,
					       sensor->id, &temp_c);
	if (ret) {
		dev_warn_ratelimited(sensor->dev,
				     "ACPM TMU sensor %u IPC read error: %d\n",
				     sensor->id, ret);
		if (ret == -EBUSY || ret == -ETIME)
			return -EAGAIN;
		return ret;
	}

	if (temp_c < GS101_TMU_MIN_TEMP_C || temp_c > GS101_TMU_MAX_TEMP_C) {
		dev_warn_ratelimited(sensor->dev,
				     "ACPM TMU sensor %u out-of-range reading %d C, rejecting\n",
				     sensor->id, temp_c);
		return -EAGAIN;
	}

	*temp_mc = temp_c * MILLIDEGREE_PER_DEGREE;
	return 0;
}

static int gs101_acpm_tmu_get_temp(struct thermal_zone_device *tz, int *temp)
{
	struct gs101_acpm_tmu_sensor *sensor = thermal_zone_device_priv(tz);
	int temp_mc = 0, recheck_mc = 0;
	s64 dt_ms, window_ms, allowed_jump_mc;
	ktime_t now;
	int ret;

	guard(mutex)(&sensor->lock);

	ret = gs101_acpm_tmu_read_valid_mc(sensor, &temp_mc);
	if (ret)
		return ret;

	now = ktime_get();

	if (!sensor->has_last_temp) {
		if (temp_mc >= GS101_TMU_FIRST_HIGH_MC) {
			usleep_range(5000, 10000);
			ret = gs101_acpm_tmu_read_valid_mc(sensor, &recheck_mc);
			if (ret || abs(recheck_mc - temp_mc) >
				   GS101_TMU_RECHECK_TOLERANCE_MC) {
				dev_warn_ratelimited(sensor->dev,
						     "ACPM TMU sensor %u unstable initial high reading %d mC (recheck err=%d val=%d)\n",
						     sensor->id, temp_mc, ret,
						     recheck_mc);
				return -EAGAIN;
			}
			sensor->spike_count++;
			if (sensor->spike_count < GS101_TMU_CONFIRM_POLLS) {
				dev_warn_ratelimited(sensor->dev,
						     "ACPM TMU sensor %u confirming initial high reading %d mC (count %u)\n",
						     sensor->id, recheck_mc,
						     sensor->spike_count);
				return -EAGAIN;
			}
			temp_mc = recheck_mc;
		}
		sensor->last_temp_mc = temp_mc;
		sensor->last_ts = ktime_get();
		sensor->has_last_temp = true;
		sensor->spike_count = 0;
		*temp = temp_mc;
		return 0;
	}

	dt_ms = ktime_ms_delta(now, sensor->last_ts);
	window_ms = clamp_t(s64, dt_ms, GS101_TMU_MIN_JUMP_WINDOW_MS,
			    GS101_TMU_MAX_JUMP_WINDOW_MS);
	allowed_jump_mc = div_s64(window_ms * GS101_TMU_MAX_JUMP_RATE_MC_PER_S,
				  MSEC_PER_SEC);

	if (abs(temp_mc - sensor->last_temp_mc) <= allowed_jump_mc) {
		sensor->last_temp_mc = temp_mc;
		sensor->last_ts = now;
		sensor->spike_count = 0;
		*temp = temp_mc;
		return 0;
	}

	/*
	 * Reject single-sample implausible jumps (>30 C/s, capped at 45 C) via
	 * an immediate recheck, while allowing genuinely sustained step rises
	 * after GS101_TMU_CONFIRM_POLLS consecutive poll cycles.
	 */
	usleep_range(5000, 10000);
	ret = gs101_acpm_tmu_read_valid_mc(sensor, &recheck_mc);
	if (!ret && abs(recheck_mc - sensor->last_temp_mc) <= allowed_jump_mc) {
		dev_warn_ratelimited(sensor->dev,
				     "ACPM TMU sensor %u rejected transient jump %d -> %d mC (recheck %d mC in %lld ms)\n",
				     sensor->id, sensor->last_temp_mc, temp_mc,
				     recheck_mc, dt_ms);
		sensor->last_temp_mc = recheck_mc;
		sensor->last_ts = ktime_get();
		sensor->spike_count = 0;
		*temp = recheck_mc;
		return 0;
	}

	if (!ret && abs(recheck_mc - temp_mc) <= GS101_TMU_RECHECK_TOLERANCE_MC) {
		sensor->spike_count++;
		if (sensor->spike_count >= GS101_TMU_CONFIRM_POLLS) {
			dev_warn(sensor->dev,
				 "ACPM TMU sensor %u confirmed step %d -> %d mC over %u polls (%lld ms)\n",
				 sensor->id, sensor->last_temp_mc, recheck_mc,
				 sensor->spike_count, dt_ms);
			sensor->last_temp_mc = recheck_mc;
			sensor->last_ts = ktime_get();
			sensor->spike_count = 0;
			*temp = recheck_mc;
			return 0;
		}
		dev_warn_ratelimited(sensor->dev,
				     "ACPM TMU sensor %u holding unconfirmed jump %d -> %d mC (recheck %d mC, count %u)\n",
				     sensor->id, sensor->last_temp_mc, temp_mc,
				     recheck_mc, sensor->spike_count);
		return -EAGAIN;
	}

	dev_warn_ratelimited(sensor->dev,
			     "ACPM TMU sensor %u unstable jump %d -> %d mC (recheck err=%d val=%d)\n",
			     sensor->id, sensor->last_temp_mc, temp_mc, ret,
			     recheck_mc);
	return -EAGAIN;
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

		sensor->dev = dev;
		sensor->acpm = acpm;
		sensor->chan_id = chan_id;
		sensor->id = i;
		mutex_init(&sensor->lock);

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
		priv->sensors[i] = sensor;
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
	int i, ret;

	for (i = 0; i < GS101_ACPM_TMU_MAX_ZONES; i++) {
		struct gs101_acpm_tmu_sensor *sensor = priv->sensors[i];

		if (!sensor)
			continue;

		guard(mutex)(&sensor->lock);
		sensor->has_last_temp = false;
		sensor->spike_count = 0;
	}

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
