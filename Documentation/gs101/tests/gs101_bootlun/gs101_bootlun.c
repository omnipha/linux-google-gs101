// SPDX-License-Identifier: GPL-2.0
/*
 * gs101_bootlun - transient helper: read / write the UFS bBootLunEn attribute
 * (QUERY_ATTR_IDN_BOOT_LU_EN) on Pixel 6 (gs101) from the running kernel.
 *
 * ufshcd_query_attr() is not exported; its address is resolved via a kprobe
 * registration (register_kprobe + unregister_kprobe, no handler is ever armed).
 * Before calling, the KCFI type hash in front of the target is compared with the
 * value this module was built to expect, so a type mismatch refuses instead of
 * triggering a CFI panic.
 *
 * Params: write=0 (read only, default) or write=1 with value=1 (LU A) / 2 (LU B).
 * init returns 0 on success; unload with rmmod right after.
 */
#include <linux/module.h>
#include <linux/kprobes.h>
#include <linux/pm_runtime.h>
#include <scsi/scsi_host.h>
#include <scsi/scsi_device.h>
#include <ufs/ufshcd.h>

static int write;
module_param(write, int, 0444);
static int value;
module_param(value, int, 0444);
static uint expect_kcfi;
module_param(expect_kcfi, uint, 0444);
static int kcfi_off = 4;
module_param(kcfi_off, int, 0444);

typedef int (*query_attr_t)(struct ufs_hba *, enum query_opcode, enum attr_idn,
			    u8, u8, u32 *);

static int do_query(query_attr_t fn, struct ufs_hba *hba, enum query_opcode op, u32 *val)
{
	int ret;

	down(&hba->host_sem);
	pm_runtime_get_sync(&hba->ufs_device_wlun->sdev_gendev);
	ret = fn(hba, op, QUERY_ATTR_IDN_BOOT_LU_EN, 0, 0, val);
	pm_runtime_put_sync(&hba->ufs_device_wlun->sdev_gendev);
	up(&hba->host_sem);
	return ret;
}

static int __init gs101_bootlun_init(void)
{
	struct kprobe kp = { .symbol_name = "ufshcd_query_attr" };
	struct Scsi_Host *shost;
	struct ufs_hba *hba;
	query_attr_t fn;
	u32 val = 0, kcfi;
	int ret;

	if (write && value != 1 && value != 2)
		return -EINVAL;
	ret = register_kprobe(&kp);
	if (ret) {
		pr_err("gs101_bootlun: register_kprobe failed %d\n", ret);
		return ret;
	}
	fn = (query_attr_t)kp.addr;
	unregister_kprobe(&kp);
	kcfi = *(u32 *)((u8 *)fn - kcfi_off);
	pr_info("gs101_bootlun: ufshcd_query_attr=%px kcfi@-%d=0x%08x expect=0x%08x\n",
		fn, kcfi_off, kcfi, expect_kcfi);
	if (kcfi != expect_kcfi) {
		pr_err("gs101_bootlun: KCFI hash mismatch, refusing\n");
		return -EINVAL;
	}
	shost = scsi_host_lookup(0);
	if (!shost)
		return -ENODEV;
	if (strcmp(shost->hostt->proc_name ?: "", "ufshcd")) {
		pr_err("gs101_bootlun: host0 is not ufshcd\n");
		scsi_host_put(shost);
		return -ENODEV;
	}
	hba = shost_priv(shost);
	ret = do_query(fn, hba, UPIU_QUERY_OPCODE_READ_ATTR, &val);
	pr_info("gs101_bootlun: READ bBootLunEn ret=%d val=0x%08x\n", ret, val);
	if (!ret && write) {
		u32 w = value;

		ret = do_query(fn, hba, UPIU_QUERY_OPCODE_WRITE_ATTR, &w);
		pr_info("gs101_bootlun: WRITE bBootLunEn=%d ret=%d\n", value, ret);
		if (!ret) {
			val = 0;
			ret = do_query(fn, hba, UPIU_QUERY_OPCODE_READ_ATTR, &val);
			pr_info("gs101_bootlun: READBACK bBootLunEn ret=%d val=0x%08x\n", ret, val);
			if (!ret && val != value)
				ret = -EIO;
		}
	}
	scsi_host_put(shost);
	return ret;
}

static void __exit gs101_bootlun_exit(void) { }

module_init(gs101_bootlun_init);
module_exit(gs101_bootlun_exit);
MODULE_LICENSE("GPL");
MODULE_DESCRIPTION("transient gs101 UFS bBootLunEn read/write helper");
