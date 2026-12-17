# SPDX-License-Identifier: Apache-2.0

$(call inherit-product, $(SRC_TARGET_DIR)/product/core_64_bit.mk)
$(call inherit-product, $(SRC_TARGET_DIR)/product/full_base.mk)
# Test builds: ONYX_G3_TEST_BUILD=true in the environment (tools/onyx-g3-build.sh
# passes it on). They add what the automated trials need: adb on from the
# first boot without authorization, adb root, larger log buffers and logcat
# in the kernel log. Release builds leave the variable unset and carry none of
# it: they behave like LineageOS's own builds (adb off and authorized,
# ro.debuggable=0).
# LineageOS's common.mk adds ro.adb.secure=1 (system_ext) and
# PRODUCT_NOT_DEBUGGABLE_IN_USERDEBUG unless WITH_ADB_INSECURE is set. The
# recovery's single prop.default lists system_ext after product, so its
# ro.adb.secure=1 won over the product setting below (test 389). It must be
# set before the inherit, as common.mk tests it with ifdef.
ifeq ($(ONYX_G3_TEST_BUILD),true)
WITH_ADB_INSECURE := true
endif
$(call inherit-product, vendor/lineage/config/common_full_tablet_wifionly.mk)

PRODUCT_NAME := lineage_onyx_g3
PRODUCT_DEVICE := onyx
PRODUCT_BRAND := Amazon
PRODUCT_MODEL := KFONWI
PRODUCT_MANUFACTURER := Amazon
PRODUCT_CHARACTERISTICS := tablet
PRODUCT_SHIPPING_API_LEVEL := 28

# The configuration check uses the separately built 6.18 kernel.
# A matching Android 17 vendor implementation will be developed separately.
PRODUCT_BUILD_BOOT_IMAGE := false
# The recovery ramdisk for the 6.18 LineageOS recovery (BoardConfig.mk).
PRODUCT_BUILD_RECOVERY_IMAGE := true
PRODUCT_BUILD_VENDOR_IMAGE := false

# SELinux: mapping for the stock vendor policy version 28.0.0 (Android.bp).
PRODUCT_PACKAGES += \
    onyx_plat_28.0.0.cil \
    onyx_plat_28.0.0.compat.cil \
    onyx_system_ext_28.0.0.compat.cil

# VNDK 28 libraries for the stock vendor (Android.bp, com.android.vndk.v28).
PRODUCT_EXTRA_VNDK_VERSIONS := 28

# First boot on the 6.18 recovery's handover (docs/PORTING_PLAN.md, G3).
# fstab with the first stage vendor mount (Android 17 reads no device tree
# fstab), the bind mounts over stock vendor files, and zram.
PRODUCT_COPY_FILES += \
    device/amazon/onyx/rootdir/etc/fstab.mt8168:$(TARGET_COPY_OUT_SYSTEM)/etc/fstab.mt8168 \
    device/amazon/onyx/rootdir/etc/fstab.zram:$(TARGET_COPY_OUT_SYSTEM)/etc/fstab.zram \
    device/amazon/onyx/rootdir/etc/init.mt8168.rc:$(TARGET_COPY_OUT_ROOT)/init.mt8168.rc \
    device/amazon/onyx/rootdir/etc/init.onyx.rc:$(TARGET_COPY_OUT_SYSTEM)/etc/init/init.onyx.rc \
    device/amazon/onyx/rootdir/etc/voice_dsp_audio_policy_configuration.xml:$(TARGET_COPY_OUT_SYSTEM)/etc/onyx/voice_dsp_audio_policy_configuration.xml

ifeq ($(ONYX_G3_TEST_BUILD),true)
PRODUCT_COPY_FILES += \
    device/amazon/onyx/rootdir/etc/init.onyx-test.rc:$(TARGET_COPY_OUT_SYSTEM)/etc/init/init.onyx-test.rc
endif

# The LineageOS recovery on 6.18: the USB controller for its configfs gadget.
PRODUCT_COPY_FILES += \
    device/amazon/onyx/rootdir/etc/init.recovery.mt8168.rc:$(TARGET_COPY_OUT_RECOVERY)/root/init.recovery.mt8168.rc

# The recovery's backlight: its default, /sys/class/leds/lcd-backlight, is
# not in the recovery ("Failed to read max brightness", test 388); the MT6370
# backlight is, loaded by first stage init.
PRODUCT_PRODUCT_PROPERTIES += \
    ro.recovery.ui.brightness_file=/sys/class/backlight/mt6370-backlight/brightness \
    ro.recovery.ui.max_brightness_file=/sys/class/backlight/mt6370-backlight/max_brightness

# framework-res values (overlay/FrameworksResOnyx).
PRODUCT_PACKAGES += \
    FrameworksResOnyx

# SystemUI values (overlay/SystemUIResOnyx): the power button on the top edge.
PRODUCT_PACKAGES += \
    SystemUIResOnyx

# Sets the 6.18 audio routing at boot and follows the jack (init.onyx.rc).
PRODUCT_PACKAGES += \
    onyx-audio-jack \
    tinymix

# The V4L2 Codec2 HAL on the system partition (external/v4l2_codec2 with
# tools/patches/lineage-24/v4l2_codec2-*): hardware H.264 encoding on 6.18,
# which camera recording needs (the software encoders' input surface asks the
# camera for RGBA_8888, which libcamera's HAL cannot give, test 353), and the
# H.264, VP8 and VP9 decoders, whose MM21 output is detiled by the CPU
# (v4l2_codec2-0002, codec2/media_codecs_c2.xml). The 6.18 vendor image carries
# the stock vpud with the VCU ION shim (codec2/vpud.rc, vcu-ion-shim).
PRODUCT_SOONG_NAMESPACES += external/v4l2_codec2
PRODUCT_PACKAGES += \
    android.hardware.media.c2-service-v4l2
PRODUCT_COPY_FILES += \
    device/amazon/onyx/codec2/media_codecs_c2.xml:$(TARGET_COPY_OUT_PRODUCT)/etc/media_codecs_c2.xml
# The HAL is AIDL only. With the stock vendor's API level (28), the Codec2
# client lists only HIDL stores unless media.c2.hal.selection is aidl
# (frameworks/av/media/codec2/hal/common/HalSelection.cpp; the aidl_hal flag
# is on from bp1a), and it then uses the platform's AIDL software store too
# (test 355: "Available Codec2 services: software __ApexCodecs__").
PRODUCT_PRODUCT_PROPERTIES += \
    ro.vendor.v4l2_codec2.encoder.supported.h264=true \
    ro.vendor.v4l2_codec2.decoder.supported.h264=true \
    ro.vendor.v4l2_codec2.decoder.supported.vp8=true \
    ro.vendor.v4l2_codec2.decoder.supported.vp9=true \
    media.c2.hal.selection=aidl

# Vendor APEXes for Android 17 HALs that the stock vendor provides only as
# HIDL (audio, lights). Not in the system image: the vendor addon carries
# them (addon/vendor-addon.txt).
# Build with: m com.android.hardware.audio.onyx com.android.hardware.light.onyx

# The same product properties as the LineageOS 20 tree (device.mk,
# lineage_onyx_arm64.mk):
# - ro.frp.pst: the stock vendor points it at by-name/frp, which onyx lacks.
# - debug.fdsan: the Android 9 vendor Wi-Fi HAL closes a DIR*-owned fd.
# - ABI lists: init takes the first of product, odm, vendor, system that sets
#   them (system/core/init/property_service.cpp); the stock vendor's lists
#   are 32-bit only.
# - external_storage.casefold.enabled: vold formats an adopted microSD
#   with casefold only when set, but always sets the casefold flag on its
#   media directory without sdcardfs (6.18 has CONFIG_UNICODE): "Operation
#   not supported", card not mountable (test 341). The stock vendor (with
#   sdcardfs) does not set it.
# - ro.crypto.volume.options: the encryption of adopted storage (vold's own
#   per-volume keys). Without it vold takes the stock vendor's modes
#   (ro.crypto.volume.filenames_mode) with v1 policies, while userdata is
#   already v2 (vold: "v2 modes 1/4 flags 0x2"). The media directory of
#   adopted storage is casefolded (above), and the kernel refuses v1
#   policies on casefolded directories ("v1 policies can't be used on
#   casefolded directories", vold "Failed to set encryption policy", test
#   420): v2 with the same modes, as AOSP requires for devices launching
#   with Android 11 and later.
# - ro.surface_flinger.supports_background_blur: window and panel blur
#   (SurfaceFlinger on Mesa panfrost; the user asked for it, 2026-11-29).
#   Settings > Accessibility > Color and motion > "Reduce blur effects"
#   turns it off. blurs_are_expensive limits it to fewer surfaces for the
#   Mali-G52.
# - ro.zygote: core_64_bit.mk sets it as a vendor property, and the stock
#   vendor (not built here) says zygote32.
# - persist.sys.fuse.passthrough.enable: FUSE passthrough for /sdcard
#   (6.18 has CONFIG_FUSE_PASSTHROUGH): reads and writes of opened files go
#   to the lower filesystem without the FUSE daemon, as on the Fire Max 11
#   (LineageOS sunstone, product.prop). The user asked for it (2026-11-30).
PRODUCT_PRODUCT_PROPERTIES += \
    ro.zygote=zygote64_32 \
    ro.frp.pst= \
    debug.fdsan=warn_once \
    ro.product.product.cpu.abilist32=armeabi-v7a,armeabi \
    ro.product.product.cpu.abilist64=arm64-v8a \
    external_storage.casefold.enabled=1 \
    ro.crypto.volume.options=aes-256-xts:aes-256-cts:v2 \
    ro.surface_flinger.supports_background_blur=1 \
    ro.sf.blurs_are_expensive=1 \
    persist.sys.fuse.passthrough.enable=true

# The stock MediaTek Bluetooth HAL (android.hardware.bluetooth@1.0-service-
# mediatek) takes 5.3-5.8 s to load the connsys firmware on 6.18 (3.8 s on
# 4.14). Android 17's stack waits 3 s and aborts ("Can't start HAL",
# packages/modules/Bluetooth/system/gd/hal/hci_hal_impl_android.cc,
# test 356); in degraded performance mode it waits 8 s.
# The HAL also needs the SoC chip ID: it stops at "Unknown combo chip id:
# 0000" and never finishes (test 357). wmt_loader takes the ID from
# persist.vendor.connsys.chipid, else asks /dev/wmtdetect, which answers 0
# on 6.18 because wmt_drv.ko (mtk_wcn_consys_soc_chipid) is loaded only
# afterwards, by wmt_loader itself; it then stores 0x0000. On a new /data
# the default below is used (PLATFORM_SOC_CHIP of platform/include/mt8168.h).
PRODUCT_PRODUCT_PROPERTIES += \
    bluetooth.hardware.degraded_performance_mode.enabled=true \
    persist.vendor.connsys.chipid=0x8168

# Test builds only (ONYX_G3_TEST_BUILD, above). The stock vendor
# default.prop sets persist.sys.usb.config=mtp and ro.adb.secure=1. Product
# properties load after vendor ones, so keep adb, without authorization, on
# test builds. ro.debuggable comes from the boot ramdisk's prop.default,
# which the 6.18 handover does not use (it starts Android 17's first stage
# init from the overlay): without it adb root is refused (test 350). The log
# buffer size is set in init.onyx-test.rc (logd ignores the size property on
# tablets).
ifeq ($(ONYX_G3_TEST_BUILD),true)
PRODUCT_PRODUCT_PROPERTIES += \
    persist.sys.usb.config=mtp,adb \
    ro.adb.secure=0 \
    ro.debuggable=1
endif

# Release-check builds: ONYX_G3_RELEASE_CHECK=true, with
# ONYX_G3_RELEASE_CHECK_ADB_KEY naming a host's adb public key (a path in the
# source tree). A release build that the automated trials can reach without
# root: adb is on from the first boot and trusts that one key through AOSP's
# PRODUCT_ADB_KEYS (/adb_keys); authorization (ro.adb.secure=1),
# ro.debuggable=0 and everything else stay as in a release. For checking
# SELinux enforcing on a release configuration (U-20); never published.
ifeq ($(ONYX_G3_RELEASE_CHECK),true)
ifeq ($(ONYX_G3_TEST_BUILD),true)
$(error ONYX_G3_RELEASE_CHECK and ONYX_G3_TEST_BUILD exclude each other)
endif
ifeq ($(strip $(ONYX_G3_RELEASE_CHECK_ADB_KEY)),)
$(error ONYX_G3_RELEASE_CHECK needs ONYX_G3_RELEASE_CHECK_ADB_KEY)
endif
PRODUCT_ADB_KEYS := $(ONYX_G3_RELEASE_CHECK_ADB_KEY)
PRODUCT_PRODUCT_PROPERTIES += \
    persist.sys.usb.config=mtp,adb
endif
