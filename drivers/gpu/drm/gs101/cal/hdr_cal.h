/* SPDX-License-Identifier: GPL-2.0-only */
#ifndef __GS101_HDR_CAL_STUB_H__
#define __GS101_HDR_CAL_STUB_H__

#include <drm/drm_print.h>

static inline void hdr_regs_desc_init(void __iomem *regs, phys_addr_t start,
				      const char *name, u32 id) { }
static inline void hdr_reg_set_hdr(u32 id, bool en) { }

#endif /* __GS101_HDR_CAL_STUB_H__ */
