# SPDX-License-Identifier: Apache-2.0

TARGET_ARCH := arm64
TARGET_ARCH_VARIANT := armv8-a
TARGET_CPU_VARIANT := cortex-a53
TARGET_CPU_ABI := arm64-v8a
TARGET_2ND_ARCH := arm
TARGET_2ND_ARCH_VARIANT := armv8-a
TARGET_2ND_CPU_VARIANT := cortex-a53
TARGET_2ND_CPU_ABI := armeabi-v7a
TARGET_2ND_CPU_ABI2 := armeabi

TARGET_BOARD_PLATFORM := mt8168
TARGET_BOOTLOADER_BOARD_NAME := onyx
TARGET_NO_BOOTLOADER := true

BOARD_FLASH_BLOCK_SIZE := 131072
BOARD_SYSTEMIMAGE_PARTITION_SIZE := 3221225472
BOARD_SYSTEMIMAGE_FILE_SYSTEM_TYPE := ext4
BOARD_VENDORIMAGE_PARTITION_SIZE := 234881024
BOARD_VENDORIMAGE_FILE_SYSTEM_TYPE := ext4
TARGET_COPY_OUT_VENDOR := vendor

# /metadata (aconfigd, vold checkpoints, apexd sessions) on the cache
# partition, which Android 17 does not use otherwise; see
# rootdir/etc/fstab.mt8168. This only creates the /metadata mount point.
BOARD_USES_METADATA_PARTITION := true
# The size only, for ota_from_target_files (cache_size bounds the block
# transfers of the non-A/B package); without a file system type no
# cache.img is built, and the build leaves cache_size out of misc_info, so
# tools/sign-onyx-g3-target-files.sh adds it from this value.
BOARD_CACHEIMAGE_PARTITION_SIZE := 524288000

# File labels of the system services this device adds (sepolicy/private).
SYSTEM_EXT_PRIVATE_SEPOLICY_DIRS += device/amazon/onyx/sepolicy/private

# VINTF for the stock Fire OS 7 vendor (target-level 3, sepolicy 28.0,
# System SDK 28). compatibility_matrix.3.xml is the unmodified LineageOS 20
# copy (hardware/interfaces 91fa300c); see vintf/README.md.
DEVICE_FRAMEWORK_COMPATIBILITY_MATRIX_FILE := \
    device/amazon/onyx/vintf/compatibility_matrix.3.xml \
    device/amazon/onyx/vintf/framework_compatibility_matrix-onyx-stock-vendor.xml \
    device/amazon/onyx/vintf/framework_compatibility_matrix-kernel-6.18.xml
DEVICE_FRAMEWORK_MANIFEST_FILE := \
    device/amazon/onyx/vintf/framework_manifest-system-sdk-28.xml

# No libui legacy_gralloc (mapper 2.0, test 329): the vendor addon carries
# minigbm's AIDL allocator and stable-C mapper (graphics/Android.bp, ADR 0006).

# Mesa 24.3.4 in external/mesa (local_manifests/onyx-g3.xml, patches
# tools/patches/lineage-24/mesa-*): panfrost only, buffers through gralloc0
# (cros_api), and libc++/libcutils/libdrm linked in, so that the
# same-process libraries resolve against the stock vendor's VNDK 28 and
# the LLNDK only (docs/PORTING_PLAN.md, 2026-12-04).
BOARD_MESA3D_USES_MESON_BUILD := true
BOARD_MESA3D_SRC_DIR := external/mesa
BOARD_MESA3D_GALLIUM_DRIVERS := panfrost
BOARD_MESA3D_VULKAN_DRIVERS :=
BOARD_MESA3D_NO_IMAPPER4 := true
BOARD_MESA3D_STATIC_VENDOR_DEPS := true

# libcamera for the 6.18 camera APEX (camera/libcamera/Android.mk).
BOARD_LIBCAMERA_USES_MESON_BUILD := true

# LineageOS recovery for the recovery partition (40 MiB) on the 6.18 kernel
# (docs/PORTING_PLAN.md, Step G3-u 0 and 2c; docs/adr/0008). The kernel and
# the modules come from the prebuilt kernel project
# (tools/make-onyx-g3-kernel-prebuilts.py): the kernel blob (shim, Image,
# DTB), and the modules of configs/onyx-6.18-recovery-modules.txt, which first
# stage init loads in recovery (modules.load.recovery). The image is in the
# form the stock LK loads (header version 1, page 2048, the stock offsets).
# The cmdline is the one of the recovery of test 392, with the 900 s
# diagnostic watchdog (tools/patches/ack-6.18/0020).
ONYX_G3_KERNEL_DIR := device/amazon/onyx-g3-kernel
TARGET_PREBUILT_KERNEL := $(ONYX_G3_KERNEL_DIR)/kernel
-include $(ONYX_G3_KERNEL_DIR)/recovery-modules.mk
# build/make takes only the base and the page size as variables; the header
# version and the offsets go to mkbootimg through BOARD_MKBOOTIMG_ARGS (as in
# device/google/cuttlefish).
BOARD_BOOT_HEADER_VERSION := 1
BOARD_KERNEL_BASE := 0x40000000
BOARD_KERNEL_PAGESIZE := 2048
BOARD_MKBOOTIMG_ARGS := --header_version $(BOARD_BOOT_HEADER_VERSION) \
    --kernel_offset 0x00080000 --ramdisk_offset 0x15000000 \
    --second_offset 0x00f00000 --tags_offset 0x14000000
BOARD_KERNEL_CMDLINE := bootopt=64S3,32N2,64N2 clk_ignore_unused pd_ignore_unused regulator_ignore_unused

# The boot image (Step 2d, docs/adr/0008): handover's ramdisk with this
# build's first stage init, packed in the build by boot/Android.mk from the
# prebuilt kernel project. The cmdline is the one of the boot of test 397
# without "debug" and without the trials' watchdog deadline
# (mtk_wdt.deadline=900 reset the device 15 minutes after every boot, test
# 436): release images carry no test features.
BOARD_BOOTIMAGE_PARTITION_SIZE := 33554432
BOARD_PREBUILT_BOOTIMAGE = $(PRODUCT_OUT)/obj/PACKAGING/onyx_g3_boot_intermediates/boot.img
ONYX_G3_BOOT_CMDLINE := bootopt=64S3,32N2,64N2 clk_ignore_unused pd_ignore_unused regulator_ignore_unused

# The update package (Step 2e, docs/adr/0008): releasetools.py adds the
# vendor addon (addon/Android.mk, RADIO/ of the target files) and recovery.
TARGET_RELEASETOOLS_EXTENSIONS := device/amazon/onyx
# onyx has no A/B slots. The build takes an unset AB_OTA_UPDATER as true
# (build/make/core/board_config.mk), which makes ota_from_target_files
# produce an A/B payload. The stock vendor image carries no recovery patch:
# tools/patches/lineage-24/build-make-recovery-patch-prebuilt-vendor.patch
# lets the non-A/B package go without it, as LineageOS 20 did.
AB_OTA_UPDATER := false

BOARD_RECOVERYIMAGE_PARTITION_SIZE := 41943040
TARGET_RECOVERY_FSTAB := device/amazon/onyx/rootdir/etc/recovery.fstab
# minui allocates the DRM framebuffer in this format; without it, it took
# RGB565 and drew 4-byte pixels past the end of the buffer (SIGSEGV, test
# 388). RGBX_8888 is DRM_FORMAT_XBGR8888, which mediatek-drm scans out.
TARGET_RECOVERY_PIXEL_FORMAT := RGBX_8888
