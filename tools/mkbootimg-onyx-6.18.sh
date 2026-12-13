#!/usr/bin/env bash
# SPDX-License-Identifier: Apache-2.0
#
# Package the android17-6.18 build (tools/build-onyx-6.18.sh) as a boot image
# for the first boot on onyx, in the form of the TWRP recovery image (header
# version 1, page 2048, same kernel, ramdisk and tags addresses). The kernel
# is the blob of tools/make-onyx-6.18-kernel-blob.sh (shim, 6.18 Image, DTB),
# which needs CROSS_COMPILE (tools/kernel-6.18-shell.nix).
#
# The stock LK keeps only about the first 109 characters of the header cmdline
# (it put "rdinit=/i" on a longer one), so keep it short: init is /init by
# default, and LK adds console=tty0 itself.
#
# Usage: tools/mkbootimg-onyx-6.18.sh <kernel output dir> <busybox (static, aarch64)> <mkbootimg.py> <out.img> [autotest script]
# With an autotest script, init runs it after boot, logs its output to the
# kernel log (ramoops) and reboots. ONYX_MODULES (see below) adds modules to
# the ramdisk.
#
# ONYX_RECOVERY_RAMDISK=<ramdisk-recovery.img> makes the LineageOS recovery for
# the recovery partition instead (docs/PORTING_PLAN.md, Step G3-u 0): the
# ramdisk is the one the LineageOS 24 build made (TARGET_NO_KERNEL, so it has
# no kernel or modules), the busybox init is left out (pass - as busybox), and
# the ONYX_MODULES go to lib/modules/<release>/ with modules.load.recovery,
# which Android's first stage init loads in recovery mode
# (system/core/init/first_stage_init.cpp, GetModuleLoadList).
# ONYX_RECOVERY_ADB_KEYS=<adbkey.pub> puts the host's adb key at /adb_keys: the
# recovery's prop.default ends with LineageOS's ro.adb.secure=1 (system_ext),
# and the build's /adb_keys points to /product, which the recovery does not
# mount.
# ONYX_RECOVERY_EXTRA=<dir> adds the files under <dir> (e.g. a trial's
# init.recovery.mt8168.rc) to the recovery ramdisk, replacing the build's.
# ONYX_CMDLINE replaces the header cmdline (keep it within the ~109 characters
# that LK keeps).
# ONYX_RELEASE=1 makes the release boot ramdisk (with ONYX_HANDOVER): the
# release init (onyx-6.18-initramfs/release-init) and handover only, without
# the test parts (the bring-up init with its shell and autotest, wdt-fallback,
# early-log and its watchdog deadline, handover-test). It takes no autotest,
# ONYX_EARLY_LOG or ONYX_HANDOVER_SECONDS.
set -euo pipefail
kout=$(realpath "$1"); busybox=$2; [ "$busybox" = - ] || busybox=$(realpath "$busybox"); mkbootimg=$(realpath "$3"); img=$(realpath -m "$4")
here=$(dirname "$(realpath "$0")")
work=$(mktemp -d); trap 'rm -rf "$work"' EXIT

recovery=${ONYX_RECOVERY_RAMDISK:-}
if [ -n "$recovery" ]; then
	if [ -n "${5:-}${ONYX_HANDOVER:-}${ONYX_EARLY_LOG:-}${ONYX_HANDOVER_SECONDS:-}" ]; then
		echo "ONYX_RECOVERY_RAMDISK takes no autotest, ONYX_HANDOVER, ONYX_EARLY_LOG or ONYX_HANDOVER_SECONDS" >&2
		exit 1
	fi
	# The build's cpio is kept as it is (owners, modes); the modules follow
	# it as a second cpio archive, which the kernel unpacks on top.
	mkdir -p "$work/root"
	case "$(od -An -tx1 -N4 "$recovery" | tr -d ' ')" in
	1f8b*) gzip -dc < "$recovery" > "$work/recovery.cpio" ;;
	02214c18) lz4 -dc < "$recovery" > "$work/recovery.cpio" ;;
	*) echo "$recovery: neither gzip nor lz4" >&2; exit 1 ;;
	esac
	cpio -it --quiet < "$work/recovery.cpio" | grep -x 'system/bin/recovery' > /dev/null ||
		{ echo "$recovery has no /system/bin/recovery" >&2; exit 1; }
	if [ -n "${ONYX_RECOVERY_EXTRA:-}" ]; then
		cp -R "$ONYX_RECOVERY_EXTRA"/. "$work/root/"
	fi
	if [ -n "${ONYX_RECOVERY_ADB_KEYS:-}" ]; then
		install -m 644 "$ONYX_RECOVERY_ADB_KEYS" "$work/root/adb_keys"
	fi
elif [ -n "${ONYX_RELEASE:-}" ]; then
	if [ -n "${5:-}${ONYX_EARLY_LOG:-}${ONYX_HANDOVER_SECONDS:-}" ] || [ -z "${ONYX_HANDOVER:-}" ]; then
		echo "ONYX_RELEASE needs ONYX_HANDOVER and takes no autotest, ONYX_EARLY_LOG or ONYX_HANDOVER_SECONDS" >&2
		exit 1
	fi
	mkdir -p "$work/root/bin" "$work/root/dev" "$work/root/proc" "$work/root/sys" "$work/root/tmp"
	install -m 755 "$busybox" "$work/root/bin/busybox"
	install -m 755 "$here/onyx-6.18-initramfs/release-init" "$work/root/init"
else
	mkdir -p "$work/root/bin" "$work/root/dev" "$work/root/proc" "$work/root/sys" "$work/root/tmp"
	install -m 755 "$busybox" "$work/root/bin/busybox"
	install -m 755 "$here/onyx-6.18-initramfs/init" "$work/root/init"
	install -m 644 "$here/onyx-6.18-initramfs/wdt-fallback" "$work/root/wdt-fallback"
fi
if [ -n "${5:-}" ]; then install -m 755 "$5" "$work/root/autotest"; fi
# ONYX_HANDOVER=1: init hands the boot over to Android on the system partition
# (tools/onyx-6.18-initramfs/handover).
if [ -n "${ONYX_HANDOVER:-}" ]; then
	install -m 644 "$here/onyx-6.18-initramfs/handover" "$work/root/handover"
	[ -n "${ONYX_RELEASE:-}" ] ||
		install -m 644 "$here/onyx-6.18-initramfs/handover-test" "$work/root/handover-test"
fi
# ONYX_HANDOVER_OVERLAY: embed the ONYXOVL1 blob in the boot ramdisk.
if [ -n "${ONYX_HANDOVER_OVERLAY:-}" ]; then
	[ -n "${ONYX_HANDOVER:-}" ] || { echo "ONYX_HANDOVER_OVERLAY requires ONYX_HANDOVER" >&2; exit 1; }
	install -m 644 "$ONYX_HANDOVER_OVERLAY" "$work/root/onyx-handover-overlay.bin"
fi
# ONYX_EARLY_LOG=1 also allows testing recovery-tail logging without Android.
if [ -z "${ONYX_RELEASE:-}" ] && [ -n "${ONYX_HANDOVER:-}${ONYX_EARLY_LOG:-}" ]; then
	install -m 644 "$here/onyx-6.18-initramfs/early-log" "$work/root/early-log"
fi
# ONYX_HANDOVER_SECONDS: watchdog deadline for early logging and Android
# handover (uptime in seconds, default 300).
if [ -n "${ONYX_HANDOVER_SECONDS:-}" ]; then echo "$ONYX_HANDOVER_SECONDS" > "$work/root/handover-seconds"; fi
# Modules named in ONYX_MODULES (e.g. "mediatek-drm panel-ilitek-ili9881c"),
# with the modules they depend on, from <kernel output dir>/modinst; init
# loads them with modprobe.
if [ -n "${ONYX_MODULES:-}" ]; then
	moddir=$(echo "$kout"/modinst/lib/modules/*)
	[ -f "$moddir/modules.dep" ]
	ver=${moddir##*/}
	dst=$work/root/lib/modules/$ver
	mkdir -p "$dst"
	cp "$moddir"/modules.dep "$moddir"/modules.alias "$moddir"/modules.softdep \
		"$moddir"/modules.builtin "$moddir"/modules.order "$dst/"
	for m in $ONYX_MODULES; do
		line=$(grep -E "(^|/)${m//-/[-_]}\.ko:" "$moddir/modules.dep") ||
			{ echo "module $m not built" >&2; exit 1; }
		for f in ${line/:/}; do
			mkdir -p "$dst/$(dirname "$f")"
			cp "$moddir/$f" "$dst/$f"
		done
	done
	if [ -n "$recovery" ]; then
		for m in $ONYX_MODULES; do echo "$m.ko"; done > "$dst/modules.load.recovery"
		# The kernel must report the release the modules are under.
		release=$(cat "$kout/include/config/kernel.release")
		[ "$release" = "$ver" ] || { echo "kernel release $release, modules $ver" >&2; exit 1; }
	else
		echo "$ONYX_MODULES" > "$work/root/modules-load"
	fi
	echo "ramdisk modules: $(cd "$dst" && find . -name '*.ko' | wc -l), $(du -sk "$dst" | cut -f1) KiB"
fi
# ONYX_RAMDISK_TREE_OUT=<dir>: copy the ramdisk tree to <dir> and stop (no
# image), for the prebuilt kernel project (tools/make-onyx-g3-kernel-prebuilts.py),
# from which device/amazon/onyx-g3/boot/make-onyx-g3-boot.py packs the G3 boot image in the build.
if [ -n "${ONYX_RAMDISK_TREE_OUT:-}" ]; then
	[ -z "$recovery" ] || { echo "ONYX_RAMDISK_TREE_OUT is for the boot ramdisk" >&2; exit 1; }
	rm -rf "$ONYX_RAMDISK_TREE_OUT"
	cp -a "$work/root" "$ONYX_RAMDISK_TREE_OUT"
	exit 0
fi
{
	if [ -n "$recovery" ]; then
		cat "$work/recovery.cpio"
		(cd "$work/root" && find . -mindepth 1 | sed 's|^\./||' | LC_ALL=C sort | cpio -o -H newc -R 0:0 --quiet)
	else
		(cd "$work/root" && find . | LC_ALL=C sort | cpio -o -H newc -R 0:0 --quiet)
	fi
} | gzip -9n > "$work/ramdisk.gz"

# The kernel blob (tools/make-onyx-6.18-kernel-blob.sh). ONYX_KERNEL_BLOB=<file>
# uses such a blob from an earlier image (e.g. one a trial has booted, or the
# prebuilt kernel project, tools/make-onyx-g3-kernel-prebuilts.py) instead;
# the modules must come from the same build.
if [ -n "${ONYX_KERNEL_BLOB:-}" ]; then
	cp "$ONYX_KERNEL_BLOB" "$work/kernel"
else
	"$here/make-onyx-6.18-kernel-blob.sh" "$kout" "$work/kernel"
fi

cmdline=${ONYX_CMDLINE:-bootopt=64S3,32N2,64N2 clk_ignore_unused pd_ignore_unused loglevel=8 regulator_ignore_unused}
if [ ${#cmdline} -gt 109 ]; then
	echo "WARNING: cmdline is ${#cmdline} characters; LK keeps about the first 109" >&2
fi
if [ -n "$recovery" ] && [ -z "${ONYX_MODULES:-}" ]; then
	echo "WARNING: no ONYX_MODULES: the recovery has no ext4, display or USB modules" >&2
fi

python3 "$mkbootimg" --header_version 1 --pagesize 2048 \
	--base 0x40000000 --kernel_offset 0x00080000 --ramdisk_offset 0x15000000 \
	--second_offset 0x00f00000 --tags_offset 0x14000000 \
	--kernel "$work/kernel" --ramdisk "$work/ramdisk.gz" \
	--cmdline "$cmdline" \
	--output "$img"
ls -l "$img"; sha256sum "$img"
