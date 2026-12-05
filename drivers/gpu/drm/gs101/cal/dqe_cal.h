/* SPDX-License-Identifier: GPL-2.0-only */
#ifndef __GS101_DQE_CAL_STUB_H__
#define __GS101_DQE_CAL_STUB_H__

#include <drm/drm_print.h>

enum dqe_version { DQE_V1 = 0, DQE_V2 };

static inline void dqe_reg_init(u32 id) { }
static inline void dqe_dump(struct drm_printer *p, u32 id) { }

#endif /* __GS101_DQE_CAL_STUB_H__ */
