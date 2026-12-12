# SPDX-License-Identifier: Apache-2.0
#
# The G3 boot image (docs/adr/0008): handover's ramdisk from the prebuilt
# kernel project (tools/make-onyx-g3-kernel-prebuilts.py) with this build's
# first stage init, packed by make-onyx-g3-boot.py. BoardConfig.mk names the
# result BOARD_PREBUILT_BOOTIMAGE, so the build copies it to boot.img and
# target-files keeps it as PREBUILT_IMAGES/boot.img, which signing does not
# rebuild.

LOCAL_PATH := $(call my-dir)

ifeq ($(TARGET_DEVICE),onyx)
ifneq ($(BOARD_PREBUILT_BOOTIMAGE),)

$(BOARD_PREBUILT_BOOTIMAGE): PRIVATE_TOOL := $(LOCAL_PATH)/make-onyx-g3-boot.py
$(BOARD_PREBUILT_BOOTIMAGE): PRIVATE_CMDLINE := $(ONYX_G3_BOOT_CMDLINE)
$(BOARD_PREBUILT_BOOTIMAGE): $(LOCAL_PATH)/make-onyx-g3-boot.py \
		$(ONYX_G3_KERNEL_DIR)/SHA256SUMS \
		$(TARGET_RAMDISK_OUT)/init \
		system/tools/mkbootimg/mkbootimg.py
	python3 $(PRIVATE_TOOL) $(ONYX_G3_KERNEL_DIR) $(TARGET_RAMDISK_OUT)/init \
		system/tools/mkbootimg/mkbootimg.py "$(PRIVATE_CMDLINE)" $@

endif
endif
