#!/usr/bin/env python3
"""extract.py SRC_DIR OUT.c: copy the PCH GPIO code of synology_dx.c (GPIO 49 and, from 0.8.0, the ALERT GPIO 10)
verbatim into OUT.c for the ALERT simulation (tests/test-alert-sim.sh). Port I/O (inl/inb/outb), PCI and sysfs are
supplied by harness.c. A source without the ALERT code gets "#define SDX_NO_ALERT 1" (the harness then fails: the
control on old code). Written 2026-12-18 (0.8.0, F105)."""
import re
import sys

lines = open(sys.argv[1] + "/synology_dx.c").read().split("\n")
out = []


def line(rx):
    hits = [l for l in lines if re.search(rx, l)]
    if not hits:
        sys.exit("extract: line not found: " + rx)
    out.append(hits[0])


def func(name, need=True):
    rx = r"^static .*\b" + name + r"\("
    for i, l in enumerate(lines):
        if re.search(rx, l) and not l.rstrip().endswith(";"):
            j = next(k for k in range(i, len(lines)) if lines[k].startswith("}"))
            out.extend(lines[i:j + 1] + [""])
            return True
    if need:
        sys.exit("extract: function not found: " + name)
    return False


def anon(var, need=True):
    """the anonymous 'static struct {' block that ends in '} <var> = '"""
    ends = [i for i, l in enumerate(lines) if l.startswith("} " + var + " = ")]
    if not ends:
        if need:
            sys.exit("extract: struct not found: " + var)
        return False
    start = max(i for i in range(ends[0]) if lines[i] == "static struct {")
    out.extend(lines[start:ends[0] + 1] + [""])
    return True


anon("sdx_pch")
line(r"^static DEFINE_MUTEX\(sdx_pch_lock\);")
func("sdx_pch_write")
alert = anon("sdx_alert", need=False)
if alert:
    func("sdx_alert_write")
    func("sdx_alert_attach_locked")
for f in ("sdx_pch_get", "sdx_pch_put", "sdx_pch_attach", "sdx_pch_detach"):
    func(f)
if alert:
    func("sdx_alert_show")
    func("sdx_alert_store")
head = "/* extracted from synology_dx.c by extract.py */\n" + ("" if alert else "#define SDX_NO_ALERT 1\n")
open(sys.argv[2], "w").write(head + "\n".join(out) + "\n")
print("extract: ALERT code " + ("found" if alert else "NOT found"))
