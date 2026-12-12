#!/usr/bin/env bash
# SPDX-License-Identifier: Apache-2.0
#
# Build the MediaTek connectivity modules (Wi-Fi, Bluetooth) for the onyx
# 6.18 kernel, out of tree, from the same public GPL sources as
# tools/build-conn-modules.sh (4.14; removed, git 5168344), plus parts of the 4.14 kernel that are
# built in there and modules here. See docs/PORTING_PLAN.md (tests 180-182).
#
#   onyx-btif/       drivers/misc/mediatek/btif/common (module btif_drv)
#   onyx-connadp/    drivers/misc/mediatek/connectivity/common (connadp:
#                    reserved memory, kernel helpers)
#   onyx-plat/       new: MT6357 PMIC and EMI MPU services (onyx_conn_plat)
#   onyx-compat/     new: 6.18 compatibility headers
#   onyx-mtk-hdr/    the headers of drivers/misc/mediatek (without
#                    connectivity/), which the sources include
#
# tools/patches/mtk_connectivity_module-onyx-6.18.patch applies on top of
# e9f4339, the 4.14 patch and those copies. cfg80211 and rfkill come from
# the kernel build (CONFIG_CFG80211=m).
#
# Usage (nixos-xt, inside tools/kernel-6.18-shell.nix, after building the
# kernel and its modules in <kernel out>):
#   tools/build-conn-modules-618.sh <connectivity source> <6.18 kernel source> \
#       <6.18 kernel out> <work dir>
# <connectivity source> is either
#   - the 4.14 kernel tree (branch kernel of android_kernel_amazon_mt8168):
#     the source is prepared from e9f4339, the patches and the copies, or
#   - a prepared source (onyx/mtk_connectivity_module of the 6.18 kernel's
#     public branch, docs/adr/0009): copied as it is.
# ONYX_CONN_PREPARE_ONLY=1 stops after preparing <work dir>/mtk_connectivity_module
# (for the public branch). The modules stay in <work dir>/mtk_connectivity_module;
# tools/make-onyx-conn-overlay.py packs those for handover. The vendor addon's
# four (stripped) are in <work dir>/vendor-modules.
set -euo pipefail
usage="usage: $0 <connectivity source> <6.18 kernel source> <6.18 kernel out> <work dir>"
top=$(realpath "${1:?$usage}")
ksrc=$(realpath "${2:?$usage}")
kout=$(realpath "${3:?$usage}")
work=$(realpath -m "${4:?$usage}")
here=$(realpath "$(dirname "$0")")
url=https://github.com/rsuntk-oss/mtk_connectivity_module
rev=e9f4339b10371940f8cbfa5b8322428618daf175

src=$work/mtk_connectivity_module
if [[ -d $top/onyx-btif && -d $top/onyx-mtk-hdr ]]; then
    # A prepared source.
    [[ $top != "$src" ]] || { echo "$usage" >&2; exit 1; }
    rm -rf "$src"
    mkdir -p "$work"
    cp -a "$top" "$src"
elif [[ -d $top/drivers/misc/mediatek/btif/common ]]; then
    mtk=$top/drivers/misc/mediatek
    if [[ ! -d $src/.git ]]; then
        rm -rf "$src"
        git clone -q -b staging-4.14 "$url" "$src"
    fi
    git -C "$src" checkout -q --detach "$rev"
    git -C "$src" reset -q --hard
    git -C "$src" clean -qfdx
    git -C "$src" apply "$here/patches/mtk_connectivity_module-onyx-4.14.patch"
    mkdir -p "$src/onyx-btif" "$src/onyx-connadp/common"
    cp -r "$mtk/btif/common/." "$src/onyx-btif/"
    cp "$mtk"/connectivity/common/*.[ch] "$src/onyx-connadp/common/"
    git -C "$src" apply "$here/patches/mtk_connectivity_module-onyx-6.18.patch"
    (cd "$mtk" && find . -path ./connectivity -prune -o -name '*.h' -print |
        cpio -pdm --quiet "$src/onyx-mtk-hdr")
else
    echo "$top: neither a 4.14 kernel tree nor a prepared connectivity source" >&2
    exit 1
fi
if [[ ${ONYX_CONN_PREPARE_ONLY:-} == 1 ]]; then
    echo "prepared $src"
    exit 0
fi

export LOCALVERSION=""
make -C "$ksrc" O="$kout" ARCH=arm64 CROSS_COMPILE="$CROSS_COMPILE" \
    M="$src" CONN_SRC="$src" MTK_HDR="$src/onyx-mtk-hdr" \
    MTK_PLATFORM=mt8168 CONFIG_MTK_PLATFORM=\"mt8168\" CONFIG_MTK_COMBO=m \
    CONFIG_MTK_COMBO_CHIP=\"CONSYS_8168\" CONFIG_MTK_COMBO_CHIP_CONSYS_8168=y \
    CONFIG_MTK_COMBO_BT=m CONFIG_MTK_COMBO_WIFI=m CONFIG_MTK_BTIF=m \
    KCFLAGS="-Wno-error=format -Wno-error=empty-body -Wno-error=misleading-indentation -Wno-error=old-style-declaration -Wno-error=enum-int-mismatch -Wno-error=unused-function -Wno-error=attribute-warning -Wno-error=unused-variable" \
    TARGET_BUILD_VARIANT=userdebug -j"$(nproc)" modules

for m in onyx-plat/onyx_conn_plat onyx-btif/btif_drv onyx-connadp/connadp \
         common/wmt_drv wlan/adaptor/wmt_chrdev_wifi \
         wlan/core/gen4m/wlan_drv_gen4m bt/mt66xx/wmt/bt_drv; do
    sha256sum "$src/$m.ko"
done

# The four that the G3 vendor addon carries in /vendor/lib/modules/onyx-6.18
# (device/amazon/onyx-g3/addon/vendor-addon.txt, ONYX_CONN_MODULES=<work dir>/vendor-modules),
# without debug information, as the earlier vendor images had them. The other
# three load from the ramdisk.
rm -rf "$work/vendor-modules"
mkdir -p "$work/vendor-modules"
for m in common/wmt_drv wlan/adaptor/wmt_chrdev_wifi wlan/core/gen4m/wlan_drv_gen4m \
         bt/mt66xx/wmt/bt_drv; do
    "${CROSS_COMPILE}strip" --strip-debug -o "$work/vendor-modules/${m##*/}.ko" "$src/$m.ko"
done
sha256sum "$work"/vendor-modules/*.ko
