#!/usr/bin/env bash
# ALERT simulation (0.8.0, F105, 2026-12-18): the PCH GPIO code of synology_dx.c (GPIO 49 + ALERT GPIO 10), extracted verbatim, run in user
# space against a simulated Avoton GPIO block (tests/alert-sim/harness.c has the port model, its sources and the checks).
# Fails when a port write goes anywhere but +0x09/+0x8a or outside the lock, pin 15 goes high, ALERT is on after load or
# unload, alert_led takes anything but 0/1, or something is written where GPIO 10 is not an output; also when the source
# has no ALERT code at all (the control on old code).
#   tests/test-alert-sim.sh [SRC_DIR] [-v]     default SRC_DIR: ../src; exit 0 = pass, 1 = a check failed, 2 = setup
set -uo pipefail
HERE=$(cd "$(dirname "$0")" && pwd) || { echo "FAIL: cannot resolve the script directory"; exit 2; }
SRC=${1:-$HERE/../src}; SRC=$(cd "$SRC" && pwd) || { echo "FAIL: no source dir"; exit 2; }
W=$(mktemp -d) || { echo "FAIL: mktemp"; exit 2; }
[ -n "$W" ] && [ -d "$W" ] || { echo "FAIL: mktemp gave no directory"; exit 2; }
trap 'rm -rf -- "$W"' EXIT
python3 -I "$HERE/alert-sim/extract.py" "$SRC" "$W/sim.c" || { echo "FAIL: extract"; exit 2; }
gcc -std=gnu11 -Wall -Wno-unused-function -Wno-unused-variable -Werror -I "$SRC" -I "$W" -o "$W/sim" "$HERE/alert-sim/harness.c" \
  || { echo "FAIL: the simulation does not build"; exit 2; }
"$W/sim" "${2:-}"
