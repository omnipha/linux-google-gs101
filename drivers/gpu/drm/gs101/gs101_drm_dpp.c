// SPDX-License-Identifier: GPL-2.0-only
/*
 * Google GS101 DPU9840 Display Pre-Processor (DPP) / IDMA driver
 */

#include <linux/component.h>
#include <linux/interrupt.h>
#include <linux/module.h>
#include <linux/of.h>
#include <linux/platform_device.h>

#include <drm/drm_atomic_helper.h>
#include <drm/drm_fb_dma_helper.h>
#include <drm/drm_fourcc.h>
#include <drm/drm_framebuffer.h>
#include <drm/drm_gem_dma_helper.h>

#include "cal/regs-dpp.h"
#include "gs101_drm_drv.h"

void gs101_dpp_update_plane(struct gs101_dpp *dpp,
			    const struct drm_plane_state *state,
			    const struct drm_display_mode *mode)
{
	struct drm_framebuffer *fb = state->fb;
	struct drm_gem_dma_object *dma_obj;
	struct dpp_params_info *p = &dpp->params;
	dma_addr_t paddr;

	if (!dpp->initialized) {
		dpp_reg_init(dpp->id, dpp->attr);
		dpp->initialized = true;
	}

	dma_obj = drm_fb_dma_get_gem_obj(fb, 0);
	paddr = dma_obj->dma_addr + fb->offsets[0];

	memset(p, 0, sizeof(*p));
	p->src.x = state->src.x1 >> 16;
	p->src.y = state->src.y1 >> 16;
	p->src.w = drm_rect_width(&state->src) >> 16;
	p->src.h = drm_rect_height(&state->src) >> 16;
	p->src.f_w = fb->pitches[0] / fb->format->cpp[0];
	p->src.f_h = fb->height;

	p->dst.x = state->dst.x1;
	p->dst.y = state->dst.y1;
	p->dst.w = drm_rect_width(&state->dst);
	p->dst.h = drm_rect_height(&state->dst);
	p->dst.f_w = mode->hdisplay;
	p->dst.f_h = mode->vdisplay;

	p->format = fb->format->format;
	p->addr[0] = paddr;
	p->in_bpc = DPP_BPC_8;
	p->h_ratio = (p->src.w << 20) / max(p->dst.w, 1U);
	p->v_ratio = (p->src.h << 20) / max(p->dst.h, 1U);
	p->is_scale = (p->src.w != p->dst.w) || (p->src.h != p->dst.h);
	p->rcv_num = 0x7fffffff;

	dpp_reg_configure_params(dpp->id, p, dpp->attr);
}

void gs101_dpp_disable_plane(struct gs101_dpp *dpp)
{
	if (!dpp->initialized)
		return;

	dpp_reg_deinit(dpp->id, false, dpp->attr);
	dpp->initialized = false;
}

static irqreturn_t gs101_dpp_dma_irq(int irq, void *dev_id)
{
	struct gs101_dpp *dpp = dev_id;

	idma_reg_get_irq_and_clear(dpp->id);
	return IRQ_HANDLED;
}

static irqreturn_t gs101_dpp_irq(int irq, void *dev_id)
{
	struct gs101_dpp *dpp = dev_id;

	dpp_reg_get_irq_and_clear(dpp->id);
	return IRQ_HANDLED;
}

static int gs101_dpp_bind(struct device *dev, struct device *master, void *data)
{
	struct gs101_dpp *dpp = dev_get_drvdata(dev);
	struct drm_device *drm = data;
	struct gs101_drm_priv *priv = container_of(drm, struct gs101_drm_priv, drm);

	if (priv->num_dpps < GS101_MAX_DPP)
		priv->dpps[priv->num_dpps++] = dpp;

	return 0;
}

static void gs101_dpp_unbind(struct device *dev, struct device *master, void *data)
{
	struct gs101_dpp *dpp = dev_get_drvdata(dev);

	gs101_dpp_disable_plane(dpp);
}

static const struct component_ops gs101_dpp_comp_ops = {
	.bind = gs101_dpp_bind,
	.unbind = gs101_dpp_unbind,
};

static int gs101_dpp_probe(struct platform_device *pdev)
{
	struct device *dev = &pdev->dev;
	struct gs101_dpp *dpp;
	struct resource *res;
	void __iomem *dma_regs, *dpp_regs;
	u32 id = 0, attr = 0;
	int irq, ret;

	dpp = devm_kzalloc(dev, sizeof(*dpp), GFP_KERNEL);
	if (!dpp)
		return -ENOMEM;

	dpp->dev = dev;
	of_property_read_u32(dev->of_node, "dpp,id", &id);
	of_property_read_u32(dev->of_node, "attr", &attr);
	of_property_read_u32(dev->of_node, "port", &dpp->port);
	dpp->id = id;
	dpp->attr = attr;

	if (dpp->id >= GS101_MAX_DPP)
		return -EINVAL;

	res = platform_get_resource_byname(pdev, IORESOURCE_MEM, "dma");
	if (!res)
		return -EINVAL;
	dma_regs = devm_ioremap_resource(dev, res);
	if (IS_ERR(dma_regs))
		return PTR_ERR(dma_regs);
	dpp_regs_desc_init(dma_regs, res->start, "dma", REGS_DMA, dpp->id);

	res = platform_get_resource_byname(pdev, IORESOURCE_MEM, "dpp");
	if (!res)
		return -EINVAL;
	dpp_regs = devm_ioremap_resource(dev, res);
	if (IS_ERR(dpp_regs))
		return PTR_ERR(dpp_regs);
	dpp_regs_desc_init(dpp_regs, res->start, "dpp", REGS_DPP, dpp->id);

	irq = platform_get_irq_byname_optional(pdev, "dma");
	if (irq > 0) {
		ret = devm_request_irq(dev, irq, gs101_dpp_dma_irq, 0,
				       dev_name(dev), dpp);
		if (ret)
			return ret;
	}

	irq = platform_get_irq_byname_optional(pdev, "dpp");
	if (irq > 0) {
		ret = devm_request_irq(dev, irq, gs101_dpp_irq, 0,
				       dev_name(dev), dpp);
		if (ret)
			return ret;
	}

	dev_set_drvdata(dev, dpp);
	return component_add(dev, &gs101_dpp_comp_ops);
}

static void gs101_dpp_remove(struct platform_device *pdev)
{
	component_del(&pdev->dev, &gs101_dpp_comp_ops);
}

static const struct of_device_id gs101_dpp_of_match[] = {
	{ .compatible = "samsung,exynos-dpp" },
	{ /* sentinel */ }
};
MODULE_DEVICE_TABLE(of, gs101_dpp_of_match);

struct platform_driver gs101_dpp_driver = {
	.probe = gs101_dpp_probe,
	.remove = gs101_dpp_remove,
	.driver = {
		.name = "gs101-drm-dpp",
		.of_match_table = gs101_dpp_of_match,
	},
};

int gs101_dpp_register_plane(struct gs101_dpp *dpp, struct drm_device *drm,
			     enum drm_plane_type type)
{
	return 0; /* initialized cleanly from gs101_drm_decon.c */
}
