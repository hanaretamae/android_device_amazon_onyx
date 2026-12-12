#!/usr/bin/env python3
"""Pack the onyx vendor addon, the files G3 adds to or changes in the stock
vendor, into a read-only EROFS image (G3-u Step 0b, docs/PORTING_PLAN.md):
the stock vendor partition stays as it is, and handover lays this image over
/vendor with OverlayFS (as AOSP's fs_mgr_vendor_overlay does for
/system/vendor_overlay/<version>/<dir>, here at /vendor itself, since the
stock vendor has no lib64 or apex directory to mount on).

Usage: make-onyx-vendor-addon.py --list <list> <stock vendor.img> <product out> <out.erofs>

The image is the one the LineageOS 24 build makes
(device/amazon/onyx-g3/addon/Android.mk): the files and directories that
<list> (device/amazon/onyx-g3/addon/vendor-addon.txt) names, packed by
device/amazon/onyx-g3/addon/make-onyx-g3-addon.py from <product out>/vendor
(after `m onyx-vendor-addon`) and the sources the list gives (relative to
the list's device directory, or ${ONYX_CONN_MODULES}). This tool also
checks the list's directories against the stock image: a stock directory
must have the stock attributes, a new one 0755 root:shell vendor_file.
<stock vendor.img> may be sparse or raw ext4.

The image is LZ4HC compressed and must fit ONYX_VENDOR_ADDON_LIMIT bytes
(default 33554432, the unused "metadata" partition). Needs debugfs
(e2fsprogs), simg2img (android-tools), mkfs.erofs and fsck.erofs
(erofs-utils) on PATH.

(Until 2026-12-12 it could also take the difference of a whole vendor image
made with tools/add-onyx-vendor-files.sh; that mode is gone.)
"""
import hashlib
import importlib.util
import os
import re
import subprocess
import sys
import tempfile
from pathlib import Path

SPARSE_MAGIC = b"\x3a\xff\x26\xed"


def raw_image(img, tmp, name):
    with open(img, "rb") as f:
        sparse = f.read(4) == SPARSE_MAGIC
    if sparse:
        out = Path(tmp) / name
        subprocess.run(["simg2img", str(img), str(out)], check=True)
        return out
    return Path(img)


def rdump(raw, dest):
    dest.mkdir()
    subprocess.run(["debugfs", "-R", f"rdump / {dest}", str(raw)], check=True,
                   capture_output=True)


def walk(root):
    """path in image -> ("f", sha256) | ("l", target) | ("d", None)"""
    out = {}
    for dirpath, dirnames, filenames in os.walk(root):
        rel_dir = os.path.relpath(dirpath, root)
        for d in dirnames:
            p = os.path.normpath(os.path.join(rel_dir, d))
            if p == "lost+found":
                continue
            full = os.path.join(dirpath, d)
            out[p] = ("l", os.readlink(full)) if os.path.islink(full) else ("d", None)
        for f in filenames:
            p = os.path.normpath(os.path.join(rel_dir, f))
            full = os.path.join(dirpath, f)
            if os.path.islink(full):
                out[p] = ("l", os.readlink(full))
            elif os.path.isfile(full):
                out[p] = ("f", hashlib.sha256(Path(full).read_bytes()).hexdigest())
    return {p: v for p, v in out.items() if not p.startswith("lost+found/")}


STAT = re.compile(r"Mode:\s+0?(\d+).*?User:\s+(\d+)\s+Group:\s+(\d+)", re.S)
LABEL = re.compile(r'security\.selinux \(\d+\) = "([^"\\]*)')


def metadata(raw, paths, tmp):
    """path -> (mode, uid, gid, label) from one debugfs run."""
    cmds = Path(tmp) / "stat-cmds"
    cmds.write_text("".join(f"stat /{p}\n" for p in paths))
    out = subprocess.run(["debugfs", "-f", str(cmds), str(raw)], capture_output=True,
                         text=True, check=True).stdout
    parts = re.split(r"^debugfs: stat /(.*)$", out, flags=re.M)
    meta = {}
    for name, body in zip(parts[1::2], parts[2::2]):
        m = STAT.search(body)
        if not m:
            raise SystemExit(f"no stat for /{name}")
        label = LABEL.search(body)
        meta[name] = (int(m.group(1), 8) & 0o7777, int(m.group(2)), int(m.group(3)),
                      label.group(1) if label else None)
    missing = set(paths) - set(meta)
    if missing:
        raise SystemExit(f"no stat for {sorted(missing)}")
    return meta


REPO = Path(__file__).resolve().parent.parent
NEW_DIR = (0o755, 0, 2000, "u:object_r:vendor_file:s0")
PACKER = REPO / "device/amazon/onyx-g3/addon/make-onyx-g3-addon.py"


def load_packer():
    spec = importlib.util.spec_from_file_location("onyx_g3_addon", PACKER)
    module = importlib.util.module_from_spec(spec)
    spec.loader.exec_module(module)
    return module


packer = load_packer()


def check_dirs(dirs, files, stock_img):
    """The list's directories against the stock vendor (stock ones keep the
    stock attributes, new ones are NEW_DIR); no listed file is a stock
    directory."""
    with tempfile.TemporaryDirectory() as tmp:
        tmp = Path(tmp)
        stock_raw = raw_image(stock_img, tmp, "stock.raw")
        rdump(stock_raw, tmp / "stock")
        stock = walk(tmp / "stock")
        for p in files:
            if stock.get(p, (None,))[0] == "d":
                raise SystemExit(f"/{p} is a directory on the stock vendor")
        from_stock = sorted(d for d in dirs if stock.get(d, (None,))[0] == "d")
        meta = metadata(stock_raw, from_stock, tmp) if from_stock else {}
        for d in sorted(dirs):
            want = meta.get(d, NEW_DIR)
            if dirs[d] != want:
                raise SystemExit(f"/{d}/: the list has {dirs[d][0]:04o} {dirs[d][1]}:{dirs[d][2]} "
                                 f"{dirs[d][3]}, expected {want[0]:04o} {want[1]}:{want[2]} {want[3]}")


def from_list(list_file, stock_img, product_out, out, limit):
    base = Path(list_file).resolve().parent.parent
    files, dirs, _ = packer.read_list(list_file, base)
    check_dirs(dirs, files, stock_img)
    packer.from_list(list_file, Path(product_out) / "vendor", base, out, limit)




def main():
    limit = int(os.environ.get("ONYX_VENDOR_ADDON_LIMIT", 33554432))
    args = sys.argv[1:]
    if len(args) == 5 and args[0] == "--list":
        from_list(*args[1:], limit)
    else:
        raise SystemExit(__doc__)


if __name__ == "__main__":
    main()
