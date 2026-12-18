/*
 * F106 simulation (0.7.1, 2026-12-18): runs the module's own DS2415+ LED on/off code (extracted verbatim from
 * synology_dx.c by extract.py into sim.c) against three simulated 88SE9215 controllers and PCH GPIO 49, and checks
 * after EVERY register or GPIO 49 write, and after every sysfs write and the unload returned, that no orange LED is lit on a controller that is being switched off, other
 * than a fault/locate bit the module still shows on a controller that is still enabled.
 *
 * Orange model, from what the camera showed on the DS2415+ (research/led-unify in the Unraid repo):
 *   - DSM init (OE 0, OUT 0, GPIO_ACTIVE 0x00B6D8D1) with GPIO 49 high: dark (fault_mask 0, runs 1 and 2)
 *   - fault bit set (DATA_OUT bit 4+p, function 5) with GPIO 49 high: orange (2026-10-26, runs 1 and 2)
 *   - load values (OE 0xffffffff, OUT 0, GPIO_ACTIVE 0x2db6c688) with GPIO 49 high: orange on all four bays (F106, run 2 B1)
 * so pin 4+p counts as lit when GPIO 49 is high and the pin is not an output driven low by function 5: OE bit set
 * (floating), or its function is not 5 (the chip's, unknown), or DATA_OUT bit 4+p is set. GPIO 49 low: dark.
 *
 * Exit 0 = no orange on a controller being switched off and every register back to the load values at the end.
 */
#include <stdbool.h>
#include <stddef.h>
#include <stdint.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <sys/types.h>

typedef uint8_t u8;
typedef uint16_t u16;
typedef uint32_t u32;
#define noinline __attribute__((__noinline__))
#define __iomem
#define READ_ONCE(x) (x)
#define WRITE_ONCE(x, v) ((x) = (v))
#define container_of(p, t, m) ((t *)((char *)(p) - offsetof(t, m)))
#define EPERM 1
#define EIO 5
#define EINVAL 22
#define HZ 100
struct mutex { int held; };
typedef struct { int x; } spinlock_t;
#define DEFINE_MUTEX(n) struct mutex n
static void mutex_lock(struct mutex *m) { if (m->held) { printf("FAIL: mutex taken twice (deadlock)\n"); exit(1); } m->held = 1; }
static void mutex_unlock(struct mutex *m) { m->held = 0; }
struct kobject { int state_in_sysfs; };
struct attribute { const char *name; };
struct attribute_group { int x; };
struct pci_dev { const char *name; };
static const char *pci_name(struct pci_dev *p) { return p->name; }
static int verbose;
#define pr_warn(...) do { if (verbose) printf("  kernel: " __VA_ARGS__); } while (0)
#define pr_info pr_warn
#define WARN_ONCE(c, ...) ({ printf("FAIL: WARN " __VA_ARGS__); fails++; 1; })
static int fails;
static int kstrtouint(const char *s, unsigned int base, unsigned int *v)
{
	char *e;

	*v = (unsigned int)strtoul(s, &e, base);
	return e == s ? -EINVAL : 0;
}
static struct { int x; } sdx_ds_work;
static int scheduled;
static bool schedule_delayed_work(void *w, unsigned long j) { (void)w; (void)j; scheduled++; return true; }
static bool cancel_delayed_work_sync(void *w) { (void)w; scheduled = 0; return true; }
#define msecs_to_jiffies(m) (m)
static void kobject_del(struct kobject *k) { k->state_in_sysfs = 0; }
static void kobject_put(struct kobject *k) { (void)k; }
static void pci_dev_put(struct pci_dev *p) { (void)p; }
static struct attribute_group sdx_pch_group;
#define sysfs_remove_group(k, g) ((void)(k), (void)(g))
#define release_region(a, n) ((void)(a), (void)(n))

#include "sdx_gpio.h"	/* -I the source dir under test */
#include "sim.c"		/* -I the work dir: extract.py output */

/* ---- the simulated hardware ---- */
static u32 reg[SDX_DS_MAX][3];		/* OE, OUT, FUNC per controller, index as sdx_ds_addr */
static bool quiet[SDX_DS_MAX];		/* being switched off: no orange allowed */
static const char *step = "load";
static int writes;
static bool silent;			/* the checker's own control: count, do not print */

static bool gpio49(void) { return sdx_pch.cur_b2 & SDX_PCH_B2_BIT; }

static bool lit(int i, int p)
{
	u32 oe = reg[i][0], out = reg[i][1], func = reg[i][2];
	int pin = 4 + p;

	if (!gpio49())
		return false;
	return (oe >> pin) & 1 || ((func >> (3 * pin)) & 7) != SDX_DS_FUNC_OUT || (out >> pin) & 1;
}

static void check(const char *what)
{
	int i, p;

	writes++;
	for (i = 0; i < SDX_DS_MAX; i++)
		for (p = 0; p < 4 && sdx_ds_ctl[i]; p++)
			if (quiet[i] && lit(i, p) && !(sdx_ds_ctl[i]->enabled && ((sdx_ds_ctl[i]->fault | sdx_ds_ctl[i]->locate) >> p & 1))) {
				if (!silent)
					printf("FAIL: %s: after %s: controller %d port %d orange (OE 0x%08x OUT 0x%08x FUNC 0x%08x, GPIO 49 high)\n",
				       step, what, i, p, reg[i][0], reg[i][1], reg[i][2]);
				fails++;
			}
}

static int idx(struct sdx_ds *c)
{
	int i;

	for (i = 0; i < SDX_DS_MAX; i++)
		if (sdx_ds_ctl[i] == c)
			return i;
	printf("FAIL: unknown controller\n");
	exit(1);
}

static noinline __attribute__((__noipa__)) int sdx_ds_reg(struct sdx_ds *c, u32 addr, bool write, u32 *val)
{
	int i = idx(c), r;
	char what[64];

	if (!sdx_ds_addr_ok(addr)) {
		printf("FAIL: access to 0x%x\n", addr);
		exit(1);
	}
	r = addr == SDX_DS_GPIO_OE ? 0 : addr == SDX_DS_GPIO_OUT ? 1 : 2;
	if (!write) {
		*val = reg[i][r];
		return 0;
	}
	reg[i][r] = *val;
	snprintf(what, sizeof(what), "%s=0x%08x on %d", r == 0 ? "OE" : r == 1 ? "OUT" : "FUNC", *val, i);
	check(what);
	return 0;
}

static noinline __attribute__((__noipa__)) int sdx_pch_write(u8 v)
{
	if (!sdx_pch.region || !sdx_pch_b2_ok(v, sdx_pch.load_b2)) {
		printf("FAIL: refused PCH write 0x%x\n", v);
		fails++;
		return -EPERM;
	}
	sdx_pch.cur_b2 = v;
	check(v & SDX_PCH_B2_BIT ? "GPIO 49 high" : "GPIO 49 low");
	return 0;
}

/* ---- the test ---- */
#define N 3
static struct sdx_ds ctl[N];
static struct pci_dev pdev[N] = { { "0000:03:00.0" }, { "0000:05:00.0" }, { "0000:06:00.0" } };
static const u32 load[3] = { 0xffffffffu, 0x00000000u, 0x2db6c688u };	/* measured at load on the DS2415+ */
static struct sdx_ds_attr a_en = { .attr = { .name = "leds_enabled" }, .f = DS_ENABLED };
static struct sdx_ds_attr a_fault = { .attr = { .name = "fault_mask" }, .f = DS_FAULT };
static struct sdx_ds_attr a_blink = { .attr = { .name = "green_blink" }, .f = DS_BLINK };
static struct sdx_ds_attr a_locate = { .attr = { .name = "locate" }, .f = DS_LOCATE };

static void wr(int i, struct sdx_ds_attr *a, const char *v)
{
	ssize_t rc = sdx_ds_store(&ctl[i].kobj, &a->attr, v, strlen(v));

	if (rc != (ssize_t)strlen(v)) {
		printf("FAIL: %s: %s=%s on %d returned %zd\n", step, a->attr.name, v, i, rc);
		fails++;
	}
	check("the write returned");	/* the settled state too, not only the moments of a write */
}

static void attach(void)
{
	int i, r;

	memset(ctl, 0, sizeof(ctl));
	memset(quiet, 0, sizeof(quiet));
	sdx_ds_stopping = false;
	sdx_pch.region = true;
	sdx_pch.base = 0x500;
	sdx_pch.load_b2 = sdx_pch.cur_b2 = 0x38;	/* read at the box: GPIO 49 low */
	sdx_pch.on = false;
	sdx_pch.users = 0;
	sdx_pch.err = 0;
	for (i = 0; i < N; i++) {
		ctl[i].pdev = &pdev[i];
		ctl[i].kobj.state_in_sysfs = 1;
		sdx_ds_ctl[i] = &ctl[i];
		for (r = 0; r < 3; r++)
			reg[i][r] = ctl[i].saved[r] = load[r];
	}
}

static void expect_load(const char *what)
{
	int i, r;

	for (i = 0; i < N; i++)
		for (r = 0; r < 3; r++)
			if (reg[i][r] != load[r]) {
				printf("FAIL: %s: controller %d register %d 0x%08x, load value 0x%08x\n", what, i, r, reg[i][r], load[r]);
				fails++;
			}
	if (gpio49()) {
		printf("FAIL: %s: GPIO 49 still high\n", what);
		fails++;
	}
}

int main(int argc, char **argv)
{
	int i, before;

	verbose = argc > 1 && !strcmp(argv[1], "-v");

	/* positive control of the orange model and the checker: the load values with GPIO 49 high are orange
	 * (F106 as seen), the DSM init is dark, a fault bit is orange */
	attach();
	sdx_pch.cur_b2 = 0x3a;
	if (!lit(0, 0) || !lit(0, 3)) { printf("FAIL: control: load values with GPIO 49 high not orange in the model\n"); fails++; }
	reg[0][0] = 0; reg[0][1] = 0; reg[0][2] = SDX_DS_FUNC_DSM;
	if (lit(0, 0) || lit(0, 3)) { printf("FAIL: control: DSM init orange in the model\n"); fails++; }
	reg[0][1] = 1u << 4;
	if (!lit(0, 0) || lit(0, 1)) { printf("FAIL: control: fault bit 4 not port 0 only\n"); fails++; }
	before = fails;
	quiet[0] = true; step = "control"; silent = true; check("a fault bit on a quiet controller"); silent = false;
	if (fails != before + 1) { printf("FAIL: control: the checker did not flag a lit quiet controller\n"); fails = before + 1; }
	else { printf("ok: control: model (load+GPIO 49 = orange, DSM init = dark, fault bit = one port) and checker fire\n"); fails = before; }

	/* 1: three controllers on, fault + blink + locate, then off one by one (the last one drops GPIO 49) */
	attach();
	step = "1 on";
	for (i = 0; i < N; i++)
		wr(i, &a_en, "1");
	if (!gpio49()) { printf("FAIL: GPIO 49 not high after leds_enabled=1\n"); fails++; }
	wr(1, &a_fault, "1");
	if (!lit(1, 0) || lit(1, 1)) { printf("FAIL: fault_mask=1 on 05:00.0 not port 0 orange\n"); fails++; }
	wr(1, &a_fault, "0");
	wr(0, &a_blink, "5");
	wr(0, &a_locate, "2");
	wr(0, &a_fault, "8");
	step = "1 off 03:00.0 (others on)";
	quiet[0] = true;
	wr(0, &a_en, "0");
	step = "1 off 05:00.0";
	quiet[1] = true;
	wr(1, &a_en, "0");
	step = "1 off 06:00.0 (last)";
	quiet[2] = true;
	wr(2, &a_en, "0");
	expect_load("1 all off");
	printf("%s: 1 leds_enabled=0 one by one\n", fails ? "FAIL" : "ok");

	/* 2: unload with every controller on and orange set */
	before = fails;
	attach();
	step = "2 on";
	for (i = 0; i < N; i++)
		wr(i, &a_en, "1");
	wr(2, &a_fault, "15");
	wr(1, &a_locate, "4");
	step = "2 unload";
	for (i = 0; i < N; i++)
		quiet[i] = true;
	sdx_ds_detach();
	for (i = 0; i < N; i++)
		sdx_ds_ctl[i] = &ctl[i];
	check("unload returned");
	expect_load("2 after unload");
	printf("%s: 2 unload with all on\n", fails != before ? "FAIL" : "ok");

	/* 3: one controller off, then back on, then unload */
	before = fails;
	attach();
	step = "3 on";
	for (i = 0; i < N; i++)
		wr(i, &a_en, "1");
	quiet[1] = true;
	step = "3 off 05:00.0";
	wr(1, &a_en, "0");
	quiet[1] = false;
	step = "3 on again 05:00.0";
	wr(1, &a_en, "1");
	wr(1, &a_fault, "2");
	if (!lit(1, 1)) { printf("FAIL: fault after re-enable not orange\n"); fails++; }
	step = "3 unload";
	for (i = 0; i < N; i++)
		quiet[i] = true;
	sdx_ds_detach();
	for (i = 0; i < N; i++)
		sdx_ds_ctl[i] = &ctl[i];
	check("unload returned");
	expect_load("3 after unload");
	printf("%s: 3 off, on again, unload\n", fails != before ? "FAIL" : "ok");

	printf("%s: %d register/GPIO 49 writes checked, %d failures\n", fails ? "FAIL" : "PASS", writes, fails);
	return fails ? 1 : 0;
}
