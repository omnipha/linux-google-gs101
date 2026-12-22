// SPDX-License-Identifier: GPL-2.0-only
/*
 * MIPI-DSI based Samsung S6E3HC3 AMOLED command-mode panel driver
 *
 * Derived from Samsung/Google display-samsung s6e3hc3 panel sequences.
 * Copyright (c) 2020 Samsung Electronics Co., Ltd
 */

#include <linux/backlight.h>
#include <linux/delay.h>
#include <linux/gpio/consumer.h>
#include <linux/module.h>
#include <linux/moduleparam.h>
#include <linux/mutex.h>
#include <linux/of.h>
#include <linux/regulator/consumer.h>
#include <linux/sysfs.h>

#include <drm/display/drm_dsc.h>
#include <drm/display/drm_dsc_helper.h>
#include <drm/drm_connector.h>
#include <drm/drm_mipi_dsi.h>
#include <drm/drm_modes.h>
#include <drm/drm_panel.h>
#include <video/mipi_display.h>

#define S6E3HC3_VDDD_NORMAL_UV		1200000
#define S6E3HC3_MAX_BRIGHTNESS_NORMAL	2047
#define S6E3HC3_DEFAULT_BRIGHTNESS	1023
#define S6E3HC3_WRCTRLD_BCTRL		0x20

/*
 * #27 (under test): on gs101 the DSIM raised LINK_STATUS1.CMD_LOCK right after
 * set_tear_on was transmitted (with the TE pin muxed off), and every later DCS packet of
 * the init sequence then timed out. tear_on_late moves set_tear_on behind display_on in
 * enable(), so that the whole init sequence is sent before it.
 */
static bool tear_on_late = true;
module_param(tear_on_late, bool, 0644);
MODULE_PARM_DESC(tear_on_late, "Send set_tear_on after display_on instead of during init (default: Y, run 6a config)");

/*
 * #27: with tear_on_late=1 the whole init and display_on went out, yet the TE line (gpp0-3)
 * never toggled. rd_diag reads the DCS power mode / signal mode (log only, errors ignored)
 * after reset, after sleep out and after display_on to see whether the panel acts on the
 * command stream at all.
 */
static bool rd_diag;
module_param(rd_diag, bool, 0644);
MODULE_PARM_DESC(rd_diag, "Read and log DCS power/signal mode during power on (diagnostic, default: N)");

/*
 * #27 run 4: does the panel receive our DSI packets at all? The bootloader-initialised
 * panel drives a 60 Hz TE on gpp0-3; after our reset + init it never does. link_probe=1
 * leaves the panel exactly as the bootloader left it: prepare() only takes the regulator
 * references (already on) and neither toggles reset nor sends the init sequence; enable()
 * sends nothing and the backlight sends no DCS. Single DCS short writes are then injected
 * from user space through dcs_probe (value = command, bit 8 set = LP mode, otherwise HS):
 *   echo 0x10 > /sys/module/panel_samsung_s6e3hc3/parameters/dcs_probe   (sleep in, HS)
 *   echo 0x111 > ...                                                      (sleep out, LP)
 * and the TE line shows whether the panel reacted (sleep in / tear off stop TE). Only
 * 0x10 0x11 0x28 0x29 0x34 0x35 are accepted, and only with link_probe=1 (or no_reset/no_init, run 6).
 */
static bool link_probe;
module_param(link_probe, bool, 0444);
MODULE_PARM_DESC(link_probe, "Keep the bootloader panel state: no reset, no init, no DCS (diagnostic, default: N)");

/*
 * #27 run 5: in run 4 a DCS sleep out sent in LP (escape mode) woke the bootloader panel
 * (TE edges, DECON frames) while the same command in HS did nothing. init_lpm=1 sets
 * MIPI_DSI_MODE_LPM so that every panel DCS (PPS, init, display_on, tear_on, backlight)
 * goes out in LP. Frame data still goes out in HS.
 */
static bool init_lpm = true;
module_param(init_lpm, bool, 0444);
MODULE_PARM_DESC(init_lpm, "Send all panel DCS in LP/escape mode (default: Y, run 6a config)");

/*
 * #27 run 6: run 4 (bootloader panel kept, no reset, no init) was the only run with TE;
 * run 5 (our reset + our init, all DCS in LP) killed TE. Two variables, split them:
 *
 * no_reset=1: prepare() does everything as usual (vddd voltage + enable, full init
 *   sequence) but skips s6e3hc3_reset(), so the bootloader-initialised panel receives our
 *   init on top of its running state. TE alive afterwards = the reset is the killer.
 * no_init=1: prepare() does vddd + s6e3hc3_reset() and then stops: no init sequence, no
 *   display_on / tear_on in enable(), no backlight DCS. After a reset the panel is in sleep
 *   in with tear off by DCS definition, so TE = 0 here is expected; the discriminator is
 *   the dcs_probe stage afterwards (sleep out + tear on in LP, allowed with no_init=1):
 *   TE comes back = the panel survives our reset and only the init content is at fault;
 *   still dead = the panel does not recover from our reset timing/polarity.
 * prepare() also logs the vddd voltage before/after set_voltage (bootloader value).
 */
static bool no_reset;
module_param(no_reset, bool, 0444);
MODULE_PARM_DESC(no_reset, "Skip the panel reset in prepare, still send the init sequence (diagnostic, default: N)");

static bool no_init;
module_param(no_init, bool, 0444);
MODULE_PARM_DESC(no_init, "Reset the panel in prepare but send no init/display_on/tear_on/backlight DCS (diagnostic, default: N)");

/*
 * #27 run 6a result (2026-12-19): with no_reset=1 our full init (LP) kept the bootloader
 * panel's TE alive (360 edges / 3 s after the modeset); toggling the reset afterwards killed
 * it. handoff=1 (default) makes that the normal path: if vci and vddd are already on at
 * probe (the bootloader left the panel running), the first prepare() skips the reset and
 * only sends the init sequence. Every later prepare() (after unprepare() put the panel in
 * reset and dropped its supplies) does the full reset.
 *
 * post_reset_ms: wait after the final reset release before the first DCS (default 10, as
 * before). In run 5 the PPS and sleep out went out 10 ms after reset release, all "tx done",
 * and the panel never woke up; run 6b tests a longer wait.
 */
static bool handoff = true;
module_param(handoff, bool, 0444);
MODULE_PARM_DESC(handoff, "Skip the reset on the first prepare if the bootloader left the panel powered (default: Y)");

static unsigned int post_reset_ms = 10;
module_param(post_reset_ms, uint, 0444);
MODULE_PARM_DESC(post_reset_ms, "Delay after reset release before the first DCS, ms (default: 10)");

/*
 * #27 run 6b result (2026-12-19): post_reset_ms=120 did not bring TE back after our reset
 * (init all tx done in LP 131 ms after reset release, TE 0, CMD_LOCK after tear on). Minimal
 * matrix, one boot each, all diagnostic and off by default:
 *
 * pwr_cycle_ms (6c): if > 0, a reset in prepare() is preceded by a supply power cycle: reset
 *   asserted, vddd and vci disabled (our reference is the only user), pwr_cycle_ms off, vci
 *   on, 10 ms, vddd on, 10 ms, then the reset pulse.
 * reset_low_ms (6d): length of the reset-asserted (low) phase of the pulse (default 5).
 * pre_sleep_out_ms (6e): extra wait between PPS/PPS_DSC_EN and sleep out (default 0), i.e.
 *   run 6b's 120 ms moved from "after reset release" to "just before sleep out".
 */
static unsigned int pwr_cycle_ms;
module_param(pwr_cycle_ms, uint, 0444);
MODULE_PARM_DESC(pwr_cycle_ms, "Power-cycle vci/vddd for this many ms before the reset in prepare, 0 = off (diagnostic, default: 0)");

static unsigned int reset_low_ms = 5;
module_param(reset_low_ms, uint, 0444);
MODULE_PARM_DESC(reset_low_ms, "Reset asserted (low) time of the reset pulse, ms (default: 5)");

static unsigned int pre_sleep_out_ms;
module_param(pre_sleep_out_ms, uint, 0444);
MODULE_PARM_DESC(pre_sleep_out_ms, "Extra wait before sleep out in the init sequence, ms (diagnostic, default: 0)");

/*
 * #27 run 6g (sfrorder): public google-modules snippets for related s6e3hc3-c10/s6e3hc4
 * panels send 0x9d 0x01 (PPS_DSC_EN) before the PPS instead of after. Default 0 keeps the
 * current order (cand27j/cand27k behavior unchanged).
 */
static bool dsc_en_first;
module_param(dsc_en_first, bool, 0444);
MODULE_PARM_DESC(dsc_en_first, "Send 0x9d 0x01 (PPS_DSC_EN) before PPS instead of after (diagnostic, default: N)");

/*
 * #27 run 7 (eedisable): stock android-gs-raviole-6.1-android15-qpr2 (7bb530d6f)
 * s6e3hc3_early_exit_disable_cmds[] (0xB9 0x00 + 0xBD sub-pages) sent right before
 * 0xBD 0x21 / 0x60 / 0xF7 inside the unlocked 0xF0 window. Stock gates 0xB9 0x00 on
 * PANEL_REV_GE(PANEL_REV_PROTO1_1); this driver has no panel_rev/0xDB read (matching
 * the 0xB0 00 06 B9 / 0xB9 0C 44 ... TE setting above) and targets retail mb010.
 */
static bool stock_ee_disable;
module_param(stock_ee_disable, bool, 0444);
MODULE_PARM_DESC(stock_ee_disable, "Send stock s6e3hc3_early_exit_disable_cmds (0xB9 0x00 + 0xBD block) before manual/mode_set (diagnostic, default: N)");

/*
 * #27 run 7b (tearnoparam): stock android-gs-raviole-6.1-android15-qpr2 (7bb530d6f)
 * s6e3hc3_init_cmds[] line 694 sends EXYNOS_DSI_CMD_SEQ(0x35), a 1-byte DCS short
 * write (type=0x05 {0x35}) with no parameter, whereas mipi_dsi_dcs_set_tear_on_multi()
 * sends type=0x15 {0x35, 0x00}. When tear_on_noparam=1 and tear_on_late=1, send the
 * 1-byte packet instead. Default N preserves cand27m behavior byte-for-byte.
 */
static bool tear_on_noparam;
module_param(tear_on_noparam, bool, 0444);
MODULE_PARM_DESC(tear_on_noparam, "Send 1-byte DCS SET_TEAR_ON (0x05 {0x35}) instead of 0x15 {0x35,0x00} when tear_on_late=1 (diagnostic, default: N)");

static void s6e3hc3_sleep_ms(unsigned int ms)
{
	if (ms > 20)
		msleep(ms);
	else if (ms)
		usleep_range(ms * 1000, ms * 1000 + 100);
}

static DEFINE_MUTEX(s6e3hc3_probe_lock);
static struct s6e3hc3 *s6e3hc3_probe_ctx;
static char s6e3hc3_probe_last[64] = "none";

struct s6e3hc3 {
	struct drm_panel panel;
	struct mipi_dsi_device *dsi;
	struct drm_dsc_config dsc;
	struct gpio_desc *reset_gpio;
	struct regulator *vci;
	struct regulator *vddd;
	const struct drm_display_mode *mode;
	bool prepared;
	bool enabled;
	bool boot_on;	/* bootloader left the panel powered; cleared on first prepare */
};

static const u8 s6e3hc3_wqhd_pps[sizeof(struct drm_dsc_picture_parameter_set)] = {
	0x11, 0x00, 0x00, 0x89, 0x30, 0x80, 0x0c, 0x30,
	0x05, 0xa0, 0x00, 0x34, 0x02, 0xd0, 0x02, 0xd0,
	0x02, 0x00, 0x02, 0x68, 0x00, 0x20, 0x05, 0xc6,
	0x00, 0x0a, 0x00, 0x0c, 0x01, 0xe2, 0x01, 0x78,
	0x18, 0x00, 0x10, 0xf0, 0x03, 0x0c, 0x20, 0x00,
	0x06, 0x0b, 0x0b, 0x33, 0x0e, 0x1c, 0x2a, 0x38,
	0x46, 0x54, 0x62, 0x69, 0x70, 0x77, 0x79, 0x7b,
	0x7d, 0x7e, 0x01, 0x02, 0x01, 0x00, 0x09, 0x40,
	0x09, 0xbe, 0x19, 0xfc, 0x19, 0xfa, 0x19, 0xf8,
	0x1a, 0x38, 0x1a, 0x78, 0x1a, 0xb6, 0x2a, 0xf6,
	0x2b, 0x34, 0x2b, 0x74, 0x3b, 0x74, 0x6b, 0xf4,
};

static const u8 s6e3hc3_fhd_pps[sizeof(struct drm_dsc_picture_parameter_set)] = {
	0x11, 0x00, 0x00, 0x89, 0x30, 0x80, 0x09, 0x24,
	0x04, 0x38, 0x00, 0x4e, 0x02, 0x1c, 0x02, 0x1c,
	0x02, 0x00, 0x02, 0x0e, 0x00, 0x20, 0x07, 0x93,
	0x00, 0x07, 0x00, 0x0c, 0x01, 0x40, 0x01, 0x4e,
	0x18, 0x00, 0x10, 0xf0, 0x03, 0x0c, 0x20, 0x00,
	0x06, 0x0b, 0x0b, 0x33, 0x0e, 0x1c, 0x2a, 0x38,
	0x46, 0x54, 0x62, 0x69, 0x70, 0x77, 0x79, 0x7b,
	0x7d, 0x7e, 0x01, 0x02, 0x01, 0x00, 0x09, 0x40,
	0x09, 0xbe, 0x19, 0xfc, 0x19, 0xfa, 0x19, 0xf8,
	0x1a, 0x38, 0x1a, 0x78, 0x1a, 0xb6, 0x2a, 0xf6,
	0x2b, 0x34, 0x2b, 0x74, 0x3b, 0x74, 0x6b, 0xf4,
};

static const struct drm_display_mode s6e3hc3_modes[] = {
	{
		.clock = 298620,
		.hdisplay = 1440,
		.hsync_start = 1440 + 80,
		.hsync_end = 1440 + 80 + 24,
		.htotal = 1440 + 80 + 24 + 36,
		.vdisplay = 3120,
		.vsync_start = 3120 + 12,
		.vsync_end = 3120 + 12 + 4,
		.vtotal = 3120 + 12 + 4 + 14,
		.width_mm = 71,
		.height_mm = 155,
		.type = DRM_MODE_TYPE_DRIVER | DRM_MODE_TYPE_PREFERRED,
	},
	{
		.clock = 597240,
		.hdisplay = 1440,
		.hsync_start = 1440 + 80,
		.hsync_end = 1440 + 80 + 24,
		.htotal = 1440 + 80 + 24 + 36,
		.vdisplay = 3120,
		.vsync_start = 3120 + 12,
		.vsync_end = 3120 + 12 + 4,
		.vtotal = 3120 + 12 + 4 + 14,
		.width_mm = 71,
		.height_mm = 155,
		.type = DRM_MODE_TYPE_DRIVER,
	},
	{
		.clock = 173484,
		.hdisplay = 1080,
		.hsync_start = 1080 + 80,
		.hsync_end = 1080 + 80 + 24,
		.htotal = 1080 + 80 + 24 + 36,
		.vdisplay = 2340,
		.vsync_start = 2340 + 12,
		.vsync_end = 2340 + 12 + 4,
		.vtotal = 2340 + 12 + 4 + 14,
		.width_mm = 71,
		.height_mm = 155,
		.type = DRM_MODE_TYPE_DRIVER,
	},
	{
		.clock = 346968,
		.hdisplay = 1080,
		.hsync_start = 1080 + 80,
		.hsync_end = 1080 + 80 + 24,
		.htotal = 1080 + 80 + 24 + 36,
		.vdisplay = 2340,
		.vsync_start = 2340 + 12,
		.vsync_end = 2340 + 12 + 4,
		.vtotal = 2340 + 12 + 4 + 14,
		.width_mm = 71,
		.height_mm = 155,
		.type = DRM_MODE_TYPE_DRIVER,
	},
};

static inline struct s6e3hc3 *to_s6e3hc3(struct drm_panel *panel)
{
	return container_of(panel, struct s6e3hc3, panel);
}

static void s6e3hc3_reset(struct s6e3hc3 *ctx)
{
	gpiod_set_value_cansleep(ctx->reset_gpio, 1);
	usleep_range(5000, 5100);
	gpiod_set_value_cansleep(ctx->reset_gpio, 0);
	s6e3hc3_sleep_ms(reset_low_ms ? reset_low_ms : 1);
	gpiod_set_value_cansleep(ctx->reset_gpio, 1);
	s6e3hc3_sleep_ms(post_reset_ms);
}

/* run 6c: called from prepare() with vci and vddd enabled once by us, reset not yet pulsed */
static int s6e3hc3_pwr_cycle(struct s6e3hc3 *ctx)
{
	struct device *dev = &ctx->dsi->dev;
	int ret, vci_on, vddd_on;

	gpiod_set_value_cansleep(ctx->reset_gpio, 0);
	usleep_range(1000, 1100);
	if (ctx->vddd)
		regulator_disable(ctx->vddd);
	regulator_disable(ctx->vci);
	vci_on = regulator_is_enabled(ctx->vci);
	vddd_on = ctx->vddd ? regulator_is_enabled(ctx->vddd) : -1;
	s6e3hc3_sleep_ms(pwr_cycle_ms);
	ret = regulator_enable(ctx->vci);
	if (ret) {
		dev_err(dev, "pwr_cycle: vci re-enable failed: %d\n", ret);
		return ret;
	}
	usleep_range(10000, 10100);
	if (ctx->vddd) {
		ret = regulator_enable(ctx->vddd);
		if (ret) {
			dev_err(dev, "pwr_cycle: vddd re-enable failed: %d\n", ret);
			regulator_disable(ctx->vci);
			return ret;
		}
	}
	usleep_range(10000, 10100);
	dev_info(dev, "pwr_cycle: off %u ms (during off: vci_on=%d vddd_on=%d), back on, reset next\n",
		 pwr_cycle_ms, vci_on, vddd_on);
	return 0;
}

static void s6e3hc3_rd_diag(struct s6e3hc3 *ctx, const char *tag)
{
	u8 pm = 0, sm = 0;
	int r1, r2;

	if (!rd_diag)
		return;
	r1 = mipi_dsi_dcs_get_power_mode(ctx->dsi, &pm);
	r2 = mipi_dsi_dcs_read(ctx->dsi, MIPI_DCS_GET_SIGNAL_MODE, &sm, 1);
	dev_info(&ctx->dsi->dev, "rd_diag[%s] power_mode=%#04x (ret %d) signal_mode=%#04x (ret %d)\n",
		 tag, pm, r1, sm, r2);
}

static int s6e3hc3_init_sequence(struct s6e3hc3 *ctx)
{
	struct mipi_dsi_multi_context dsi_ctx = { .dsi = ctx->dsi };
	const struct drm_display_mode *mode = ctx->mode ? ctx->mode : &s6e3hc3_modes[0];
	const bool is_fhd = mode->hdisplay == 1080;
	const int vrefresh = drm_mode_vrefresh(mode);
	const u8 *pps = is_fhd ? s6e3hc3_fhd_pps : s6e3hc3_wqhd_pps;

	if (dsc_en_first)
		mipi_dsi_dcs_write_seq_multi(&dsi_ctx, 0x9d, 0x01); /* PPS_DSC_EN */

	mipi_dsi_picture_parameter_set_multi(&dsi_ctx,
		(const struct drm_dsc_picture_parameter_set *)pps);

	if (!dsc_en_first)
		mipi_dsi_dcs_write_seq_multi(&dsi_ctx, 0x9d, 0x01); /* PPS_DSC_EN */
	if (pre_sleep_out_ms)
		mipi_dsi_msleep(&dsi_ctx, pre_sleep_out_ms);
	mipi_dsi_dcs_exit_sleep_mode_multi(&dsi_ctx);
	mipi_dsi_msleep(&dsi_ctx, 120);
	if (!dsi_ctx.accum_err)
		s6e3hc3_rd_diag(ctx, "sleep_out");

	if (!tear_on_late)
		mipi_dsi_dcs_set_tear_on_multi(&dsi_ctx, MIPI_DSI_DCS_TEAR_MODE_VBLANK);

	mipi_dsi_dcs_write_seq_multi(&dsi_ctx, 0xf0, 0x5a, 0x5a);
	mipi_dsi_dcs_write_seq_multi(&dsi_ctx, 0xb0, 0x00, 0x06, 0xb9);
	mipi_dsi_dcs_write_seq_multi(&dsi_ctx, 0xb9, 0x0c, 0x44, 0x0c, 0x44, 0x00, 0x1c);
	mipi_dsi_dcs_write_seq_multi(&dsi_ctx, 0xb0, 0x00, 0x22, 0xb9);
	mipi_dsi_dcs_write_seq_multi(&dsi_ctx, 0xb9, 0xb1, 0xa1);
	mipi_dsi_dcs_write_seq_multi(&dsi_ctx, 0xb0, 0x00, 0x05, 0xf2);
	mipi_dsi_dcs_write_seq_multi(&dsi_ctx, 0xf2, 0x52);
	if (is_fhd)
		mipi_dsi_dcs_write_seq_multi(&dsi_ctx, 0xc3, 0x01);
	else
		mipi_dsi_dcs_write_seq_multi(&dsi_ctx, 0xc3, 0x00);
	if (stock_ee_disable) {
		/*
		 * Stock s6e3hc3_early_exit_disable_cmds[] (7bb530d6f):
		 * 0xB9 0x00 is PANEL_REV_GE(PANEL_REV_PROTO1_1) in stock; sent
		 * unconditionally here (no panel_rev/0xDB read in this driver).
		 */
		mipi_dsi_dcs_write_seq_multi(&dsi_ctx, 0xb9, 0x00); /* Changeable TE */
		mipi_dsi_dcs_write_seq_multi(&dsi_ctx, 0xbd, 0x21, 0x82);
		mipi_dsi_dcs_write_seq_multi(&dsi_ctx, 0xb0, 0x00, 0x10, 0xbd);
		mipi_dsi_dcs_write_seq_multi(&dsi_ctx, 0xbd, 0x00);
		mipi_dsi_dcs_write_seq_multi(&dsi_ctx, 0xb0, 0x00, 0x21, 0xbd);
		mipi_dsi_dcs_write_seq_multi(&dsi_ctx, 0xbd,
					     0x03, 0x00, 0x09, 0x00, 0x21, 0x00, 0x21, 0x00,
					     0x21, 0x00, 0x21, 0x00, 0x21, 0x00, 0x00, 0x00,
					     0x03, 0x00, 0x06, 0x00, 0x09, 0x00, 0x0c, 0x00,
					     0x0f, 0x00, 0x0f, 0x00, 0x0f);
	}
	mipi_dsi_dcs_write_seq_multi(&dsi_ctx, 0xbd, 0x21); /* manual mode */
	if (vrefresh >= 120)
		mipi_dsi_dcs_write_seq_multi(&dsi_ctx, 0x60, 0x00);
	else
		mipi_dsi_dcs_write_seq_multi(&dsi_ctx, 0x60, 0x01);
	mipi_dsi_dcs_write_seq_multi(&dsi_ctx, 0xf7, 0x0f); /* frequency update */
	mipi_dsi_dcs_write_seq_multi(&dsi_ctx, 0xf0, 0xa5, 0xa5);

	mipi_dsi_dcs_set_column_address_multi(&dsi_ctx, 0, mode->hdisplay - 1);
	mipi_dsi_dcs_set_page_address_multi(&dsi_ctx, 0, mode->vdisplay - 1);
	mipi_dsi_dcs_write_seq_multi(&dsi_ctx, MIPI_DCS_WRITE_CONTROL_DISPLAY,
				     S6E3HC3_WRCTRLD_BCTRL);

	return dsi_ctx.accum_err;
}

static int s6e3hc3_prepare(struct drm_panel *panel)
{
	struct s6e3hc3 *ctx = to_s6e3hc3(panel);
	bool skip_reset;
	int ret;

	ret = regulator_enable(ctx->vci);
	if (ret)
		return ret;

	if (link_probe) {
		/* bootloader left vddd at the normal voltage; only take the reference */
		if (ctx->vddd) {
			ret = regulator_enable(ctx->vddd);
			if (ret)
				goto err_vci;
		}
		dev_info(&ctx->dsi->dev, "link_probe: prepare without reset/init (bootloader state kept)\n");
		ctx->prepared = true;
		return 0;
	}

	skip_reset = no_reset || (handoff && ctx->boot_on);
	ctx->boot_on = false;

	if (ctx->vddd) {
		int uv0 = regulator_get_voltage(ctx->vddd);

		regulator_set_voltage(ctx->vddd, S6E3HC3_VDDD_NORMAL_UV,
				      S6E3HC3_VDDD_NORMAL_UV);
		ret = regulator_enable(ctx->vddd);
		if (ret)
			goto err_vci;
		dev_info(&ctx->dsi->dev, "prepare: vddd %d uV -> %d uV, reset=%s (low %u ms, post %u ms, pwr_cycle %u ms) init=%s (pre_sleep_out %u ms)\n",
			 uv0, regulator_get_voltage(ctx->vddd),
			 skip_reset ? (no_reset ? "skip" : "skip(handoff)") : "yes",
			 reset_low_ms, post_reset_ms, pwr_cycle_ms,
			 no_init ? "skip" : "yes", pre_sleep_out_ms);
	}

	if (!skip_reset) {
		if (pwr_cycle_ms) {
			ret = s6e3hc3_pwr_cycle(ctx);
			if (ret)
				return ret;
		}
		s6e3hc3_reset(ctx);
		s6e3hc3_rd_diag(ctx, "reset");
	}

	if (no_init) {
		dev_info(&ctx->dsi->dev, "no_init: prepare stops after reset (no init sequence)\n");
		ctx->prepared = true;
		return 0;
	}

	ret = s6e3hc3_init_sequence(ctx);
	if (ret)
		goto err_vddd;

	ctx->prepared = true;
	return 0;

err_vddd:
	gpiod_set_value_cansleep(ctx->reset_gpio, 0);
	if (ctx->vddd)
		regulator_disable(ctx->vddd);
err_vci:
	regulator_disable(ctx->vci);
	return ret;
}

static int s6e3hc3_enable(struct drm_panel *panel)
{
	struct s6e3hc3 *ctx = to_s6e3hc3(panel);
	struct mipi_dsi_multi_context dsi_ctx = { .dsi = ctx->dsi };

	if (!ctx->prepared || !ctx->dsi)
		return -ENODEV;

	if (link_probe || no_init) {
		dev_info(&ctx->dsi->dev, "%s: enable without DCS\n",
			 link_probe ? "link_probe" : "no_init");
		ctx->enabled = true;
		return 0;
	}

	mipi_dsi_dcs_set_display_on_multi(&dsi_ctx);
	if (!dsi_ctx.accum_err)
		s6e3hc3_rd_diag(ctx, "display_on");
	if (tear_on_late) {
		if (tear_on_noparam)
			mipi_dsi_dcs_write_seq_multi(&dsi_ctx, MIPI_DCS_SET_TEAR_ON);
		else
			mipi_dsi_dcs_set_tear_on_multi(&dsi_ctx, MIPI_DSI_DCS_TEAR_MODE_VBLANK);
	}
	if (dsi_ctx.accum_err)
		return dsi_ctx.accum_err;

	ctx->enabled = true;
	if (panel->backlight)
		backlight_update_status(panel->backlight);

	return 0;
}

static int s6e3hc3_disable(struct drm_panel *panel)
{
	struct s6e3hc3 *ctx = to_s6e3hc3(panel);
	int ret;

	ctx->enabled = false;
	if (!ctx->dsi || !ctx->prepared)
		return 0;

	ret = mipi_dsi_dcs_set_display_off(ctx->dsi);
	if (ret == -ENODEV || ret == -ESHUTDOWN)
		return 0;
	if (ret < 0) {
		dev_err(&ctx->dsi->dev, "sending DCS SET_DISPLAY_OFF failed: %d\n", ret);
		return ret;
	}

	msleep(20);

	ret = mipi_dsi_dcs_enter_sleep_mode(ctx->dsi);
	if (ret == -ENODEV || ret == -ESHUTDOWN)
		return 0;
	if (ret < 0) {
		dev_err(&ctx->dsi->dev, "sending DCS ENTER_SLEEP_MODE failed: %d\n", ret);
		return ret;
	}

	msleep(100);
	return 0;
}

static int s6e3hc3_unprepare(struct drm_panel *panel)
{
	struct s6e3hc3 *ctx = to_s6e3hc3(panel);

	ctx->prepared = false;
	gpiod_set_value_cansleep(ctx->reset_gpio, 0);
	if (ctx->vddd)
		regulator_disable(ctx->vddd);
	regulator_disable(ctx->vci);

	return 0;
}

static int s6e3hc3_get_modes(struct drm_panel *panel,
			     struct drm_connector *connector)
{
	struct drm_display_mode *mode;
	int i, count = 0;

	for (i = 0; i < ARRAY_SIZE(s6e3hc3_modes); i++) {
		mode = drm_mode_duplicate(connector->dev, &s6e3hc3_modes[i]);
		if (!mode)
			return -ENOMEM;

		drm_mode_set_name(mode);
		drm_mode_probed_add(connector, mode);
		count++;
	}

	connector->display_info.width_mm = s6e3hc3_modes[0].width_mm;
	connector->display_info.height_mm = s6e3hc3_modes[0].height_mm;
	connector->display_info.bpc = 8;

	return count;
}

static const struct drm_panel_funcs s6e3hc3_panel_funcs = {
	.prepare = s6e3hc3_prepare,
	.enable = s6e3hc3_enable,
	.disable = s6e3hc3_disable,
	.unprepare = s6e3hc3_unprepare,
	.get_modes = s6e3hc3_get_modes,
};

static int s6e3hc3_bl_update_status(struct backlight_device *bl)
{
	struct s6e3hc3 *ctx = bl_get_data(bl);
	u16 brightness = backlight_get_brightness(bl);
	int ret;

	if (!ctx->enabled || !ctx->prepared || !ctx->dsi ||
	    backlight_is_blank(bl) || link_probe || no_init)
		return 0;

	ret = mipi_dsi_dcs_set_display_brightness_large(ctx->dsi, brightness);
	if (ret == -ENODEV || ret == -ESHUTDOWN)
		return 0;

	return ret;
}

static const struct backlight_ops s6e3hc3_bl_ops = {
	.update_status = s6e3hc3_bl_update_status,
};

static int s6e3hc3_dcs_probe_set(const char *val, const struct kernel_param *kp)
{
	struct mipi_dsi_msg msg = { .type = MIPI_DSI_DCS_SHORT_WRITE, .tx_len = 1 };
	struct s6e3hc3 *ctx;
	unsigned int v;
	ssize_t ret;
	u8 cmd;

	if (kstrtouint(val, 0, &v) || v > 0x1ff)
		return -EINVAL;
	cmd = v & 0xff;
	switch (cmd) {
	case MIPI_DCS_ENTER_SLEEP_MODE:
	case MIPI_DCS_EXIT_SLEEP_MODE:
	case MIPI_DCS_SET_DISPLAY_OFF:
	case MIPI_DCS_SET_DISPLAY_ON:
	case MIPI_DCS_SET_TEAR_OFF:
	case MIPI_DCS_SET_TEAR_ON:
		break;
	default:
		return -EPERM;
	}
	if (!link_probe && !no_init && !no_reset)
		return -EPERM;

	mutex_lock(&s6e3hc3_probe_lock);
	ctx = s6e3hc3_probe_ctx;
	if (!ctx || !ctx->dsi || !ctx->prepared || !ctx->dsi->host ||
	    !ctx->dsi->host->ops || !ctx->dsi->host->ops->transfer) {
		mutex_unlock(&s6e3hc3_probe_lock);
		return -ENODEV;
	}
	msg.channel = ctx->dsi->channel;
	msg.tx_buf = &cmd;
	if (v & 0x100)
		msg.flags = MIPI_DSI_MSG_USE_LPM;
	ret = ctx->dsi->host->ops->transfer(ctx->dsi->host, &msg);
	scnprintf(s6e3hc3_probe_last, sizeof(s6e3hc3_probe_last), "cmd=%#04x %s ret=%zd",
		  cmd, (v & 0x100) ? "lp" : "hs", ret);
	dev_info(&ctx->dsi->dev, "dcs_probe: %s\n", s6e3hc3_probe_last);
	mutex_unlock(&s6e3hc3_probe_lock);

	return ret < 0 ? ret : 0;
}

static int s6e3hc3_dcs_probe_get(char *buf, const struct kernel_param *kp)
{
	int n;

	mutex_lock(&s6e3hc3_probe_lock);
	n = sysfs_emit(buf, "%s\n", s6e3hc3_probe_last);
	mutex_unlock(&s6e3hc3_probe_lock);
	return n;
}

static const struct kernel_param_ops s6e3hc3_dcs_probe_ops = {
	.set = s6e3hc3_dcs_probe_set,
	.get = s6e3hc3_dcs_probe_get,
};
module_param_cb(dcs_probe, &s6e3hc3_dcs_probe_ops, NULL, 0644);
MODULE_PARM_DESC(dcs_probe, "link_probe/no_reset/no_init only: send one DCS short write (0x10/0x11/0x28/0x29/0x34/0x35, | 0x100 = LP)");

/*
 * #27 run 6, stage 2: reset_probe=1 runs s6e3hc3_reset() (same timing as prepare) on a
 * prepared panel, without touching the DSI link. With no_reset=1 and TE alive after our
 * init, this isolates the reset on a panel that is known to work; dcs_probe (LP sleep out
 * / tear on, allowed with no_reset=1 too) then shows whether it comes back. Only accepted
 * with link_probe, no_reset or no_init.
 */
static int s6e3hc3_reset_probe_set(const char *val, const struct kernel_param *kp)
{
	struct s6e3hc3 *ctx;
	unsigned int v;

	if (kstrtouint(val, 0, &v) || v != 1)
		return -EINVAL;
	if (!link_probe && !no_reset && !no_init)
		return -EPERM;

	mutex_lock(&s6e3hc3_probe_lock);
	ctx = s6e3hc3_probe_ctx;
	if (!ctx || !ctx->dsi || !ctx->prepared) {
		mutex_unlock(&s6e3hc3_probe_lock);
		return -ENODEV;
	}
	s6e3hc3_reset(ctx);
	scnprintf(s6e3hc3_probe_last, sizeof(s6e3hc3_probe_last), "reset done");
	dev_info(&ctx->dsi->dev, "reset_probe: panel reset toggled (5/%u/%u ms)\n",
		 reset_low_ms, post_reset_ms);
	mutex_unlock(&s6e3hc3_probe_lock);

	return 0;
}

static const struct kernel_param_ops s6e3hc3_reset_probe_ops = {
	.set = s6e3hc3_reset_probe_set,
	.get = s6e3hc3_dcs_probe_get,
};
module_param_cb(reset_probe, &s6e3hc3_reset_probe_ops, NULL, 0644);
MODULE_PARM_DESC(reset_probe, "link_probe/no_reset/no_init only: write 1 to toggle the panel reset (diagnostic)");

static int s6e3hc3_probe(struct mipi_dsi_device *dsi)
{
	struct device *dev = &dsi->dev;
	struct s6e3hc3 *ctx;
	const struct backlight_properties bl_props = {
		.type = BACKLIGHT_RAW,
		.brightness = S6E3HC3_DEFAULT_BRIGHTNESS,
		.max_brightness = S6E3HC3_MAX_BRIGHTNESS_NORMAL,
	};
	int ret;

	ctx = devm_drm_panel_alloc(dev, struct s6e3hc3, panel,
				   &s6e3hc3_panel_funcs,
				   DRM_MODE_CONNECTOR_DSI);
	if (IS_ERR(ctx))
		return PTR_ERR(ctx);

	ctx->vci = devm_regulator_get(dev, "vci");
	if (IS_ERR(ctx->vci))
		return dev_err_probe(dev, PTR_ERR(ctx->vci),
				     "Failed to get vci regulator\n");

	ctx->vddd = devm_regulator_get_optional(dev, "vddd");
	if (IS_ERR(ctx->vddd)) {
		if (PTR_ERR(ctx->vddd) != -ENODEV)
			return dev_err_probe(dev, PTR_ERR(ctx->vddd),
					     "Failed to get vddd regulator\n");
		ctx->vddd = NULL;
	}

	ctx->reset_gpio = devm_gpiod_get(dev, "reset", GPIOD_OUT_HIGH);
	if (IS_ERR(ctx->reset_gpio))
		return dev_err_probe(dev, PTR_ERR(ctx->reset_gpio),
				     "Failed to get reset GPIO\n");

	/* bootloader-initialised panel: both supplies already on before we touch them */
	ctx->boot_on = regulator_is_enabled(ctx->vci) > 0 &&
		       (!ctx->vddd || regulator_is_enabled(ctx->vddd) > 0);
	dev_info(dev, "probe: bootloader panel %s (handoff=%d)\n",
		 ctx->boot_on ? "powered" : "off", handoff);
	if (dsc_en_first)
		dev_info(dev, "dsc_en_first=1: will send 0x9d 0x01 before PPS\n");
	if (stock_ee_disable)
		dev_info(dev, "stock_ee_disable=1: will send stock early_exit_disable block (0xB9 0x00 + 0xBD sub-pages)\n");
	if (tear_on_noparam)
		dev_info(dev, "tear_on_noparam=1: will send 1-byte DCS SET_TEAR_ON (0x05 {0x35}) when tear_on_late=1 (tear_on_late=%d)\n",
			 tear_on_late);

	ctx->dsi = dsi;
	ctx->mode = &s6e3hc3_modes[0];
	mipi_dsi_set_drvdata(dsi, ctx);

	dsi->lanes = 4;
	dsi->format = MIPI_DSI_FMT_RGB888;
	dsi->mode_flags = MIPI_DSI_CLOCK_NON_CONTINUOUS |
			  MIPI_DSI_MODE_NO_EOT_PACKET;
	if (init_lpm)
		dsi->mode_flags |= MIPI_DSI_MODE_LPM;

	dsi->dsc = &ctx->dsc;
	ctx->dsc.dsc_version_major = 1;
	ctx->dsc.dsc_version_minor = 1;
	ctx->dsc.line_buf_depth = 9;
	ctx->dsc.slice_height = 52;
	ctx->dsc.slice_width = 720;
	ctx->dsc.slice_count = 2;
	ctx->dsc.bits_per_component = 8;
	ctx->dsc.bits_per_pixel = 8 << 4;
	ctx->dsc.block_pred_enable = true;
	ctx->dsc.convert_rgb = true;
	drm_dsc_set_const_params(&ctx->dsc);
	drm_dsc_set_rc_buf_thresh(&ctx->dsc);
	drm_dsc_setup_rc_params(&ctx->dsc, DRM_DSC_1_1_PRE_SCR);
	ctx->dsc.initial_scale_value = drm_dsc_initial_scale_value(&ctx->dsc);
	drm_dsc_compute_rc_parameters(&ctx->dsc);

	ctx->panel.prepare_prev_first = true;
	ctx->panel.backlight = devm_backlight_device_register(
		dev, "panel-s6e3hc3", dev, ctx, &s6e3hc3_bl_ops, &bl_props);
	if (IS_ERR(ctx->panel.backlight))
		return dev_err_probe(dev, PTR_ERR(ctx->panel.backlight),
				     "Failed to register backlight\n");

	drm_panel_add(&ctx->panel);

	ret = mipi_dsi_attach(dsi);
	if (ret) {
		WRITE_ONCE(ctx->panel.funcs, NULL);
		drm_panel_remove(&ctx->panel);
		return dev_err_probe(dev, ret,
				     "Failed to attach to DSI host\n");
	}

	mutex_lock(&s6e3hc3_probe_lock);
	s6e3hc3_probe_ctx = ctx;
	mutex_unlock(&s6e3hc3_probe_lock);

	return 0;
}

static void s6e3hc3_remove(struct mipi_dsi_device *dsi)
{
	struct s6e3hc3 *ctx = mipi_dsi_get_drvdata(dsi);
	int ret;

	mutex_lock(&s6e3hc3_probe_lock);
	if (s6e3hc3_probe_ctx == ctx)
		s6e3hc3_probe_ctx = NULL;
	ctx->enabled = false;
	ctx->prepared = false;
	mutex_unlock(&s6e3hc3_probe_lock);

	ret = mipi_dsi_detach(dsi);
	if (ret)
		dev_err(&dsi->dev, "Failed to detach from DSI host: %d\n", ret);

	/*
	 * Clear funcs before removing so any live bridge/connector holding a
	 * drm_panel reference cannot call into the driver after removal.
	 */
	WRITE_ONCE(ctx->panel.funcs, NULL);
	smp_wmb();
	ctx->dsi = NULL;

	drm_panel_remove(&ctx->panel);
}

static const struct of_device_id s6e3hc3_of_match[] = {
	{ .compatible = "samsung,s6e3hc3" },
	{ /* sentinel */ }
};
MODULE_DEVICE_TABLE(of, s6e3hc3_of_match);

static struct mipi_dsi_driver s6e3hc3_driver = {
	.probe = s6e3hc3_probe,
	.remove = s6e3hc3_remove,
	.driver = {
		.name = "panel-samsung-s6e3hc3",
		.of_match_table = s6e3hc3_of_match,
	},
};
module_mipi_dsi_driver(s6e3hc3_driver);

MODULE_AUTHOR("Jiun Yu <jiun.yu@samsung.com>");
MODULE_DESCRIPTION("MIPI-DSI based Samsung S6E3HC3 command-mode AMOLED panel driver");
MODULE_LICENSE("GPL");
