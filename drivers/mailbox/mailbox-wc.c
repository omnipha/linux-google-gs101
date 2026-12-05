// SPDX-License-Identifier: GPL-2.0-only
/*
 * Google Whitechapel AoC Mailbox Driver
 *
 * Copyright (c) 2019 Google LLC
 */

#include <linux/interrupt.h>
#include <linux/io.h>
#include <linux/kernel.h>
#include <linux/mailbox_controller.h>
#include <linux/module.h>
#include <linux/of.h>
#include <linux/platform_device.h>
#include <linux/pm.h>

#define MB_INTGR0		0x0020
#define MB_INTCR1		0x0044
#define MB_INTMR1		0x0048
#define MB_INTSR0		0x002c
#define MB_INTSR1		0x004c
#define MB_SHARED(i)		(0x0080 + ((i) * 4))

#define MBOX_WC_INTERRUPTS	16
#define MBOX_WC_SHARED_REGS	8

struct wc_mbox_priv {
	void __iomem *base;
	struct mbox_controller mbox;
	struct mbox_chan chans[MBOX_WC_INTERRUPTS];
	u32 sleep_mask;
	u32 non_waking_services;
	int irq;
};

static int wc_mbox_channel_index(struct mbox_chan *chan)
{
	struct wc_mbox_priv *priv = container_of(chan->mbox, struct wc_mbox_priv, mbox);
	int idx = chan - priv->chans;

	if (idx < 0 || idx >= MBOX_WC_INTERRUPTS)
		return -EINVAL;
	return idx;
}

static irqreturn_t wc_mbox_irq_handler(int irq, void *dev_id)
{
	struct wc_mbox_priv *priv = dev_id;
	u32 data[MBOX_WC_SHARED_REGS];
	u32 status;
	int i;

	for (i = 0; i < MBOX_WC_SHARED_REGS; i++)
		data[i] = ioread32(priv->base + MB_SHARED(i));

	status = ioread32(priv->base + MB_INTSR1);
	for (i = 0; i < MBOX_WC_INTERRUPTS; i++) {
		if (status & BIT(i)) {
			iowrite32(BIT(i), priv->base + MB_INTCR1);
			if (priv->chans[i].cl)
				mbox_chan_received_data(&priv->chans[i], data);
		}
	}

	return IRQ_HANDLED;
}

static int wc_mbox_send_data(struct mbox_chan *chan, void *data)
{
	struct wc_mbox_priv *priv = container_of(chan->mbox, struct wc_mbox_priv, mbox);
	u32 *regs = data;
	int idx, i;

	idx = wc_mbox_channel_index(chan);
	if (idx < 0)
		return idx;

	if (data) {
		if (ioread32(priv->base + MB_INTSR0) & BIT(idx))
			return -EBUSY;

		for (i = 0; i < MBOX_WC_SHARED_REGS; i++)
			iowrite32(regs[i], priv->base + MB_SHARED(i));
	}

	iowrite32(BIT(idx), priv->base + MB_INTGR0);
	return 0;
}

static int wc_mbox_startup(struct mbox_chan *chan)
{
	struct wc_mbox_priv *priv = container_of(chan->mbox, struct wc_mbox_priv, mbox);
	int idx = wc_mbox_channel_index(chan);
	u32 mask;

	if (idx < 0)
		return idx;

	mask = ioread32(priv->base + MB_INTMR1) & ~BIT(idx);
	iowrite32(mask, priv->base + MB_INTMR1);
	return 0;
}

static void wc_mbox_shutdown(struct mbox_chan *chan)
{
	struct wc_mbox_priv *priv = container_of(chan->mbox, struct wc_mbox_priv, mbox);
	int idx = wc_mbox_channel_index(chan);
	u32 mask;

	if (idx < 0)
		return;

	mask = ioread32(priv->base + MB_INTMR1) | BIT(idx);
	iowrite32(mask, priv->base + MB_INTMR1);
}

static bool wc_mbox_last_tx_done(struct mbox_chan *chan)
{
	struct wc_mbox_priv *priv = container_of(chan->mbox, struct wc_mbox_priv, mbox);

	return ioread32(priv->base + MB_INTSR0) == 0;
}

static bool wc_mbox_peek_data(struct mbox_chan *chan)
{
	struct wc_mbox_priv *priv = container_of(chan->mbox, struct wc_mbox_priv, mbox);
	int idx = wc_mbox_channel_index(chan);

	if (idx < 0)
		return false;

	return !!(ioread32(priv->base + MB_INTSR1) & BIT(idx));
}

static const struct mbox_chan_ops wc_mbox_chan_ops = {
	.send_data = wc_mbox_send_data,
	.startup = wc_mbox_startup,
	.shutdown = wc_mbox_shutdown,
	.last_tx_done = wc_mbox_last_tx_done,
	.peek_data = wc_mbox_peek_data,
};

static int wc_mbox_suspend(struct device *dev)
{
	struct wc_mbox_priv *priv = dev_get_drvdata(dev);
	u32 waking_mask;

	priv->sleep_mask = ioread32(priv->base + MB_INTMR1);
	waking_mask = priv->sleep_mask & ~priv->non_waking_services;
	iowrite32(waking_mask, priv->base + MB_INTMR1);
	enable_irq_wake(priv->irq);
	return 0;
}

static int wc_mbox_resume(struct device *dev)
{
	struct wc_mbox_priv *priv = dev_get_drvdata(dev);

	disable_irq_wake(priv->irq);
	iowrite32(priv->sleep_mask, priv->base + MB_INTMR1);
	return 0;
}

static DEFINE_SIMPLE_DEV_PM_OPS(wc_mbox_pm_ops, wc_mbox_suspend, wc_mbox_resume);

static int wc_mbox_probe(struct platform_device *pdev)
{
	struct device *dev = &pdev->dev;
	struct wc_mbox_priv *priv;
	int ret, i;

	priv = devm_kzalloc(dev, sizeof(*priv), GFP_KERNEL);
	if (!priv)
		return -ENOMEM;

	priv->base = devm_platform_ioremap_resource(pdev, 0);
	if (IS_ERR(priv->base))
		return PTR_ERR(priv->base);

	priv->irq = platform_get_irq(pdev, 0);
	if (priv->irq < 0)
		return priv->irq;

	of_property_read_u32(dev->of_node, "wc-mbox-non-wake-channels",
			     &priv->non_waking_services);

	priv->mbox.num_chans = MBOX_WC_INTERRUPTS;
	priv->mbox.txpoll_period = 2;
	priv->mbox.txdone_poll = true;
	priv->mbox.dev = dev;
	priv->mbox.ops = &wc_mbox_chan_ops;
	priv->mbox.chans = priv->chans;
	for (i = 0; i < MBOX_WC_INTERRUPTS; i++)
		priv->chans[i].mbox = &priv->mbox;

	platform_set_drvdata(pdev, priv);

	/* Start with all interrupts masked */
	iowrite32(0xffff, priv->base + MB_INTMR1);

	ret = devm_request_irq(dev, priv->irq, wc_mbox_irq_handler,
			       IRQF_TRIGGER_HIGH, dev_name(dev), priv);
	if (ret)
		return dev_err_probe(dev, ret, "Failed to request IRQ\n");

	ret = devm_mbox_controller_register(dev, &priv->mbox);
	if (ret)
		return dev_err_probe(dev, ret, "Failed to register mailbox\n");

	return 0;
}

static const struct of_device_id wc_mbox_match[] = {
	{ .compatible = "google,mailbox-whitechapel" },
	{ /* sentinel */ }
};
MODULE_DEVICE_TABLE(of, wc_mbox_match);

static struct platform_driver wc_mbox_driver = {
	.probe = wc_mbox_probe,
	.driver = {
		.name = "wc-mbox",
		.pm = pm_sleep_ptr(&wc_mbox_pm_ops),
		.of_match_table = wc_mbox_match,
	},
};
module_platform_driver(wc_mbox_driver);

MODULE_DESCRIPTION("Google Whitechapel AoC Mailbox Driver");
MODULE_AUTHOR("Craig Dooley (Google)");
MODULE_LICENSE("GPL");
