#!/usr/bin/env bash
# Tests for the repository's own test and build scripts. No kernel tree and no docker needed: each case runs the real
# script in a scratch copy.
#   1. tests/test-check-can-fail.sh without a build/ directory (it is not in the repository): the work directory is
#      made inside the copy, the mutant is really there, nothing is written outside the copy
#   2. tests/test-check-can-fail.sh when its work directory cannot be made: stops, reports no mutant as rejected
#   3. tests/test-check-can-fail.sh and plugin/tests/run-tests.sh when their own directory, or the directory their
#      work directory is built from, cannot be resolved: stop
#   4. tests/test-check-can-fail.sh when a mutant cannot be made (cp fails) or cannot be compared with the source
#      (cmp fails): reported as a failure, not as rejected
#   5. tests/test-check-can-fail.sh when the compiler fails on the unchanged encoding test: reported as a failure
#   6. build-tree.sh on a small stand-in for the kernel tarball and recipe, docker replaced by a stub: a patch that
#      fits is applied, one whose changes are already in the tree is passed over and named, one that does not fit
#      stops the script before the tree counts as prepared; a recipe without patches is fine
# Written: 2026-12-11. Usage: tests/test-build-scripts.sh   (run by plugin/build.sh)
set -u
HERE=$(cd "$(dirname "$0")" && pwd) || { echo "FAIL: cannot resolve the script directory"; exit 2; }
ROOT=$(cd "$HERE/.." && pwd) || { echo "FAIL: cannot resolve the repository root"; exit 2; }
T=$(mktemp -d) || { echo "FAIL: mktemp -d failed"; exit 2; }
[ -n "$T" ] && [ -d "$T" ] || { echo "FAIL: mktemp -d gave no directory"; exit 2; }
trap 'rm -rf "$T"' EXIT
fails=0
ok()  { echo "ok: $1"; }
bad() { echo "FAIL: $1"; fails=$((fails+1)); }

# --- tests/test-check-can-fail.sh ---
# a short copy of it: the whole script with only its first mutant, so a run takes a second
canfail_copy() {  # directory
  mkdir -p "$1/tests" "$1/src" && cp "$ROOT"/src/synology_dx.c "$ROOT"/src/sdx_gpio.h "$ROOT"/src/Kbuild "$1/src/" \
    && cp "$HERE/check-readonly.sh" "$HERE/test-encoding.c" "$HERE/test-f106-sim.sh" "$HERE/test-alert-sim.sh" "$1/tests/" \
    && cp -r "$HERE/f106-sim" "$HERE/alert-sim" "$1/tests/" || return 1   # the clean-source simulations run first (0.7.1, 0.8.0)
  awk '/^(src_mut|enc_mut|sim_mut|asim_mut) / { if (n++) next } { print }' "$HERE/test-check-can-fail.sh" > "$1/tests/test-check-can-fail.sh" || return 1
  [ "$(grep -cE '^(src_mut|enc_mut|sim_mut|asim_mut) ' "$1/tests/test-check-can-fail.sh")" = 1 ] && grep -q '^src_mut ' "$1/tests/test-check-can-fail.sh"
}
outside_before=$([ -e /mutants ] && echo yes || echo no)

# 1 no build/ directory
C=$T/nobuild
if canfail_copy "$C"; then
  name=$(sed -n 's/^src_mut \([^ ]*\) .*/\1/p' "$C/tests/test-check-can-fail.sh")
  bash "$C/tests/test-check-can-fail.sh" > "$C/out" 2> "$C/err"; rc=$?
  if [ $rc = 0 ] && grep -qx "ok: src mutant $name rejected" "$C/out" && grep -qx "mutants: 1 made, 1 rejected" "$C/out" \
     && [ -f "$C/build/mutants/$name/synology_dx.c" ] \
     && ! cmp -s "$C/src/synology_dx.c" "$C/build/mutants/$name/synology_dx.c" && [ ! -s "$C/err" ]; then
    ok "can-fail test without build/: mutant $name made under build/mutants and rejected"
  else
    bad "can-fail test without build/: rc=$rc, mutant file $([ -f "$C/build/mutants/$name/synology_dx.c" ] && echo present || echo MISSING), stdout '$(head -3 "$C/out" | tr '\n' '|')', stderr '$(head -3 "$C/err" | tr '\n' '|')'"
  fi
else bad "could not make the short copy of test-check-can-fail.sh (its layout changed?)"; fi

# 2 the work directory cannot be made (build is a file)
C=$T/blocked
if canfail_copy "$C" && : > "$C/build"; then
  bash "$C/tests/test-check-can-fail.sh" > "$C/out" 2> "$C/err"; rc=$?
  n=$(grep -c '^ok: .* rejected' "$C/out")
  if [ $rc != 0 ] && [ "$n" = 0 ]; then ok "can-fail test with no usable work directory: stops (rc $rc), no mutant reported as rejected"
  else bad "can-fail test with no usable work directory: rc=$rc and $n mutant(s) reported as rejected (none was made)"; fi
else bad "could not make the blocked copy of test-check-can-fail.sh"; fi

# 3 a script that cannot resolve a directory (cd fails) must stop at once: both test scripts build the path they
#   remove from it. "always": every cd fails; "parent": only a cd to a path with /.. in it fails.
outside2_before=$([ -e /build ] && echo yes || echo no)
C=$T/nocd
if canfail_copy "$C"; then
  for mode in always parent; do
    for s in "$C/tests/test-check-can-fail.sh" "$ROOT/plugin/tests/run-tests.sh"; do
      if [ $mode = always ]; then want='FAIL: cannot resolve the script directory'
      elif [ "${s##*/}" = run-tests.sh ]; then want='FAIL: cannot resolve the repository root'
      else want="FAIL: cannot make or resolve $C/tests/../build"; fi
      ( if [ $mode = always ]; then cd() { return 1; }
        else cd() { case "$1" in */..|*/../*) return 1 ;; *) builtin cd "$@" ;; esac; }; fi
        export -f cd; timeout 300 bash "$s" ) > "$C/out" 2> "$C/err"; rc=$?
      if [ $rc = 2 ] && [ "$(wc -l < "$C/out")" = 1 ] && grep -qxF "$want" "$C/out"; then ok "${s##*/}, cd fails ($mode): stops before anything is removed"
      else bad "${s##*/}, cd fails ($mode): rc=$rc, $(wc -l < "$C/out") output line(s), first '$(head -1 "$C/out")'"; fi
    done
  done
else bad "could not make the copy for the failing-cd case"; fi

# 4 and 5: a tool that fails. The stub directory comes first in PATH for the script under test only.
stub_case() {  # case directory, tool to break
  canfail_copy "$1" && mkdir -p "$1/build" "$1/stub" && printf '#!/bin/sh\nexit 2\n' > "$1/stub/$2" && chmod +x "$1/stub/$2" || return 1
  PATH=$1/stub:$PATH bash "$1/tests/test-check-can-fail.sh" > "$1/out" 2> "$1/err"; rc=$?
  n=$(grep -c '^ok: .* rejected' "$1/out"); return 0
}
C=$T/nocp
if stub_case "$C" cp; then
  if [ $rc != 0 ] && [ "$n" = 0 ] && grep -q '^FAIL: mutant .* could not be made' "$C/out"; then ok "can-fail test with a failing cp: the mutant is reported as not made (rc $rc)"
  else bad "can-fail test with a failing cp: rc=$rc and $n mutant(s) reported as rejected (the mutant directory is empty)"; fi
else bad "could not make the copy for the failing-cp case"; fi
C=$T/nocmp
if stub_case "$C" cmp; then
  if [ $rc != 0 ] && [ "$n" = 0 ] && grep -q '^FAIL: mutant .* cannot compare' "$C/out"; then ok "can-fail test with a failing cmp: the mutant is reported as not comparable (rc $rc)"
  else bad "can-fail test with a failing cmp: rc=$rc and $n mutant(s) reported as rejected (nothing was compared)"; fi
else bad "could not make the copy for the failing-cmp case"; fi
C=$T/nogcc
if stub_case "$C" gcc; then
  if [ $rc != 0 ] && grep -q '^FAIL: clean encoding test' "$C/out"; then ok "can-fail test with a failing compiler: the unchanged encoding test is reported as failing (rc $rc)"
  else bad "can-fail test with a failing compiler: rc=$rc, no failure reported (every encoding mutant would count as rejected)"; fi
else bad "could not make the copy for the failing-compiler case"; fi

outside_after=$([ -e /mutants ] && echo yes || echo no)
[ "$outside_before" = "$outside_after" ] && ok "can-fail test wrote nothing to /mutants" || bad "can-fail test created /mutants (outside the repository)"
outside2_after=$([ -e /build ] && echo yes || echo no)
[ "$outside2_before" = "$outside2_after" ] && ok "loader tests wrote nothing to /build" || bad "loader tests created /build (outside the repository)"

# --- build-tree.sh ---
for t in patch diff tar; do command -v "$t" >/dev/null || bad "$t not found: the build-tree.sh cases cannot run"; done
bt_fixture() {  # case directory, patch names to put into the recipe
  local d=$1 fx=$1/fx r=$1/build/recipe/src/linux-0.0.1-Unraid n; shift
  mkdir -p "$fx/linux-0.0.1/drivers/md" "$fx/a" "$fx/b" "$d/build/dl" "$r/drivers/md" "$d/stub" || return 1
  cp "$ROOT/build-tree.sh" "$d/" || return 1
  printf 'one\ntwo\nthree\n' > "$fx/linux-0.0.1/a.txt"; printf 'alpha\nBETA\ngamma\n' > "$fx/linux-0.0.1/b.txt"
  echo 'int tree;' > "$fx/linux-0.0.1/drivers/md/md.c"
  # the stand-in tarball is gzip under the .tar.xz name: tar -xf goes by content, and the test needs no xz
  tar -C "$fx" -czf "$d/build/dl/linux-0.0.1.tar.xz" linux-0.0.1 || return 1
  echo 'CONFIG_X=y' > "$r/config"; echo 'int recipe;' > "$r/drivers/md/md.c"
  # fits: a.txt two -> TWO.  already: b.txt beta -> BETA, which the tarball has.  nofit: a.txt changed from a text
  # the tarball never had.
  printf 'one\ntwo\nthree\n' > "$fx/a/a.txt"; printf 'one\nTWO\nthree\n' > "$fx/b/a.txt"
  ( cd "$fx" && diff -u a/a.txt b/a.txt > fits.patch; [ $? = 1 ] ) || return 1
  rm "$fx"/a/a.txt "$fx"/b/a.txt; printf 'alpha\nbeta\ngamma\n' > "$fx/a/b.txt"; printf 'alpha\nBETA\ngamma\n' > "$fx/b/b.txt"
  ( cd "$fx" && diff -u a/b.txt b/b.txt > already.patch; [ $? = 1 ] ) || return 1
  rm "$fx"/a/b.txt "$fx"/b/b.txt; printf 'uno\ndos\ntres\n' > "$fx/a/a.txt"; printf 'uno\nDOS\ntres\n' > "$fx/b/a.txt"
  ( cd "$fx" && diff -u a/a.txt b/a.txt > nofit.patch; [ $? = 1 ] ) || return 1
  for n in "$@"; do cp "$fx/${n#*-}.patch" "$r/$n.patch" || return 1; done
  # docker: "build" swallows the Dockerfile, "run" answers the two commands whose output is used
  cat > "$d/stub/docker" <<'STUB'
#!/bin/bash
echo "$*" >> "$(dirname "$0")/../docker.calls"
case "$1" in build) cat >/dev/null ;; esac
case "$*" in *"gcc --version"*) echo "gcc (stub) 0" ;; *kernelrelease*) echo "0.0.1-Unraid" ;; esac
exit 0
STUB
  chmod +x "$d/stub/docker"
}
bt_run() {  # case directory: runs the copy of build-tree.sh; sets rc
  ( cd "$1" && PATH=$1/stub:$PATH KV=0.0.1 NO_VMLINUX=1 bash ./build-tree.sh ) > "$1/out" 2>&1; rc=$?
}
bt_state() { echo "rc=$rc, .prepared $([ -f "$1/build/linux-0.0.1/.prepared" ] && echo written || echo absent), a.txt '$(tr '\n' ' ' < "$1/build/linux-0.0.1/a.txt" 2>/dev/null)', docker run calls $(grep -c '^run ' "$1/docker.calls" 2>/dev/null), last output '$(tail -1 "$1/out")'"; }

C=$T/bt-fits
if bt_fixture "$C" 0001-fits; then bt_run "$C"
  if [ $rc = 0 ] && [ -f "$C/build/linux-0.0.1/.prepared" ] && grep -qx TWO "$C/build/linux-0.0.1/a.txt" \
     && grep -qx 'int recipe;' "$C/build/linux-0.0.1/drivers/md/md.c" && grep -qx '== 0001-fits.patch' "$C/build/patches-0.0.1.log"; then
    ok "build-tree.sh: a patch that fits is applied and the tree is prepared"
  else bad "build-tree.sh with a patch that fits: $(bt_state "$C")"; fi
else bad "could not make the build-tree.sh fixture (fits)"; fi

C=$T/bt-already
if bt_fixture "$C" 0001-fits 0002-already; then bt_run "$C"
  if [ $rc = 0 ] && [ -f "$C/build/linux-0.0.1/.prepared" ] && grep -qx TWO "$C/build/linux-0.0.1/a.txt" && grep -qx BETA "$C/build/linux-0.0.1/b.txt" \
     && grep -q '^-- 0002-already.patch is already in linux-0.0.1' "$C/build/patches-0.0.1.log" \
     && [ -z "$(find "$C/build/linux-0.0.1" -name '*.rej' -o -name '*.orig')" ]; then
    ok "build-tree.sh: a patch whose changes are already in the tree is named and passed over, nothing left behind"
  else bad "build-tree.sh with a patch that is already in the tree: $(bt_state "$C"); log: $(grep -c 'already in' "$C/build/patches-0.0.1.log" 2>/dev/null) 'already in' line(s), leftovers: $(find "$C/build/linux-0.0.1" -name '*.rej' -o -name '*.orig' | wc -l)"; fi
else bad "could not make the build-tree.sh fixture (already)"; fi

C=$T/bt-nofit
if bt_fixture "$C" 0001-fits 0003-nofit; then bt_run "$C"
  if [ $rc != 0 ] && [ ! -f "$C/build/linux-0.0.1/.prepared" ] && grep -q '^FAIL: .*0003-nofit.patch' "$C/out" \
     && ! grep -q '^run ' "$C/docker.calls" && grep -qx '0003-nofit.patch' "$C/build/patches-0.0.1.failed"; then
    ok "build-tree.sh: a patch that does not fit stops it before the tree counts as prepared (rc $rc)"
  else bad "build-tree.sh with a patch that does not fit: $(bt_state "$C")"; fi
  # and it stays stopped: a second run starts over and fails again
  bt_run "$C"
  if [ $rc != 0 ] && [ ! -f "$C/build/linux-0.0.1/.prepared" ]; then ok "build-tree.sh: a second run with the same patch fails again"
  else bad "build-tree.sh, second run with a patch that does not fit: $(bt_state "$C")"; fi
else bad "could not make the build-tree.sh fixture (nofit)"; fi

C=$T/bt-none
if bt_fixture "$C"; then bt_run "$C"
  if [ $rc = 0 ] && [ -f "$C/build/linux-0.0.1/.prepared" ] && grep -qx two "$C/build/linux-0.0.1/a.txt"; then ok "build-tree.sh: a recipe without patches is prepared"
  else bad "build-tree.sh with a recipe without patches: $(bt_state "$C")"; fi
else bad "could not make the build-tree.sh fixture (none)"; fi

[ $fails = 0 ] && echo "test-build-scripts: OK" || { echo "test-build-scripts: $fails failure(s)"; exit 1; }
