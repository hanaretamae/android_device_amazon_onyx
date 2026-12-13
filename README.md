# LineageOS 24 device tree for onyx

Amazon Fire HD 8 Plus (10th generation, `onyx`, MediaTek MT8168), with
the Fire OS 7.3.3.1 vendor partition left unchanged and the kernel 6.18
of android_kernel_amazon_mt8168 (branch `lineage-24`).

Put this repository at `device/amazon/onyx` of a LineageOS 24 tree. The
product is `lineage_onyx_g3`.

No file of Fire OS (vendor blobs, firmware, images) is in this repository
or in the packages built from it. The device keeps its own vendor
partition; what LineageOS 24 needs on top of it (vendor APEXes, Mesa,
the connectivity modules, init and configuration files) is built from
source into a vendor addon (EROFS) that the boot ramdisk lays over
`/vendor`. `wifi/prebuilt/android.hardware.wifi.supplicant@1.2.so` is the
library of AOSP's VNDK v29 snapshot (Apache-2.0) with one more DT_NEEDED
entry.

## Layout

- the device tree: `BoardConfig.mk`, `lineage_onyx_g3.mk`, the HALs and
  APEXes, `sepolicy/`, `vintf/`, `rootdir/`, `overlay/`, `boot/` (the boot
  image, built from the prebuilt kernel project), `addon/` (the vendor
  addon), `releasetools.py`
- `local_manifests/onyx-g3.xml`: projects to add to the tree (VNDK v28,
  Mesa 24.3.4)
- `tools/patches/lineage-24/`: changes to LineageOS 24 projects, applied
  with `tools/apply-onyx-g3-tree-patches.sh <tree>`
- `tools/patches/libcamera/`: changes to libcamera
- `tools/`, `configs/`: the scripts that make the prebuilt kernel project,
  the boot ramdisk (handover), the vendor addon, and the signed packages

## Build

1. Sync LineageOS 24, copy `local_manifests/onyx-g3.xml` to
   `.repo/local_manifests/` and sync again. Apply the patches:
   `tools/apply-onyx-g3-tree-patches.sh <tree>`.
2. Build the kernel and the connectivity modules from
   android_kernel_amazon_mt8168 (branch `lineage-24`, `onyx/README.md`).
3. Make the prebuilt kernel project:
   `tools/make-onyx-g3-kernel-prebuilts.py <kernel out> <connectivity work dir> <busybox> <tree>/device/amazon/onyx-g3-kernel`
   (busybox: `nix build github:NixOS/nixpkgs/f13cc2263db2091fb4650f8029eb334455cbde33#pkgsCross.aarch64-multiplatform.pkgsStatic.busybox`,
   `bin/busybox`; its source is published with each release).
4. `lunch lineage_onyx_g3 cp2a userdebug`, then
   `m target-files-package otatools`. Leave `ONYX_G3_TEST_BUILD` and
   `ONYX_G3_RELEASE_CHECK` unset for a release build (adb off and
   authorized, SELinux enforcing); they make the development test builds
   (`lineage_onyx_g3.mk`).
5. Optional: `tools/make-onyx-g3-variant-target-files.py <in.zip> <out.zip> <security patch> <seconds>`
   sets the security patch level and moves the build date (recovery refuses
   a package with an older date or a lower patch level than the installed one).
6. Sign: `[ONYX_TARGET_FILES=<zip>] tools/sign-onyx-g3-target-files.sh <tree> <out dir> <key dir>`
   (`<out dir>` relative to `<tree>`)
   with your own release key and APEX keys in `<key dir>` (the release keys
   at the top, the APEX keys under `apex/`). It writes
   `signed-target_files.zip`, `signed-ota.zip`, `boot.img`, `recovery.img`
   and `SHA256SUMS`.

`signed-ota.zip` writes system, boot, the vendor addon (the `metadata`
partition) and recovery; it never writes vendor or userdata. The first
installation writes `recovery.img` with fastboot, then sideloads
`signed-ota.zip` from recovery after a factory reset.

Comments in the files refer to tests and documents of the development
repository, which is not public.
