// SPDX-License-Identifier: GPL-2.0-only
/*
 * Google GS101 MIPI-DSI Host (DSIM v3 / M4M4) DRM Bridge driver
 */

#include <linux/clk.h>
#include <linux/component.h>
#include <linux/delay.h>
#include <linux/interrupt.h>
#include <linux/iopoll.h>
#include <linux/module.h>
#include <linux/of.h>
#include <linux/of_address.h>
#include <linux/of_graph.h>
#include <linux/phy/phy.h>
#include <linux/pinctrl/consumer.h>
#include <linux/platform_device.h>

#include <drm/drm_atomic_helper.h>
#include <drm/drm_bridge.h>
#include <drm/drm_bridge_connector.h>
#include <drm/drm_encoder.h>
#include <drm/drm_mipi_dsi.h>
#include <drm/drm_modes.h>
#include <drm/drm_of.h>
#include <drm/drm_panel.h>
#include <video/mipi_display.h>

#include "cal/regs-dsim.h"
#include "gs101_drm_drv.h"

#define GS101_DSIM_XFER_TIMEOUT_MS	200

/*
 * #27: the first DCS packet after set_tear_on in the panel init sequence stuck in the PH
 * FIFO with LINK_STATUS1.CMD_LOCK=1 while DECON was not running yet. te_defer keeps the
 * panel TE pin muxed off until DECON starts (CRTC flush). Tested 2026-12-19 with
 * te_defer=1: CMD_LOCK still rose right after set_tear_on with the pin muxed off, so a
 * TE pulse is not what locks the SFR path. Kept as an opt-in diagnostic knob; dsim_dbg
 * logs the link/lock state around every transfer.
 */
static bool te_defer;
module_param(te_defer, bool, 0644);
MODULE_PARM_DESC(te_defer, "Mux the panel TE pin only once DECON starts (diagnostic, default: N)");

/*
 * #27 run 3: the bootloader leaves the primary TE pin (gpp0-3) at function 0x2 and the
 * panel TE toggles at 60 Hz there; after our modeset with the DT hw_te_on state (EINT,
 * 0xf) the pin showed no edges. te_func >= 0 overrides the TE-on mux of gpp0-3 with a
 * raw GPIO CON function value (e.g. 2) written directly to the gs101 PERIC0 pinctrl
 * block, since the DT is part of the boot image. Diagnostic only, default -1 (use DT).
 */
#define GS101_PERIC0_GPP0_CON	0x10840000
#define GS101_TE_PRI_PIN	3
static int te_func = -1;
module_param(te_func, int, 0444);
MODULE_PARM_DESC(te_func, "Raw gpp0-3 function for TE on (diagnostic, -1 = DT hw_te_on state)");

bool gs101_dsim_dbg;
module_param_named(dsim_dbg, gs101_dsim_dbg, bool, 0644);
MODULE_PARM_DESC(dsim_dbg, "Log DSIM link/lock state around every DSI transfer (default: N)");

static const char *gs101_dsim_te_state(struct gs101_dsim *dsim)
{
	return dsim->te_active ? "on" : "off";
}

/*
 * #27 run 5: run 4 suggests that HS DCS packets do not reach the panel while LP ones do,
 * although downstream sends everything in HS. dsim_regsnap=1 dumps the DSIM link SFRs and
 * the D-PHY bias/PLL/MC/MD ranges that the downstream SFR dump reads, at DSIM power on,
 * right after the clocks are enabled and before phy_power_on/dsim_reg_init (i.e. the
 * bootloader configuration on the first power on), and again after dsim_reg_start, so
 * the HS PLL/timing setup can be diffed against the bootloader's. Read-only.
 */
static bool dsim_regsnap;
module_param(dsim_regsnap, bool, 0444);
MODULE_PARM_DESC(dsim_regsnap, "Dump raw DSIM/D-PHY registers before and after DSIM init (diagnostic, default: N)");

/*
 * #27 run 6f: opt-in bitmask to align the four non-PHY DSIM link SFR diffs with the
 * bootloader (0 = unchanged cand27j behavior):
 *   bit 0 (0x1): DSIM_CONFIG.EOTP_EN = 1 (0x04887cff vs 0x04887c7f)
 *   bit 1 (0x2): DSIM_SFR_CTRL = 0x3 (SHADOW_REG_READ_EN | SHADOW_EN, pre-3c90eaf5b)
 *   bit 2 (0x4): DSIM_UNDERRUN_CTRL = 0x1f09 (7945 vs 0)
 *   bit 3 (0x8): DSIM_CMD_TE_CTRL0/1 = 0x56 / 0x33eb3b26 (vs 0x1c / 0x34073c3e)
 */
static unsigned int dsim_bl_sfr;
module_param(dsim_bl_sfr, uint, 0444);
MODULE_PARM_DESC(dsim_bl_sfr, "Align non-PHY DSIM link SFRs with bootloader bitmask (0x1=eotp 0x2=shadow 0x4=underrun 0x8=te_ctrl, default: 0)");

static void gs101_dsim_regsnap_block(struct gs101_dsim *dsim, const char *tag,
				     const char *blk, void __iomem *base, u32 start, u32 size)
{
	u32 off, end = start + size;

	if (IS_ERR_OR_NULL(base))
		return;
	for (off = start; off < end; off += 16)
		dev_info(dsim->dev, "regsnap[%s] %s+%03x: %08x %08x %08x %08x\n",
			 tag, blk, off, readl(base + off),
			 off + 4 < end ? readl(base + off + 4) : 0,
			 off + 8 < end ? readl(base + off + 8) : 0,
			 off + 12 < end ? readl(base + off + 12) : 0);
}

/* ranges as in the downstream __dsim_dump()/__dphy_dump() (cal/dsim_reg.c) */
static const struct { u16 start, size; } gs101_dphy_snap[] = {
	{ 0x000, 0x44 }, { 0x200, 0x48 }, { 0x2e0, 0x10 },
	{ 0x300, 0x70 }, { 0x3e0, 0x40 }, { 0x400, 0x70 }, { 0x4c0, 0x40 },
	{ 0x500, 0x70 }, { 0x5c0, 0x40 }, { 0x600, 0x48 }, { 0x6c0, 0x20 },
};

static void gs101_dsim_regsnap(struct gs101_dsim *dsim, const char *tag)
{
	unsigned int i;

	if (!dsim_regsnap)
		return;
	gs101_dsim_regsnap_block(dsim, tag, "dsi", dsim->regs, 0, 0x124);
	gs101_dsim_regsnap_block(dsim, tag, "bias", dsim->phy_bias_regs, 0, 0x14);
	for (i = 0; i < ARRAY_SIZE(gs101_dphy_snap); i++)
		gs101_dsim_regsnap_block(dsim, tag, "dphy", dsim->phy_regs,
					 gs101_dphy_snap[i].start, gs101_dphy_snap[i].size);
}

static void gs101_dsim_dump(struct gs101_dsim *dsim, const char *tag)
{
	void __iomem *r = dsim->regs;

	dev_info(dsim->dev,
		 "dump[%s] te=%s ls0=%#x ls1=%#x ls2=%#x ls3=%#x mipi=%#x dphy=%#x clk=%#x esc=%#x cfg=%#x int=%#x msk=%#x fifo=%#x cmdcfg=%#x te0=%#x te1=%#x cmdst=%#x opt=%#x\n",
		 tag, gs101_dsim_te_state(dsim),
		 readl(r + DSIM_LINK_STATUS0), readl(r + DSIM_LINK_STATUS1),
		 readl(r + DSIM_LINK_STATUS2), readl(r + DSIM_LINK_STATUS3),
		 readl(r + DSIM_MIPI_STATUS), readl(r + DSIM_DPHY_STATUS),
		 readl(r + DSIM_CLK_CTRL), readl(r + DSIM_ESCMODE),
		 readl(r + DSIM_CONFIG), readl(r + DSIM_INTSRC),
		 readl(r + DSIM_INTMSK), readl(r + DSIM_FIFOCTRL),
		 readl(r + DSIM_CMD_CONFIG), readl(r + DSIM_CMD_TE_CTRL0),
		 readl(r + DSIM_CMD_TE_CTRL1), readl(r + DSIM_CMD_STATUS),
		 readl(r + DSIM_OPTION_SUITE));
}

/*
 * Count rising edges of MIPI_STATUS.TE (polled every 20 us) and CMD_LOCK samples.
 * Unverified whether MIPI_STATUS.TE follows the TE pin (it stayed 0 in every sample on
 * 2026-12-19, also with the pin muxed on); treat te_edges=0 as inconclusive.
 */
static void gs101_dsim_sample_te(struct gs101_dsim *dsim, const char *tag,
				 unsigned int ms)
{
	unsigned int i, n = ms * 50, edges = 0, high = 0, locked = 0;
	u32 prev = readl(dsim->regs + DSIM_MIPI_STATUS) & DSIM_MIPI_STATUS_TE;

	for (i = 0; i < n; i++) {
		u32 cur;

		udelay(20);
		cur = readl(dsim->regs + DSIM_MIPI_STATUS) & DSIM_MIPI_STATUS_TE;
		if (cur && !prev)
			edges++;
		if (cur)
			high++;
		if (DSIM_LINK_STATUS1_CMD_LOCK_STATUS_GET(readl(dsim->regs + DSIM_LINK_STATUS1)))
			locked++;
		prev = cur;
	}
	dev_info(dsim->dev, "te[%s] te=%s %u ms: te_edges=%u te_high=%u/%u cmd_lock=%u/%u\n",
		 tag, gs101_dsim_te_state(dsim), ms, edges, high, n, locked, n);
}

static void gs101_dsim_select_te(struct gs101_dsim *dsim, bool on)
{
	struct pinctrl_state *st = on ? dsim->te_on : dsim->te_off;

	if (on && te_func >= 0 && te_func <= 0xf) {
		void __iomem *con = ioremap(GS101_PERIC0_GPP0_CON, 4);
		u32 old, val, sh = GS101_TE_PRI_PIN * 4;

		if (con) {
			old = readl(con);
			val = (old & ~(0xfU << sh)) | ((u32)te_func << sh);
			writel(val, con);
			dev_info(dsim->dev, "te_func: gpp0 CON %#x -> %#x (gpp0-3 func %#x)\n",
				 old, readl(con), te_func);
			iounmap(con);
		}
	} else if (dsim->pinctrl && !IS_ERR_OR_NULL(st)) {
		pinctrl_select_state(dsim->pinctrl, st);
	}
	dsim->te_active = on;
}

/*
 * Called by DECON right before it starts in command mode (CRTC atomic_flush), i.e.
 * after the panel bridge prepare/enable sent the init sequence. Serialised with
 * gs101_dsim_host_transfer() by dsim->lock so the TE source never changes while a
 * packet is in flight.
 */
void gs101_dsim_te_enable(struct gs101_dsim *dsim)
{
	if (!dsim)
		return;

	mutex_lock(&dsim->lock);
	if (dsim->enabled && !dsim->te_active) {
		gs101_dsim_select_te(dsim, true);
		if (gs101_dsim_dbg) {
			gs101_dsim_dump(dsim, "te_enable");
			gs101_dsim_sample_te(dsim, "te_enable", 50);
		}
	}
	mutex_unlock(&dsim->lock);
}

static inline struct gs101_dsim *host_to_dsim(struct mipi_dsi_host *host)
{
	return container_of(host, struct gs101_dsim, dsi_host);
}

static inline struct gs101_dsim *bridge_to_dsim(struct drm_bridge *bridge)
{
	return container_of(bridge, struct gs101_dsim, bridge);
}

static irqreturn_t gs101_dsim_irq(int irq, void *dev_id)
{
	struct gs101_dsim *dsim = dev_id;
	u32 int_src;

	spin_lock(&dsim->slock);
	if (!dsim->enabled) {
		spin_unlock(&dsim->slock);
		return IRQ_HANDLED;
	}

	int_src = dsim_reg_get_int_and_clear(dsim->id);
	if (int_src & DSIM_INTSRC_SFR_PH_FIFO_EMPTY)
		complete(&dsim->ph_wr_comp);
	if (int_src & DSIM_INTSRC_SFR_PL_FIFO_EMPTY)
		complete(&dsim->pl_wr_comp);
	if (int_src & DSIM_INTSRC_RX_DATA_DONE)
		complete(&dsim->rd_comp);

	spin_unlock(&dsim->slock);
	return IRQ_HANDLED;
}

static void gs101_dsim_configure_default(struct gs101_dsim *dsim,
					 const struct drm_display_mode *mode)
{
	struct dsim_reg_config *cfg = &dsim->config;
	int hfp = max_t(int, mode->hsync_start - mode->hdisplay, 1);
	int hsa = max_t(int, mode->hsync_end - mode->hsync_start, 1);
	int hbp = max_t(int, mode->htotal - mode->hsync_end, 1);
	int vfp = max_t(int, mode->vsync_start - mode->vdisplay, 1);
	int vsa = max_t(int, mode->vsync_end - mode->vsync_start, 1);
	int vbp = max_t(int, mode->vtotal - mode->vsync_end, 1);

	cfg->mode = DSIM_COMMAND_MODE;
	cfg->ddi_type = TYPE_OF_NORMAL_DDI;
	cfg->bpp = 24;

	cfg->p_timing.hactive = mode->hdisplay;
	cfg->p_timing.hfp = hfp;
	cfg->p_timing.hsa = hsa;
	cfg->p_timing.hbp = hbp;
	cfg->p_timing.vactive = mode->vdisplay;
	cfg->p_timing.vfp = vfp;
	cfg->p_timing.vsa = vsa;
	cfg->p_timing.vbp = vbp;
	cfg->p_timing.vrefresh = drm_mode_vrefresh(mode) ?: 60;

	/* Pixel 6 Pro (Raven) verified 1346 Mbps PMSK for 1440x3120 & 1080x2340 */
	cfg->dphy_pms.p = 0x2;
	cfg->dphy_pms.m = 0xdb;
	cfg->dphy_pms.s = 0x2;
	cfg->dphy_pms.k = 0x1355;

	dsim->clks.hs_clk = 1346;
	dsim->clks.esc_clk = 20;
	cfg->bl_sfr_mask = dsim_bl_sfr;
	cfg->cmd_underrun_cnt[0] = (dsim_bl_sfr & DSIM_BL_SFR_UNDERRUN) ? 0x1f09 : 0;
}

static void gs101_dsim_put_axip_clk(void *data)
{
	clk_put(data);
}

static int gs101_dsim_power_on(struct gs101_dsim *dsim)
{
	int ret;

	mutex_lock(&dsim->lock);
	if (dsim->enabled) {
		mutex_unlock(&dsim->lock);
		return 0;
	}

	if (dsim->axip_clk) {
		ret = clk_prepare_enable(dsim->axip_clk);
		if (ret) {
			dev_err(dsim->dev, "axip_clk prepare_enable failed: %d\n", ret);
			mutex_unlock(&dsim->lock);
			return ret;
		}
	}

	if (dsim->hw_clks && dsim->num_hw_clks > 0) {
		ret = clk_bulk_prepare_enable(dsim->num_hw_clks, dsim->hw_clks);
		if (ret) {
			dev_err(dsim->dev, "clk_bulk_prepare_enable failed: %d\n", ret);
			if (dsim->axip_clk)
				clk_disable_unprepare(dsim->axip_clk);
			mutex_unlock(&dsim->lock);
			return ret;
		}
	}

	gs101_dsim_regsnap(dsim, "pre_init");
	gs101_dsim_select_te(dsim, !te_defer);

	if (dsim->phy) {
		ret = phy_power_on(dsim->phy);
		if (ret) {
			if (dsim->hw_clks && dsim->num_hw_clks > 0)
				clk_bulk_disable_unprepare(dsim->num_hw_clks, dsim->hw_clks);
			if (dsim->axip_clk)
				clk_disable_unprepare(dsim->axip_clk);
			mutex_unlock(&dsim->lock);
			return ret;
		}
	}

	if (dsim->config.bl_sfr_mask)
		dev_info(dsim->dev,
			 "dsim_bl_sfr: mask=%#x (eotp=%d shadow=%d underrun=%d te_ctrl=%d)\n",
			 dsim->config.bl_sfr_mask,
			 !!(dsim->config.bl_sfr_mask & DSIM_BL_SFR_EOTP),
			 !!(dsim->config.bl_sfr_mask & DSIM_BL_SFR_SHADOW),
			 !!(dsim->config.bl_sfr_mask & DSIM_BL_SFR_UNDERRUN),
			 !!(dsim->config.bl_sfr_mask & DSIM_BL_SFR_TE_CTRL));
	dsim_reg_init(dsim->id, &dsim->config, &dsim->clks, true);
	dsim_reg_start(dsim->id);
	gs101_dsim_regsnap(dsim, "post_init");
	WRITE_ONCE(dsim->enabled, true);
	enable_irq(dsim->irq);
	if (gs101_dsim_dbg)
		gs101_dsim_dump(dsim, "power_on");
	mutex_unlock(&dsim->lock);
	return 0;
}

static void gs101_dsim_power_off(struct gs101_dsim *dsim)
{
	unsigned long flags;
	u32 lanes;

	mutex_lock(&dsim->lock);
	if (!dsim->enabled) {
		mutex_unlock(&dsim->lock);
		return;
	}

	lanes = (1U << (dsim->config.data_lane_cnt + 1)) - 1;
	dsim_reg_stop(dsim->id, lanes);
	disable_irq(dsim->irq);

	spin_lock_irqsave(&dsim->slock, flags);
	WRITE_ONCE(dsim->enabled, false);
	spin_unlock_irqrestore(&dsim->slock, flags);

	if (dsim->phy)
		phy_power_off(dsim->phy);

	gs101_dsim_select_te(dsim, false);

	if (dsim->hw_clks && dsim->num_hw_clks > 0)
		clk_bulk_disable_unprepare(dsim->num_hw_clks, dsim->hw_clks);

	if (dsim->axip_clk)
		clk_disable_unprepare(dsim->axip_clk);

	mutex_unlock(&dsim->lock);
}

/*
 * Read the peripheral response after a BTA (#27: verify that the panel acts on the command
 * stream). Called with dsim->lock held once the read request header has left the PH FIFO.
 * RX FIFO word: [7:0] data ID, [15:8] data0 / WC low, [23:16] data1 / WC high.
 */
static ssize_t gs101_dsim_read_rx(struct gs101_dsim *dsim, const struct mipi_dsi_msg *msg)
{
	u8 *buf = msg->rx_buf;
	size_t n = 0, wc;
	u32 hdr, val;
	u8 type;

	if (!wait_for_completion_timeout(&dsim->rd_comp,
					 msecs_to_jiffies(GS101_DSIM_XFER_TIMEOUT_MS)) &&
	    dsim_reg_rx_fifo_is_empty(dsim->id)) {
		dev_err_ratelimited(dsim->dev,
				    "rx timeout (cmd=%#04x): ls1=%#x int=%#x fifo=%#x\n",
				    msg->tx_len ? ((const u8 *)msg->tx_buf)[0] : 0,
				    readl(dsim->regs + DSIM_LINK_STATUS1),
				    readl(dsim->regs + DSIM_INTSRC),
				    readl(dsim->regs + DSIM_FIFOCTRL));
		return -ETIMEDOUT;
	}

	hdr = dsim_reg_get_rx_fifo(dsim->id);
	type = hdr & 0xff;
	switch (type) {
	case MIPI_DSI_RX_ACKNOWLEDGE_AND_ERROR_REPORT:
		dev_err(dsim->dev, "rx ack+error report %#06x\n", (hdr >> 8) & 0xffff);
		return -EIO;
	case MIPI_DSI_RX_DCS_SHORT_READ_RESPONSE_1BYTE:
	case MIPI_DSI_RX_GENERIC_SHORT_READ_RESPONSE_1BYTE:
		wc = 1;
		break;
	case MIPI_DSI_RX_DCS_SHORT_READ_RESPONSE_2BYTE:
	case MIPI_DSI_RX_GENERIC_SHORT_READ_RESPONSE_2BYTE:
		wc = 2;
		break;
	case MIPI_DSI_RX_DCS_LONG_READ_RESPONSE:
	case MIPI_DSI_RX_GENERIC_LONG_READ_RESPONSE:
		wc = (hdr >> 8) & 0xffff;
		while (n < wc && !dsim_reg_rx_fifo_is_empty(dsim->id)) {
			val = dsim_reg_get_rx_fifo(dsim->id);
			for (int i = 0; i < 4 && n < wc; i++, n++)
				if (n < msg->rx_len)
					buf[n] = val >> (8 * i);
		}
		goto out;
	default:
		dev_err(dsim->dev, "rx unknown data type %#04x (word %#x)\n", type, hdr);
		return -EPROTO;
	}

	for (n = 0; n < wc; n++)
		if (n < msg->rx_len)
			buf[n] = hdr >> (8 * (n + 1));
out:
	/* drop anything left (e.g. a trailing ack) */
	for (int i = 0; i < 64 && !dsim_reg_rx_fifo_is_empty(dsim->id); i++)
		dsim_reg_get_rx_fifo(dsim->id);

	if (gs101_dsim_dbg)
		dev_info(dsim->dev, "rx cmd=%#04x type=%#04x wc=%zu data0=%#04x\n",
			 msg->tx_len ? ((const u8 *)msg->tx_buf)[0] : 0, type, wc,
			 msg->rx_len ? buf[0] : 0);
	return min(n, msg->rx_len);
}

static ssize_t gs101_dsim_host_transfer(struct mipi_dsi_host *host,
					const struct mipi_dsi_msg *msg)
{
	struct gs101_dsim *dsim = host_to_dsim(host);
	struct mipi_dsi_packet packet;
	const u8 *p;
	size_t remain;
	u32 val;
	int ret;

	ret = mipi_dsi_create_packet(&packet, msg);
	if (ret)
		return ret;

	mutex_lock(&dsim->lock);

	if (dsim->unbinding || !dsim->panel_attached) {
		mutex_unlock(&dsim->lock);
		return -ENODEV;
	}

	if (!dsim->enabled) {
		mutex_unlock(&dsim->lock);
		return -ESHUTDOWN;
	}

	/* Allow any in-flight command-mode frame transfer to finish before DCS */
	readl_poll_timeout(dsim->regs + DSIM_MIPI_STATUS, val,
			   !(val & DSIM_MIPI_STATUS_FRM_PROCESSING),
			   100, 50000);

	dsim_reg_set_cmd_transfer_mode(dsim->id,
				       !!(msg->flags & MIPI_DSI_MSG_USE_LPM));

	dsim_reg_clear_int(dsim->id,
			   DSIM_INTSRC_SFR_PH_FIFO_EMPTY |
			   DSIM_INTSRC_SFR_PL_FIFO_EMPTY |
			   DSIM_INTSRC_RX_DATA_DONE);

	reinit_completion(&dsim->ph_wr_comp);
	reinit_completion(&dsim->pl_wr_comp);
	reinit_completion(&dsim->rd_comp);
	if (msg->rx_len)
		while (!dsim_reg_rx_fifo_is_empty(dsim->id))
			dsim_reg_get_rx_fifo(dsim->id);

	p = packet.payload;
	remain = packet.payload_length;
	while (remain >= 4) {
		val = p[0] | (p[1] << 8) | (p[2] << 16) | (p[3] << 24);
		dsim_reg_wr_tx_payload(dsim->id, val);
		p += 4;
		remain -= 4;
	}
	if (remain) {
		val = 0;
		for (size_t i = 0; i < remain; i++)
			val |= p[i] << (8 * i);
		dsim_reg_wr_tx_payload(dsim->id, val);
	}

	if (gs101_dsim_dbg)
		dev_info(dsim->dev,
			 "tx pre  type=%#04x len=%zu d0=%#04x te=%s ls1=%#x mipi=%#x dphy=%#x fifo=%#x int=%#x\n",
			 msg->type, msg->tx_len,
			 msg->tx_len ? ((const u8 *)msg->tx_buf)[0] : 0,
			 gs101_dsim_te_state(dsim),
			 readl(dsim->regs + DSIM_LINK_STATUS1),
			 readl(dsim->regs + DSIM_MIPI_STATUS),
			 readl(dsim->regs + DSIM_DPHY_STATUS),
			 readl(dsim->regs + DSIM_FIFOCTRL),
			 readl(dsim->regs + DSIM_INTSRC));

	dsim_reg_wr_tx_header(dsim->id, packet.header[0], packet.header[1],
			      packet.header[2], !!(msg->rx_len > 0));

	if (!wait_for_completion_timeout(&dsim->ph_wr_comp,
					 msecs_to_jiffies(GS101_DSIM_XFER_TIMEOUT_MS))) {
		/* Poll fallback in case FIFO empty completed before interrupt */
		ret = readl_poll_timeout_atomic(dsim->regs + DSIM_FIFOCTRL, val,
						val & DSIM_FIFOCTRL_EMPTY_PH_SFR,
						10, 5000);
		if (ret) {
			gs101_dsim_dump(dsim, "ph_timeout");
			gs101_dsim_sample_te(dsim, "ph_timeout", 50);
			gs101_dsim_dump(dsim, "ph_timeout+50ms");
			dev_err_ratelimited(dsim->dev,
					    "dsim%u ph timeout (type=0x%02x len=%zu): ls1=0x%x mipi=0x%x dphy=0x%x cfg=0x%x int=0x%x fifo=0x%x cmd=0x%x\n",
					    dsim->id, msg->type, msg->tx_len,
					    readl(dsim->regs + DSIM_LINK_STATUS1),
					    readl(dsim->regs + DSIM_MIPI_STATUS),
					    readl(dsim->regs + DSIM_DPHY_STATUS),
					    readl(dsim->regs + DSIM_CONFIG),
					    readl(dsim->regs + DSIM_INTSRC),
					    readl(dsim->regs + DSIM_FIFOCTRL),
					    readl(dsim->regs + DSIM_CMD_STATUS));
			mutex_unlock(&dsim->lock);
			return -ETIMEDOUT;
		}
	}

	if (packet.payload_length > 0 &&
	    !wait_for_completion_timeout(&dsim->pl_wr_comp,
					 msecs_to_jiffies(GS101_DSIM_XFER_TIMEOUT_MS))) {
		ret = readl_poll_timeout_atomic(dsim->regs + DSIM_FIFOCTRL, val,
						val & DSIM_FIFOCTRL_EMPTY_PL_SFR,
						10, 5000);
		if (ret) {
			dev_err_ratelimited(dsim->dev,
					    "dsim%u pl timeout (type=0x%02x len=%zu): mipi=0x%x fifo=0x%x cmd=0x%x\n",
					    dsim->id, msg->type, msg->tx_len,
					    readl(dsim->regs + DSIM_MIPI_STATUS),
					    readl(dsim->regs + DSIM_FIFOCTRL),
					    readl(dsim->regs + DSIM_CMD_STATUS));
			mutex_unlock(&dsim->lock);
			return -ETIMEDOUT;
		}
	}

	if (gs101_dsim_dbg)
		dev_info(dsim->dev, "tx done type=%#04x ls1=%#x fifo=%#x int=%#x\n",
			 msg->type, readl(dsim->regs + DSIM_LINK_STATUS1),
			 readl(dsim->regs + DSIM_FIFOCTRL),
			 readl(dsim->regs + DSIM_INTSRC));

	if (msg->rx_len && msg->rx_buf) {
		ssize_t rx = gs101_dsim_read_rx(dsim, msg);

		mutex_unlock(&dsim->lock);
		return rx;
	}

	mutex_unlock(&dsim->lock);
	return msg->tx_len;
}

static int gs101_dsim_host_attach(struct mipi_dsi_host *host,
				  struct mipi_dsi_device *device)
{
	struct gs101_dsim *dsim = host_to_dsim(host);

	mutex_lock(&dsim->lock);
	dsim->config.data_lane_cnt = device->lanes ?: 4;
	dsim->config.no_eot_packet = !!(device->mode_flags & MIPI_DSI_MODE_NO_EOT_PACKET);
	if (device->dsc) {
		dsim->config.dsc.enabled = true;
		dsim->config.dsc.dsc_count = 2;
		dsim->config.dsc.slice_count = device->dsc->slice_count ?: 2;
		dsim->config.dsc.slice_width = device->dsc->slice_width ?: 720;
		dsim->config.dsc.slice_height = device->dsc->slice_height ?: 52;
		dsim->config.dsc.cfg = device->dsc;
	}
	dsim->panel_attached = true;
	mutex_unlock(&dsim->lock);

	return 0;
}

static int gs101_dsim_host_detach(struct mipi_dsi_host *host,
				  struct mipi_dsi_device *device)
{
	struct gs101_dsim *dsim = host_to_dsim(host);

	mutex_lock(&dsim->lock);
	dsim->panel_attached = false;
	mutex_unlock(&dsim->lock);

	return 0;
}

static const struct mipi_dsi_host_ops gs101_dsim_host_ops = {
	.attach = gs101_dsim_host_attach,
	.detach = gs101_dsim_host_detach,
	.transfer = gs101_dsim_host_transfer,
};

static int gs101_dsim_bridge_attach(struct drm_bridge *bridge,
				    struct drm_encoder *encoder,
				    enum drm_bridge_attach_flags flags)
{
	struct gs101_dsim *dsim = bridge_to_dsim(bridge);

	if (!dsim->panel_bridge)
		return -ENODEV;

	return drm_bridge_attach(encoder, dsim->panel_bridge, bridge, flags);
}

static void gs101_dsim_bridge_mode_set(struct drm_bridge *bridge,
				       const struct drm_display_mode *mode,
				       const struct drm_display_mode *adjusted_mode)
{
	struct gs101_dsim *dsim = bridge_to_dsim(bridge);

	gs101_dsim_configure_default(dsim, adjusted_mode);
}

static void gs101_dsim_bridge_pre_enable(struct drm_bridge *bridge,
					 struct drm_atomic_commit *state)
{
	struct gs101_dsim *dsim = bridge_to_dsim(bridge);

	gs101_dsim_power_on(dsim);
}

static void gs101_dsim_bridge_post_disable(struct drm_bridge *bridge,
					   struct drm_atomic_commit *state)
{
	struct gs101_dsim *dsim = bridge_to_dsim(bridge);

	gs101_dsim_power_off(dsim);
}

static const struct drm_bridge_funcs gs101_dsim_bridge_funcs = {
	.atomic_duplicate_state = drm_atomic_helper_bridge_duplicate_state,
	.atomic_destroy_state = drm_atomic_helper_bridge_destroy_state,
	.atomic_create_state = drm_atomic_helper_bridge_create_state,
	.attach = gs101_dsim_bridge_attach,
	.mode_set = gs101_dsim_bridge_mode_set,
	.atomic_pre_enable = gs101_dsim_bridge_pre_enable,
	.atomic_post_disable = gs101_dsim_bridge_post_disable,
};

static const struct drm_encoder_funcs gs101_dsim_encoder_funcs = {
	.destroy = drm_encoder_cleanup,
};

static int gs101_dsim_bind(struct device *dev, struct device *master, void *data)
{
	struct gs101_dsim *dsim = dev_get_drvdata(dev);
	struct drm_device *drm = data;
	struct gs101_drm_priv *priv = container_of(drm, struct gs101_drm_priv, drm);
	struct drm_connector *connector;
	struct drm_panel *panel = NULL;
	struct module *panel_owner = NULL;
	int ret;

	mutex_lock(&dsim->lock);
	dsim->unbinding = false;
	mutex_unlock(&dsim->lock);
	dsim->panel = NULL;
	dsim->panel_owner = NULL;
	dsim->panel_bridge = NULL;

	ret = drm_of_find_panel_or_bridge(dev->of_node, 1, 0, &panel,
					  &dsim->panel_bridge);
	if (ret) {
		/* Fall back to direct DSI child node when port graph isn't used */
		struct device_node *child;

		for_each_available_child_of_node(dev->of_node, child) {
			panel = of_drm_find_panel(child);
			if (!IS_ERR(panel)) {
				of_node_put(child);
				ret = 0;
				break;
			}
			ret = PTR_ERR(panel);
			panel = NULL;
		}
		if (ret)
			return ret;
	}

	if (panel) {
		if (panel->dev && panel->dev->driver && panel->dev->driver->owner) {
			panel_owner = panel->dev->driver->owner;
			if (!try_module_get(panel_owner)) {
				drm_panel_put(panel);
				return -ENODEV;
			}
		}

		dsim->panel_bridge = devm_drm_panel_bridge_add(dev, panel);
		if (IS_ERR(dsim->panel_bridge)) {
			ret = PTR_ERR(dsim->panel_bridge);
			dsim->panel_bridge = NULL;
			if (panel_owner)
				module_put(panel_owner);
			drm_panel_put(panel);
			return ret;
		}

		/*
		 * Keep an explicit drm_panel reference across the DSIM bind
		 * lifetime and release the lookup reference from of_drm_find_panel().
		 */
		dsim->panel = drm_panel_get(panel);
		dsim->panel_owner = panel_owner;
		drm_panel_put(panel);
	}

	dsim->encoder.possible_crtcs = BIT(0);
	ret = drm_encoder_init(drm, &dsim->encoder, &gs101_dsim_encoder_funcs,
			       DRM_MODE_ENCODER_DSI, "gs101-dsi-%u", dsim->id);
	if (ret)
		goto err_put_panel;

	ret = drm_bridge_attach(&dsim->encoder, &dsim->bridge, NULL,
				DRM_BRIDGE_ATTACH_NO_CONNECTOR);
	if (ret)
		goto err_encoder_cleanup;

	connector = drm_bridge_connector_init(drm, &dsim->encoder);
	if (IS_ERR(connector)) {
		ret = PTR_ERR(connector);
		goto err_encoder_cleanup;
	}

	drm_connector_attach_encoder(connector, &dsim->encoder);
	priv->dsim = dsim;

	return 0;

err_encoder_cleanup:
	drm_encoder_cleanup(&dsim->encoder);
err_put_panel:
	if (dsim->panel) {
		drm_panel_put(dsim->panel);
		dsim->panel = NULL;
	}
	if (dsim->panel_owner) {
		module_put(dsim->panel_owner);
		dsim->panel_owner = NULL;
	}
	return ret;
}

static void gs101_dsim_unbind(struct device *dev, struct device *master, void *data)
{
	struct gs101_dsim *dsim = dev_get_drvdata(dev);
	struct drm_device *drm = data;
	struct gs101_drm_priv *priv = container_of(drm, struct gs101_drm_priv, drm);

	mutex_lock(&dsim->lock);
	dsim->unbinding = true;
	mutex_unlock(&dsim->lock);

	gs101_dsim_power_off(dsim);
	priv->dsim = NULL;

	if (dsim->panel) {
		drm_panel_put(dsim->panel);
		dsim->panel = NULL;
	}
	if (dsim->panel_owner) {
		module_put(dsim->panel_owner);
		dsim->panel_owner = NULL;
	}
}

static const struct component_ops gs101_dsim_comp_ops = {
	.bind = gs101_dsim_bind,
	.unbind = gs101_dsim_unbind,
};

static int gs101_dsim_probe(struct platform_device *pdev)
{
	struct device *dev = &pdev->dev;
	struct device_node *sys_np;
	struct gs101_dsim *dsim;
	struct resource *mem_res, sys_res;
	int ret;

	dsim = devm_drm_bridge_alloc(dev, struct gs101_dsim, bridge,
				     &gs101_dsim_bridge_funcs);
	if (IS_ERR(dsim))
		return PTR_ERR(dsim);

	dsim->dev = dev;
	of_property_read_u32(dev->of_node, "dsim,id", &dsim->id);
	if (dsim->id >= MAX_DSI_CNT)
		return -EINVAL;

	mutex_init(&dsim->lock);
	spin_lock_init(&dsim->slock);
	init_completion(&dsim->ph_wr_comp);
	init_completion(&dsim->pl_wr_comp);
	init_completion(&dsim->rd_comp);

	mem_res = platform_get_resource_byname(pdev, IORESOURCE_MEM, "dsi");
	if (!mem_res)
		return -EINVAL;
	dsim->regs = devm_ioremap_resource(dev, mem_res);
	if (IS_ERR(dsim->regs))
		return PTR_ERR(dsim->regs);
	dsim_regs_desc_init(dsim->regs, mem_res->start, "dsi", REGS_DSIM_DSI, dsim->id);

	mem_res = platform_get_resource_byname(pdev, IORESOURCE_MEM, "dphy");
	if (!mem_res)
		return -EINVAL;
	dsim->phy_regs = devm_ioremap_resource(dev, mem_res);
	if (IS_ERR(dsim->phy_regs))
		return PTR_ERR(dsim->phy_regs);
	dsim_regs_desc_init(dsim->phy_regs, mem_res->start, "dphy", REGS_DSIM_PHY, dsim->id);

	mem_res = platform_get_resource_byname(pdev, IORESOURCE_MEM, "dphy-extra");
	if (!mem_res)
		return -EINVAL;
	dsim->phy_bias_regs = devm_ioremap_resource(dev, mem_res);
	if (IS_ERR(dsim->phy_bias_regs))
		return PTR_ERR(dsim->phy_bias_regs);
	dsim_regs_desc_init(dsim->phy_bias_regs, mem_res->start, "dphy-extra",
			    REGS_DSIM_PHY_BIAS, dsim->id);

	sys_np = of_find_compatible_node(NULL, NULL, "google,gs101-dpu-sysreg");
	if (!sys_np) {
		dev_err(dev, "missing google,gs101-dpu-sysreg node\n");
		return -ENODEV;
	}
	ret = of_address_to_resource(sys_np, 0, &sys_res);
	of_node_put(sys_np);
	if (ret)
		return ret;
	dsim->ss_regs = devm_ioremap(dev, sys_res.start, resource_size(&sys_res));
	if (!dsim->ss_regs)
		return -ENOMEM;
	dsim_regs_desc_init(dsim->ss_regs, sys_res.start, "sys", REGS_DSIM_SYS, dsim->id);

	dsim->num_hw_clks = devm_clk_bulk_get_all(dev, &dsim->hw_clks);
	if (dsim->num_hw_clks < 0)
		dsim->num_hw_clks = 0;

	/*
	 * Ensure DPU APB bridge clock stays active through post_disable()
	 * even if booting with an older DTB where dsi0 omits the "axip" clock.
	 */
	if (of_property_match_string(dev->of_node, "clock-names", "axip") < 0) {
		struct device_node *decon_np =
			of_find_compatible_node(NULL, NULL, "samsung,exynos-decon");

		if (decon_np) {
			struct clk *axip = of_clk_get_by_name(decon_np, "axip");

			of_node_put(decon_np);
			if (!IS_ERR(axip)) {
				ret = devm_add_action_or_reset(dev,
							       gs101_dsim_put_axip_clk,
							       axip);
				if (ret)
					return ret;
				dsim->axip_clk = axip;
			}
		}
	}

	dsim->phy = devm_phy_optional_get(dev, "dsim_dphy");
	if (IS_ERR(dsim->phy))
		return PTR_ERR(dsim->phy);

	dsim->pinctrl = devm_pinctrl_get(dev);
	if (!IS_ERR(dsim->pinctrl)) {
		dsim->te_on = pinctrl_lookup_state(dsim->pinctrl, "hw_te_on");
		dsim->te_off = pinctrl_lookup_state(dsim->pinctrl, "hw_te_off");
	} else {
		dsim->pinctrl = NULL;
	}

	dsim->irq = platform_get_irq_byname(pdev, "dsim");
	if (dsim->irq < 0)
		return dsim->irq;

	ret = devm_request_irq(dev, dsim->irq, gs101_dsim_irq, IRQF_NO_AUTOEN,
			       dev_name(dev), dsim);
	if (ret)
		return ret;

	if (dsim->phy)
		phy_init(dsim->phy);

	dsim->config.data_lane_cnt = 4;
	dsim->config.dphy_pms.p = 0x2;
	dsim->config.dphy_pms.m = 0xdb;
	dsim->config.dphy_pms.s = 0x2;
	dsim->config.dphy_pms.k = 0x1355;
	dsim->clks.hs_clk = 1346;
	dsim->clks.esc_clk = 20;
	dsim->dsi_host.dev = dev;
	dsim->dsi_host.ops = &gs101_dsim_host_ops;

	ret = mipi_dsi_host_register(&dsim->dsi_host);
	if (ret)
		return ret;

	dsim->bridge.of_node = dev->of_node;
	ret = devm_drm_bridge_add(dev, &dsim->bridge);
	if (ret) {
		mipi_dsi_host_unregister(&dsim->dsi_host);
		return ret;
	}

	dev_set_drvdata(dev, dsim);
	ret = component_add(dev, &gs101_dsim_comp_ops);
	if (ret) {
		mipi_dsi_host_unregister(&dsim->dsi_host);
		return ret;
	}

	return 0;
}

static void gs101_dsim_remove(struct platform_device *pdev)
{
	struct gs101_dsim *dsim = dev_get_drvdata(&pdev->dev);

	component_del(&pdev->dev, &gs101_dsim_comp_ops);
	mipi_dsi_host_unregister(&dsim->dsi_host);
	if (dsim->phy)
		phy_exit(dsim->phy);
}

static const struct of_device_id gs101_dsim_of_match[] = {
	{ .compatible = "samsung,exynos-dsim" },
	{ /* sentinel */ }
};
MODULE_DEVICE_TABLE(of, gs101_dsim_of_match);

struct platform_driver gs101_dsim_driver = {
	.probe = gs101_dsim_probe,
	.remove = gs101_dsim_remove,
	.driver = {
		.name = "gs101-drm-dsim",
		.of_match_table = gs101_dsim_of_match,
	},
};
