#!/usr/bin/env python3
# SPDX-License-Identifier: Apache-2.0
"""Make a test variant of the G3 target files with another security patch
level and a later build date (G3-u Step 3 of docs/PORTING_PLAN.md: the
Keymaster 3.0 keys of the stock TEE are bound to the OS patch level, and
the packages refuse an older build date).

Rewrites ro.build.version.security_patch, ro.build.date.utc and
ro.build.date in every build.prop and prop.default of SYSTEM/ and RECOVERY/
that sets them. SYSTEM/build.prop must set both; Android 17 sets them again
in SYSTEM/product/etc/build.prop, which init loads later and which then wins
(test 413), and recovery's prop.default is what the recovery checks the
package against. The other entries are taken unchanged with merge_zips
(-ignore-duplicates takes each entry from the first zip that has it). Sign
the result with ONYX_TARGET_FILES=<out.zip> tools/sign-onyx-g3-target-files.sh,
which builds the images again from the rewritten files.

Usage: make-onyx-g3-variant-target-files.py <in.zip> <out.zip> <security patch YYYY-MM-DD> <seconds to add to the date>
Run on the build host after lunch (merge_zips from the host tools), or with
MERGE_ZIPS=<path>.
"""
import os
import re
import subprocess
import sys
import tempfile
import time
import zipfile

MAIN = "SYSTEM/build.prop"
PROPS = re.compile(r"^ro\.build\.(date\.utc|version\.security_patch)=", re.M)


def prop_files(names):
    """The entries that may set the props: build.prop and prop.default files."""
    return [n for n in names if n.startswith(("SYSTEM/", "RECOVERY/"))
            and n.rsplit("/", 1)[-1] in ("build.prop", "prop.default")]


def rewrite(text, patch, offset, need=True):
    """The prop file with the new patch level and the date moved by offset seconds.
    With need, both props must be there; otherwise those that are change."""
    m = re.search(r"^ro\.build\.date\.utc=(\d+)$", text, re.M)
    if need and not m:
        raise SystemExit("no ro.build.date.utc")
    if need and not re.search(r"^ro\.build\.version\.security_patch=", text, re.M):
        raise SystemExit("no ro.build.version.security_patch")
    if m:
        utc = int(m.group(1)) + offset
    else:
        return re.sub(r"^ro\.build\.version\.security_patch=.*$",
                      f"ro.build.version.security_patch={patch}", text, flags=re.M)
    date = time.strftime("%a %b %d %H:%M:%S UTC %Y", time.gmtime(utc))
    text = re.sub(r"^ro\.build\.date\.utc=.*$", f"ro.build.date.utc={utc}", text, flags=re.M)
    text = re.sub(r"^ro\.build\.date=.*$", f"ro.build.date={date}", text, flags=re.M)
    return re.sub(r"^ro\.build\.version\.security_patch=.*$",
                  f"ro.build.version.security_patch={patch}", text, flags=re.M)


def main():
    if len(sys.argv) != 5:
        raise SystemExit(next(p for p in __doc__.split("\n\n") if p.startswith("Usage")))
    src, out, patch, offset = sys.argv[1], sys.argv[2], sys.argv[3], int(sys.argv[4])
    if not re.fullmatch(r"\d{4}-\d{2}-\d{2}", patch):
        raise SystemExit(f"bad security patch {patch}")
    if offset <= 0:
        raise SystemExit("the date must move forward")
    with zipfile.ZipFile(src) as z, tempfile.TemporaryDirectory() as tmp:
        small = os.path.join(tmp, "props.zip")
        with zipfile.ZipFile(small, "w", zipfile.ZIP_DEFLATED) as w:
            names = prop_files(z.namelist())
            if MAIN not in names:
                raise SystemExit(f"no {MAIN}")
            for name in names:
                text = z.read(name).decode()
                if name == MAIN or PROPS.search(text):
                    w.writestr(z.getinfo(name), rewrite(text, patch, offset, name == MAIN))
                    print(f"rewrote {name}")
        if os.path.exists(out):
            os.remove(out)
        subprocess.run([os.environ.get("MERGE_ZIPS", "merge_zips"), "-ignore-duplicates",
                        out, small, src], check=True)


if __name__ == "__main__":
    main()
