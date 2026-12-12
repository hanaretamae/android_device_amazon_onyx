#!/usr/bin/env bash
# Stage libcamera (built by `m libcamera-meson` with the camera APEX's prefix,
# device/amazon/onyx-g3/camera/libcamera/Android.mk) into the camera APEX's
# prebuilt/ (device/amazon/onyx-g3/camera/provider/Android.bp), on the build
# host. The files are copied unchanged: the IPA module's signature covers
# the stripped module that meson installed.
#
# Usage: stage-onyx-g3-libcamera.sh <product out dir> <camera/provider dir>
#   e.g. stage-onyx-g3-libcamera.sh out-onyx-g3-siso/target/product/onyx device/amazon/onyx/camera/provider
set -euo pipefail
[ $# -eq 2 ] || { sed -n 2,9p "$0"; exit 2; }
lc=$1/obj/MESON_LIBCAMERA/install/apex/com.android.hardware.camera.provider.onyx
dst=$2/prebuilt
mkdir -p "$dst"
cp "$lc/lib64/libcamera.so" "$lc/lib64/libcamera-base.so" "$lc/lib64/libcamera-hal.so" "$dst/"
cp "$lc/lib64/libcamera/ipa/ipa_soft_simple.so" "$lc/lib64/libcamera/ipa/ipa_soft_simple.so.sign" "$dst/"
cp "$lc/share/libcamera/ipa/simple/uncalibrated.yaml" "$dst/"
ls -l "$dst"
