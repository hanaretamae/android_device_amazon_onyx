#!/usr/bin/env bash
# Build LineageOS 24 (G3) targets on the build host, in the background.
#
# Usage (on the build host): onyx-g3-build.sh <tree> <build dir> <target> ...
#   e.g. onyx-g3-build.sh ~/android/lineage-24 g3-sys17 onyx-audio-jack
# Writes <tree>/<build dir>/build.log and, when done, build.exit.
# ONYX_JOBS sets the parallel jobs (default 6; 8 used 2026-12-10 when the
# host had nothing else running). ONYX_G3_TEST_BUILD=true makes a test build
# (adb without authorization, adb root, larger log buffers;
# device/amazon/onyx-g3/lineage_onyx_g3.mk); release builds leave it unset.
# Switching it changes the product configuration: use a separate build dir.
# ONYX_G3_RELEASE_CHECK=true with ONYX_G3_RELEASE_CHECK_ADB_KEY=<key path in
# the tree> makes a release-check build (a release that trusts one adb key;
# lineage_onyx_g3.mk); it also needs its own build dir.
#
# Soong runs with GOMEMLIMIT=24GiB (the host has 31 GiB; soong_build was
# OOM-killed without it, docs/PORTING_PLAN.md 2026-11-24), passed by
# tools/patches/lineage-24/build-soong-gomemlimit.patch, which stays
# applied (tools/apply-onyx-g3-tree-patches.sh applies it too). It
# sets only GOMEMLIMIT: blueprint writes soong_build's environment from a Go
# map in random order, so a second variable (the former GODEBUG=gctrace=1)
# changed the command line in about half the builds and siso re-ran the
# 24-minute analysis (2026-11-29).
set -uo pipefail

[ $# -ge 3 ] || { sed -n 2,6p "$0"; exit 2; }
tree=$1 dir=$2
shift 2
b=$tree/$dir
here=$(cd "$(dirname "$0")" && pwd)
patch=$here/patches/lineage-24/build-soong-gomemlimit.patch
mkdir -p "$b"
cd "$tree/build/soong" || exit 3
if ! patch -p1 -R --dry-run < "$patch" > /dev/null 2>&1; then
	patch -p1 < "$patch" || exit 3
fi
cat > "$b/build.sh" <<EOF
set -eo pipefail
export OUT_DIR=out-onyx-g3-siso
${ONYX_G3_TEST_BUILD:+export ONYX_G3_TEST_BUILD=$ONYX_G3_TEST_BUILD}
${ONYX_G3_RELEASE_CHECK:+export ONYX_G3_RELEASE_CHECK=$ONYX_G3_RELEASE_CHECK}
${ONYX_G3_RELEASE_CHECK_ADB_KEY:+export ONYX_G3_RELEASE_CHECK_ADB_KEY=$ONYX_G3_RELEASE_CHECK_ADB_KEY}
cd $tree
source build/envsetup.sh
lunch lineage_onyx_g3 cp2a userdebug
SOONG_INCREMENTAL_ANALYSIS=false m -j${ONYX_JOBS:-6} $*
EOF
# A GC root for the build environment: the host's weekly nix-gc (Mondays
# 00:00) deleted it during a build ("posix_spawn: No such file or
# directory" from kati, 2026-11-30).
t=$(nix-build "$here/android-build-env.nix" --out-link "$tree/.onyx-g3-build-env") || exit 3
rm -f "$b/build.exit"
rc=0
"$t/bin/lineage-build" -c "bash $b/build.sh" > "$b/build.log" 2>&1 || rc=$?
echo "$rc" > "$b/build.exit"
