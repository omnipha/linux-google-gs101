# SPDX-License-Identifier: GPL-2.0-only
ccflags-y += -I$(srctree)/$(src)/cal

gs101-drm-y := \
	cal/decon_reg.o \
	cal/dsim_reg.o \
	cal/dpp_reg.o \
	cal/exynos_drm_format.o \
	gs101_drm_dpp.o \
	gs101_drm_dsim.o \
	gs101_drm_decon.o \
	gs101_drm_drv.o

obj-$(CONFIG_DRM_GS101) += gs101-drm.o
