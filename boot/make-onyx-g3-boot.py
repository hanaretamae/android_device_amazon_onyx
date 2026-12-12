#!/usr/bin/env python3
# SPDX-License-Identifier: Apache-2.0
"""Pack the G3 boot image in the LineageOS 24 build (docs/adr/0008).

The boot ramdisk of G3 is handover's (tools/onyx-6.18-initramfs): busybox,
the handover scripts, the modules the ramdisk loads, and the overlay blob
(ONYXOVL1) with the modules handover loads and Android's first stage init.
Everything but that init comes from the kernel's build and lies in the
prebuilt kernel project (tools/make-onyx-g3-kernel-prebuilts.py): the
ramdisk tree in boot-ramdisk/, the overlay's files in overlay/. The init is
the build's (out/target/product/onyx/ramdisk/init), so the boot image is
made again with each build of the system (BOARD_PREBUILT_BOOTIMAGE, made by
boot/Android.mk).

The image is what tools/mkbootimg-onyx-6.18.sh makes with ONYX_HANDOVER=1,
ONYX_HANDOVER_OVERLAY and ONYX_KERNEL_BLOB: header version 1, page 2048,
the stock offsets, the kernel blob of the project.

Usage: make-onyx-g3-boot.py <kernel project> <first stage init> <mkbootimg.py> <cmdline> <out.img>
It runs in the build (boot/Android.mk), so it uses only Python's standard
library and mkbootimg.py, and nothing from the repository's tools/.
"""
import gzip
import hashlib
import os
import subprocess
import sys
from pathlib import Path

# The overlay blob, as tools/make-onyx-conn-overlay.py packs it (handover
# reads this format; tools/tests/test_onyx_g3_boot.py checks that both pack
# the same bytes): a 512-byte header "ONYXOVL1 <bytes> <sha256>\n", then a
# gzip'd newc cpio, at most 8 MiB in all.
OVERLAY_HEADER = 512
OVERLAY_LIMIT = 8 * 1024 * 1024


def cpio_entry(name, mode, data=b""):
    raw = name.encode() + b"\0"
    fields = (0, mode, 0, 0, 1, 0, len(data), 0, 0, 0, 0, len(raw), 0)
    out = b"070701" + b"".join(b"%08x" % v for v in fields) + raw
    out += b"\0" * (-len(out) % 4)
    out += data
    out += b"\0" * (-len(out) % 4)
    return out


def pack_overlay(files):
    """files: path in the overlay -> bytes. Files under system/bin are executable."""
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
    blob = head.ljust(OVERLAY_HEADER, b"\0") + data
    if len(blob) > OVERLAY_LIMIT:
        raise SystemExit(f"overlay is {len(blob)} bytes, more than {OVERLAY_LIMIT}")
    return blob


LIMIT = 32 * 1024 * 1024  # the boot partition
CMDLINE_MAX = 109  # what the stock LK keeps of the header cmdline


def tree(root):
    """(path, mode, data) of each directory and file under root, sorted by path."""
    out = []
    for p in sorted(Path(root).rglob("*"), key=lambda p: p.relative_to(root).as_posix()):
        rel = p.relative_to(root).as_posix()
        if p.is_symlink():
            raise SystemExit(f"{p}: symlinks are not packed")
        mode = p.stat().st_mode & 0o7777
        if p.is_dir():
            out.append((rel, 0o040000 | mode, b""))
        else:
            out.append((rel, 0o100000 | mode, p.read_bytes()))
    return out


def overlay(project, init):
    files = {p.relative_to(project / "overlay").as_posix(): p.read_bytes()
             for p in (project / "overlay").rglob("*") if p.is_file()}
    files["first_stage/init"] = Path(init).read_bytes()
    return pack_overlay(files)


def ramdisk(project, overlay_blob):
    entries = tree(project / "boot-ramdisk")
    entries.append(("onyx-handover-overlay.bin", 0o100644, overlay_blob))
    entries.sort(key=lambda e: e[0])
    body = b"".join(cpio_entry(name, mode, data) for name, mode, data in entries)
    body += cpio_entry("TRAILER!!!", 0)
    return gzip.compress(body, 9, mtime=0)


def main():
    if len(sys.argv) != 6:
        raise SystemExit("usage: make-onyx-g3-boot.py <kernel project> <first stage init> "
                         "<mkbootimg.py> <cmdline> <out.img>")
    project, init, mkbootimg, cmdline, out = Path(sys.argv[1]), sys.argv[2], sys.argv[3], sys.argv[4], Path(sys.argv[5])
    if len(cmdline) > CMDLINE_MAX:
        raise SystemExit(f"cmdline is {len(cmdline)} characters; LK keeps about the first {CMDLINE_MAX}")
    for need in ("kernel", "boot-ramdisk/init", "boot-ramdisk/handover", "overlay/lib/modules/modules.load"):
        if not (project / need).is_file():
            raise SystemExit(f"{project / need}: missing (tools/make-onyx-g3-kernel-prebuilts.py)")
    out.parent.mkdir(parents=True, exist_ok=True)
    rd = out.with_name(out.name + ".ramdisk.gz")
    rd.write_bytes(ramdisk(project, overlay(project, init)))
    subprocess.run([sys.executable, mkbootimg, "--header_version", "1", "--pagesize", "2048",
                    "--base", "0x40000000", "--kernel_offset", "0x00080000",
                    "--ramdisk_offset", "0x15000000", "--second_offset", "0x00f00000",
                    "--tags_offset", "0x14000000", "--kernel", str(project / "kernel"),
                    "--ramdisk", str(rd), "--cmdline", cmdline, "--output", str(out)], check=True)
    os.remove(rd)
    size = out.stat().st_size
    if size > LIMIT:
        raise SystemExit(f"{out}: {size} bytes, more than the boot partition ({LIMIT})")
    print(f"{out}: {size} bytes")


if __name__ == "__main__":
    main()
