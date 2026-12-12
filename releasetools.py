# SPDX-License-Identifier: Apache-2.0
"""releasetools extension for onyx G3 (TARGET_RELEASETOOLS_EXTENSIONS;
docs/adr/0008-g3-update-package-from-target-files.md, G3-u Step 2e).

The non-A/B update package writes system and boot. This adds:
- the vendor addon (RADIO/onyx-vendor-addon.img, addon/Android.mk) to the
  metadata partition, which handover lays over the stock /vendor
  (docs/adr/0005-stock-vendor-with-addon.md);
- the recovery image to the recovery partition. AOSP updates recovery on
  the next boot from /vendor/bin/install-recovery.sh and
  /vendor/recovery-from-boot.p, but the vendor partition stays stock Fire OS
  here, so the package writes it, as AOSP's two-step packages do.

Both partitions are written after boot, so that a package that fails
before boot leaves the device as it was.

It also puts back AOSP's downgrade check (AssertOlderBuild), which
LineageOS comments out in non_ab_ota.py: the package refuses a device whose
build (ro.build.date.utc of the running recovery, which every package
writes with its system) is newer than its own. The Keymaster 3.0 keys of
the stock TEE, and the file-based encryption keys that vold keeps with
them, are bound to the OS patch level and cannot be used after a downgrade
(G3-u Step 3). The recovery itself refuses a package with a lower security
patch level (the package metadata, "Denying OTA because it's SPL downgrade",
test 413); this check also refuses an older build of the same patch level.
Our builds only move forward from upstream, so a newer build date carries
the same or a newer patch level. ota_from_target_files --downgrade (which
needs a data wipe) leaves the check out.
"""
import common

ADDON = "onyx-vendor-addon.img"
RECOVERY = "recovery.img"
# Not in recovery.fstab: /metadata there is the cache partition
# (BOARD_USES_METADATA_PARTITION), and the addon partition is never mounted.
METADATA_DEV = "/dev/block/platform/soc/11230000.mmc/by-name/metadata"
METADATA_SIZE = 33554432


def _addon(zip_file):
    try:
        data = zip_file.read("RADIO/" + ADDON)
    except KeyError:
        raise common.ExternalError("no RADIO/%s in the target files" % ADDON)
    if len(data) > METADATA_SIZE:
        raise common.ExternalError("%s is %d bytes, more than the metadata partition"
                                   % (ADDON, len(data)))
    return data


def _write_addon(info, data):
    common.ZipWriteStr(info.output_zip, ADDON, data)
    info.script.Print("Writing the vendor addon...")
    info.script.AppendExtra(
        'package_extract_file("%s", "%s") || abort("Failed to write the vendor addon.");'
        % (ADDON, METADATA_DEV))


def _write_recovery(info):
    info.script.Print("Writing recovery...")
    info.script.WriteRawImage("/recovery", RECOVERY)


def FullOTA_Assertions(info):
    if common.OPTIONS.downgrade:
        return
    target = common.BuildInfo(info.info_dict, None)
    info.script.AssertOlderBuild(target.GetBuildProp("ro.build.date.utc"),
                                 target.GetBuildProp("ro.build.date"))


def FullOTA_InstallEnd(info):
    _write_addon(info, _addon(info.input_zip))
    # WriteFullOTAPackage has put recovery.img (signed, release keys) into
    # the package already.
    if RECOVERY not in info.output_zip.namelist():
        raise common.ExternalError("no %s in the package" % RECOVERY)
    _write_recovery(info)


def IncrementalOTA_InstallEnd(info):
    target = _addon(info.target_zip)
    if target != _addon(info.source_zip):
        _write_addon(info, target)
    source_rec = common.GetBootableImage("/tmp/recovery.img", RECOVERY, info.source_tmp,
                                         "RECOVERY")
    target_rec = common.GetBootableImage("/tmp/recovery.img", RECOVERY, info.target_tmp,
                                         "RECOVERY")
    if source_rec.data != target_rec.data:
        common.ZipWriteStr(info.output_zip, RECOVERY, target_rec.data)
        _write_recovery(info)
