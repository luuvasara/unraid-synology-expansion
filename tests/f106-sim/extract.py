#!/usr/bin/env python3
"""extract.py SRC_DIR OUT.c: copy the DS2415+ LED on/off code of synology_dx.c verbatim into OUT.c for the F106
simulation (tests/test-f106-sim.sh). Everything that touches hardware (sdx_ds_reg, sdx_pch_write) is left out:
harness.c supplies those. Written 2026-12-18 (0.7.1, F106)."""
import re
import sys

src = open(sys.argv[1] + "/synology_dx.c").read()
lines = src.split("\n")
out = []


def line(rx, need=True):
    hits = [l for l in lines if re.search(rx, l)]
    if not hits and need:
        sys.exit("extract: line not found: " + rx)
    out.extend(hits[:1])


def block(start_rx, end_rx=r"^\}", need=True):
    """from the first line matching start_rx (not a prototype) to the next end_rx line"""
    for i, l in enumerate(lines):
        if re.search(start_rx, l) and not l.rstrip().endswith(";"):
            for j in range(i, len(lines)):
                if re.search(end_rx, lines[j]):
                    out.extend(lines[i:j + 1])
                    out.append("")
                    return True
    if need:
        sys.exit("extract: block not found: " + start_rx)
    return False


def func(name, need=True):
    return block(r"^static .*\b" + name + r"\(", need=need)


line(r"^#define SDX_DS_MAX\b")
line(r"^static const u32 sdx_ds_addr\[3\] = ")
block(r"^struct sdx_ds \{", r"^\};")
line(r"^static struct sdx_ds \*sdx_ds_ctl\[SDX_DS_MAX\];")
line(r"^static struct kobject \*sdx_ds_root;")
# the anonymous sdx_pch struct: the last "static struct {" before "} sdx_pch = "
end = next(i for i, l in enumerate(lines) if l.startswith("} sdx_pch = "))
start = max(i for i in range(end) if lines[i] == "static struct {")
out.extend(lines[start:end + 1])
line(r"^static DEFINE_MUTEX\(sdx_pch_lock\);")
out.append("static noinline __attribute__((__noipa__)) int sdx_pch_write(u8 v);")
out.append("static noinline __attribute__((__noipa__)) int sdx_ds_reg(struct sdx_ds *c, u32 addr, bool write, u32 *val);")
# 0.8.0: sdx_pch_detach also switches the ALERT off; that path is simulated by tests/test-alert-sim.sh. Here the state
# struct is taken verbatim (region stays false, so the stub is never called) and the writer is a stub.
aend = [i for i, l in enumerate(lines) if l.startswith("} sdx_alert = ")]
if aend:
    astart = max(i for i in range(aend[0]) if lines[i] == "static struct {")
    out.extend(lines[astart:aend[0] + 1])
    out.append("static int sdx_alert_write(u8 v) { (void)v; return -EPERM; }")
for f in ("sdx_pch_get", "sdx_pch_put", "sdx_pch_detach"):
    func(f)
line(r"^static bool sdx_pch_group_added;")
line(r"^static unsigned int sdx_ds_ticks;")
line(r"^static bool sdx_ds_stopping;")
func("sdx_ds_write_func")
func("sdx_ds_apply_locked")
found = [f for f in ("sdx_ds_restore_locked", "sdx_ds_park_locked", "sdx_ds_unpark_locked", "sdx_ds_unpark_all")
         if func(f, need=False)]
line(r"^enum \{ DS_OE, ")
block(r"^struct sdx_ds_attr \{", r"^\};")
func("sdx_ds_store")
func("sdx_ds_detach")
open(sys.argv[2], "w").write("/* extracted from synology_dx.c by extract.py */\n" + "\n".join(out) + "\n")
print("extract: off path functions found: " + (" ".join(found) or "none"))
