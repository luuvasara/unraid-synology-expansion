/*
 * ALERT simulation (0.8.0, F105, 2026-12-18): runs the module's own PCH GPIO code (extracted verbatim from synology_dx.c
 * by extract.py into sim.c: GPIO 49 and the DS2415+ ALERT on core-well GPIO 10) against a simulated Avoton GPIO block.
 *
 * Port model (values read on the DS2415+ by synology-db, 2026-12-18): GPIOBASE 0x500; core well USE_SEL 0x18079c31,
 * IO_SEL 0x18051831, pads 0x18050030; SUS bank (GPIO 49 = bit 17) GPIO output, LVL2 byte 2 pads 0x38. A read of an
 * LVL byte gives the pads of the inputs and 0 for outputs (Avoton: the 13:11 pulse wrote 0x14 and read 0x10). An outb
 * sets the output latches of that byte. ALERT lit = GPIO 10 latch high (G1, camera).
 *
 * Checked: every port write goes to +0x09 or +0x8a only and is made under sdx_pch_lock; pin 15 is never driven high;
 * pin 17 (+0x0a) is never written; ALERT is off after load (even when it was on before) and after unload; alert_led
 * takes exactly "0"/"1" (and "0\n"/"1\n") and nothing else, without a port write on a refusal; nothing is written where
 * GPIO 10 is not an output at load (not a DS2415+) or the ports are owned by another driver.
 * Exit 0 = all checks pass, 1 = a check failed (also: the source has no ALERT code), 2 = setup.
 */
#include <stdbool.h>
#include <stddef.h>
#include <stdint.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <stdarg.h>
#include <sys/types.h>

typedef uint8_t u8;
typedef uint16_t u16;
typedef uint32_t u32;
#define noinline __attribute__((__noinline__))
#define EPERM 1
#define EIO 5
#define ENODEV 19
#define EINVAL 22
#define PCI_DEVFN(s, f) ((((s) & 0x1f) << 3) | ((f) & 0x07))
static int fails, writes, verbose, silent;
static void fail(const char *fmt, ...)
{
	va_list ap;

	fails++;
	if (silent)
		return;
	va_start(ap, fmt);
	printf("FAIL: ");
	vprintf(fmt, ap);
	printf("\n");
	va_end(ap);
}
struct mutex { int held; };
#define DEFINE_MUTEX(n) struct mutex n
static void mutex_lock(struct mutex *m) { if (m->held) { printf("FAIL: mutex taken twice (deadlock)\n"); exit(1); } m->held = 1; }
static void mutex_unlock(struct mutex *m) { if (!m->held) fail("mutex unlocked while not held"); m->held = 0; }
#define pr_warn(...) do { if (verbose) printf("  kernel: " __VA_ARGS__); } while (0)
#define WARN_ONCE(c, ...) ({ if (verbose) printf("  kernel WARN: " __VA_ARGS__); 1; })
struct pci_dev { unsigned short vendor, device; };
static struct pci_dev lpc_dev = { 0x8086, 0x1f38 };
static struct pci_dev *pci_get_domain_bus_and_slot(int d, unsigned int b, unsigned int df) { (void)d; (void)b; (void)df; return &lpc_dev; }
static void pci_read_config_dword(struct pci_dev *p, int where, u32 *v) { (void)p; *v = where == 0x48 ? 0x501u : 0; }
static void pci_dev_put(struct pci_dev *p) { (void)p; }
static bool busy_core;			/* another driver owns +0x00..+0x0b */
static int regions_held;
static void *request_region(unsigned long a, unsigned long n, const char *who)
{
	(void)n; (void)who;
	if (a == 0x500 && busy_core)
		return NULL;
	regions_held++;
	return (void *)1;
}
static void release_region(unsigned long a, unsigned long n) { (void)a; (void)n; regions_held--; }
struct attribute { const char *name; };
struct kobj_attribute { struct attribute attr; };
struct kobject { int x; };
static int sysfs_emit(char *buf, const char *fmt, ...)
{
	va_list ap;
	int n;

	va_start(ap, fmt);
	n = vsnprintf(buf, 4096, fmt, ap);
	va_end(ap);
	return n;
}
static int sysfs_emit_at(char *buf, int at, const char *fmt, ...)
{
	va_list ap;
	int n;

	va_start(ap, fmt);
	n = vsnprintf(buf + at, 4096 - at, fmt, ap);
	va_end(ap);
	return n;
}
static int kstrtouint(const char *s, unsigned int base, unsigned int *v)	/* the kernel's rules for base 10 */
{
	unsigned long r = 0;
	const char *p = s;

	if (base != 10)
		return -EINVAL;
	if (*p == '+')
		p++;
	if (*p < '0' || *p > '9')
		return -EINVAL;
	while (*p >= '0' && *p <= '9')
		r = r * 10 + (unsigned long)(*p++ - '0');
	if (*p == '\n')
		p++;
	if (*p || r > 0xffffffffUL)
		return -EINVAL;
	*v = (unsigned int)r;
	return 0;
}

/* ---- the simulated Avoton GPIO block ---- */
static u32 use_sel, io_sel, pads, latch;	/* core well */
static u32 use2, io2, pads2, latch2;		/* SUS bank */
#define sdx_pch_lock sdx_pch_lock_real	/* sim.c defines it; the checker reads it by this name */
static u32 inl(unsigned long port)
{
	switch (port) {
	case 0x500: return use_sel;
	case 0x504: return io_sel;
	case 0x580: return use2;
	case 0x584: return io2;
	}
	fail("inl from 0x%lx", port);
	return 0;
}
static u8 lvl_read(u32 p, u32 io, u32 use, int byte) { return (u8)((p & (io | ~use)) >> (8 * byte)); }	/* outputs read 0 */
static u8 inb(unsigned long port)
{
	if (port >= 0x508 && port <= 0x50b)
		return lvl_read(pads, io_sel, use_sel, (int)(port - 0x508));
	if (port >= 0x588 && port <= 0x58b)
		return lvl_read(pads2, io2, use2, (int)(port - 0x588));
	fail("inb from 0x%lx", port);
	return 0;
}
static void outb(u8 v, unsigned long port);
#include "sdx_gpio.h"	/* -I the source dir under test */
#include "sim.c"		/* -I the work dir: extract.py output */
#undef sdx_pch_lock
static void outb(u8 v, unsigned long port)
{
	u32 out_mask;

	writes++;
	if (!sdx_pch_lock_real.held)
		fail("port write 0x%02x to 0x%lx without sdx_pch_lock", v, port);
	if (port == 0x509) {
		out_mask = (use_sel & ~io_sel) & 0x0000ff00u;
		latch = (latch & ~out_mask) | (((u32)v << 8) & out_mask);
		if (latch & (1u << 15))
			fail("pin 15 driven high (byte 0x%02x)", v);
	} else if (port == 0x58a) {
		out_mask = (use2 & ~io2) & 0x00ff0000u;
		latch2 = (latch2 & ~out_mask) | (((u32)v << 16) & out_mask);
	} else {
		fail("port write 0x%02x to 0x%lx (only +0x09 and +0x8a are allowed)", v, port);
	}
}

static bool alert_lit(void) { return latch & (1u << 10); }

#ifndef SDX_NO_ALERT
static struct kobj_attribute ka = { { "alert_led" } };
static ssize_t store(const char *v) { return sdx_alert_store(NULL, &ka, v, strlen(v)); }
static int show(void) { char b[64]; sdx_alert_show(NULL, &ka, b); return atoi(b); }
#endif

static void boot(u32 io, bool busy, bool lit_before)
{
	use_sel = 0x18079c31u; io_sel = io; pads = 0x18050030u;
	latch = lit_before ? (1u << 10) : 0;		/* a previous load could have left ALERT on */
	use2 = 1u << 17; io2 = 0; pads2 = 0x00380000u; latch2 = 0;
	busy_core = busy;
	regions_held = 0;
	writes = 0;
	memset(&sdx_pch, 0, sizeof(sdx_pch));
	sdx_pch.state = "not attached";
#ifndef SDX_NO_ALERT
	memset(&sdx_alert, 0, sizeof(sdx_alert));
	sdx_alert.state = "not attached";
#endif
	sdx_pch_attach();
}

int main(int argc, char **argv)
{
	verbose = argc > 1 && !strcmp(argv[1], "-v");

	/* control: the checker catches a write to pin 17's byte and an unlocked write */
	{
		int before = fails;

		silent = 1;
		sdx_pch_lock_real.held = 1; outb(0, 0x50a); sdx_pch_lock_real.held = 0;
		outb(0, 0x509);
		silent = 0;
		if (fails - before != 2) { printf("FAIL: control: the port checker did not fire twice (%d)\n", fails - before); return 2; }
		fails = before;
		printf("ok: control: a write to +0x0a and an unlocked write are caught\n");
	}
#ifdef SDX_NO_ALERT
	printf("FAIL: this source has no ALERT code (no unit/alert_led, nothing writes GPIO 10)\n");
	return 1;
#else
	{
		int n = fails, w;
		static const char *bad[] = { "2", "-1", "yes", "on", "", "\n", "0x1", "1x", "01a", "10", "4294967297", " 1" };
		size_t i;

		/* 1: DS2415+ load, ALERT left on by something before: off after load */
		boot(0x18051831u, false, true);
		if (alert_lit()) fail("1: ALERT still on after load");
		if (show() != 0) fail("1: alert_led reads %d after load", show());
		if (strcmp(sdx_alert.state, "ok")) fail("1: state '%s'", sdx_alert.state);
		/* 2: on, off, on ("1\n" as echo writes it) */
		if (store("1\n") != 2 || !alert_lit() || show() != 1) fail("2: alert_led=1 did not light ALERT");
		if (store("0") != 1 || alert_lit() || show() != 0) fail("2: alert_led=0 did not clear ALERT");
		if (store("1") != 1 || !alert_lit()) fail("2: alert_led=1 again");
		/* 3: everything but 0/1 refused, no port write */
		for (i = 0; i < sizeof(bad) / sizeof(bad[0]); i++) {
			w = writes;
			if (store(bad[i]) != -EINVAL || writes != w || !alert_lit())
				fail("3: alert_led='%s' not refused cleanly", bad[i]);
		}
		/* 4: GPIO 49 on and off between ALERT writes: both under the one lock, ALERT kept */
		sdx_pch_get();
		if (!(latch2 & (1u << 17))) fail("4: GPIO 49 not high");
		if (store("0") != 1 || alert_lit()) fail("4: alert_led=0 with GPIO 49 high");
		if (store("1") != 1) fail("4: alert_led=1 with GPIO 49 high");
		sdx_pch_put();
		if ((latch2 & (1u << 17)) || !alert_lit()) fail("4: GPIO 49 put back changed ALERT or stayed high");
		/* 5: GPIO 10 no longer an output: refused, nothing written */
		io_sel |= 1u << 10; w = writes;
		if (store("0") != -EIO || writes != w) fail("5: write with GPIO 10 an input not refused");
		io_sel &= ~(1u << 10);
		/* 6: unload with ALERT on: off, ports released, later writes refused */
		sdx_pch_detach();
		if (alert_lit()) fail("6: ALERT still on after unload");
		if (regions_held) fail("6: %d port regions still held after unload", regions_held);
		w = writes;
		if (store("1") != -ENODEV || writes != w) fail("6: alert_led after unload not refused");
		printf("%s: DS2415+ load (ALERT off), 0/1, 12 bad values refused, GPIO 49 interleave, pin re-check, unload (ALERT off)\n",
		       fails > n ? "FAIL" : "ok");

		/* 7: GPIO 10 an input at load (not a DS2415+ ALERT): never written, alert_led refused */
		n = fails;
		boot(0x18051831u | (1u << 10), false, true);
		if (writes) fail("7: %d port writes where GPIO 10 is an input", writes);
		if (store("1") != -ENODEV || writes) fail("7: alert_led not refused");
		if (show() != 0) fail("7: alert_led reads 1");
		sdx_pch_detach();
		if (writes || regions_held) fail("7: unload wrote (%d) or kept regions (%d)", writes, regions_held);
		/* 8: core-well ports owned by another driver: never written */
		boot(0x18051831u, true, false);
		if (writes || store("1") != -ENODEV || writes) fail("8: wrote although the ports are owned elsewhere");
		sdx_pch_detach();
		if (regions_held) fail("8: %d regions held after unload", regions_held);
		printf("%s: not a DS2415+ (GPIO 10 input) and ports owned elsewhere: nothing written\n", fails > n ? "FAIL" : "ok");
	}
	printf("%s: %d failures\n", fails ? "FAIL" : "PASS", fails);
	return fails ? 1 : 0;
#endif
}
