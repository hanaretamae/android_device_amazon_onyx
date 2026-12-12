# SPDX-License-Identifier: MIT
# onyx (LineageOS 24): build libcamera (external/libcamera-onyx: v0.7.2 with
# tools/patches/libcamera) with meson inside the make build, as in the
# LineageOS 20 tree (device/amazon/onyx/camera-libcamera). Android 17 allows
# no Android.mk under external/, so the glue lives here.
#
# `m libcamera-meson` installs into
# $(TARGET_OUT_INTERMEDIATES)/MESON_LIBCAMERA/install/apex/<APEX>: lib64
# (libcamera, libcamera-base, hw/camera.mt8168.so, libcamera/ipa), etc,
# share. The prefix is the camera APEX's mount point, so that libcamera finds
# its configuration (etc/libcamera) and IPA modules in the APEX
# (../provider/Android.bp packages them).
ifneq ($(filter true, $(BOARD_LIBCAMERA_USES_MESON_BUILD)),)
LOCAL_PATH := $(call my-dir)
LIBCAMERA_TOP := external/libcamera-onyx
LIBCAMERA_PREFIX := /apex/com.android.hardware.camera.provider.onyx
LIBCAMERA_LIBDIR := lib64
include $(CLEAR_VARS)
LOCAL_SHARED_LIBRARIES := libc libdl libm liblog libcutils libc++ libhardware libexif libEGL libGLESv2
# Static where a static variant exists, so that the APEX carries no more
# libraries than it must. std::filesystem is in the shared libc++ (Android
# 14 dropped libc++fs). libEGL and libGLESv2 (LL-NDK) for the software
# ISP's GPU debayer on Mesa panfrost.
LOCAL_STATIC_LIBRARIES := libyuv_static libjpeg libcrypto_static
LIBCAMERA_GEN_PKGCONFIGS := libyuv:0.0.1 libjpeg:2.1.0 libexif:0.6.24 libcrypto:1.1.1 libhardware:1.0 egl:1.5 glesv2:3.2
LOCAL_MULTILIB := 64
include $(LOCAL_PATH)/libcamera_cross.mk
endif
