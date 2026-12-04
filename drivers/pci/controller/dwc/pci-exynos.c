// SPDX-License-Identifier: GPL-2.0
/*
 * PCIe host controller driver for Samsung Exynos and Google GS101 SoCs
 *
 * Copyright (C) 2013-2020 Samsung Electronics Co., Ltd.
 *		https://www.samsung.com
 * Copyright (C) 2026 Gregor Sprint <gregor@sprintcx.de>
 *
 * Author: Jingoo Han <jg1.han@samsung.com>
 *	   Jaehoon Chung <jh80.chung@samsung.com>
 *	   Gregor Sprint <gregor@sprintcx.de>
 */

#include <linux/clk.h>
#include <linux/delay.h>
#include <linux/gpio/consumer.h>
#include <linux/interrupt.h>
#include <linux/kernel.h>
#include <linux/init.h>
#include <linux/mfd/syscon.h>
#include <linux/module.h>
#include <linux/of.h>
#include <linux/of_gpio.h>
#include <linux/of_platform.h>
#include <linux/pci.h>
#include <linux/platform_device.h>
#include <linux/phy/phy.h>
#include <linux/regmap.h>
#include <linux/regulator/consumer.h>
#include <linux/suspend.h>

#include "pcie-designware.h"

#define to_exynos_pcie(x)	dev_get_drvdata((x)->dev)

/* Exynos5433 PCIe ELBI registers */
#define PCIE_IRQ_PULSE			0x000
#define IRQ_INTA_ASSERT			BIT(0)
#define IRQ_INTB_ASSERT			BIT(2)
#define IRQ_INTC_ASSERT			BIT(4)
#define IRQ_INTD_ASSERT			BIT(6)
#define PCIE_IRQ_LEVEL			0x004
#define PCIE_IRQ_SPECIAL		0x008
#define PCIE_IRQ_EN_PULSE		0x00c
#define PCIE_IRQ_EN_LEVEL		0x010
#define PCIE_IRQ_EN_SPECIAL		0x014
#define PCIE_SW_WAKE			0x018
#define PCIE_BUS_EN			BIT(1)
#define PCIE_CORE_RESET			0x01c
#define PCIE_CORE_RESET_ENABLE		BIT(0)
#define PCIE_STICKY_RESET		0x020
#define PCIE_NONSTICKY_RESET		0x024
#define PCIE_APP_INIT_RESET		0x028
#define PCIE_APP_LTSSM_ENABLE		0x02c
#define PCIE_ELBI_RDLH_LINKUP		0x074
#define PCIE_ELBI_XMLH_LINKUP		BIT(4)
#define PCIE_ELBI_LTSSM_ENABLE		0x1
#define PCIE_ELBI_SLV_AWMISC		0x11c
#define PCIE_ELBI_SLV_ARMISC		0x120
#define PCIE_ELBI_SLV_DBI_ENABLE	BIT(21)

/* GS101 PCIe ELBI registers */
#define GS101_PCIE_IRQ0				0x000
#define GS101_PCIE_IRQ1				0x004
#define GS101_PCIE_IRQ2				0x008
#define GS101_PCIE_IRQ0_EN			0x010
#define GS101_PCIE_IRQ1_EN			0x014
#define GS101_PCIE_IRQ2_EN			0x018
#define GS101_PCIE_APP_LTSSM_ENABLE		0x054
#define GS101_PCIE_APP_XFER_PENDING		0x074
#define GS101_PCIE_ELBI_RDLH_LINKUP		0x2C8
#define GS101_PCIE_ELBI_LTSSM_STATE_MASK	0x03F
#define GS101_PCIE_LINKDOWN_RST_CTRL_SEL	0x3A0
#define GS101_PCIE_QCH_SEL			0x3A8
#define GS101_PCIE_APP_REQ_EXIT_L1_MODE		0x3BC
#define GS101_PCIE_MSTR_PEND_SEL_NAK		0x474
#define GS101_PCIE_STATE_HISTORY_CHECK		0xC00
#define GS101_PCIE_STATE_POWER_S		0xC04
#define GS101_PCIE_STATE_POWER_M		0xC08
#define GS101_PCIE_DBI_L1_EXIT_DISABLE		0x1078

/* GS101 SYSREG registers */
#define GS101_PCIE_SYSREG_HSI2_SHARABILITY	0x730
#define GS101_PCIE_COHERENCY_CONTROL_3_OFF	0x8E8

/* GS101 PMU bits */
#define GS101_PCIE_PHY_BYPASS			BIT(0)
#define GS101_PCIE_PMU_POWER_EN			BIT(10)

/* GS101 LTSSM states */
#define GS101_LTSSM_S_RCVRY_LOCK		0x0D
#define GS101_LTSSM_S_L0			0x11
#define GS101_LTSSM_S_L1_IDLE			0x14
#define GS101_LTSSM_GEN3_L0			0x91

struct exynos_pcie {
	struct dw_pcie			pci;
	struct clk_bulk_data		*clks;
	struct phy			*phy;
	struct regulator_bulk_data	supplies[2];
	bool				is_gs101;
	struct regmap			*pmureg;
	u32				pmu_offset;
	void __iomem			*phy_base;
	void __iomem			*phy_pcs_base;
	void __iomem			*sysreg_base;
	void __iomem			*ia_base;
	resource_size_t			elbi_phys;
	resource_size_t			phy_phys;
	resource_size_t			ia_phys;
	struct gpio_desc		*reset_gpio;
	struct gpio_desc		*wlan_gpio;
	bool				suspended_keep_link;
};

static void exynos_pcie_writel(void __iomem *base, u32 val, u32 reg)
{
	writel(val, base + reg);
}

static u32 exynos_pcie_readl(void __iomem *base, u32 reg)
{
	return readl(base + reg);
}

static void exynos_pcie_sideband_dbi_w_mode(struct exynos_pcie *ep, bool on)
{
	struct dw_pcie *pci = &ep->pci;
	u32 val;

	val = exynos_pcie_readl(pci->elbi_base, PCIE_ELBI_SLV_AWMISC);
	if (on)
		val |= PCIE_ELBI_SLV_DBI_ENABLE;
	else
		val &= ~PCIE_ELBI_SLV_DBI_ENABLE;
	exynos_pcie_writel(pci->elbi_base, val, PCIE_ELBI_SLV_AWMISC);
}

static void exynos_pcie_sideband_dbi_r_mode(struct exynos_pcie *ep, bool on)
{
	struct dw_pcie *pci = &ep->pci;
	u32 val;

	val = exynos_pcie_readl(pci->elbi_base, PCIE_ELBI_SLV_ARMISC);
	if (on)
		val |= PCIE_ELBI_SLV_DBI_ENABLE;
	else
		val &= ~PCIE_ELBI_SLV_DBI_ENABLE;
	exynos_pcie_writel(pci->elbi_base, val, PCIE_ELBI_SLV_ARMISC);
}

static void exynos_pcie_assert_core_reset(struct exynos_pcie *ep)
{
	struct dw_pcie *pci = &ep->pci;
	u32 val;

	val = exynos_pcie_readl(pci->elbi_base, PCIE_CORE_RESET);
	val &= ~PCIE_CORE_RESET_ENABLE;
	exynos_pcie_writel(pci->elbi_base, val, PCIE_CORE_RESET);
	exynos_pcie_writel(pci->elbi_base, 0, PCIE_STICKY_RESET);
	exynos_pcie_writel(pci->elbi_base, 0, PCIE_NONSTICKY_RESET);
}

static void exynos_pcie_deassert_core_reset(struct exynos_pcie *ep)
{
	struct dw_pcie *pci = &ep->pci;
	u32 val;

	val = exynos_pcie_readl(pci->elbi_base, PCIE_CORE_RESET);
	val |= PCIE_CORE_RESET_ENABLE;

	exynos_pcie_writel(pci->elbi_base, val, PCIE_CORE_RESET);
	exynos_pcie_writel(pci->elbi_base, 1, PCIE_STICKY_RESET);
	exynos_pcie_writel(pci->elbi_base, 1, PCIE_NONSTICKY_RESET);
	exynos_pcie_writel(pci->elbi_base, 1, PCIE_APP_INIT_RESET);
	exynos_pcie_writel(pci->elbi_base, 0, PCIE_APP_INIT_RESET);
}

/* GS101 PHY all power-down clear */
static void exynos_pcie_gs101_phy_all_pwrdn_clear(struct exynos_pcie *ep)
{
	void __iomem *phy = ep->phy_base;

	writel(0x28, phy + 0x0D8);
	mdelay(1);

	writel(0x00, phy + 0x404);
	writel(0x00, phy + 0x408);
	writel(0x00, phy + 0x40C);

	writel(0x00, phy + 0x800);
	writel(0x00, phy + 0x804);
	writel(0x00, phy + 0xA40);
	writel(0x00, phy + 0xA44);
	writel(0x00, phy + 0xA48);
	writel(0x00, phy + 0xA4C);
	writel(0x00, phy + 0xA50);

	writel(0x00, phy + 0x1000);
	writel(0x00, phy + 0x1004);
	writel(0x00, phy + 0x1240);
	writel(0x00, phy + 0x1244);
	writel(0x00, phy + 0x1248);
	writel(0x00, phy + 0x124C);
	writel(0x00, phy + 0x1250);
}

/* GS101 PHY calibration sequence (1:1 from Google vendor cal.c) */
static void exynos_pcie_gs101_phy_config(struct exynos_pcie *ep)
{
	void __iomem *elbi = ep->pci.elbi_base;
	void __iomem *phy = ep->phy_base;
	void __iomem *pcs = ep->phy_pcs_base;
	u32 val;

	/* Input clock path */
	writel(0x28, phy + 0x0D8);

	/* PCS MUX glitch workaround */
	val = readl(pcs + 0x008);
	val |= (1 << 7);
	writel(val, pcs + 0x008);

	/* PHY CMN_RST, INIT_RST, PORT_RST assert pulse via ELBI */
	writel(0x1, elbi + 0x1404);
	writel(0x1, elbi + 0x1408);
	writel(0x1, elbi + 0x1400);
	writel(0x0, elbi + 0x1404);
	writel(0x0, elbi + 0x1408);
	writel(0x0, elbi + 0x1400);
	udelay(10);

	writel(0x1, elbi + 0x1404);
	udelay(10);

	/* Common PMA settings */
	writel(0x50, phy + 0x018);
	writel(0x33, phy + 0x048);
	writel(0x01, phy + 0x068);
	writel(0x12, phy + 0x070);
	writel(0x00, phy + 0x08C);
	writel(0x21, phy + 0x090);
	writel(0x14, phy + 0x0B0);
	writel(0x50, phy + 0x0B8);
	writel(0x51, phy + 0x0E0);
	writel(0x00, phy + 0x100);
	writel(0x80, phy + 0x104);
	writel(0x38, phy + 0x140);
	writel(0xA4, phy + 0x180);
	writel(0x03, phy + 0x188); /* LCPLL 100MHz no divide */
	writel(0x38, phy + 0x2A8);
	writel(0x12, phy + 0x2E4);
	writel(0x80, phy + 0x400); /* PMA enable */
	writel(0x20, phy + 0x408);
	writel(0x00, phy + 0x550);
	writel(0x00, phy + 0x5A8);
	writel(0xFF, phy + 0x5EC);

	/* PCIe Type: RC */
	writel(0x02, phy + 0x458); /* 100MHz CLK on */
	writel(0x34, phy + 0x5B0); /* diff, control REFCLK source */
	writel(0x20, phy + 0x450); /* L1.2 delay */

	/* Lane 0 settings */
	writel(0x08, phy + 0x82C);
	writel(0x24, phy + 0x830);
	writel(0x80, phy + 0x878);
	writel(0x40, phy + 0x894);
	writel(0x00, phy + 0x8C0);
	writel(0x30, phy + 0x8F4);
	writel(0x05, phy + 0x908);
	writel(0xE0, phy + 0x90C);
	writel(0xD4, phy + 0x914);
	writel(0xD3, phy + 0x91C);
	writel(0xCE, phy + 0x920);
	writel(0x01, phy + 0x924);
	writel(0x35, phy + 0x928);
	writel(0xBA, phy + 0x92C);
	writel(0x41, phy + 0x930);
	writel(0x15, phy + 0x934);
	writel(0x13, phy + 0x938);
	writel(0x4E, phy + 0x93C);
	writel(0x43, phy + 0x948);
	writel(0xFC, phy + 0x94C);
	writel(0x10, phy + 0x954);
	writel(0x69, phy + 0x958);
	writel(0x40, phy + 0x964);
	writel(0xF6, phy + 0x9B4);
	writel(0x2D, phy + 0x9C0);
	writel(0xB7, phy + 0x9C4);
	writel(0x3C, phy + 0x9CC);
	writel(0x7E, phy + 0x9DC);
	writel(0x02, phy + 0xA40);
	writel(0x26, phy + 0xA70);
	writel(0x00, phy + 0xA74);
	writel(0x06, phy + 0xB40);
	writel(0x06, phy + 0xB44);
	writel(0x04, phy + 0xB48);
	writel(0x03, phy + 0xB4C);
	writel(0x03, phy + 0xB50);
	writel(0x03, phy + 0xB54);
	writel(0x03, phy + 0xB58);
	writel(0x03, phy + 0xB5C);
	writel(0x1B, phy + 0xC10);
	writel(0x10, phy + 0xC44);
	writel(0x10, phy + 0xC48);
	writel(0x10, phy + 0xC4C);
	writel(0x10, phy + 0xC50);
	writel(0x02, phy + 0xC54);
	writel(0x02, phy + 0xC58);
	writel(0x02, phy + 0xC5C);
	writel(0x02, phy + 0xC60);
	writel(0x02, phy + 0xC6C);
	writel(0x02, phy + 0xC70);
	writel(0xE7, phy + 0xCA8);
	writel(0x00, phy + 0xCAC);
	writel(0x0E, phy + 0xCB0);
	writel(0x1C, phy + 0xCCC);
	writel(0x05, phy + 0xCD4);
	writel(0x77, phy + 0xCD8);
	writel(0x7A, phy + 0xCDC);
	writel(0x2F, phy + 0xDB4);

	/* Gen4 TX termination resistor */
	writel(0x00, phy + 0x9CC);
	writel(0xFF, phy + 0xCD8);
	writel(0x6E, phy + 0xCDC);

	/* TX idrv */
	writel(0x0F, phy + 0x82C);
	writel(0x60, phy + 0x830);
	writel(0x7E, phy + 0x834);

	/* TX pre_lvl */
	writel(0x10, phy + 0x824);
	writel(0x4F, phy + 0x82C);
	writel(0x1F, phy + 0x818);
	writel(0x00, phy + 0x820);

	/* RX tuning */
	writel(0x3D, phy + 0x928);
	writel(0xCA, phy + 0x920);
	writel(0x2F, phy + 0xA08);
	writel(0xB8, phy + 0x92C);
	writel(0xF4, phy + 0x914);
	writel(0x55, phy + 0x96C);
	writel(0x78, phy + 0x988);
	writel(0x17, phy + 0x934);
	writel(0x4C, phy + 0x93C);
	writel(0x3B, phy + 0x994);
	writel(0x73, phy + 0x948);
	writel(0x3F, phy + 0xB9C);
	writel(0x20, phy + 0x9C8);
	writel(0xFF, phy + 0x9C4);
	writel(0x05, phy + 0xC08);
	writel(0x04, phy + 0xC3C);
	writel(0x04, phy + 0xC40);

	/* PCS settings */
	writel(0x00, pcs + 0x004);
	writel(0x700D5, pcs + 0x154);
	writel(0x300FF, pcs + 0x150);
	writel(0x40, pcs + 0x170);

	val = readl(pcs + 0x008);
	val &= ~((1 << 4) | (1 << 5));
	val |= (1 << 4);
	writel(val, pcs + 0x008);

	/* Release CMN and PORT resets */
	writel(0x1, elbi + 0x1400);
	writel(0x1, elbi + 0x1408);

	/* Additional PMA */
	val = readl(phy + 0x5D0);
	val |= (1 << 4);
	val &= ~(1 << 3);
	writel(val, phy + 0x5D0);

	/* AFC cal mode to restart */
	writel(0x4, phy + 0xBF4);
}

/* GS101 Intelligent Acceleration (IA) sequence for CDR lock */
static void exynos_pcie_gs101_use_ia(struct exynos_pcie *ep)
{
	void __iomem *ia = ep->ia_base;

	if (!ia)
		return;

	writel(0x400, ep->pci.elbi_base + 0x388);
	writel(ep->elbi_phys, ia + 0x30);
	writel(ep->phy_phys, ia + 0x34);
	writel(ep->ia_phys, ia + 0x38);
	writel(0x00023000, ia + 0x40);

	writel(0x50000004, ia + 0x100);
	writel(0x00000100, ia + 0x104);
	writel(0x20420008, ia + 0x108);
	writel(0x00000100, ia + 0x10C);
	writel(0x50000004, ia + 0x110);
	writel(0x00000400, ia + 0x114);
	writel(0x10000008, ia + 0x118);
	writel(0x00000000, ia + 0x11C);
	writel(0x40020008, ia + 0x120);
	writel(0x00000100, ia + 0x124);
	writel(0x50000004, ia + 0x128);
	writel(0x000000F0, ia + 0x12C);
	writel(0x20D10FC0, ia + 0x130);
	writel(0x000000F0, ia + 0x134);
	writel(0x40010A48, ia + 0x138);
	writel(0x00000020, ia + 0x13C);
	writel(0x40010A48, ia + 0x140);
	writel(0x00000030, ia + 0x144);
	writel(0x40010A48, ia + 0x148);
	writel(0x00000000, ia + 0x14C);
	writel(0x40010BF4, ia + 0x150);
	writel(0x00000005, ia + 0x154);
	writel(0x40010BF4, ia + 0x158);
	writel(0x00000004, ia + 0x15C);
	writel(0x30010FC0, ia + 0x160);
	writel(0x000000F0, ia + 0x164);
	writel(0x40010BF4, ia + 0x168);
	writel(0x00000005, ia + 0x16C);
	writel(0x40000008, ia + 0x170);
	writel(0x00000400, ia + 0x174);
	writel(0x80000000, ia + 0x178);
	writel(0x00000000, ia + 0x17C);
	writel(0x00000001, ia + 0x000);
}

/* GS101 link establishment sequence */
static int exynos_pcie_gs101_establish_link(struct exynos_pcie *ep)
{
	struct dw_pcie *pci = &ep->pci;
	void __iomem *elbi = pci->elbi_base;
	int try_cnt = 0;
	int count;
	u32 val;

	/* PMU power bit enable */
	if (ep->pmureg)
		regmap_update_bits(ep->pmureg, ep->pmu_offset,
				   GS101_PCIE_PMU_POWER_EN, GS101_PCIE_PMU_POWER_EN);

retry:
	/* Input clock un-gating */
	writel(0x0, ep->phy_base + 0x32C);

	/* Set EQ Off at DBI 0x890 */
	dw_pcie_write(pci->dbi_base + 0x890, 4, 0x12000);

	/* Assert #PERST HIGH (deassert reset) */
	if (ep->reset_gpio)
		gpiod_set_raw_value(ep->reset_gpio, 1);

	usleep_range(20000, 22000);

	/* ELBI register settings */
	val = readl(elbi + GS101_PCIE_APP_REQ_EXIT_L1_MODE);
	val |= (1 | (1 << 4)); /* APP_REQ_EXIT_L1_MODE | L1_REQ_NAK_CONTROL_MASTER */
	writel(val, elbi + GS101_PCIE_APP_REQ_EXIT_L1_MODE);

	writel(0x2, elbi + GS101_PCIE_LINKDOWN_RST_CTRL_SEL); /* MANUAL */
	writel(0x1, elbi + GS101_PCIE_APP_XFER_PENDING);

	val = readl(elbi + GS101_PCIE_QCH_SEL);
	val &= ~0x0fff; /* Unmask clock gating */
	writel(val, elbi + GS101_PCIE_QCH_SEL);

	writel(0x1, elbi + GS101_PCIE_MSTR_PEND_SEL_NAK);
	writel(0x1, elbi + GS101_PCIE_DBI_L1_EXIT_DISABLE);

	/* Enable history buffer */
	val = readl(elbi + GS101_PCIE_STATE_HISTORY_CHECK);
	val &= ~(1 << 2);
	writel(val, elbi + GS101_PCIE_STATE_HISTORY_CHECK);
	writel(0xffffffff, elbi + GS101_PCIE_STATE_POWER_S);
	writel(0xffffffff, elbi + GS101_PCIE_STATE_POWER_M);
	val = readl(elbi + GS101_PCIE_STATE_HISTORY_CHECK);
	val |= 0x3;
	writel(val, elbi + GS101_PCIE_STATE_HISTORY_CHECK);

	/* Enable LTSSM */
	writel(0x1, elbi + GS101_PCIE_APP_LTSSM_ENABLE);

	/* Wait for L0 */
	count = 0;
	while (count < 4800) {
		val = readl(elbi + GS101_PCIE_ELBI_RDLH_LINKUP) &
		      GS101_PCIE_ELBI_LTSSM_STATE_MASK;
		if (val == GS101_LTSSM_S_L0 || val == GS101_LTSSM_GEN3_L0)
			break;
		count++;
		usleep_range(10, 12);
	}

	if (count >= 4800) {
		try_cnt++;
		dev_err(pci->dev, "Link up timeout (try %d/10), LTSSM state: 0x%02x\n",
			try_cnt, val);
		if (try_cnt < 10) {
			if (ep->reset_gpio)
				gpiod_set_raw_value(ep->reset_gpio, 0);
			writel(0x0, elbi + GS101_PCIE_APP_LTSSM_ENABLE);
			msleep(10);
			goto retry;
		}
		return -ETIMEDOUT;
	}

	writel(0x0, elbi + GS101_PCIE_APP_XFER_PENDING);

	dev_info(pci->dev, "Link UP: LTSSM state L0 (0x%02x) in %d loops (~%d ms)\n",
		 val, count, (count * 11) / 1000);
	usleep_range(3000, 4000);
	return 0;
}

static int exynos_pcie_start_link(struct dw_pcie *pci)
{
	struct exynos_pcie *ep = to_exynos_pcie(pci);
	u32 val;

	if (ep->is_gs101)
		return exynos_pcie_gs101_establish_link(ep);

	val = exynos_pcie_readl(pci->elbi_base, PCIE_SW_WAKE);
	val &= ~PCIE_BUS_EN;
	exynos_pcie_writel(pci->elbi_base, val, PCIE_SW_WAKE);

	/* assert LTSSM enable */
	exynos_pcie_writel(pci->elbi_base, PCIE_ELBI_LTSSM_ENABLE,
			  PCIE_APP_LTSSM_ENABLE);
	return 0;
}

static void exynos_pcie_clear_irq_pulse(struct exynos_pcie *ep)
{
	struct dw_pcie *pci = &ep->pci;
	u32 val = exynos_pcie_readl(pci->elbi_base, PCIE_IRQ_PULSE);

	exynos_pcie_writel(pci->elbi_base, val, PCIE_IRQ_PULSE);
}

static irqreturn_t exynos_pcie_irq_handler(int irq, void *arg)
{
	struct exynos_pcie *ep = arg;
	struct dw_pcie *pci = &ep->pci;
	u32 val;

	if (ep->is_gs101) {
		val = readl(pci->elbi_base + GS101_PCIE_IRQ0);
		writel(val, pci->elbi_base + GS101_PCIE_IRQ0);
		val = readl(pci->elbi_base + GS101_PCIE_IRQ1);
		writel(val, pci->elbi_base + GS101_PCIE_IRQ1);
		val = readl(pci->elbi_base + GS101_PCIE_IRQ2);
		writel(val, pci->elbi_base + GS101_PCIE_IRQ2);
		return IRQ_HANDLED;
	}

	exynos_pcie_clear_irq_pulse(ep);
	return IRQ_HANDLED;
}

static void exynos_pcie_enable_irq_pulse(struct exynos_pcie *ep)
{
	struct dw_pcie *pci = &ep->pci;
	u32 val = IRQ_INTA_ASSERT | IRQ_INTB_ASSERT |
		  IRQ_INTC_ASSERT | IRQ_INTD_ASSERT;

	exynos_pcie_writel(pci->elbi_base, val, PCIE_IRQ_EN_PULSE);
	exynos_pcie_writel(pci->elbi_base, 0, PCIE_IRQ_EN_LEVEL);
	exynos_pcie_writel(pci->elbi_base, 0, PCIE_IRQ_EN_SPECIAL);
}

static void exynos_pcie_enable_irqs(struct exynos_pcie *ep)
{
	struct dw_pcie *pci = &ep->pci;

	if (ep->is_gs101) {
		writel(0x00154000, pci->elbi_base + GS101_PCIE_IRQ0_EN); /* INTA/B/C/D */
		writel(0x00000400, pci->elbi_base + GS101_PCIE_IRQ1_EN); /* Link down */
		writel(0x01030000, pci->elbi_base + GS101_PCIE_IRQ2_EN); /* MSI / CPL timeout */
	} else {
		exynos_pcie_enable_irq_pulse(ep);
	}
}

static u32 exynos_pcie_read_dbi(struct dw_pcie *pci, void __iomem *base,
				u32 reg, size_t size)
{
	struct exynos_pcie *ep = to_exynos_pcie(pci);
	u32 val;

	if (ep->is_gs101) {
		dw_pcie_read(base + reg, size, &val);
		return val;
	}

	exynos_pcie_sideband_dbi_r_mode(ep, true);
	dw_pcie_read(base + reg, size, &val);
	exynos_pcie_sideband_dbi_r_mode(ep, false);
	return val;
}

static void exynos_pcie_write_dbi(struct dw_pcie *pci, void __iomem *base,
				  u32 reg, size_t size, u32 val)
{
	struct exynos_pcie *ep = to_exynos_pcie(pci);

	if (ep->is_gs101) {
		dw_pcie_write(base + reg, size, val);
		return;
	}

	exynos_pcie_sideband_dbi_w_mode(ep, true);
	dw_pcie_write(base + reg, size, val);
	exynos_pcie_sideband_dbi_w_mode(ep, false);
}

static int exynos_pcie_rd_own_conf(struct pci_bus *bus, unsigned int devfn,
				   int where, int size, u32 *val)
{
	struct dw_pcie *pci = to_dw_pcie_from_pp(bus->sysdata);

	if (PCI_SLOT(devfn))
		return PCIBIOS_DEVICE_NOT_FOUND;

	*val = dw_pcie_read_dbi(pci, where, size);
	return PCIBIOS_SUCCESSFUL;
}

static int exynos_pcie_wr_own_conf(struct pci_bus *bus, unsigned int devfn,
				   int where, int size, u32 val)
{
	struct dw_pcie *pci = to_dw_pcie_from_pp(bus->sysdata);

	if (PCI_SLOT(devfn))
		return PCIBIOS_DEVICE_NOT_FOUND;

	dw_pcie_write_dbi(pci, where, size, val);
	return PCIBIOS_SUCCESSFUL;
}

static struct pci_ops exynos_pci_ops = {
	.read = exynos_pcie_rd_own_conf,
	.write = exynos_pcie_wr_own_conf,
};

static bool exynos_pcie_link_up(struct dw_pcie *pci)
{
	struct exynos_pcie *ep = to_exynos_pcie(pci);
	u32 val;

	if (ep->is_gs101) {
		val = readl(pci->elbi_base + GS101_PCIE_ELBI_RDLH_LINKUP) &
		      GS101_PCIE_ELBI_LTSSM_STATE_MASK;
		return (val >= GS101_LTSSM_S_RCVRY_LOCK &&
			val <= GS101_LTSSM_S_L1_IDLE);
	}

	val = exynos_pcie_readl(pci->elbi_base, PCIE_ELBI_RDLH_LINKUP);
	return val & PCIE_ELBI_XMLH_LINKUP;
}

static int exynos_pcie_host_init(struct dw_pcie_rp *pp)
{
	struct dw_pcie *pci = to_dw_pcie_from_pp(pp);
	struct exynos_pcie *ep = to_exynos_pcie(pci);

	if (ep->is_gs101) {
		/* Enable IO cache coherency */
		dw_pcie_write(pci->dbi_base + GS101_PCIE_COHERENCY_CONTROL_3_OFF, 4, 0x10101010);
		if (ep->sysreg_base) {
			u32 val = readl(ep->sysreg_base + GS101_PCIE_SYSREG_HSI2_SHARABILITY);
			val &= ~0x3;
			val |= 0x3;
			writel(val, ep->sysreg_base + GS101_PCIE_SYSREG_HSI2_SHARABILITY);
		}
		exynos_pcie_enable_irqs(ep);
		return 0;
	}

	pp->bridge->ops = &exynos_pci_ops;

	exynos_pcie_assert_core_reset(ep);

	phy_init(ep->phy);
	phy_power_on(ep->phy);

	exynos_pcie_deassert_core_reset(ep);
	exynos_pcie_enable_irqs(ep);

	return 0;
}

static const struct dw_pcie_host_ops exynos_pcie_host_ops = {
	.init = exynos_pcie_host_init,
};

static int exynos_add_pcie_port(struct exynos_pcie *ep,
				       struct platform_device *pdev)
{
	struct dw_pcie *pci = &ep->pci;
	struct dw_pcie_rp *pp = &pci->pp;
	struct device *dev = &pdev->dev;
	int ret;

	pp->irq = platform_get_irq(pdev, 0);
	if (pp->irq < 0)
		return pp->irq;

	pp->ops = &exynos_pcie_host_ops;
	if (!ep->is_gs101) {
		ret = devm_request_irq(dev, pp->irq, exynos_pcie_irq_handler,
				       IRQF_SHARED, "exynos-pcie", ep);
		if (ret) {
			dev_err(dev, "failed to request irq\n");
			return ret;
		}
		pp->msi_irq[0] = -ENODEV;
	} else {
		irq_clear_status_flags(pp->irq, IRQ_NOREQUEST);
	}

	ret = dw_pcie_host_init(pp);
	if (ret) {
		dev_err(dev, "failed to initialize host\n");
		return ret;
	}

	return 0;
}

static const struct dw_pcie_ops dw_pcie_ops = {
	.read_dbi = exynos_pcie_read_dbi,
	.write_dbi = exynos_pcie_write_dbi,
	.link_up = exynos_pcie_link_up,
	.start_link = exynos_pcie_start_link,
};

static int exynos_pcie_probe(struct platform_device *pdev)
{
	struct device *dev = &pdev->dev;
	struct exynos_pcie *ep;
	struct device_node *np = dev->of_node;
	struct resource *res;
	int ret;

	ep = devm_kzalloc(dev, sizeof(*ep), GFP_KERNEL);
	if (!ep)
		return -ENOMEM;

	ep->pci.dev = dev;
	ep->pci.ops = &dw_pcie_ops;

	ep->is_gs101 = of_device_is_compatible(np, "google,gs101-pcie") ||
		       of_device_is_compatible(np, "samsung,exynos-pcie-rc");

	ep->phy = devm_of_phy_optional_get(dev, np, NULL);
	if (IS_ERR(ep->phy))
		return PTR_ERR(ep->phy);

	ret = devm_clk_bulk_get_all_enabled(dev, &ep->clks);
	if (ret < 0)
		return ret;

	ep->supplies[0].supply = "vdd18";
	ep->supplies[1].supply = "vdd10";
	ret = devm_regulator_bulk_get(dev, ARRAY_SIZE(ep->supplies),
				      ep->supplies);
	if (ret)
		return ret;

	ret = regulator_bulk_enable(ARRAY_SIZE(ep->supplies), ep->supplies);
	if (ret)
		return ret;

	if (ep->is_gs101) {
		ep->pmureg = syscon_regmap_lookup_by_phandle(np, "samsung,pmu-syscon");
		if (IS_ERR(ep->pmureg))
			ep->pmureg = syscon_regmap_lookup_by_phandle(np, "samsung,syscon-phandle");
		if (IS_ERR(ep->pmureg)) {
			dev_err(dev, "failed to get PMU syscon regmap\n");
			ret = PTR_ERR(ep->pmureg);
			goto fail_probe;
		}

		if (of_property_read_u32(np, "pmu-offset", &ep->pmu_offset))
			ep->pmu_offset = 0x3ec4;

		ep->pci.elbi_base = devm_platform_ioremap_resource_byname(pdev, "elbi");
		if (IS_ERR(ep->pci.elbi_base)) {
			ret = PTR_ERR(ep->pci.elbi_base);
			goto fail_probe;
		}
		res = platform_get_resource_byname(pdev, IORESOURCE_MEM, "elbi");
		if (res)
			ep->elbi_phys = res->start;

		ep->phy_base = devm_platform_ioremap_resource_byname(pdev, "phy");
		if (IS_ERR(ep->phy_base)) {
			ret = PTR_ERR(ep->phy_base);
			goto fail_probe;
		}
		res = platform_get_resource_byname(pdev, IORESOURCE_MEM, "phy");
		if (res)
			ep->phy_phys = res->start;

		ep->phy_pcs_base = devm_platform_ioremap_resource_byname(pdev, "pcs");
		if (IS_ERR(ep->phy_pcs_base)) {
			ret = PTR_ERR(ep->phy_pcs_base);
			goto fail_probe;
		}

		ep->sysreg_base = devm_platform_ioremap_resource_byname(pdev, "sysreg");
		if (IS_ERR(ep->sysreg_base))
			ep->sysreg_base = NULL;

		ep->ia_base = devm_platform_ioremap_resource_byname(pdev, "ia");
		if (IS_ERR(ep->ia_base)) {
			ep->ia_base = NULL;
		} else {
			res = platform_get_resource_byname(pdev, IORESOURCE_MEM, "ia");
			if (res)
				ep->ia_phys = res->start;
		}

		res = platform_get_resource_byname(pdev, IORESOURCE_MEM, "dbi");
		if (res) {
			ep->pci.dbi_base = devm_pci_remap_cfg_resource(dev, res);
			if (IS_ERR(ep->pci.dbi_base)) {
				ret = PTR_ERR(ep->pci.dbi_base);
				goto fail_probe;
			}
			ep->pci.dbi_phys_addr = res->start;
		}

		/* GPIOs */
		ep->reset_gpio = devm_gpiod_get_optional(dev, "reset", GPIOD_OUT_LOW);
		if (IS_ERR(ep->reset_gpio)) {
			ret = PTR_ERR(ep->reset_gpio);
			goto fail_probe;
		}

		ep->wlan_gpio = devm_gpiod_get_optional(dev, "pcie,wlan", GPIOD_OUT_HIGH);
		if (!ep->wlan_gpio || IS_ERR(ep->wlan_gpio)) {
			struct device_node *wnp = of_get_child_by_name(np, "wifi@0,0");
			if (!wnp)
				wnp = of_get_child_by_name(np, "wlan");
			if (wnp) {
				ep->wlan_gpio = devm_fwnode_gpiod_get_index(dev,
						of_fwnode_handle(wnp),
						"wl_reg_on", 0, GPIOD_OUT_HIGH,
						"wl_reg_on");
				of_node_put(wnp);
				if (IS_ERR(ep->wlan_gpio))
					ep->wlan_gpio = NULL;
			}
		}

		/* Assert WL_REG_ON = 1 */
		if (ep->wlan_gpio) {
			gpiod_set_raw_value(ep->wlan_gpio, 1);
			msleep(20);
		}

		/* PMU isolation bypass & power enable */
		regmap_update_bits(ep->pmureg, ep->pmu_offset,
				   GS101_PCIE_PHY_BYPASS, GS101_PCIE_PHY_BYPASS);
		regmap_update_bits(ep->pmureg, ep->pmu_offset,
				   GS101_PCIE_PMU_POWER_EN, GS101_PCIE_PMU_POWER_EN);

		/* Calibrate GS101 PHY */
		exynos_pcie_gs101_phy_all_pwrdn_clear(ep);
		exynos_pcie_gs101_phy_config(ep);
		exynos_pcie_gs101_use_ia(ep);
	}

	platform_set_drvdata(pdev, ep);

	ret = exynos_add_pcie_port(ep, pdev);
	if (ret < 0)
		goto fail_probe;

	return 0;

fail_probe:
	if (ep->is_gs101) {
		if (ep->wlan_gpio)
			gpiod_set_raw_value(ep->wlan_gpio, 0);
		if (ep->pmureg) {
			regmap_update_bits(ep->pmureg, ep->pmu_offset,
					   GS101_PCIE_PHY_BYPASS, 0);
			regmap_update_bits(ep->pmureg, ep->pmu_offset,
					   GS101_PCIE_PMU_POWER_EN, 0);
		}
	} else {
		phy_exit(ep->phy);
	}
	regulator_bulk_disable(ARRAY_SIZE(ep->supplies), ep->supplies);

	return ret;
}

static void exynos_pcie_remove(struct platform_device *pdev)
{
	struct exynos_pcie *ep = platform_get_drvdata(pdev);

	dw_pcie_host_deinit(&ep->pci.pp);

	if (ep->is_gs101) {
		if (ep->reset_gpio)
			gpiod_set_raw_value(ep->reset_gpio, 0);
		writel(0x0, ep->pci.elbi_base + GS101_PCIE_APP_LTSSM_ENABLE);
		if (ep->wlan_gpio)
			gpiod_set_raw_value(ep->wlan_gpio, 0);
		if (ep->pmureg) {
			regmap_update_bits(ep->pmureg, ep->pmu_offset,
					   GS101_PCIE_PHY_BYPASS, 0);
			regmap_update_bits(ep->pmureg, ep->pmu_offset,
					   GS101_PCIE_PMU_POWER_EN, 0);
		}
		regulator_bulk_disable(ARRAY_SIZE(ep->supplies), ep->supplies);
		return;
	}

	exynos_pcie_assert_core_reset(ep);
	phy_power_off(ep->phy);
	phy_exit(ep->phy);
	regulator_bulk_disable(ARRAY_SIZE(ep->supplies), ep->supplies);
}

static int exynos_pcie_suspend_noirq(struct device *dev)
{
	struct exynos_pcie *ep = dev_get_drvdata(dev);

	if (ep->is_gs101) {
		/* Keep GS101 PCIe link/rails up during s2idle for WLAN wake coordination. */
		if (pm_suspend_target_state == PM_SUSPEND_TO_IDLE) {
			ep->suspended_keep_link = true;
			return 0;
		}
		ep->suspended_keep_link = false;
		if (ep->reset_gpio)
			gpiod_set_raw_value(ep->reset_gpio, 0);
		writel(0x0, ep->pci.elbi_base + GS101_PCIE_APP_LTSSM_ENABLE);
		regulator_bulk_disable(ARRAY_SIZE(ep->supplies), ep->supplies);
		return 0;
	}

	exynos_pcie_assert_core_reset(ep);
	phy_power_off(ep->phy);
	phy_exit(ep->phy);
	regulator_bulk_disable(ARRAY_SIZE(ep->supplies), ep->supplies);

	return 0;
}

static int exynos_pcie_gs101_reinit_link(struct exynos_pcie *ep)
{
	struct dw_pcie *pci = &ep->pci;
	struct dw_pcie_rp *pp = &pci->pp;
	int ret;

	exynos_pcie_gs101_phy_all_pwrdn_clear(ep);
	exynos_pcie_gs101_phy_config(ep);
	exynos_pcie_gs101_use_ia(ep);
	dw_pcie_setup_rc(pp);
	exynos_pcie_gs101_establish_link(ep);
	ret = dw_pcie_wait_for_link(pci);
	if (!ret)
		exynos_pcie_enable_irqs(ep);
	return ret;
}

static int exynos_pcie_resume_noirq(struct device *dev)
{
	struct exynos_pcie *ep = dev_get_drvdata(dev);
	struct dw_pcie *pci = &ep->pci;
	struct dw_pcie_rp *pp = &pci->pp;
	int ret;

	if (ep->is_gs101 && ep->suspended_keep_link) {
		ep->suspended_keep_link = false;
		if (exynos_pcie_link_up(pci)) {
			exynos_pcie_enable_irqs(ep);
			return 0;
		}
		dev_warn(dev, "GS101 PCIe link lost during s2idle; retraining\n");
		if (ep->reset_gpio)
			gpiod_set_raw_value(ep->reset_gpio, 0);
		writel(0x0, ep->pci.elbi_base + GS101_PCIE_APP_LTSSM_ENABLE);
		msleep(10);
		return exynos_pcie_gs101_reinit_link(ep);
	}

	ret = regulator_bulk_enable(ARRAY_SIZE(ep->supplies), ep->supplies);
	if (ret)
		return ret;

	if (ep->is_gs101)
		return exynos_pcie_gs101_reinit_link(ep);

	/* exynos_pcie_host_init controls ep->phy */
	exynos_pcie_host_init(pp);
	dw_pcie_setup_rc(pp);
	exynos_pcie_start_link(pci);
	return dw_pcie_wait_for_link(pci);
}

static int exynos_pcie_set_skip_bus_pm(struct pci_dev *pdev, void *data)
{
	pdev->skip_bus_pm = *(bool *)data;
	return 0;
}

static int exynos_pcie_suspend_late(struct device *dev)
{
	struct exynos_pcie *ep = dev_get_drvdata(dev);
	struct dw_pcie_rp *pp = &ep->pci.pp;
	bool skip = true;

	/*
	 * Keep GS101 PCIe endpoints in D0 across s2idle rather than triggering
	 * D3hot without controller L2/PME_Turn_Off support.
	 */
	if (ep->is_gs101 && pm_suspend_target_state == PM_SUSPEND_TO_IDLE &&
	    pp->bridge && pp->bridge->bus)
		pci_walk_bus(pp->bridge->bus, exynos_pcie_set_skip_bus_pm, &skip);

	return 0;
}

static const struct dev_pm_ops exynos_pcie_pm_ops = {
	LATE_SYSTEM_SLEEP_PM_OPS(exynos_pcie_suspend_late, NULL)
	NOIRQ_SYSTEM_SLEEP_PM_OPS(exynos_pcie_suspend_noirq,
				  exynos_pcie_resume_noirq)
};

static const struct of_device_id exynos_pcie_of_match[] = {
	{ .compatible = "google,gs101-pcie", },
	{ .compatible = "samsung,exynos-pcie-rc", },
	{ .compatible = "samsung,exynos5433-pcie", },
	{ },
};
MODULE_DEVICE_TABLE(of, exynos_pcie_of_match);

static struct platform_driver exynos_pcie_driver = {
	.probe		= exynos_pcie_probe,
	.remove		= exynos_pcie_remove,
	.driver = {
		.name	= "exynos-pcie",
		.of_match_table = exynos_pcie_of_match,
		.pm		= &exynos_pcie_pm_ops,
	},
};

static int __init exynos_pcie_init(void)
{
	struct device_node *np;

	/*
	 * Bootloader overlay fragments append 3 empty anchor placeholder
	 * phandles to pcie@14520000 pinctrl-0, causing driver-core pin
	 * binding to fail with -EPROBE_DEFER. Trim pinctrl-0 to 8 bytes
	 * (2 valid phandles: pcie1_clkreq and pcie1_perst).
	 */
	np = of_find_node_by_path("/soc@0/pcie@14520000");
	if (!np)
		np = of_find_compatible_node(NULL, NULL, "google,gs101-pcie");
	if (np) {
		struct property *prop = of_find_property(np, "pinctrl-0", NULL);
		if (prop && prop->length > 8) {
			pr_info("exynos-pcie: trimming pinctrl-0 from %d to 8 bytes to drop overlay anchors\n",
				prop->length);
			prop->length = 8;
		}
		of_node_put(np);
	}

	return platform_driver_register(&exynos_pcie_driver);
}
module_init(exynos_pcie_init);

static void __exit exynos_pcie_exit(void)
{
	platform_driver_unregister(&exynos_pcie_driver);
}
module_exit(exynos_pcie_exit);

MODULE_DESCRIPTION("Samsung Exynos / Google GS101 PCIe host controller driver");
MODULE_AUTHOR("Gregor Sprint <gregor@sprintcx.de>");
MODULE_LICENSE("GPL");
