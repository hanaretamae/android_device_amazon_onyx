#!/usr/bin/env python3
# SPDX-License-Identifier: Apache-2.0
"""Pack the G3 vendor addon (docs/adr/0005-stock-vendor-with-addon.md,
docs/adr/0008-g3-update-package-from-target-files.md): the files that
LineageOS 24 adds to or replaces in the stock Fire OS 7 vendor, as a
read-only EROFS image for the metadata partition, which handover lays over
/vendor with OverlayFS.

Usage: make-onyx-g3-addon.py <list> <vendor dir> <source dir> <out.erofs>

<list> (vendor-addon.txt) names each file and directory with its mode,
owner and SELinux label: "<path> <mode> <uid>:<gid> <label> [<source>]",
a directory with a trailing "/". The directories are the stock vendor's
(OverlayFS shows the top layer's attributes, so they carry the stock
values) or new ones. A file without a <source> is <vendor dir>/<path>
($OUT/vendor of the LineageOS 24 build); a <source> is relative to
<source dir> (this device directory) or starts with an environment variable
("${ONYX_CONN_MODULES}/wmt_drv.ko"). Every kernel module must have the
vermagic of ONYX_KERNEL_RELEASE, when it is set.

Same input, same image (the UUID comes from the contents). LZ4HC with
64 KiB physical clusters. The image must fit ONYX_VENDOR_ADDON_LIMIT bytes
(default 33554432, the metadata partition). mkfs.erofs and fsck.erofs come
from MKFS_EROFS and FSCK_EROFS, else PATH. Self-contained (Python standard
library only): the build runs it from the device directory.
"""
import hashlib
import io
import os
import re
import subprocess
import sys
import tarfile
import tempfile
import uuid
from pathlib import Path

# The image's root directory is laid over the root of /vendor, so it carries
# the stock vendor root's attributes (drwxr-xr-x root root vendor_file on Fire
# OS 7.3.3.1). Without them the EROFS root had no SELinux label and mode 0777:
# the overlay's root was unlabeled, and with SELinux enforcing nothing could
# read /vendor (ueventd, apexd-bootstrap; test 438).
ROOT = (0o755, 0, 0, "u:object_r:vendor_file:s0")

LIST_LINE = re.compile(
    r"^/?(\S+?)(/?)\s+(0[0-7]{3})\s+(\d+):(\d+)\s+(u:object_r:\w+:s0)(?:\s+(\S+))?$")


def source_path(value, base, where):
    """A list line's <source>: ${VAR}/... or $VAR/... from the environment,
    otherwise relative to base."""
    m = re.match(r"^\$(?:\{(\w+)\}|(\w+))(/.*)?$", value)
    if m:
        var = m.group(1) or m.group(2)
        if not os.environ.get(var):
            raise SystemExit(f"{where}: {value} needs ${var} in the environment")
        return Path(os.environ[var] + (m.group(3) or ""))
    if "$" in value or os.path.isabs(value) or value.startswith(".."):
        raise SystemExit(f"{where}: bad source {value}")
    return Path(base) / value


def parents(paths):
    dirs = set()
    for p in paths:
        parent = os.path.dirname(p)
        while parent:
            dirs.add(parent)
            parent = os.path.dirname(parent)
    return dirs


def read_list(path, base):
    """(path -> (mode, uid, gid, label) of the files, the same of the
    directories, path -> source file)."""
    files, dirs, sources = {}, {}, {}
    for n, line in enumerate(Path(path).read_text().splitlines(), 1):
        line = line.split("#", 1)[0].strip()
        if not line:
            continue
        m = LIST_LINE.match(line)
        if not m:
            raise SystemExit(f"{path}:{n}: expected <path> <mode> <uid>:<gid> <label>")
        rel = os.path.normpath(m.group(1))
        if rel.startswith("..") or rel in files or rel in dirs:
            raise SystemExit(f"{path}:{n}: bad or repeated path {rel}")
        meta = (int(m.group(3), 8), int(m.group(4)), int(m.group(5)), m.group(6))
        if m.group(2):
            if m.group(7):
                raise SystemExit(f"{path}:{n}: a directory has no source")
            dirs[rel] = meta
            continue
        files[rel] = meta
        if m.group(7):
            sources[rel] = source_path(m.group(7), base, f"{path}:{n}")
    if not files:
        raise SystemExit(f"{path}: no files")
    missing = sorted(parents(files) - set(dirs))
    if missing:
        raise SystemExit(f"{path}: no line for the directories {missing}")
    extra = sorted(set(dirs) - parents(files))
    if extra:
        raise SystemExit(f"{path}: directories without files {extra}")
    return files, dirs, sources


def build_tar(entries, tree):
    """entries: path -> (kind, mode, uid, gid, label, link target); file
    contents from tree / path, or tree[path] when tree is a dict."""
    buf = io.BytesIO()
    with tarfile.open(fileobj=buf, mode="w", format=tarfile.PAX_FORMAT) as tar:
        for path in sorted(entries):
            kind, mode, uid, gid, label, target = entries[path]
            info = tarfile.TarInfo(path)
            info.mode, info.uid, info.gid, info.mtime = mode, uid, gid, 0
            if label:
                info.pax_headers = {"SCHILY.xattr.security.selinux": label + "\0"}
            data = None
            if kind == "d":
                info.type = tarfile.DIRTYPE
            elif kind == "l":
                info.type, info.linkname = tarfile.SYMTYPE, target
            else:
                src = tree[path] if isinstance(tree, dict) else tree / path
                content = src.read_bytes()
                info.size, data = len(content), io.BytesIO(content)
            tar.addfile(info, data)
    return buf.getvalue()


def pack(entries, tree, files, out, limit, tmp):
    """Write entries (build_tar) with contents from tree (a directory, or a
    dict path -> file) to the EROFS image out, check its size and read files
    (path -> ("f", sha256) | ("l", target)) back."""
    tar = build_tar(entries, tree)
    (tmp / "addon.tar").write_bytes(tar)
    # A UUID from the contents: the same files give the same image.
    fs_uuid = str(uuid.UUID(bytes=hashlib.sha256(tar).digest()[:16], version=4))
    subprocess.run([os.environ.get("MKFS_EROFS", "mkfs.erofs"), "-zlz4hc,12", "-C65536",
                    "-T0", f"-U{fs_uuid}", "--tar=f", str(out), str(tmp / "addon.tar")],
                   check=True, capture_output=True)
    size = Path(out).stat().st_size
    if size > limit:
        raise SystemExit(f"{out} is {size} bytes, more than {limit}")
    subprocess.run([os.environ.get("FSCK_EROFS", "fsck.erofs"), f"--extract={tmp / 'check'}",
                    "--no-preserve", str(out)], check=True, capture_output=True)
    for p, (kind, value) in files.items():
        got = tmp / "check" / p
        ok = (os.readlink(got) == value) if kind == "l" else \
            hashlib.sha256(got.read_bytes()).hexdigest() == value
        if not ok:
            raise SystemExit(f"readback differs: /{p}")
    print(f"{out}: {len(files)} files, {size} bytes, "
          f"{hashlib.sha256(Path(out).read_bytes()).hexdigest()}")
    for p in sorted(files):
        mode, uid, gid, label = entries[p][1:5]
        print(f"  /{p} {mode:04o} {uid}:{gid} {label}")


def vermagic(data):
    m = re.search(rb"vermagic=(\S+)", data)
    return m.group(1).decode() if m else None


def from_list(list_file, vendor_dir, source_dir, out, limit):
    files, dirs, sources = read_list(list_file, source_dir)
    release = os.environ.get("ONYX_KERNEL_RELEASE")
    digests = {}
    for p in files:
        src = sources.setdefault(p, Path(vendor_dir) / p)
        if src.is_symlink() or not src.is_file():
            raise SystemExit(f"{src}: not a regular file (build it first)")
        data = src.read_bytes()
        if release and p.endswith(".ko") and vermagic(data) != release:
            raise SystemExit(f"{src}: vermagic {vermagic(data)}, not {release}")
        digests[p] = ("f", hashlib.sha256(data).hexdigest())
    entries = {".": ("d", *ROOT, None)}
    entries.update({d: ("d", *dirs[d], None) for d in dirs})
    entries.update({p: ("f", *files[p], None) for p in files})
    with tempfile.TemporaryDirectory() as tmp:
        pack(entries, sources, digests, out, limit, Path(tmp))


def main():
    if len(sys.argv) != 5:
        raise SystemExit(__doc__)
    from_list(*sys.argv[1:], int(os.environ.get("ONYX_VENDOR_ADDON_LIMIT", 33554432)))


if __name__ == "__main__":
    main()
