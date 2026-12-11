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
    && cp "$HERE/check-readonly.sh" "$HERE/test-encoding.c" "$1/tests/" || return 1
  awk '/^(src_mut|enc_mut) / { if (n++) next } { print }' "$HERE/test-check-can-fail.sh" > "$1/tests/test-check-can-fail.sh" || return 1
  [ "$(grep -cE '^(src_mut|enc_mut) ' "$1/tests/test-check-can-fail.sh")" = 1 ] && grep -q '^src_mut ' "$1/tests/test-check-can-fail.sh"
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

[ $fails = 0 ] && echo "test-build-scripts: OK" || { echo "test-build-scripts: $fails failure(s)"; exit 1; }
