#!/usr/bin/env bash
# F106 simulation (0.7.1, 2026-12-18): the DS2415+ LED on/off code of synology_dx.c, extracted verbatim, run in user
# space against three simulated 88SE9215 controllers and PCH GPIO 49 (tests/f106-sim/harness.c has the orange model and
# where it comes from). Fails when a controller that is being switched off (leds_enabled=0 or unload) shows orange
# after any single write, or when the load values are not back at the end.
#   tests/test-f106-sim.sh [SRC_DIR] [-v]     default SRC_DIR: ../src; exit 0 = pass, 1 = F106 or a wrong end state, 2 = setup
set -uo pipefail
HERE=$(cd "$(dirname "$0")" && pwd) || { echo "FAIL: cannot resolve the script directory"; exit 2; }
SRC=${1:-$HERE/../src}; SRC=$(cd "$SRC" && pwd) || { echo "FAIL: no source dir"; exit 2; }
W=$(mktemp -d) || { echo "FAIL: mktemp"; exit 2; }
[ -n "$W" ] && [ -d "$W" ] || { echo "FAIL: mktemp gave no directory"; exit 2; }
trap 'rm -rf -- "$W"' EXIT
python3 -I "$HERE/f106-sim/extract.py" "$SRC" "$W/sim.c" || { echo "FAIL: extract"; exit 2; }
gcc -std=gnu11 -Wall -Wno-unused-function -Wno-unused-variable -Werror -I "$SRC" -I "$W" -o "$W/sim" "$HERE/f106-sim/harness.c" \
  || { echo "FAIL: the simulation does not build"; exit 2; }
"$W/sim" "${2:-}"
