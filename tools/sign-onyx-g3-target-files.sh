#!/usr/bin/env bash
# SPDX-License-Identifier: Apache-2.0
#
# Sign the G3 (LineageOS 24) target files with the release keys and the
# per-APEX keys, and make the full update package
# (docs/adr/0008-g3-update-package-from-target-files.md, G3-u Step 2f).
# Run on the build host after
# `onyx-g3-build.sh <tree> <dir> target-files-package otatools`.
#
# Usage (on the build host): sign-onyx-g3-target-files.sh <tree> <out dir> [key dir]
#   <out dir> is relative to <tree>. The key dir defaults to
#   $XDG_RUNTIME_DIR/onyx-keys, which tools/fetch-onyx-signing-keys.sh fills
#   from the KeePassXC database: the release keys at the top (releasekey,
#   platform, ...) and, in apex/, <apex>.pk8, <apex>.x509.pem and <apex>.pem
#   for every APEX that is not PRESIGNED, and for the vendor APEXes of the
#   addon, which are signed here and packed again into the addon (they are
#   inside the addon's EROFS image, which sign_target_files_apks does not
#   open; tools/add-onyx-apex-keys.sh makes their keys). The key dir is
#   removed when the script ends, unless KEEP_KEYS=1. Only full packages are
#   made (no incremental: recovery has no persistent /cache for the stash).
#   ONYX_TARGET_FILES=<zip> signs that target files instead of the built ones
#   (a variant of them, such as a test build with another patch level; the
#   addon is still packed from the tree's $OUT/vendor).
# Writes, in <tree>/<out dir>: signed-target_files.zip, signed-ota.zip, the
# boot and recovery images of the signed target files (for the first install
# with fastboot, which moves recovery to the release key), SHA256SUMS,
# sign.log, and, when done, sign.exit.
set -uo pipefail

[ $# -ge 2 ] || { sed -n 10,27p "$0"; exit 2; }
here=$(cd "$(dirname "$0")" && pwd)
tree=$1 dir=$2 keys=${3:-${XDG_RUNTIME_DIR:-/run/user/$(id -u)}/onyx-keys}
b=$tree/$dir
[ "${KEEP_KEYS:-0}" = 1 ] || trap 'rm -rf "$keys"' EXIT
[ -f "$keys/releasekey.pk8" ] || { echo "no $keys/releasekey.pk8" >&2; exit 2; }
[ -d "$keys/apex" ] || { echo "no $keys/apex" >&2; exit 2; }
mkdir -p "$b"
cat > "$b/sign.sh" <<EOF
set -eo pipefail
export OUT_DIR=out-onyx-g3-siso
cd $tree
source build/envsetup.sh
lunch lineage_onyx_g3 cp2a userdebug
set -x
built=${ONYX_TARGET_FILES:-\$OUT_DIR/target/product/onyx/obj/PACKAGING/target_files_intermediates/lineage_onyx_g3-target_files.zip}
# sign_target_files_apks re-signs the APEX payloads with avbtool, named in
# misc_info only when BOARD_AVB_ENABLE is set; onyx has no AVB (LK does not
# verify, no vbmeta). ota_from_target_files needs cache_size (blockimgdiff
# bounds the transfers by it), written to misc_info only when a cache image is
# built; G3 builds none, as the cache partition is /metadata. Add both to a
# copy of the target files.
cache_size=\$(get_build_var BOARD_CACHEIMAGE_PARTITION_SIZE)
[ -n "\$cache_size" ]
rm -rf "$b/meta"
mkdir -p "$b/meta/META" "$b/meta/RADIO"
unzip -p "\$built" META/misc_info.txt | grep -v -e '^avb_avbtool=' -e '^cache_size=' > "$b/meta/META/misc_info.txt"
echo "avb_avbtool=avbtool" >> "$b/meta/META/misc_info.txt"
echo "cache_size=\$cache_size" >> "$b/meta/META/misc_info.txt"
# The vendor APEXes of the addon (RADIO/onyx-vendor-addon.img, an EROFS image)
# are not in META/apexkeys.txt, so sign_target_files_apks leaves them on the
# shared test key com.android.hardware.key. Sign each with its own keys and
# pack the addon again, from a copy of \$OUT/vendor, as addon/Android.mk does.
kdir=\$(get_build_var ONYX_G3_KERNEL_DIR)
list=device/amazon/onyx/addon/vendor-addon.txt
av=$b/addon-vendor
rm -rf "\$av"
cp -al "\$OUT/vendor" "\$av"
n=0
for a in \$(awk '\$1 ~ /^\/apex\/.*\.apex\$/ { print substr(\$1, 7) }' "\$list"); do
	k=\${a%.apex}
	for e in pk8 x509.pem pem; do
		[ -f "$keys/apex/\$k.\$e" ] || { echo "no $keys/apex/\$k.\$e" >&2; exit 1; }
	done
	sign_apex --container_key "$keys/apex/\$k" --payload_key "$keys/apex/\$k.pem" \\
		"\$OUT/vendor/apex/\$a" "\$av/apex/\$a.signed"
	rm "\$av/apex/\$a"
	mv "\$av/apex/\$a.signed" "\$av/apex/\$a"
	n=\$((n + 1))
done
[ "\$n" -gt 0 ]
ONYX_CONN_MODULES=\$kdir/vendor-modules ONYX_KERNEL_RELEASE=\$(cat "\$kdir/include/config/kernel.release") \\
MKFS_EROFS=\$ANDROID_HOST_OUT/bin/mkfs.erofs FSCK_EROFS=\$ANDROID_HOST_OUT/bin/fsck.erofs \\
python3 device/amazon/onyx/addon/make-onyx-g3-addon.py "\$list" "\$av" device/amazon/onyx \\
	"$b/meta/RADIO/onyx-vendor-addon.img"
rm -rf "\$av"
# merge_zips -ignore-duplicates takes each entry from the first zip that has it.
(cd "$b/meta" && soong_zip -o ../meta.zip -C . -f META/misc_info.txt -f RADIO/onyx-vendor-addon.img)
tf=$b/unsigned-target_files.zip
rm -f "\$tf"
merge_zips -ignore-duplicates "\$tf" "$b/meta.zip" "\$built"
# Every APEX that is not PRESIGNED gets its own container key and payload key
# (LineageOS: --extra_apks, --extra_apex_payload_key); -d alone leaves the
# payloads on the public AOSP test keys.
apex_args=()
missing=0
while read -r name; do
	k=\${name%.apex}
	for e in pk8 x509.pem pem; do
		[ -f "$keys/apex/\$k.\$e" ] || { echo "no $keys/apex/\$k.\$e" >&2; missing=1; }
	done
	apex_args+=(--extra_apks "\$name=$keys/apex/\$k" --extra_apex_payload_key "\$name=$keys/apex/\$k.pem")
done < <(unzip -p "\$built" META/apexkeys.txt | grep -v 'container_certificate="PRESIGNED"' | sed -E 's/^name="([^"]+)".*/\1/')
[ "\$missing" = 0 ]
[ \${#apex_args[@]} -gt 0 ]
sign_target_files_apks -o -d "$keys" "\${apex_args[@]}" "\$tf" "$b/signed-target_files.zip"
ota_from_target_files -k "$keys/releasekey" "$b/signed-target_files.zip" "$b/signed-ota.zip"
cd "$b"
unzip -o -j signed-target_files.zip IMAGES/boot.img IMAGES/recovery.img
sha256sum signed-target_files.zip signed-ota.zip boot.img recovery.img > SHA256SUMS
EOF
t=$(nix-build "$here/android-build-env.nix" --out-link "$tree/.onyx-g3-build-env") || exit 3
rm -f "$b/sign.exit"
rc=0
"$t/bin/lineage-build" -c "bash $b/sign.sh" > "$b/sign.log" 2>&1 || rc=$?
echo "$rc" > "$b/sign.exit"
