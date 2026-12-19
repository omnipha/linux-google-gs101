/* SPDX-License-Identifier: GPL-2.0-only */
/*
 * Google GS101 DPU9840 / MIPI-DSIM DRM KMS driver definitions
 */

#ifndef __GS101_DRM_DRV_H__
#define __GS101_DRM_DRV_H__

#include <linux/clk.h>
#include <linux/completion.h>
#include <linux/mutex.h>
#include <linux/platform_device.h>
#include <linux/spinlock.h>

#include <drm/drm_bridge.h>
#include <drm/drm_crtc.h>
#include <drm/drm_device.h>
#include <drm/drm_encoder.h>
#include <drm/drm_mipi_dsi.h>
#include <drm/drm_plane.h>

#include "cal/decon_cal.h"
#include "cal/dpp_cal.h"
#include "cal/dsim_cal.h"

#define GS101_MAX_DPP		6
#define GS101_MAX_WIN		6

struct gs101_dpp {
	struct device *dev;
	unsigned int id;
	unsigned long attr;
	u32 port;
	struct drm_plane plane;
	struct dpp_params_info params;
	bool initialized;
};

struct gs101_dsim {
	struct device *dev;
	unsigned int id;
	struct mipi_dsi_host dsi_host;
	struct drm_bridge bridge;
	struct drm_bridge *panel_bridge;
	struct drm_panel *panel;
	struct module *panel_owner;
	struct drm_encoder encoder;
	bool panel_attached;
	bool unbinding;

	void __iomem *regs;
	void __iomem *phy_regs;
	void __iomem *phy_bias_regs;
	void __iomem *ss_regs;
	struct clk_bulk_data *hw_clks;
	int num_hw_clks;
	struct clk *axip_clk;
	struct phy *phy;
	struct pinctrl *pinctrl;
	struct pinctrl_state *te_on;
	struct pinctrl_state *te_off;
	int irq;

	struct mutex lock;
	spinlock_t slock;
	struct completion ph_wr_comp;
	struct completion pl_wr_comp;
	struct completion rd_comp;

	struct dsim_reg_config config;
	struct dsim_clks clks;
	bool enabled;
	bool te_active;	/* panel TE pin muxed to the HW TE function */
};

struct gs101_decon {
	struct device *dev;
	unsigned int id;
	struct drm_crtc crtc;
	struct drm_device *drm;

	void __iomem *regs;
	void __iomem *win_regs;
	void __iomem *sub_regs;
	void __iomem *wincon_regs;

	struct clk_bulk_data *clks;
	int num_clks;

	int irq_fs;
	int irq_fd;
	int irq_ext;

	spinlock_t slock;
	struct decon_config config;
	unsigned int win_mask;
	struct gs101_dpp *dpps[GS101_MAX_DPP];
	unsigned int dpp_cnt;
	bool enabled;
	bool vblank_enabled;
};

struct gs101_drm_priv {
	struct drm_device drm;
	struct gs101_decon *decon;
	struct gs101_dsim *dsim;
	struct gs101_dpp *dpps[GS101_MAX_DPP];
	unsigned int num_dpps;
};

extern struct platform_driver gs101_dpp_driver;
extern struct platform_driver gs101_dsim_driver;
extern struct platform_driver gs101_decon_driver;

int gs101_dpp_register_plane(struct gs101_dpp *dpp, struct drm_device *drm,
			     enum drm_plane_type type);
void gs101_dpp_update_plane(struct gs101_dpp *dpp,
			    const struct drm_plane_state *state,
			    const struct drm_display_mode *mode);
void gs101_dpp_disable_plane(struct gs101_dpp *dpp);
void gs101_decon_quiesce_bootloader(struct gs101_decon *decon);
void gs101_dsim_te_enable(struct gs101_dsim *dsim);
extern bool gs101_dsim_dbg;

#endif /* __GS101_DRM_DRV_H__ */
