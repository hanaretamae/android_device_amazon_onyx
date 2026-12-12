#!/usr/bin/env python3
# SPDX-License-Identifier: Apache-2.0
"""Pack the 6.18 modules (connectivity, audio, USB, storage, display, video) for G3's handover.

MediaTek's connectivity drivers built for 6.18
(tools/patches/mtk_connectivity_module-onyx-6.18.patch,
tools/build-conn-modules-618.sh), cfg80211 and the other modules that
handover (tools/onyx-6.18-initramfs/handover) loads before Android starts,
in the order of lib/modules/modules.load:

  lib/modules/*.ko         kernel services and drivers (BASE), with the
                           modules they need (modinfo depends=)
  first_stage/init         the build's first stage init
                           (out/target/product/onyx/ramdisk/init, test 393)
  vendor/etc/...           with ONYX_G3_FIRST_STAGE_INIT=- only: files
                           handover binds over the stock ones
                           (media_codecs_mediatek_video.xml lists no codec;
                           the OMX.MTK video codecs need ION, test 208)

The VENDOR modules (the stock vendor's names) go into the vendor addon
(/lib/modules/onyx-6.18), not here.

Debug information is stripped (${CROSS_COMPILE}strip --strip-debug).
Output: a 512-byte header "ONYXOVL1 <bytes> <sha256>\\n" and a gzip'd newc
cpio.

Usage: ONYX_G3_FIRST_STAGE_INIT=<init> make-onyx-conn-overlay.py <kernel out dir> <connectivity tree> <out.bin>

ONYX_G3_FIRST_STAGE_INIT=- leaves the init out: with
ONYX_OVERLAY_FILES_OUT=<dir>, the files go into <dir> instead of the blob,
for the prebuilt kernel project (tools/make-onyx-g3-kernel-prebuilts.py),
from which device/amazon/onyx-g3/boot/make-onyx-g3-boot.py packs the blob
with the build's init. ONYX_FASTBOOT_ON_RESET=1 adds the trial marker
onyx/fastboot-on-reset (handover: LK stops in fastboot after the next
reset).

(Until 2026-12-12 it also packed G1's overlay for LineageOS 20 on 6.18: the
VENDOR modules, an audio HAL, vold, the VCU ION shim and a system tree.)
"""
import gzip
import hashlib
import os
import shutil
import subprocess
import sys
import tempfile
from pathlib import Path

LIMIT = 8 * 1024 * 1024
HEADER = 512
# Files handover binds over the stock vendor ones.
VENDOR_ETC = {
    "vendor/etc/media_codecs_mediatek_video.xml":
        b'<?xml version="1.0" encoding="utf-8" ?>\n'
        b"<!-- No OMX.MTK video codecs on 6.18: they need ION (tools/make-onyx-conn-overlay.py). -->\n"
        b"<Included>\n</Included>\n",
}

# Loaded by handover, in this order (each needs the ones before it).
# Audio (headset jack detection, ALSA, the MT8365 AFE, the MT6357 codec and
# the card) first.
AUDIO = [
    ("mt6357-accdet", "kernel:drivers/input/misc/mt6357-accdet.ko"),
    ("soundcore", "kernel:sound/soundcore.ko"),
    ("snd", "kernel:sound/core/snd.ko"),
    ("snd-timer", "kernel:sound/core/snd-timer.ko"),
    ("snd-pcm", "kernel:sound/core/snd-pcm.ko"),
    ("snd-soc-core", "kernel:sound/soc/snd-soc-core.ko"),
    ("snd-soc-mtk-common", "kernel:sound/soc/mediatek/common/snd-soc-mtk-common.ko"),
    ("snd-soc-mt8365-pcm", "kernel:sound/soc/mediatek/mt8365/snd-soc-mt8365-pcm.ko"),
    ("snd-soc-mt6357", "kernel:sound/soc/codecs/snd-soc-mt6357.ko"),
    ("mt8365-mt6357", "kernel:sound/soc/mediatek/mt8365/mt8365-mt6357.ko"),
]
# USB host (xHCI) and the MT6370's Type-C port controller, which switches
# the controller between device and host, and USB audio (which uses the
# media controller core, mc, once the media core is built for the video
# codecs). mtu3 itself is in the initramfs (adb); in dual-role mode it needs
# none of these.
USB = [
    ("usbcore", "kernel:drivers/usb/core/usbcore.ko"),
    ("xhci-hcd", "kernel:drivers/usb/host/xhci-hcd.ko"),
    ("xhci-mtk-hcd", "kernel:drivers/usb/host/xhci-mtk-hcd.ko"),
    ("typec", "kernel:drivers/usb/typec/typec.ko"),
    ("tcpm", "kernel:drivers/usb/typec/tcpm/tcpm.ko"),
    ("tcpci", "kernel:drivers/usb/typec/tcpm/tcpci.ko"),
    ("tcpci_mt6370", "kernel:drivers/usb/typec/tcpm/tcpci_mt6370.ko"),
    ("snd-hwdep", "kernel:sound/core/snd-hwdep.ko"),
    ("snd-rawmidi", "kernel:sound/core/snd-rawmidi.ko"),
    ("snd-usbmidi-lib", "kernel:sound/usb/snd-usbmidi-lib.ko"),
    ("mc", "kernel:drivers/media/mc/mc.ko"),
    ("snd-usb-audio", "kernel:sound/usb/snd-usb-audio.ko"),
]
# The adopted microSD card (dm-crypt, aes-cbc-essiv:sha256 as on 4.14):
# vold maps it once Android runs. dm-mod is in the initramfs. dm-verity
# (with dm-bufio) for the APEXes that Android 17's apexd activates from
# /data (test 326: "verity: unknown target type").
STORAGE = [
    ("dm-crypt", "kernel:drivers/md/dm-crypt.ko"),
    ("dm-bufio", "kernel:drivers/md/dm-bufio.ko"),
    ("dm-verity", "kernel:drivers/md/dm-verity.ko"),
]
# netd's NFLOG rules (StrictController, test 330): xt_NFLOG, in the
# initramfs, needs the ULOG logger of nfnetlink_log, which it can only
# request_module() and Android has no modprobe helper for. nfnetlink is in
# the initramfs. af_key (PF_KEY) for netd's synchronizeKernelRCU(), which
# system_server's batterystats calls (test 339); xfrm_algo is in the initramfs.
NET = [
    ("nfnetlink_log", "kernel:net/netfilter/nfnetlink_log.ko"),
    ("af_key", "kernel:net/key/af_key.ko"),
]
# The LED lcd-backlight that the stock lights HAL sets the brightness
# through (tools/patches/ack-6.18/0063); mt6370-backlight is in the
# initramfs.
DISPLAY = [
    ("leds-onyx-lcd-backlight", "kernel:drivers/leds/leds-onyx-lcd-backlight.ko"),
]
# The video codec firmware interface (tools/patches/ack-6.18/0066): the
# stock vpud opens /dev/vcu when Android starts it. Then V4L2, the decoder
# (mainline mediatek vcodec on the VCU, 0067; mc is in USB) and the encoder
# (0068).
VIDEO = [
    ("mtk-vcu", "kernel:drivers/media/platform/mediatek/vcu/mtk-vcu.ko"),
    ("videodev", "kernel:drivers/media/v4l2-core/videodev.ko"),
    ("videobuf2-common", "kernel:drivers/media/common/videobuf2/videobuf2-common.ko"),
    ("videobuf2-v4l2", "kernel:drivers/media/common/videobuf2/videobuf2-v4l2.ko"),
    ("videobuf2-memops", "kernel:drivers/media/common/videobuf2/videobuf2-memops.ko"),
    ("videobuf2-dma-contig", "kernel:drivers/media/common/videobuf2/videobuf2-dma-contig.ko"),
    ("v4l2-mem2mem", "kernel:drivers/media/v4l2-core/v4l2-mem2mem.ko"),
    ("v4l2-h264", "kernel:drivers/media/v4l2-core/v4l2-h264.ko"),
    ("v4l2-vp9", "kernel:drivers/media/v4l2-core/v4l2-vp9.ko"),
    ("mtk-vcodec-common", "kernel:drivers/media/platform/mediatek/vcodec/common/mtk-vcodec-common.ko"),
    ("mtk-vcodec-dbgfs", "kernel:drivers/media/platform/mediatek/vcodec/common/mtk-vcodec-dbgfs.ko"),
    ("mtk-vcodec-dec", "kernel:drivers/media/platform/mediatek/vcodec/decoder/mtk-vcodec-dec.ko"),
    ("mtk-vcodec-enc", "kernel:drivers/media/platform/mediatek/vcodec/encoder/mtk-vcodec-enc.ko"),
]
# The cameras (tools/patches/ack-6.18/0070-0079, tests 236, 253 and 264): the CSI-2
# PHY, SENINF (the CSI-2 receiver), CAMSV (frames to memory) and the GC02M1
# (rear) and GC2375H (front) sensors, after the V4L2 core and videobuf2 in VIDEO (modules.dep of the
# 6.18 build); SENINF picks up the PHY at probe and links to CAMSV and the
# sensor, so they load in this order.
CAMERA = [
    ("v4l2-async", "kernel:drivers/media/v4l2-core/v4l2-async.ko"),
    ("v4l2-fwnode", "kernel:drivers/media/v4l2-core/v4l2-fwnode.ko"),
    ("v4l2-cci", "kernel:drivers/media/v4l2-core/v4l2-cci.ko"),
    ("phy-mtk-mipi-csi-0-5", "kernel:drivers/phy/mediatek/phy-mtk-mipi-csi-0-5.ko"),
    ("mtk-seninf", "kernel:drivers/media/platform/mediatek/isp/mtk-seninf.ko"),
    ("mtk-camsv", "kernel:drivers/media/platform/mediatek/isp/mtk-camsv.ko"),
    ("gc02m1", "kernel:drivers/media/i2c/gc02m1.ko"),
    ("gc2375h", "kernel:drivers/media/i2c/gc2375h.ko"),
]
# /proc/config.gz, which libvintf checks against the 6.18 kernel entry of
# the framework compatibility matrix (configs/onyx-6.18-android.config,
# device/amazon/onyx/vintf, test 255).
VINTF = [
    ("configs", "kernel:kernel/configs.ko"),
]
# zram swap (fstab.zram, swapon_all in init.onyx.rc; 768 MiB as on stock
# Fire OS 7): zsmalloc and the LZ4 compressor before zram
# (configs/onyx-6.18-android.config, test 348).
ZRAM = [
    ("zsmalloc", "kernel:mm/zsmalloc.ko"),
    ("lz4_compress", "kernel:lib/lz4/lz4_compress.ko"),
    ("zram", "kernel:drivers/block/zram/zram.ko"),
]
# /proc/idme from the bootloader's /idme device tree nodes, which the stock
# vendor's IDME HAL reads; btmac takes the Bluetooth address from it
# (tools/patches/ack-6.18/0085, test 360). Before Android starts.
IDME = [
    ("onyx-idme", "kernel:drivers/misc/onyx-idme/onyx-idme.ko"),
]
BASE = AUDIO + USB + STORAGE + NET + DISPLAY + VIDEO + CAMERA + VINTF + ZRAM + IDME + [
    ("rfkill", "kernel:net/rfkill/rfkill.ko"),
    ("cfg80211", "kernel:net/wireless/cfg80211.ko"),
    ("onyx_conn_plat", "conn:onyx-plat/onyx_conn_plat.ko"),
    ("btif_drv", "conn:onyx-btif/btif_drv.ko"),
    ("connadp", "conn:onyx-connadp/connadp.ko"),
]
# Loaded by the stock vendor's init scripts under these names.
VENDOR = [
    ("wmt_drv", "conn:common/wmt_drv.ko"),
    ("wmt_chrdev_wifi", "conn:wlan/adaptor/wmt_chrdev_wifi.ko"),
    ("wlan_drv_gen4m", "conn:wlan/core/gen4m/wlan_drv_gen4m.ko"),
    ("bt_drv", "conn:bt/mt66xx/wmt/bt_drv.ko"),
]


def cpio_entry(name, mode, data=b""):
    raw = name.encode() + b"\0"
    fields = (0, mode, 0, 0, 1, 0, len(data), 0, 0, 0, 0, len(raw), 0)
    out = b"070701" + b"".join(b"%08x" % v for v in fields) + raw
    out += b"\0" * (-len(out) % 4)
    out += data
    out += b"\0" * (-len(out) % 4)
    return out


def pack(files):
    """files: path in the overlay -> bytes. Returns header + gzip'd cpio.
    Files under system/bin are executable."""
    dirs = set()
    for path in files:
        parent = Path(path).parent
        while str(parent) != ".":
            dirs.add(str(parent))
            parent = parent.parent
    body = b"".join(cpio_entry(d, 0o040755) for d in sorted(dirs))
    body += b"".join(cpio_entry(p, 0o100755 if p.startswith("system/bin/") else 0o100644,
                                files[p]) for p in sorted(files))
    body += cpio_entry("TRAILER!!!", 0)
    data = gzip.compress(body, 9, mtime=0)
    head = b"ONYXOVL1 %d %s\n" % (len(data), hashlib.sha256(data).hexdigest().encode())
    blob = head.ljust(HEADER, b"\0") + data
    if len(blob) > LIMIT:
        raise SystemExit(f"overlay is {len(blob)} bytes, more than {LIMIT}")
    return blob


def source(spec, kernel_out, conn):
    where, rel = spec.split(":", 1)
    return (kernel_out if where == "kernel" else conn) / rel


RAMDISK_MODULES = Path(__file__).resolve().parents[1] / "configs/onyx-6.18-ramdisk-modules.txt"


def norm(name):
    return name.replace("-", "_")


def modinfo_depends(ko):
    """The module's depends= field (.modinfo), as normalised names."""
    data = Path(ko).read_bytes()
    i = data.find(b"\0depends=")
    if i < 0:
        i = data.find(b"depends=")
        if i != 0:
            return []
    else:
        i += 1
    value = data[i + len(b"depends="):data.index(b"\0", i)].decode()
    return [norm(d) for d in value.split(",") if d]


def with_dependencies(mods, kernel_out, conn, loaded):
    """mods, with the modules they need (modinfo depends=, recursively) that are
    neither in the list nor in the ramdisk (loaded, with their own dependencies) put in front of the first
    module that needs them, as modprobe would load them (test 396: 6.18's
    snd-soc-core needs snd-compress and snd-pcm-dmaengine, which the list
    lacked, and no sound card came up)."""
    index = {}
    for root, where in ((kernel_out, "kernel"), (conn, "conn")):
        for ko in sorted(Path(root).rglob("*.ko")):
            if "modinst" in ko.relative_to(root).parts:  # the install copy of the same files
                continue
            index.setdefault(norm(ko.stem), (ko.stem, f"{where}:{ko.relative_to(root).as_posix()}"))
    # The ramdisk loads its modules with their dependencies (mkbootimg-onyx-6.18.sh).
    loaded, todo = set(), list(loaded)
    while todo:
        key = todo.pop()
        if key in loaded or key not in index:
            continue
        loaded.add(key)
        todo += modinfo_depends(source(index[key][1], kernel_out, conn))
    listed = {norm(n): (n, spec) for n, spec in mods}
    out, have = [], set()

    def add(name, spec):
        key = norm(name)
        if key in have:
            return
        have.add(key)
        for dep in modinfo_depends(source(spec, kernel_out, conn)):
            if dep in have or dep in loaded:
                continue
            if dep in listed:  # later in the list: load it first
                add(*listed[dep])
                continue
            if dep not in index:
                raise SystemExit(f"{name} needs {dep}, which is not built as a module")
            print(f"adding {index[dep][0]} (needed by {name})", file=sys.stderr)
            add(*index[dep])
        out.append((name, spec))

    for name, spec in mods:
        add(name, spec)
    return out


def main():
    kernel_out, conn, out = Path(sys.argv[1]), Path(sys.argv[2]), Path(sys.argv[3])
    strip = [os.environ.get("CROSS_COMPILE", "aarch64-linux-gnu-") + "strip"]
    g3_init = os.environ.get("ONYX_G3_FIRST_STAGE_INIT")
    if not g3_init or len(sys.argv) != 4:
        raise SystemExit(__doc__)
    loaded = {norm(line.strip()) for line in RAMDISK_MODULES.read_text().splitlines()
              if line.strip() and not line.startswith("#")} if RAMDISK_MODULES.exists() else set()
    base = with_dependencies(BASE, kernel_out, conn, loaded)
    groups = [("lib/modules", base)]
    files = {}
    with tempfile.TemporaryDirectory() as tmp:
        for prefix, mods in groups:
            for name, spec in mods:
                copy = Path(tmp) / f"{name}.ko"
                shutil.copyfile(source(spec, kernel_out, conn), copy)
                subprocess.run([*strip, "--strip-debug", str(copy)], check=True)
                files[f"{prefix}/{name}.ko"] = copy.read_bytes()
    if g3_init != "-":
        files["first_stage/init"] = Path(g3_init).read_bytes()
    else:
        files.update(VENDOR_ETC)
    if os.environ.get("ONYX_FASTBOOT_ON_RESET") == "1":
        files["onyx/fastboot-on-reset"] = b""
    files["lib/modules/modules.load"] = "".join(f"{n}.ko\n" for n, _ in base).encode()
    files_out = os.environ.get("ONYX_OVERLAY_FILES_OUT")
    if files_out:
        for p in sorted(files):
            dst = Path(files_out) / p
            dst.parent.mkdir(parents=True, exist_ok=True)
            dst.write_bytes(files[p])
        print(f"{files_out}: {len(files)} files")
        return
    if g3_init == "-":
        raise SystemExit("ONYX_G3_FIRST_STAGE_INIT=- needs ONYX_OVERLAY_FILES_OUT")
    blob = pack(files)
    out.write_bytes(blob)
    print(f"{out}: {len(blob)} bytes, sha256 {hashlib.sha256(blob).hexdigest()}")
    for p in sorted(files):
        print(f"  {p} {len(files[p])} {hashlib.sha256(files[p]).hexdigest()[:16]}")


if __name__ == "__main__":
    main()
