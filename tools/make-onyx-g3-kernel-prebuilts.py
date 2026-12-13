#!/usr/bin/env python3
# SPDX-License-Identifier: Apache-2.0
"""Make the prebuilt kernel project of G3 (docs/adr/0008) from a 6.18 build.

AOSP builds the kernel apart from the platform and keeps its output in a
prebuilt project of the platform tree (device/<vendor>/<device>-kernel);
the platform build packages it. This lays out, in <dest> (for the LineageOS
24 tree: device/amazon/onyx-g3-kernel):

  kernel                       the boot image kernel blob (shim, Image, DTB;
                               tools/make-onyx-6.18-kernel-blob.sh), for
                               TARGET_PREBUILT_KERNEL
  include/config/kernel.release
  modinst/lib/modules/<release>/
                               the kernel's modules as `make modules_install`
                               put them, with modules.dep: the ramdisk
                               modules (configs/onyx-6.18-ramdisk-modules.txt)
                               and handover's overlay take them from here.
                               With the release file, <dest> serves as the
                               <kernel output dir> of mkbootimg-onyx-6.18.sh
                               (with ONYX_KERNEL_BLOB=<dest>/kernel)
  conn/                        the connectivity modules
                               (tools/build-conn-modules-618.sh), at their
                               paths in mtk_connectivity_module
  vendor-modules/              wmt_drv, wmt_chrdev_wifi, wlan_drv_gen4m and
                               bt_drv without debug information, for the
                               vendor addon (ONYX_CONN_MODULES)
  boot-ramdisk/                the boot ramdisk of handover (busybox, the
                               handover scripts, the modules of
                               configs/onyx-6.18-ramdisk-modules.txt), as
                               tools/mkbootimg-onyx-6.18.sh lays it out with
                               ONYX_HANDOVER=1 ONYX_RELEASE=1: the release
                               init and handover, without the test parts
                               (no watchdog deadline, shell or autotest)
  overlay/                     the files of handover's overlay blob but the
                               first stage init (make-onyx-conn-overlay.py,
                               G3); device/amazon/onyx-g3/boot/make-onyx-g3-boot.py packs the blob
                               and the boot image with the build's init
  recovery-modules.mk          BOARD_RECOVERY_KERNEL_MODULES (the modules of
                               configs/onyx-6.18-recovery-modules.txt and
                               their dependencies) and
                               BOARD_RECOVERY_KERNEL_MODULES_LOAD (the list)
  SHA256SUMS

The files are GPL binaries: they go with the kernel's source (docs/adr/0003),
not in this repository.

Usage: make-onyx-g3-kernel-prebuilts.py <kernel output dir> <connectivity work dir> <busybox> <dest>
<connectivity work dir> is the work dir of tools/build-conn-modules-618.sh
(it holds mtk_connectivity_module/). Needs CROSS_COMPILE and zopfli
(tools/kernel-6.18-shell.nix); ONYX_KERNEL_BLOB=<file> takes the kernel blob
from a file instead of making it.
"""
import hashlib
import os
import shutil
import subprocess
import sys
from pathlib import Path

ROOT = Path(__file__).resolve().parents[1]
RECOVERY_MODULES = ROOT / "configs/onyx-6.18-recovery-modules.txt"
RAMDISK_MODULES = ROOT / "configs/onyx-6.18-ramdisk-modules.txt"
VENDOR_MODULES = {  # name in /vendor/lib/modules/onyx-6.18: path in mtk_connectivity_module
    "wmt_drv": "common/wmt_drv.ko",
    "wmt_chrdev_wifi": "wlan/adaptor/wmt_chrdev_wifi.ko",
    "wlan_drv_gen4m": "wlan/core/gen4m/wlan_drv_gen4m.ko",
    "bt_drv": "bt/mt66xx/wmt/bt_drv.ko",
}


def names(path):
    return [l.strip() for l in Path(path).read_text().splitlines()
            if l.strip() and not l.startswith("#")]


def norm(name):
    return name.replace("-", "_")


def read_dep(moddir):
    """modules.dep as {normalised name: (path, [dependency paths])}."""
    dep = {}
    for line in (Path(moddir) / "modules.dep").read_text().splitlines():
        if not line.strip():
            continue
        mod, _, rest = line.partition(":")
        dep[norm(Path(mod).name[:-len(".ko")])] = (mod, rest.split())
    return dep


def recovery_modules(moddir, wanted):
    """The paths (relative to moddir) of the wanted modules and of what they
    need, dependencies first, and the paths of the wanted ones."""
    dep = read_dep(moddir)
    files, load = [], []
    for name in wanted:
        if norm(name) not in dep:
            raise SystemExit(f"module {name} not built")
        mod, needs = dep[norm(name)]
        # modprobe loads modules.dep's dependencies from the last to the first.
        for p in reversed(needs):
            if p not in files:
                files.append(p)
        if mod not in files:
            files.append(mod)
        load.append(mod)
    return files, load


def recovery_mk(release, files, load):
    here = "$(ONYX_G3_KERNEL_DIR)/modinst/lib/modules/" + release + "/"
    out = ["# Generated by tools/make-onyx-g3-kernel-prebuilts.py.",
           "ONYX_G3_KERNEL_DIR := $(patsubst %/,%,$(dir $(lastword $(MAKEFILE_LIST))))",
           "BOARD_RECOVERY_KERNEL_MODULES := \\"]
    out += [f"    {here}{p} \\" for p in files]
    out += ["", "BOARD_RECOVERY_KERNEL_MODULES_LOAD := \\"]
    out += [f"    {here}{p} \\" for p in load]
    return "\n".join(out) + "\n\n"


def main():
    if len(sys.argv) != 5:
        raise SystemExit("usage: make-onyx-g3-kernel-prebuilts.py <kernel output dir> "
                         "<connectivity work dir> <busybox> <dest>")
    kout, conn_work, busybox, dest = (Path(a) for a in sys.argv[1:])
    conn = conn_work / "mtk_connectivity_module"
    release = (kout / "include/config/kernel.release").read_text().strip()
    moddir = kout / "modinst/lib/modules" / release
    if not (moddir / "modules.dep").is_file():
        raise SystemExit(f"{moddir}/modules.dep: no modules for release {release}")
    if dest.exists():
        shutil.rmtree(dest)
    (dest / "include/config").mkdir(parents=True)
    (dest / "include/config/kernel.release").write_text(release + "\n")
    blob = os.environ.get("ONYX_KERNEL_BLOB")
    if blob:
        shutil.copyfile(blob, dest / "kernel")
    else:
        subprocess.run([ROOT / "tools/make-onyx-6.18-kernel-blob.sh", kout, dest / "kernel"],
                       check=True)
    shutil.copytree(moddir, dest / "modinst/lib/modules" / release, symlinks=False,
                    ignore=shutil.ignore_patterns("build", "source"))
    for ko in sorted(conn.rglob("*.ko")):
        out = dest / "conn" / ko.relative_to(conn)
        out.parent.mkdir(parents=True, exist_ok=True)
        shutil.copyfile(ko, out)
    strip = os.environ.get("CROSS_COMPILE", "aarch64-linux-gnu-") + "strip"
    (dest / "vendor-modules").mkdir()
    for name, rel in VENDOR_MODULES.items():
        subprocess.run([strip, "--strip-debug", "-o", dest / "vendor-modules" / f"{name}.ko",
                        conn / rel], check=True)
    env = dict(os.environ, ONYX_HANDOVER="1", ONYX_RELEASE="1",
               ONYX_KERNEL_BLOB=str(dest / "kernel"),
               ONYX_MODULES=" ".join(names(RAMDISK_MODULES)),
               ONYX_RAMDISK_TREE_OUT=str(dest / "boot-ramdisk"))
    for k in ("ONYX_HANDOVER_OVERLAY", "ONYX_RECOVERY_RAMDISK", "ONYX_EARLY_LOG", "ONYX_CMDLINE",
              "ONYX_HANDOVER_SECONDS"):
        env.pop(k, None)
    subprocess.run(["bash", ROOT / "tools/mkbootimg-onyx-6.18.sh", kout, busybox, "/dev/null",
                    dest / "unused.img"], env=env, check=True)
    env = dict(os.environ, ONYX_G3_FIRST_STAGE_INIT="-", ONYX_OVERLAY_FILES_OUT=str(dest / "overlay"))
    env.pop("ONYX_FASTBOOT_ON_RESET", None)
    subprocess.run([sys.executable, ROOT / "tools/make-onyx-conn-overlay.py", kout, conn,
                    dest / "unused.bin"], env=env, check=True)
    files, load = recovery_modules(moddir, names(RECOVERY_MODULES))
    (dest / "recovery-modules.mk").write_text(recovery_mk(release, files, load))
    sums = []
    for f in sorted(p for p in dest.rglob("*") if p.is_file()):
        sums.append(f"{hashlib.sha256(f.read_bytes()).hexdigest()}  {f.relative_to(dest).as_posix()}")
    (dest / "SHA256SUMS").write_text("\n".join(sums) + "\n")
    print(f"{dest}: release {release}, {len(sums)} files, recovery modules {len(files)}")


if __name__ == "__main__":
    main()
