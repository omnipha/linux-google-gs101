// SPDX-License-Identifier: GPL-2.0-only
/*
 * Google GS101 DPU9840 DECON CRTC & Plane driver
 */

#include <linux/clk.h>
#include <linux/component.h>
#include <linux/interrupt.h>
#include <linux/of.h>
#include <linux/platform_device.h>

#include <drm/drm_atomic.h>
#include <drm/drm_atomic_helper.h>
#include <drm/drm_blend.h>
#include <drm/drm_crtc.h>
#include <drm/drm_fourcc.h>
#include <drm/drm_gem_atomic_helper.h>
#include <drm/drm_plane.h>
#include <drm/drm_vblank.h>

#include "cal/regs-decon.h"
#include "gs101_drm_drv.h"

struct gs101_plane {
	struct drm_plane plane;
	struct gs101_decon *decon;
	struct gs101_dpp *dpp;
	unsigned int win_id;
};

static inline struct gs101_decon *crtc_to_decon(struct drm_crtc *crtc)
{
	return container_of(crtc, struct gs101_decon, crtc);
}

static inline struct gs101_plane *to_gs101_plane(struct drm_plane *plane)
{
	return container_of(plane, struct gs101_plane, plane);
}

static const u32 gs101_plane_formats[] = {
	DRM_FORMAT_ARGB8888,
	DRM_FORMAT_XRGB8888,
	DRM_FORMAT_ABGR8888,
	DRM_FORMAT_XBGR8888,
	DRM_FORMAT_RGBA8888,
	DRM_FORMAT_BGRA8888,
	DRM_FORMAT_RGB565,
	DRM_FORMAT_BGR565,
};

static u32 gs101_blend_mode(u16 drm_blend)
{
	switch (drm_blend) {
	case DRM_MODE_BLEND_PREMULTI:
		return DECON_BLENDING_PREMULT;
	case DRM_MODE_BLEND_COVERAGE:
		return DECON_BLENDING_COVERAGE;
	case DRM_MODE_BLEND_PIXEL_NONE:
	default:
		return DECON_BLENDING_NONE;
	}
}

static int gs101_plane_atomic_check(struct drm_plane *plane,
				    struct drm_atomic_commit *state)
{
	struct drm_plane_state *new_state = drm_atomic_get_new_plane_state(state, plane);
	struct gs101_plane *gplane = to_gs101_plane(plane);
	struct drm_crtc_state *crtc_state;
	int min_scale = DRM_PLANE_NO_SCALING;
	int max_scale = DRM_PLANE_NO_SCALING;
	int ret;

	if (!new_state->crtc)
		return 0;

	crtc_state = drm_atomic_get_new_crtc_state(state, new_state->crtc);
	if (WARN_ON(!crtc_state))
		return -EINVAL;

	if (test_bit(DPP_ATTR_SCALE, &gplane->dpp->attr)) {
		min_scale = 1 << 14;
		max_scale = (1 << 16) * 8 / 3;
	}

	ret = drm_atomic_helper_check_plane_state(new_state, crtc_state,
						  min_scale, max_scale,
						  true, true);
	if (ret || !new_state->visible)
		return ret;

	if ((drm_rect_width(&new_state->src) >> 16) < 16 ||
	    (drm_rect_height(&new_state->src) >> 16) < 16 ||
	    drm_rect_width(&new_state->dst) < 16 ||
	    drm_rect_height(&new_state->dst) < 16)
		return -EINVAL;

	return 0;
}

static void gs101_plane_atomic_update(struct drm_plane *plane,
				      struct drm_atomic_commit *state)
{
	struct drm_plane_state *new_state = drm_atomic_get_new_plane_state(state, plane);
	struct gs101_plane *gplane = to_gs101_plane(plane);
	struct gs101_decon *decon = gplane->decon;
	struct decon_window_regs win_info = {};

	if (!new_state || !new_state->crtc || !new_state->fb ||
	    !new_state->visible || !decon->enabled)
		return;

	win_info.start_pos = WIN_STRPTR_Y_F(new_state->dst.y1) |
			     WIN_STRPTR_X_F(new_state->dst.x1);
	win_info.end_pos = WIN_ENDPTR_Y_F(new_state->dst.y2 - 1) |
			   WIN_ENDPTR_X_F(new_state->dst.x2 - 1);
	win_info.start_time = (new_state->dst.y1 <= DECON_WIN_START_TIME) ?
			      0 : DECON_WIN_START_TIME;
	win_info.ch = gplane->dpp->id;
	win_info.plane_alpha = DIV_ROUND_CLOSEST(new_state->alpha * 0xff,
						 DRM_BLEND_ALPHA_OPAQUE);
	win_info.blend = (gplane->win_id == 0 && win_info.plane_alpha == 0xff) ?
			 DECON_BLENDING_NONE :
			 gs101_blend_mode(new_state->pixel_blend_mode);
	win_info.in_bpc = 8;

	decon_reg_set_window_control(decon->id, gplane->win_id, &win_info, false);
	gs101_dpp_update_plane(gplane->dpp, new_state, &new_state->crtc->state->adjusted_mode);
}

static void gs101_plane_atomic_disable(struct drm_plane *plane,
				       struct drm_atomic_commit *state)
{
	struct gs101_plane *gplane = to_gs101_plane(plane);
	struct gs101_decon *decon = gplane->decon;

	if (!decon->enabled)
		return;

	decon_reg_set_win_enable(decon->id, gplane->win_id, 0);
	gs101_dpp_disable_plane(gplane->dpp);
}

static const struct drm_plane_helper_funcs gs101_plane_helper_funcs = {
	.atomic_check = gs101_plane_atomic_check,
	.atomic_update = gs101_plane_atomic_update,
	.atomic_disable = gs101_plane_atomic_disable,
};

static const struct drm_plane_funcs gs101_plane_funcs = {
	.update_plane = drm_atomic_helper_update_plane,
	.disable_plane = drm_atomic_helper_disable_plane,
	.destroy = drm_plane_cleanup,
	.reset = drm_atomic_helper_plane_reset,
	.atomic_duplicate_state = drm_atomic_helper_plane_duplicate_state,
	.atomic_destroy_state = drm_atomic_helper_plane_destroy_state,
};

static void gs101_decon_configure(struct gs101_decon *decon,
				  const struct drm_display_mode *mode,
				  const struct drm_dsc_config *dsc)
{
	struct decon_config *cfg = &decon->config;

	memset(cfg, 0, sizeof(*cfg));
	cfg->out_type = DECON_OUT_DSI0;
	cfg->te_from = DECON_TE_FROM_DDI0;
	cfg->image_width = mode->hdisplay;
	cfg->image_height = mode->vdisplay;
	cfg->mode.op_mode = DECON_COMMAND_MODE;
	cfg->mode.dsi_mode = DSI_MODE_SINGLE;
	cfg->mode.trig_mode = DECON_HW_TRIG;
	cfg->out_bpc = 8;
	cfg->in_bpc = 8;
	cfg->main_dsim_id = 0;

	if (dsc) {
		cfg->dsc.enabled = true;
		cfg->dsc.dsc_count = 2;
		cfg->dsc.slice_count = dsc->slice_count ?: 2;
		cfg->dsc.slice_width = dsc->slice_width ?: (mode->hdisplay / 2);
		cfg->dsc.slice_height = dsc->slice_height ?: 52;
		cfg->dsc.cfg = dsc;
	}
}

void gs101_decon_quiesce_bootloader(struct gs101_decon *decon)
{
	struct decon_config boot_cfg = {};
	int ret;

	if (!decon)
		return;

	ret = clk_bulk_prepare_enable(decon->num_clks, decon->clks);
	if (ret) {
		dev_warn(decon->dev, "quiesce clk_bulk_prepare_enable failed: %d\n", ret);
		return;
	}

	if (decon_read(decon->id, GLOBAL_CON) & GLOBAL_CON_RUN_STATUS) {
		boot_cfg.out_type = DECON_OUT_DSI0;
		boot_cfg.te_from = DECON_TE_FROM_DDI0;
		boot_cfg.mode.op_mode = DECON_COMMAND_MODE;
		boot_cfg.mode.dsi_mode = DSI_MODE_SINGLE;
		boot_cfg.mode.trig_mode = DECON_HW_TRIG;
		boot_cfg.main_dsim_id = 0;

		decon_reg_set_interrupts(decon->id, 0);
		ret = decon_reg_stop(decon->id, &boot_cfg, true, 60);
		dev_info(decon->dev, "quiesced active bootloader DECON%u (ret=%d)\n",
			 decon->id, ret);
	}

	clk_bulk_disable_unprepare(decon->num_clks, decon->clks);
}

static void gs101_decon_crtc_atomic_enable(struct drm_crtc *crtc,
					   struct drm_atomic_commit *state)
{
	struct gs101_decon *decon = crtc_to_decon(crtc);
	struct drm_crtc_state *crtc_state = drm_atomic_get_new_crtc_state(state, crtc);
	struct gs101_drm_priv *priv = container_of(crtc->dev, struct gs101_drm_priv, drm);
	const struct drm_dsc_config *dsc = priv->dsim ? priv->dsim->config.dsc.cfg : NULL;
	unsigned long flags;
	int ret;

	ret = clk_bulk_prepare_enable(decon->num_clks, decon->clks);
	if (ret)
		dev_warn(decon->dev, "clk_bulk_prepare_enable failed: %d\n", ret);

	gs101_decon_configure(decon, &crtc_state->adjusted_mode, dsc);
	if (decon_read(decon->id, GLOBAL_CON) & GLOBAL_CON_RUN_STATUS)
		decon_reg_stop(decon->id, &decon->config, true,
			       drm_mode_vrefresh(&crtc_state->adjusted_mode) ?: 60);

	spin_lock_irqsave(&decon->slock, flags);
	decon_reg_init(decon->id, &decon->config);
	decon_reg_set_interrupts(decon->id, 1);
	decon->enabled = true;
	spin_unlock_irqrestore(&decon->slock, flags);

	enable_irq(decon->irq_fs);
	enable_irq(decon->irq_fd);
	if (decon->irq_ext > 0)
		enable_irq(decon->irq_ext);

	drm_crtc_vblank_on(crtc);
}

static void gs101_decon_crtc_atomic_disable(struct drm_crtc *crtc,
					    struct drm_atomic_commit *state)
{
	struct gs101_decon *decon = crtc_to_decon(crtc);
	struct gs101_drm_priv *priv = container_of(crtc->dev, struct gs101_drm_priv, drm);
	unsigned long flags;
	unsigned int i;
	u32 fps = drm_mode_vrefresh(&crtc->state->adjusted_mode) ?: 60;

	drm_crtc_vblank_off(crtc);

	spin_lock_irqsave(&decon->slock, flags);
	if (!decon->enabled) {
		spin_unlock_irqrestore(&decon->slock, flags);
		goto send_event;
	}
	decon_reg_set_interrupts(decon->id, 0);
	decon->enabled = false;
	spin_unlock_irqrestore(&decon->slock, flags);

	disable_irq(decon->irq_fs);
	disable_irq(decon->irq_fd);
	if (decon->irq_ext > 0)
		disable_irq(decon->irq_ext);

	for (i = 0; i < priv->num_dpps && i < GS101_MAX_WIN; i++) {
		decon_reg_set_win_enable(decon->id, i, 0);
		gs101_dpp_disable_plane(priv->dpps[i]);
	}

	if (decon_reg_stop(decon->id, &decon->config, true, fps) < 0) {
		dev_warn(decon->dev,
			 "decon0 stop failed: gcon=0x%x trig=0x%x shd=0x%x pend=0x%x fcnt=%u dpath=0x%x\n",
			 decon_read(decon->id, GLOBAL_CON),
			 decon_read(decon->id, TRIG_CON),
			 decon_read(decon->id, SHD_REG_UP_REQ),
			 decon_read(decon->id, DECON_INT_PEND),
			 decon_read(decon->id, FRAME_COUNT),
			 decon_read(decon->id, DATA_PATH_CON_0));
		if (priv->dsim && priv->dsim->regs && READ_ONCE(priv->dsim->enabled)) {
			void __iomem *r = priv->dsim->regs;

			dev_warn(decon->dev,
				 "dsim0 status: ls0=0x%x ls1=0x%x mipi=0x%x dphy=0x%x cfg=0x%x int=0x%x fifo=0x%x\n",
				 readl(r + 0x0008), readl(r + 0x000c),
				 readl(r + 0x0018), readl(r + 0x001c),
				 readl(r + 0x004c), readl(r + 0x0050),
				 readl(r + 0x0068));
		}
	}

	clk_bulk_disable_unprepare(decon->num_clks, decon->clks);

send_event:
	if (crtc->state->event && !crtc->state->active) {
		spin_lock_irqsave(&crtc->dev->event_lock, flags);
		drm_crtc_send_vblank_event(crtc, crtc->state->event);
		crtc->state->event = NULL;
		spin_unlock_irqrestore(&crtc->dev->event_lock, flags);
	}
}

static void gs101_decon_crtc_atomic_flush(struct drm_crtc *crtc,
					  struct drm_atomic_commit *state)
{
	struct gs101_decon *decon = crtc_to_decon(crtc);
	struct gs101_drm_priv *priv = container_of(crtc->dev, struct gs101_drm_priv, drm);
	struct drm_pending_vblank_event *event = crtc->state->event;
	unsigned long flags;
	bool started = false;
	int start_ret = 0;

	/*
	 * The panel init sequence (bridge pre_enable/enable) has run by now; route the
	 * panel TE to DECON/DSIM before DECON starts waiting for it (#27, te_defer).
	 */
	if (decon->enabled && priv->dsim)
		gs101_dsim_te_enable(priv->dsim);

	spin_lock_irqsave(&decon->slock, flags);
	if (decon->enabled) {
		decon_reg_all_win_shadow_update_req(decon->id);
		start_ret = decon_reg_start(decon->id, &decon->config);
		decon_reg_set_trigger(decon->id, &decon->config.mode, DECON_TRIG_UNMASK);
		started = true;
	}
	spin_unlock_irqrestore(&decon->slock, flags);

	if (started && gs101_dsim_dbg)
		dev_info(decon->dev,
			 "flush: start ret=%d gcon=%#x trig=%#x shd=%#x pend=%#x fcnt=%u\n",
			 start_ret, decon_read(decon->id, GLOBAL_CON),
			 decon_read(decon->id, TRIG_CON),
			 decon_read(decon->id, SHD_REG_UP_REQ),
			 decon_read(decon->id, DECON_INT_PEND),
			 decon_read(decon->id, FRAME_COUNT));

	if (event) {
		crtc->state->event = NULL;

		spin_lock_irqsave(&crtc->dev->event_lock, flags);
		if (drm_crtc_vblank_get(crtc) == 0)
			drm_crtc_arm_vblank_event(crtc, event);
		else
			drm_crtc_send_vblank_event(crtc, event);
		spin_unlock_irqrestore(&crtc->dev->event_lock, flags);
	}
}

static int gs101_decon_enable_vblank(struct drm_crtc *crtc)
{
	struct gs101_decon *decon = crtc_to_decon(crtc);
	unsigned long flags;

	spin_lock_irqsave(&decon->slock, flags);
	decon->vblank_enabled = true;
	if (decon->enabled && decon->config.mode.op_mode == DECON_COMMAND_MODE)
		decon_reg_update_req_and_unmask(decon->id, &decon->config.mode);
	spin_unlock_irqrestore(&decon->slock, flags);
	return 0;
}

static void gs101_decon_disable_vblank(struct drm_crtc *crtc)
{
	struct gs101_decon *decon = crtc_to_decon(crtc);
	unsigned long flags;

	spin_lock_irqsave(&decon->slock, flags);
	decon->vblank_enabled = false;
	spin_unlock_irqrestore(&decon->slock, flags);
}

static const struct drm_crtc_helper_funcs gs101_decon_crtc_helper_funcs = {
	.atomic_enable = gs101_decon_crtc_atomic_enable,
	.atomic_disable = gs101_decon_crtc_atomic_disable,
	.atomic_flush = gs101_decon_crtc_atomic_flush,
};

static const struct drm_crtc_funcs gs101_decon_crtc_funcs = {
	.set_config = drm_atomic_helper_set_config,
	.page_flip = drm_atomic_helper_page_flip,
	.destroy = drm_crtc_cleanup,
	.reset = drm_atomic_helper_crtc_reset,
	.atomic_duplicate_state = drm_atomic_helper_crtc_duplicate_state,
	.atomic_destroy_state = drm_atomic_helper_crtc_destroy_state,
	.enable_vblank = gs101_decon_enable_vblank,
	.disable_vblank = gs101_decon_disable_vblank,
};

static irqreturn_t gs101_decon_irq(int irq, void *dev_id)
{
	struct gs101_decon *decon = dev_id;
	u32 ext_irq = 0;
	int sts;

	spin_lock(&decon->slock);
	if (!decon->enabled) {
		spin_unlock(&decon->slock);
		return IRQ_HANDLED;
	}

	if (irq == decon->irq_fs) {
		decon_reg_get_fs_interrupt_and_clear(decon->id);
		if (decon->vblank_enabled)
			drm_crtc_handle_vblank(&decon->crtc);
	} else {
		sts = decon_reg_get_interrupt_and_clear(decon->id, &ext_irq);
		if ((sts & DPU_FRAME_DONE_INT_PEND) && !decon->vblank_enabled)
			decon_reg_set_trigger(decon->id, &decon->config.mode,
					      DECON_TRIG_MASK);
	}
	spin_unlock(&decon->slock);

	return IRQ_HANDLED;
}

static int gs101_decon_bind(struct device *dev, struct device *master, void *data)
{
	struct gs101_decon *decon = dev_get_drvdata(dev);
	struct drm_device *drm = data;
	struct gs101_drm_priv *priv = container_of(drm, struct gs101_drm_priv, drm);
	struct drm_plane *primary = NULL;
	unsigned int i;
	int ret;

	decon->drm = drm;
	priv->decon = decon;

	for (i = 0; i < priv->num_dpps && i < GS101_MAX_WIN; i++) {
		struct gs101_plane *gplane;
		enum drm_plane_type type = (i == 0) ? DRM_PLANE_TYPE_PRIMARY :
						      DRM_PLANE_TYPE_OVERLAY;

		gplane = devm_kzalloc(dev, sizeof(*gplane), GFP_KERNEL);
		if (!gplane)
			return -ENOMEM;

		gplane->decon = decon;
		gplane->dpp = priv->dpps[i];
		gplane->win_id = i;

		ret = drm_universal_plane_init(drm, &gplane->plane, 0x1,
					       &gs101_plane_funcs,
					       gs101_plane_formats,
					       ARRAY_SIZE(gs101_plane_formats),
					       NULL, type, "gs101-win%u", i);
		if (ret)
			return ret;

		drm_plane_helper_add(&gplane->plane, &gs101_plane_helper_funcs);
		drm_plane_create_alpha_property(&gplane->plane);
		drm_plane_create_blend_mode_property(&gplane->plane,
						     BIT(DRM_MODE_BLEND_PIXEL_NONE) |
						     BIT(DRM_MODE_BLEND_PREMULTI) |
						     BIT(DRM_MODE_BLEND_COVERAGE));
		if (type == DRM_PLANE_TYPE_PRIMARY)
			primary = &gplane->plane;
	}

	if (!primary)
		return -ENODEV;

	ret = drm_crtc_init_with_planes(drm, &decon->crtc, primary, NULL,
					&gs101_decon_crtc_funcs, "gs101-decon%u",
					decon->id);
	if (ret)
		return ret;

	drm_crtc_helper_add(&decon->crtc, &gs101_decon_crtc_helper_funcs);
	return 0;
}

static void gs101_decon_unbind(struct device *dev, struct device *master, void *data)
{
}

static const struct component_ops gs101_decon_comp_ops = {
	.bind = gs101_decon_bind,
	.unbind = gs101_decon_unbind,
};

static int gs101_decon_probe(struct platform_device *pdev)
{
	struct device *dev = &pdev->dev;
	struct gs101_decon *decon;
	struct resource *res;
	u32 id = 0;
	int ret;

	decon = devm_kzalloc(dev, sizeof(*decon), GFP_KERNEL);
	if (!decon)
		return -ENOMEM;

	decon->dev = dev;
	spin_lock_init(&decon->slock);
	of_property_read_u32(dev->of_node, "decon,id", &id);
	if (id >= MAX_DECON_CNT)
		return -EINVAL;
	decon->id = id;

	/* Only bring up primary display controller DECON0 */
	if (decon->id != 0)
		return -ENODEV;

	res = platform_get_resource_byname(pdev, IORESOURCE_MEM, "main");
	if (!res)
		return -EINVAL;
	decon->regs = devm_ioremap_resource(dev, res);
	if (IS_ERR(decon->regs))
		return PTR_ERR(decon->regs);
	decon_regs_desc_init(decon->regs, res->start, "main", REGS_DECON, decon->id);

	res = platform_get_resource_byname(pdev, IORESOURCE_MEM, "win");
	if (!res)
		return -EINVAL;
	decon->win_regs = devm_ioremap_resource(dev, res);
	if (IS_ERR(decon->win_regs))
		return PTR_ERR(decon->win_regs);
	decon_regs_desc_init(decon->win_regs, res->start, "win", REGS_DECON_WIN, decon->id);

	res = platform_get_resource_byname(pdev, IORESOURCE_MEM, "sub");
	if (!res)
		return -EINVAL;
	decon->sub_regs = devm_ioremap_resource(dev, res);
	if (IS_ERR(decon->sub_regs))
		return PTR_ERR(decon->sub_regs);
	decon_regs_desc_init(decon->sub_regs, res->start, "sub", REGS_DECON_SUB, decon->id);

	res = platform_get_resource_byname(pdev, IORESOURCE_MEM, "wincon");
	if (!res)
		return -EINVAL;
	decon->wincon_regs = devm_ioremap_resource(dev, res);
	if (IS_ERR(decon->wincon_regs))
		return PTR_ERR(decon->wincon_regs);
	decon_regs_desc_init(decon->wincon_regs, res->start, "wincon",
			     REGS_DECON_WINCON, decon->id);

	decon->num_clks = devm_clk_bulk_get_all(dev, &decon->clks);
	if (decon->num_clks < 0)
		decon->num_clks = 0;

	decon->irq_fs = platform_get_irq_byname(pdev, "frame_start");
	if (decon->irq_fs < 0)
		return decon->irq_fs;
	ret = devm_request_irq(dev, decon->irq_fs, gs101_decon_irq,
			       IRQF_NO_AUTOEN, "decon-fs", decon);
	if (ret)
		return ret;

	decon->irq_fd = platform_get_irq_byname(pdev, "frame_done");
	if (decon->irq_fd < 0)
		return decon->irq_fd;
	ret = devm_request_irq(dev, decon->irq_fd, gs101_decon_irq,
			       IRQF_NO_AUTOEN, "decon-fd", decon);
	if (ret)
		return ret;

	decon->irq_ext = platform_get_irq_byname_optional(pdev, "extra");
	if (decon->irq_ext > 0) {
		ret = devm_request_irq(dev, decon->irq_ext, gs101_decon_irq,
				       IRQF_NO_AUTOEN, "decon-ext", decon);
		if (ret)
			return ret;
	}

	dev_set_drvdata(dev, decon);
	return component_add(dev, &gs101_decon_comp_ops);
}

static void gs101_decon_remove(struct platform_device *pdev)
{
	component_del(&pdev->dev, &gs101_decon_comp_ops);
}

static const struct of_device_id gs101_decon_of_match[] = {
	{ .compatible = "samsung,exynos-decon" },
	{ /* sentinel */ }
};
MODULE_DEVICE_TABLE(of, gs101_decon_of_match);

struct platform_driver gs101_decon_driver = {
	.probe = gs101_decon_probe,
	.remove = gs101_decon_remove,
	.driver = {
		.name = "gs101-drm-decon",
		.of_match_table = gs101_decon_of_match,
	},
};
