// SPDX-License-Identifier: GPL-2.0-only
/*
 * Google GS101 MIPI DSIM D-PHY (M4M4) isolation/reset driver
 *
 * Copyright (C) 2018 Samsung Electronics Co., Ltd.
 */

#include <linux/bitops.h>
#include <linux/err.h>
#include <linux/mfd/syscon.h>
#include <linux/module.h>
#include <linux/of.h>
#include <linux/phy/phy.h>
#include <linux/platform_device.h>
#include <linux/regmap.h>
#include <linux/spinlock.h>

#define GS101_MIPI_PHY_ISO_BYPASS	BIT(0)
#define GS101_MIPI_MAX_PHYS		4

struct gs101_mipi_phy;

struct gs101_mipi_phy_desc {
	struct phy *phy;
	struct gs101_mipi_phy *state;
	unsigned int index;
	unsigned int iso_offset;
	unsigned int rst_bit;
	unsigned int refcnt;
	bool handoff_bypass;
};

struct gs101_mipi_phy {
	struct device *dev;
	struct regmap *pmu_regmap;
	struct regmap *rst_regmap;
	spinlock_t lock;
	unsigned int num_phys;
	struct gs101_mipi_phy_desc phys[GS101_MIPI_MAX_PHYS];
};

static int gs101_mipi_phy_set_iso(struct gs101_mipi_phy_desc *desc, bool on)
{
	return regmap_update_bits(desc->state->pmu_regmap, desc->iso_offset,
				  GS101_MIPI_PHY_ISO_BYPASS,
				  on ? GS101_MIPI_PHY_ISO_BYPASS : 0);
}

static int gs101_mipi_phy_set_rst(struct gs101_mipi_phy_desc *desc, bool on)
{
	int ret;

	if (!desc->state->rst_regmap)
		return 0;

	ret = regmap_update_bits(desc->state->rst_regmap, 0, BIT(desc->rst_bit), 0);
	if (ret || !on)
		return ret;

	return regmap_update_bits(desc->state->rst_regmap, 0,
				  BIT(desc->rst_bit), BIT(desc->rst_bit));
}

static int gs101_mipi_phy_init(struct phy *phy)
{
	struct gs101_mipi_phy_desc *desc = phy_get_drvdata(phy);
	unsigned int val = 0;
	int ret;

	ret = regmap_read(desc->state->pmu_regmap, desc->iso_offset, &val);
	if (ret)
		return ret;

	desc->handoff_bypass = !!(val & GS101_MIPI_PHY_ISO_BYPASS);
	return 0;
}

static int gs101_mipi_phy_power_on(struct phy *phy)
{
	struct gs101_mipi_phy_desc *desc = phy_get_drvdata(phy);
	unsigned long flags;
	int ret = 0;

	spin_lock_irqsave(&desc->state->lock, flags);
	desc->refcnt++;
	if (desc->handoff_bypass) {
		desc->handoff_bypass = false;
		goto out;
	}

	ret = gs101_mipi_phy_set_iso(desc, true);
	if (ret)
		goto out;

	ret = gs101_mipi_phy_set_rst(desc, true);
out:
	spin_unlock_irqrestore(&desc->state->lock, flags);
	return ret;
}

static int gs101_mipi_phy_power_off(struct phy *phy)
{
	struct gs101_mipi_phy_desc *desc = phy_get_drvdata(phy);
	unsigned long flags;
	int ret;

	spin_lock_irqsave(&desc->state->lock, flags);
	if (desc->refcnt > 0)
		desc->refcnt--;

	ret = gs101_mipi_phy_set_rst(desc, false);
	if (!ret && desc->refcnt == 0)
		ret = gs101_mipi_phy_set_iso(desc, false);

	spin_unlock_irqrestore(&desc->state->lock, flags);
	return ret;
}

static struct phy *gs101_mipi_phy_xlate(struct device *dev,
					const struct of_phandle_args *args)
{
	struct gs101_mipi_phy *state = dev_get_drvdata(dev);

	if (args->args_count < 1 || args->args[0] >= state->num_phys)
		return ERR_PTR(-ENODEV);

	return state->phys[args->args[0]].phy;
}

static const struct phy_ops gs101_mipi_phy_ops = {
	.init = gs101_mipi_phy_init,
	.power_on = gs101_mipi_phy_power_on,
	.power_off = gs101_mipi_phy_power_off,
	.owner = THIS_MODULE,
};

static int gs101_mipi_phy_probe(struct platform_device *pdev)
{
	struct device *dev = &pdev->dev;
	struct device_node *np = dev->of_node;
	struct gs101_mipi_phy *state;
	struct phy_provider *provider;
	u32 iso[GS101_MIPI_MAX_PHYS];
	u32 rst[GS101_MIPI_MAX_PHYS] = {};
	int elements, i, ret;

	state = devm_kzalloc(dev, sizeof(*state), GFP_KERNEL);
	if (!state)
		return -ENOMEM;

	state->dev = dev;
	spin_lock_init(&state->lock);
	dev_set_drvdata(dev, state);

	state->pmu_regmap = syscon_regmap_lookup_by_phandle(np, "samsung,pmu-syscon");
	if (IS_ERR(state->pmu_regmap))
		return dev_err_probe(dev, PTR_ERR(state->pmu_regmap),
				     "Failed to lookup samsung,pmu-syscon\n");

	elements = of_property_count_u32_elems(np, "isolation");
	if (elements <= 0 || elements > GS101_MIPI_MAX_PHYS)
		return -EINVAL;

	ret = of_property_read_u32_array(np, "isolation", iso, elements);
	if (ret)
		return ret;

	state->rst_regmap = syscon_regmap_lookup_by_phandle(np, "samsung,reset-sysreg");
	if (IS_ERR(state->rst_regmap)) {
		state->rst_regmap = NULL;
	} else {
		ret = of_property_read_u32_array(np, "reset", rst, elements);
		if (ret)
			return ret;
	}

	state->num_phys = elements;
	for (i = 0; i < elements; i++) {
		struct phy *phy = devm_phy_create(dev, NULL, &gs101_mipi_phy_ops);

		if (IS_ERR(phy))
			return PTR_ERR(phy);

		state->phys[i].phy = phy;
		state->phys[i].state = state;
		state->phys[i].index = i;
		state->phys[i].iso_offset = iso[i];
		state->phys[i].rst_bit = rst[i];
		phy_set_drvdata(phy, &state->phys[i]);
	}

	provider = devm_of_phy_provider_register(dev, gs101_mipi_phy_xlate);
	return PTR_ERR_OR_ZERO(provider);
}

static const struct of_device_id gs101_mipi_phy_of_match[] = {
	{ .compatible = "samsung,mipi-phy-m4m4" },
	{ /* sentinel */ }
};
MODULE_DEVICE_TABLE(of, gs101_mipi_phy_of_match);

static struct platform_driver gs101_mipi_phy_driver = {
	.probe = gs101_mipi_phy_probe,
	.driver = {
		.name = "gs101-mipi-dsim-phy",
		.of_match_table = gs101_mipi_phy_of_match,
	},
};
module_platform_driver(gs101_mipi_phy_driver);

MODULE_DESCRIPTION("Google GS101 MIPI DSIM M4M4 D-PHY isolation driver");
MODULE_LICENSE("GPL");
