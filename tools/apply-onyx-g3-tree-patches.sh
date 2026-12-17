#!/usr/bin/env bash
# SPDX-License-Identifier: Apache-2.0
# Apply tools/patches/lineage-24 to a freshly synced LineageOS 24 tree
# (docs/BUILD.md, "LineageOS 24"). The patches are applied with `git apply`,
# one by one, and left uncommitted, so `git -C <project> diff` shows the onyx
# changes. A project that already has uncommitted changes is skipped. A
# patch that does not apply stops the script.
#
# Usage: apply-onyx-g3-tree-patches.sh <LineageOS 24 tree>
#   e.g. apply-onyx-g3-tree-patches.sh ~/android/lineage-24
set -euo pipefail
[ $# -eq 1 ] || { sed -n 3,10p "$0"; exit 2; }
tree=$(cd "$1" && pwd)
patches=$(cd "$(dirname "$0")/patches/lineage-24" && pwd)

# project path : patch file globs, applied in this order
map=(
  "build/make:build-make-*.patch"
  "build/soong:build-soong-*.patch"
  "external/mesa:mesa-0*.patch"
  "external/minigbm:minigbm-0*.patch"
  "external/v4l2_codec2:v4l2_codec2-0*.patch"
  "frameworks/av:frameworks-av-*.patch"
  "frameworks/base:frameworks-base-*.patch"
  "hardware/interfaces:hardware-interfaces-*.patch"
  "packages/apps/Launcher3:launcher3-*.patch"
  "packages/apps/Settings:settings-*.patch"
  "packages/apps/SetupWizard:setupwizard-*.patch"
  "packages/modules/Bluetooth:bluetooth-*.patch"
  "packages/modules/ConfigInfrastructure:aconfigd-*.patch"
  "prebuilts/vndk/v28:prebuilts-vndk-v28-*.patch"
  "system/core:libprocessgroup-*.patch ueventd-*.patch"
  "system/sepolicy:sepolicy-*.patch"
  "system/vold:vold-*.patch"
)

used=()
for entry in "${map[@]}"; do
  project=${entry%%:*}
  files=()
  for glob in ${entry#*:}; do
    for f in "$patches"/$glob; do
      [ -f "$f" ] || { echo "no patch matches $glob" >&2; exit 1; }
      files+=("$f")
      used+=("$(basename "$f")")
    done
  done
  dir=$tree/$project
  [ -d "$dir/.git" ] || [ -f "$dir/.git" ] || { echo "$project: not a git project" >&2; exit 1; }
  if ! git -C "$dir" diff --quiet; then
    echo "$project: has uncommitted changes, skipped (already applied?)"
    continue
  fi
  # One by one: git apply does not chain patches to the same file.
  for f in "${files[@]}"; do
    git -C "$dir" apply "$f" || {
      echo "$project: $(basename "$f") does not apply; undo with git -C $dir checkout ." >&2
      exit 1
    }
  done
  echo "$project: applied ${#files[@]}"
done

# Every patch in the directory must belong to a project above.
for f in "$patches"/*.patch; do
  b=$(basename "$f")
  [[ " ${used[*]} " == *" $b "* ]] || { echo "patch not mapped to a project: $b" >&2; exit 1; }
done
