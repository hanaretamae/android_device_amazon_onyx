# FHS environment for syncing and building LineageOS 20 (Android 13) on NixOS.
#
# AOSP's build uses prebuilt toolchains (clang, JDK, Go, Python) from the source
# tree and expects a conventional /bin, /usr/bin and /lib layout. buildFHSEnv
# provides that layout plus the host tools listed in the AOSP "Establishing a
# build environment" page (git, repo, python3, zip, rsync, ...).
#
# Usage:
#   ENV=$(nix-build tools/android-build-env.nix --no-out-link)
#   "$ENV/bin/lineage-build" -c 'repo sync -c -j8'
{ pkgs ? import <nixpkgs> { } }:

let
  # Old prebuilt host tools (e.g. prebuilts/clang/host/linux-x86/clang-3289846,
  # used for RenderScript) need libncurses.so.5 and libtinfo.so.5. The default
  # ncurses5 is the wide-character build: its libncurses.so.5 is a symlink to a
  # library whose SONAME is libncursesw.so.5, which the dynamic loader does not
  # find under the name libncurses.so.5 (ld.so.cache is keyed by SONAME).
  ncurses5 = p: p.ncurses5.override { unicodeSupport = false; withTermlib = true; };
in
pkgs.buildFHSEnv {
  name = "lineage-build";
  targetPkgs = p: with p; [
    bash
    coreutils
    git
    git-lfs
    gitRepo
    gnupg
    curl
    # mako, PyYAML and packaging for Mesa's code generators; meson, ninja and
    # pkg-config in /usr/bin, which Mesa's android/Android.mk runs
    # (BOARD_MESA3D_USES_MESON_BUILD; docs/PORTING_PLAN.md, Step G1-c 5). jinja2
    # and ply for libcamera's code generators (external/libcamera/Android.mk).
    (python3.withPackages (ps: with ps; [ mako pyyaml packaging jinja2 ply ]))
    meson
    ninja
    pkg-config
    openssl
    procps
    util-linux
    nettools
    gnumake
    gcc
    # glibc headers in /usr/include. The kernel build uses the prebuilt clang
    # as HOSTCC, and it has no sysroot of its own (scripts/basic/fixdep.c needs
    # <sys/types.h>). gcc.cc puts crtbegin.o and libgcc.a under /usr/lib/gcc,
    # where clang looks for the GCC installation when linking.
    glibc.dev
    gcc.cc
    # Headers and libcrypto for the kernel's scripts/extract-cert and sign-file.
    openssl.dev
    # libcrypt.so.1 for prebuilts/tools-lineage/linux-x86/bin/perl, which the
    # kernel build runs (e.g. lib/build_OID_registry).
    libxcrypt-legacy
    binutils
    m4
    gperf
    perl
    bc
    bison
    flex
    lzop
    lz4
    xz
    zip
    unzip
    zlib
    (ncurses5 p)
    libxml2
    xmlstarlet
    rsync
    schedtool
    ccache
    which
    file
    gnused
    gnugrep
    gawk
    findutils
    diffutils
    gzip
    cpio
    hostname
    freetype
    fontconfig
  ];
  multiPkgs = p: with p; [ zlib (ncurses5 p) ];
  profile = ''
    export ALLOW_NINJA_ENV=true
    export USE_CCACHE=1
    export LC_ALL=C.UTF-8
  '';
  runScript = "bash";
}
