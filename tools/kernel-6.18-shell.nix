# Build environment for android17-6.18 on onyx (tools/build-onyx-6.18.sh).
# Usage: nix-shell tools/kernel-6.18-shell.nix --run 'tools/build-onyx-6.18.sh ...'
{ pkgs ? import <nixpkgs> { } }:

let
  cross = pkgs.pkgsCross.aarch64-multiplatform;
in
pkgs.mkShell {
  nativeBuildInputs = with pkgs; [
    gcc
    gnumake
    flex
    bison
    bc
    perl
    python3
    openssl
    elfutils
    pkg-config
    cpio
    gzip
    dtc
    # The boot image kernel blob (tools/make-onyx-6.18-kernel-blob.sh): gzip -9
    # makes it larger than the stock LK loads.
    zopfli
    cross.buildPackages.gcc
  ];
  CROSS_COMPILE = "aarch64-unknown-linux-gnu-";
  ARCH = "arm64";
}
