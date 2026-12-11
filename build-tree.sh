#!/usr/bin/env bash
# Prepare the exact <KV>-Unraid kernel build tree (KV=6.18.58 default; KV=6.18.64 ./build-tree.sh) for out-of-tree modules (on the build host, never
# on the NAS). Written: 2026-10-25.
#
# Inputs (all under synology-dx/build/, gitignored):
#   dl/linux-6.18.58.tar.xz        kernel.org tarball (sha256 + gregkh signature checked by hand)
#   recipe/src/linux-6.18.58-Unraid/  Limetech recipe (config, patches, drivers/md, System.map),
#                                  unsquashfs'd from the 7.3.4 bzmodules; identical (sha256) to
#                                  /usr/src/linux-6.18.58-Unraid on the box.
# Output: build/linux-6.18.58/ with .config, modules_prepare done, and (unless NO_VMLINUX=1)
#         vmlinux + Module.symvers, whose System.map is compared to Limetech's.
#         build/patches-<KV>.log: what each recipe patch did. A patch that does not fit stops the script.
#
# Compiler: docker gcc:16.2.0 (the box kernel says "gcc (GCC) 16.2.0, GNU ld (GNU Binutils) 2.47").
set -euo pipefail
HERE=$(cd "$(dirname "$0")" && pwd)
B=$HERE/build
KV=${KV:-6.18.58}
RECIPE=$B/recipe/src/linux-$KV-Unraid
TREE=$B/linux-$KV
IMG=synology-dx-build:gcc16.2.0

[ -f "$B/dl/linux-$KV.tar.xz" ] || { echo "missing $B/dl/linux-$KV.tar.xz"; exit 1; }
[ -f "$RECIPE/config" ] || { echo "missing recipe $RECIPE"; exit 1; }

docker build -q -t "$IMG" - >/dev/null <<'EOF'
FROM gcc:16.2.0
RUN apt-get -qq update && DEBIAN_FRONTEND=noninteractive apt-get -qq install -y --no-install-recommends \
    flex bison bc libelf-dev libssl-dev cpio kmod xz-utils rsync dwarves patch python3 >/dev/null \
    && rm -rf /var/lib/apt/lists/*
EOF

if [ ! -f "$TREE/.prepared" ]; then
  rm -rf "$TREE"
  tar -C "$B" -xf "$B/dl/linux-$KV.tar.xz"
  cd "$TREE"
  # Every recipe patch must be in the tree before it counts as prepared. Each one is tried with --dry-run first, so
  # nothing is applied in part. A patch whose changes are already there (its reverse fits) is named and passed
  # over. One that fits neither way goes into patches-$KV.failed and stops the script below, before .prepared.
  # (The loop runs in the pipe's subshell, hence the file.)
  : > "$B/patches-$KV.failed"
  for p in "$RECIPE"/*.patch; do
    [ -e "$p" ] || { echo "== no patches in $RECIPE"; break; }
    n=$(basename "$p"); echo "== $n"
    if patch -p1 --forward --dry-run -s < "$p" >/dev/null; then
      patch -p1 --forward --no-backup-if-mismatch < "$p" || echo "$n" >> "$B/patches-$KV.failed"
    elif patch -p1 -R -f --dry-run -s < "$p" >/dev/null; then
      echo "-- $n is already in linux-$KV: nothing to apply"
    else
      patch -p1 --forward --dry-run < "$p" || true
      echo "!! $n does not fit linux-$KV"; echo "$n" >> "$B/patches-$KV.failed"
    fi
  done 2>&1 | tee "$B/patches-$KV.log"
  if [ -s "$B/patches-$KV.failed" ]; then
    echo "FAIL: recipe patch(es) that do not fit linux-$KV: $(tr '\n' ' ' < "$B/patches-$KV.failed")- tree not prepared, see $B/patches-$KV.log"
    exit 1
  fi
  rm -f "$B/patches-$KV.failed"
  cp "$RECIPE"/drivers/md/* drivers/md/
  cp "$RECIPE/config" .config
  touch .prepared
fi

cd "$TREE"
run() { docker run --rm --user "$(id -u):$(id -g)" -v "$B:$B" -w "$TREE" "$IMG" "$@"; }
run gcc --version | head -1
run make -s olddefconfig
# Only the toolchain-probe lines may differ from Limetech's config.
diff <(grep -v '^#' "$RECIPE/config" | sort) <(grep -v '^#' "$TREE/.config" | sort) > "$B/config-$KV.diff" || true
echo "config diff vs Limetech (empty = identical):"; cat "$B/config-$KV.diff"
run make -s -j"$(nproc)" modules_prepare
echo "kernelrelease: $(run make -s kernelrelease)"

if [ "${NO_VMLINUX:-0}" != 1 ]; then
  # vmlinux gives Module.symvers (export list for modpost) and a System.map to compare with the
  # one Limetech ships: identical addresses = identical code layout = our tree is their kernel.
  run make -s -j"$(nproc)" vmlinux
  run make -s -j"$(nproc)" modules_prepare
  # Module.symvers for vmlinux only (no modules built): vmlinux.symvers is what modpost writes.
  [ -f Module.symvers ] || cp vmlinux.symvers Module.symvers 2>/dev/null || true
  if cmp -s System.map "$RECIPE/System.map"; then echo "System.map: IDENTICAL to Limetech's";
  else echo "System.map: DIFFERS (expected: kallsyms tables and CSWTCH data only)"; { diff "$RECIPE/System.map" System.map || true; } | head -20
    awk '$2 ~ /^[tT]$/' "$RECIPE/System.map" | sort > "$B/text-limetech-$KV"; awk '$2 ~ /^[tT]$/' System.map | sort > "$B/text-ours-$KV"
    if cmp -s "$B/text-limetech-$KV" "$B/text-ours-$KV"; then echo "text symbols: all $(wc -l < "$B/text-ours-$KV") at the same address"; else echo "FAIL: text symbols differ"; exit 1; fi; fi
fi
