#!/usr/bin/env bash
# Mutation tests for the write guards (phase 2a, 2b, 3; 0.6.0 PCH GPIO 49). Every mutant must be REJECTED; the unmodified
# source must PASS. Written: 2026-10-25 (phase 1), extended 2026-10-25 (phase 2a).
#   tests/test-check-can-fail.sh        source + encoding mutants (seconds)
#   tests/test-check-can-fail.sh --ko   also builds object mutants in docker (needs build/linux-6.18.58)
set -uo pipefail
die() { echo "FAIL: $*"; exit 2; }
HERE=$(cd "$(dirname "$0")" && pwd) || die "cannot resolve the script directory"
SRC=$(cd "$HERE/../src" && pwd)
# build/ is not in the repository: make it, and stop if it cannot be resolved ($W is removed next; an empty $B
# meant W=/mutants)
mkdir -p "$HERE/../build"
B=$(cd "$HERE/../build" && pwd) || die "cannot make or resolve $HERE/../build"
W=$B/mutants; rm -rf "$W"; mkdir -p "$W"
rc=0; made=0; rejected=0
"$HERE/check-readonly.sh" src "$SRC" >/dev/null || { echo "FAIL: clean source rejected"; rc=1; }

mk() { # name, file (synology_dx.c|sdx_gpio.h), perl substitution
  mkdir -p "$W/$1" && cp "$SRC"/synology_dx.c "$SRC"/sdx_gpio.h "$SRC"/Kbuild "$W/$1/" && perl -pi -e "$3" "$W/$1/$2" \
    || { echo "FAIL: mutant $1 could not be made"; rc=1; return 1; }
  cmp -s "$SRC/$2" "$W/$1/$2"
  case $? in   # 0 = same file, 1 = changed, anything else = a file is missing or unreadable
    0) echo "FAIL: mutant $1 did not change $2"; rc=1; return 1 ;;
    1) made=$((made + 1)); return 0 ;;
    *) echo "FAIL: mutant $1: cannot compare $2 with the source"; rc=1; return 1 ;;
  esac
}
src_mut() {
  mk "$@" || return
  if "$HERE/check-readonly.sh" src "$W/$1" >/dev/null; then echo "FAIL: src mutant $1 accepted"; rc=1;
  else echo "ok: src mutant $1 rejected"; rejected=$((rejected + 1)); fi
}
enc_mut() {
  mk "$1" sdx_gpio.h "$2" || return
  cp "$HERE/test-encoding.c" "$W/$1/"
  sed -i 's|#include "../src/sdx_gpio.h"|#include "sdx_gpio.h"|' "$W/$1/test-encoding.c"
  if gcc -o "$W/$1/t" "$W/$1/test-encoding.c" 2>/dev/null && "$W/$1/t" >/dev/null; then
    echo "FAIL: encoding mutant $1 accepted"; rc=1; else echo "ok: encoding mutant $1 rejected"; rejected=$((rejected + 1)); fi
}
# positive control for the encoding mutants: the unchanged header, built the same way, must pass (else "rejected"
# below would only mean that the compiler or the copy does not work)
mkdir -p "$W/_clean" && cp "$SRC"/sdx_gpio.h "$HERE/test-encoding.c" "$W/_clean/" \
  && sed -i 's|#include "../src/sdx_gpio.h"|#include "sdx_gpio.h"|' "$W/_clean/test-encoding.c" \
  && gcc -o "$W/_clean/t" "$W/_clean/test-encoding.c" && "$W/_clean/t" >/dev/null \
  || { echo "FAIL: clean encoding test does not build and pass"; rc=1; }

# phase-1 style: command byte
src_mut hex_cmd        synology_dx.c 's/tf\.command = ATA_CMD_PMP_WRITE;/tf.command = 0xE8;/'
src_mut second_write   synology_dx.c 's/(tf\.command = ATA_CMD_PMP_READ;)/tf.command = ATA_CMD_PMP_WRITE;/'
src_mut other_cmd      synology_dx.c 's/tf\.command = ATA_CMD_PMP_READ;/tf.command = ATA_CMD_SET_FEATURES;/'
src_mut extra_exec     synology_dx.c 's/(\terr_mask = sdx_exec_internal\()/\tsdx_exec_internal(pmp_dev, &tf, NULL, DMA_NONE, NULL, 0, 1);\n$1/'
src_mut scr_write      synology_dx.c 's/(\tBUILD_BUG_ON\(ATA_CMD_PMP_READ != 0xE4\);)/$1\n\tsata_scr_write(&ap->link, 0, 0);/'
# phase-2a: the write guard
src_mut guard_off      synology_dx.c 's/ok = SDX_R_OK\(val\) \|\|/ok = 1 ||/'
src_mut en_any         synology_dx.c 's/ok = val == SDX_EN_ALL_OUT \|\| val == SDX_EN_READ;/ok = true;/'
src_mut other_reg_ok   synology_dx.c 's/\t\tok = false;/\t\tok = true;/'
src_mut guard_late     synology_dx.c 's/\tif \(!ok\) \{/\tif (0) {/'
src_mut write_reg_3b0  synology_dx.c 's/sdx_pmp_write_checked\(p, SDX_REG_GPIO_EN, SDX_EN_READ\)/sdx_pmp_write_checked(p, SDX_REG_GPIO_IN, SDX_EN_READ)/'
src_mut en_value_0     synology_dx.c 's/sdx_pmp_write_checked\(p, SDX_REG_GPIO_EN, SDX_EN_READ\)/sdx_pmp_write_checked(p, SDX_REG_GPIO_EN, 0)/'
src_mut page_data      synology_dx.c 's/sdx_gpio_out\(p, SDX_R_SEL\(pg, 0\)\);/sdx_gpio_out(p, SDX_R_SEL(pg, 0) | 2);/'
src_mut wctl_pulse     synology_dx.c 's/sdx_gpio_out\(p, SDX_R_SEL\(pg, 1\)\);/sdx_gpio_out(p, SDX_R_SEL(pg, 1) & ~SDX_R_WCTL);/'
src_mut direct_out     synology_dx.c 's/(\t\terr = sdx_pmp_write_checked\(p, SDX_REG_GPIO_EN, SDX_EN_READ\);)/\t\terr = sdx_pmp_write_checked(p, SDX_REG_GPIO_OUT, 0x1302);\n$1/'
src_mut sel_no_wctl    sdx_gpio.h    's/#define SDX_R_SEL\(p, rctl_low\)\t\(SDX_R_WCTL \| /#define SDX_R_SEL(p, rctl_low)\t(/'
src_mut ok_always      sdx_gpio.h    's/#define SDX_R_OK\(r\).*/#define SDX_R_OK(r)\t\t(1)/'
src_mut wctl_bit13     sdx_gpio.h    's/#define SDX_R_WCTL\t\t\(1u << 14\)/#define SDX_R_WCTL\t\t(1u << 13)/'
# phase-2b: page-4 write path
src_mut w_no_master    synology_dx.c 's/SDX_DEC\(p->page_raw\[0\]\) == SDX_DX1215_MASTER_P0 &&/1 \&\&/'
src_mut w_no_armed     synology_dx.c 's/\(p->wr_armed && p->pages_valid &&/(1 \&\& p->pages_valid \&\&/'
src_mut w_stop_always  synology_dx.c 's/p->stop_armed && time_before\(jiffies, p->stop_until\)/1/'
src_mut fw_no_bit4     synology_dx.c 's/if \(cur & SDX_P4_POWER_PULSE\) \{/if (0) {/'
src_mut fw_new_raw     synology_dx.c 's/new = SDX_P4_NEW\(cur, code\);/new = code;/'
src_mut fw_no_master   synology_dx.c 's/if \(SDX_DEC\(p->page_raw\[0\]\) != SDX_DX1215_MASTER_P0\) \{/if (0) {/'
src_mut fw_cur_word    synology_dx.c 's/sdx_gpio_out\(p, SDX_R_W4\(new, 1\)\)/sdx_gpio_out(p, SDX_R_W4(cur, 1))/'
src_mut fw_cur_clobber synology_dx.c 's/^(\tp->wr_armed = true;)/\tp->page_raw[4] = 0;\n$1/'
src_mut armed_in_read  synology_dx.c 's/^(\terr = sdx_gpio_out\(p, SDX_R_SEL\(pg, 0\)\);)/\tp->wr_armed = true;\n$1/'
src_mut level_stop     synology_dx.c 's/^(\telse if \(sysfs_streq\(buf, "low"\)\))/\telse if (sysfs_streq(buf, "stop"))\n\t\tcode = SDX_FAN_STOP;\n$1/'
src_mut stop_3600      synology_dx.c 's/secs > SDX_STOP_MAX_S\)/secs > 3600)/'
src_mut stop_max_600   synology_dx.c 's/^#define SDX_STOP_MAX_S\t60/#define SDX_STOP_MAX_S\t600/'
src_mut sched_after    synology_dx.c 's/^\tschedule_delayed_work\(&sdx_stop_work, secs \* HZ\);\n//; s/^(\trc = sdx_cycle\(m, SDX_FAN_STOP\);)/$1\n\tschedule_delayed_work(\&sdx_stop_work, secs * HZ);/'
src_mut stop_elsewhere synology_dx.c 's/^(\tsdx_cycle\(m, SDX_FAN_LOW\);)/\tsdx_cycle(m, SDX_FAN_STOP);\n$1/'
src_mut level_guard    synology_dx.c 's/if \(code != SDX_FAN_FULL && code != SDX_FAN_MIDDLE && code != SDX_FAN_LOW\)/if (code > SDX_FAN_STOP)/'
src_mut hwmon_stop     synology_dx.c 's/: SDX_FAN_LOW\);$/: SDX_FAN_STOP);/'
src_mut h_bit4_off     sdx_gpio.h    's/if \(\(d \| cur\) & SDX_P4_POWER_PULSE\)/if (0)/'
src_mut h_mask_off     sdx_gpio.h    's/if \(\(d \^ cur\) & ~SDX_P4_FAN_MASK\)/if (0)/'
src_mut h_stop_ok      sdx_gpio.h    's/if \(\(d & SDX_P4_FAN_MASK\) == SDX_FAN_STOP && !stop_ok\)/if (0)/'
src_mut h_master_0x33  sdx_gpio.h    's/#define SDX_DX1215_MASTER_P0\t0x13u/#define SDX_DX1215_MASTER_P0\t0x33u/'
# phase 3: page-1 (disk LED) write path
src_mut w1_no_armed    synology_dx.c 's/\(p->w1_armed && p->pages_valid && sdx_w1_ok/(1 \&\& p->pages_valid \&\& sdx_w1_ok/'
src_mut w1_guard_off   synology_dx.c 's/sdx_w1_ok\(val, SDX_DEC\(p->page_raw\[1\]\)\)\);/1);/'
src_mut lw_no_bit5     synology_dx.c 's/if \(cur & SDX_P1_BUZZER\) \{/if (0) {/'
src_mut lw_new_raw     synology_dx.c 's/new = SDX_P1_NEW\(cur, chmask, v\);/new = v;/'
src_mut lw_page4_word  synology_dx.c 's/err = sdx_gpio_out\(p, SDX_R_W1\(new, 1\)\);/err = sdx_gpio_out(p, SDX_R_W4(new, 1));/'
src_mut lw_page4_rb    synology_dx.c 's/err2 = sdx_read_page\(p, 1, &rb\);/err2 = sdx_read_page(p, 4, \&rb);/'
src_mut lw_wr_armed    synology_dx.c 's/^(\tp->w1_armed = true;)/$1\n\tp->wr_armed = true;/'
src_mut lw_bit5_word   synology_dx.c 's/err = sdx_gpio_out\(p, SDX_R_W1\(new, 0\)\);/err = sdx_gpio_out(p, SDX_R_W1(new | SDX_P1_BUZZER, 0));/'
src_mut lw_cur_clobber synology_dx.c 's/^(\tp->w1_armed = true;)/\tp->page_raw[1] = 0x60;\n$1/'
src_mut fw_page1       synology_dx.c 's/^(\tnew = SDX_P4_NEW\(cur, code\);)/$1\n\tp->w1_armed = true;/'
src_mut h_w1_bit5      sdx_gpio.h    's/if \(\(d \| cur\) & SDX_P1_BUZZER\)/if (0)/'
src_mut h_w1_bits347   sdx_gpio.h    's/#define SDX_P1_CHANGEABLE\t0x47u/#define SDX_P1_CHANGEABLE\t0xdfu/'
src_mut h_w1_mask_off  sdx_gpio.h    's/if \(\(d \^ cur\) & ~SDX_P1_CHANGEABLE\)/if (0)/'
# phase 3: DS2415+ 9215 vendor window
src_mut ds_guard_off   synology_dx.c 's/if \(!sdx_ds_addr_ok\(addr\)\) \{/if (0) {/'
src_mut ds_guard_late  synology_dx.c 's/^(\tif \(!sdx_ds_addr_ok\(addr\)\) \{)/\twritel(addr, c->mmio + SDX_DS_WIN_ADDR);\n$1/'
src_mut ds_other_addr  synology_dx.c 's/sdx_ds_reg\(c, SDX_DS_GPIO_OE, true, &w\);/sdx_ds_reg(c, 0x07071000, true, \&w);/'
src_mut ds_writel_out  synology_dx.c 's/^(\t\tc->mmio = hpriv->mmio;)/$1\n\t\twritel(0, c->mmio + SDX_DS_WIN_DATA);/'
src_mut ds_table       synology_dx.c 's/SDX_DS_GPIO_OUT, SDX_DS_GPIO_FUNC \};/SDX_DS_GPIO_OUT, 0x07071000 };/'
src_mut ds_led_raw     synology_dx.c 's/w = SDX_DS_OUT_LED\(cur, green, orange\);/w = c->fault;/'
# 0.7.0: GPIO_ACTIVE (pin function) writes of the green blink
src_mut ds_func_noguard synology_dx.c 's/if \(!sdx_ds_func_ok\(func\)\) \{/if (0) {/'
src_mut ds_func_raw    synology_dx.c 's/sdx_ds_write_func\(c, func\)\)/sdx_ds_write_func(c, c->blink))/'
src_mut ds_func_extra  synology_dx.c 's/^(\t+c->locate = v;)/$1\n\t\t\tw = v; sdx_ds_reg(c, SDX_DS_GPIO_FUNC, true, \&w);/'
src_mut ds_func_dsm    synology_dx.c 's/^(\t\t\t)w = SDX_DS_FUNC_DSM;/$1w = 0;/'
src_mut h_ds_func_out  sdx_gpio.h    's/#define SDX_DS_FUNC_OUT\t\t5u/#define SDX_DS_FUNC_OUT\t\t0u/'
src_mut h_ds_func_hi   sdx_gpio.h    's/if \(\(v & ~0xfffu\) != \(SDX_DS_FUNC_DSM & ~0xfffu\)\)/if (0)/'
src_mut ds_no_idx_rest synology_dx.c 's/^\twritel\(idx, c->mmio \+ SDX_DS_WIN_ADDR\);\n//'
src_mut h_ds_addr      sdx_gpio.h    's/#define SDX_DS_GPIO_FUNC\t0x07071058u/#define SDX_DS_GPIO_FUNC\t0x07071050u/'
src_mut h_ds_extra     sdx_gpio.h    's/a == SDX_DS_GPIO_FUNC;/a == SDX_DS_GPIO_FUNC || a == 0x07071000u;/'
# 0.6.0: PCH GPIO 49 byte write
src_mut pch_guard_off  synology_dx.c 's/if \(!sdx_pch\.region \|\| !sdx_pch_b2_ok\(v, sdx_pch\.load_b2\)\) \{/if (!sdx_pch.region) {/'
src_mut pch_pin_skip   synology_dx.c 's/if \(!sdx_pch_pin_ok\(use, io\)\) \{/if (0) {/'
src_mut pch_outb_put   synology_dx.c 's/^(\tif \(sdx_pch\.users\)$)/\toutb(0, sdx_pch.base + SDX_PCH_LVL2_B2);\n$1/'
src_mut pch_outl       synology_dx.c 's/outb\(v, sdx_pch\.base \+ SDX_PCH_LVL2_B2\);/outl(v, sdx_pch.base + SDX_PCH_LVL2);/'
src_mut pch_set_value  synology_dx.c 's/u8 v = sdx_pch\.load_b2 \| SDX_PCH_B2_BIT;/u8 v = 0xff;/'
src_mut pch_call_zero  synology_dx.c 's/sdx_pch_write\(sdx_pch\.load_b2\)/sdx_pch_write(0)/'
src_mut pch_no_region  synology_dx.c 's/if \(!request_region\(base \+ SDX_PCH_USE_SEL2, SDX_PCH_REGION, "synology_dx"\)\) \{/if (0) {/'
src_mut pch_load_clob  synology_dx.c 's/^(\tsdx_pch\.cur_b2 = sdx_pch\.load_b2;)/$1\n\tsdx_pch.load_b2 = 0xff;/'
src_mut pch_no_reread  synology_dx.c 's/^\tio = inl\(sdx_pch\.base \+ SDX_PCH_IO_SEL2\);/\tio = 0;/'
src_mut h_pch_bit      sdx_gpio.h    's/#define SDX_PCH_B2_BIT(\s+)0x02u/#define SDX_PCH_B2_BIT${1}0x06u/'
src_mut h_pch_port     sdx_gpio.h    's/#define SDX_PCH_LVL2_B2(\s+)0x8a/#define SDX_PCH_LVL2_B2${1}0x8b/'
src_mut h_pch_b2_any   sdx_gpio.h    's/ && !\(\(v \^ load\) & ~SDX_PCH_B2_BIT\);/;/'
src_mut h_pch_pin      sdx_gpio.h    's/ && !\(io_sel2 & SDX_PCH_GPIO49\);/;/'
# encoding test must catch header mutants too (independent of the grep)
enc_mut enc_w1_bit5    's/if \(\(d \| cur\) & SDX_P1_BUZZER\)/if (d \& 0)/'
enc_mut enc_w1_bits347 's/#define SDX_P1_CHANGEABLE\t0x47u/#define SDX_P1_CHANGEABLE\t0xc7u/'
enc_mut enc_w1_page    's/SDX_R_PAGE\(1\) \| SDX_ENC_DATA\(d\)\)/SDX_R_PAGE(4) | SDX_ENC_DATA(d))/'
enc_mut enc_p1_bit5    's/^\t ~SDX_P1_BUZZER & 0xffu\)/\t 0xffu)/'
enc_mut enc_ds_extra   's/a == SDX_DS_GPIO_FUNC;/a == SDX_DS_GPIO_FUNC || a == 0x07071000u;/'
enc_mut enc_ds_addr    's/#define SDX_DS_GPIO_FUNC\t0x07071058u/#define SDX_DS_GPIO_FUNC\t0x07071050u/'
enc_mut enc_ds_func_any 's/ && f != SDX_DS_FUNC_OUT\)/ \&\& f != SDX_DS_FUNC_OUT \&\& f != 0)/'
enc_mut enc_ds_func_hi  's/if \(\(v & ~0xfffu\) != \(SDX_DS_FUNC_DSM & ~0xfffu\)\)/if ((v \& ~0xffffu) != (SDX_DS_FUNC_DSM \& ~0xffffu))/'
enc_mut enc_ds_func_sh   's/\| \(SDX_DS_FUNC_OUT << \(3 \* p\)\);/| (SDX_DS_FUNC_OUT << (3 * p + 1));/'
enc_mut enc_ds_outled  's/\| \(\(green\) & SDX_DS_GREEN_MASK\) \|/| (green) |/'
enc_mut enc_ds_outnew  's/\(\(\(m\) << SDX_DS_FAULT_SHIFT\) & SDX_DS_FAULT_MASK\)\)/((m) << SDX_DS_FAULT_SHIFT))/'
# 0.7.1 (F106): LEDs off parks (orange driven low) and writes the load values back only while GPIO 49 is not ours.
# Each mutant must be rejected by check-readonly src AND (sim_mut) by the simulation tests/test-f106-sim.sh.
sim_mut() {
  mk "$@" || return
  if "$HERE/check-readonly.sh" src "$W/$1" >/dev/null; then echo "FAIL: src mutant $1 accepted"; rc=1;
  else echo "ok: src mutant $1 rejected"; rejected=$((rejected + 1)); fi
  "$HERE/test-f106-sim.sh" "$W/$1" > "$W/$1/sim.log" 2>&1; s=$?
  made=$((made + 1))
  if [ "$s" = 1 ]; then echo "ok: sim mutant $1 rejected ($(grep -cE '^FAIL' "$W/$1/sim.log") FAIL lines)"; rejected=$((rejected + 1))
  else echo "FAIL: sim mutant $1: rc $s (want 1)"; sed 's/^/  /' "$W/$1/sim.log" | tail -5; rc=1; fi
}
"$HERE/test-f106-sim.sh" "$SRC" > "$W/_sim.log" 2>&1 || { echo "FAIL: the simulation rejects the clean source"; tail -5 "$W/_sim.log"; rc=1; }
sim_mut f106_unpark_any    synology_dx.c 's/if \(c->touched && !c->enabled && !sdx_pch\.on\) \{/if (c->touched \&\& !c->enabled) {/'
sim_mut f106_park_no_apply synology_dx.c 's/^\tsdx_ds_apply_locked\(c\);(\t\/\* orange bits 4-7 low)/\t;$1/'
sim_mut f106_store_no_park synology_dx.c 's/^\t\t\tsdx_ds_park_locked\(c\);$//'
sim_mut f106_detach_no_unpark synology_dx.c 's/^\tsdx_ds_unpark_all\(\);(\t+\/\* \.\.\. before)/\t;$1/'
sim_mut f106_load_in_park  synology_dx.c 's/^(\tc->enabled = false;)$/$1\n\tfor (int k = 2; k >= 0; k--)\n\t\tsdx_ds_reg(c, sdx_ds_addr[k], true, \&c->saved[k]);/'
src_mut f106_unlocked      synology_dx.c 'BEGIN { undef $/ } s/(static void sdx_ds_unpark_locked\(struct sdx_ds \*c\)\n\{\n\tint i;\n\n)\tmutex_lock\(&sdx_pch_lock\);\n/$1/'
# 0.8.0 (F105): the DS2415+ ALERT (core-well GPIO 10). asim_mut: rejected by check-readonly src AND by tests/test-alert-sim.sh
asim_mut() {
  mk "$@" || return
  if "$HERE/check-readonly.sh" src "$W/$1" >/dev/null; then echo "FAIL: src mutant $1 accepted"; rc=1;
  else echo "ok: src mutant $1 rejected"; rejected=$((rejected + 1)); fi
  "$HERE/test-alert-sim.sh" "$W/$1" > "$W/$1/asim.log" 2>&1; s=$?
  made=$((made + 1))
  if [ "$s" = 1 ]; then echo "ok: alert sim mutant $1 rejected ($(grep -cE '^FAIL' "$W/$1/asim.log") FAIL lines)"; rejected=$((rejected + 1))
  else echo "FAIL: alert sim mutant $1: rc $s (want 1)"; sed 's/^/  /' "$W/$1/asim.log" | tail -5; rc=1; fi
}
"$HERE/test-alert-sim.sh" "$SRC" > "$W/_asim.log" 2>&1 || { echo "FAIL: the ALERT simulation rejects the clean source"; tail -5 "$W/_asim.log"; rc=1; }
src_mut  al_guard_off      synology_dx.c 's/if \(!sdx_alert\.region \|\| !sdx_alert_b1_ok\(v\)\) \{/if (!sdx_alert.region) {/'
asim_mut al_pin_skip       synology_dx.c 's/if \(!sdx_alert_pin_ok\(use, io\)\) \{/if (0) {/'
asim_mut al_attach_no_off  synology_dx.c 's/^\tsdx_alert\.err = sdx_alert_write\(SDX_ALERT_B1_OFF\);$/\tsdx_alert.err = 0;/'
asim_mut al_detach_no_off  synology_dx.c 's/^\t\tsdx_alert\.err = sdx_alert_write\(SDX_ALERT_B1_OFF\);$/\t\tsdx_alert.err = 0;/'
asim_mut al_store_any      synology_dx.c 's/if \(kstrtouint\(buf, 10, &v\) \|\| v > 1\)$/if (kstrtouint(buf, 10, \&v))/'
asim_mut al_attach_input   synology_dx.c 's/if \(!sdx_alert_pin_ok\(sdx_alert\.use_sel, sdx_alert\.io_sel\)\) \{/if (0) {/'
asim_mut al_unlocked       synology_dx.c 'BEGIN { undef $/ } s/(return -EINVAL;\t\t\/\* exactly 0 or 1 \*\/\n)\tmutex_lock\(&sdx_pch_lock\);\n/$1/'
asim_mut h_al_pin15        sdx_gpio.h    's/#define SDX_ALERT_B1_ON(\s+)0x04u/#define SDX_ALERT_B1_ON${1}0x84u/'
asim_mut h_al_port         sdx_gpio.h    's/#define SDX_PCH_LVL_B1(\s+)0x09/#define SDX_PCH_LVL_B1${1}0x0a/'
src_mut  al_shadow_read    synology_dx.c 's/sdx_alert_write\(v \? SDX_ALERT_B1_ON : SDX_ALERT_B1_OFF\)/sdx_alert_write(inb(sdx_pch.base + SDX_PCH_LVL_B1) | (v ? SDX_ALERT_B1_ON : SDX_ALERT_B1_OFF))/'
src_mut  al_outb_extra     synology_dx.c 's/^(\tsdx_alert\.region = true;)$/$1\n\toutb(0, sdx_pch.base + SDX_PCH_LVL_B1 + 1);/'
enc_mut enc_no_wctl    's/#define SDX_R_SEL\(p, rctl_low\)\t\(SDX_R_WCTL \| /#define SDX_R_SEL(p, rctl_low)\t(/'
enc_mut enc_rctl_swap  's/\(\(rctl_low\) \? 0u : SDX_R_RCTL\)/((rctl_low) ? SDX_R_RCTL : 0u)/'
enc_mut enc_page_shift 's/\(\(\(p\) & 3u\) << 17\)/(((p) \& 3u) << 16)/'
enc_mut enc_w4_bit4     's/if \(\(d \| cur\) & SDX_P4_POWER_PULSE\)/if (d \& 0)/'
enc_mut enc_w4_mask     's/if \(\(d \^ cur\) & ~SDX_P4_FAN_MASK\)/if ((d ^ cur) \& 0x80u)/'
enc_mut enc_w4_stop     's/ \&\& !stop_ok\)/ \&\& 0)/'
enc_mut enc_w4_any_word 's/if \(val != SDX_R_W4\(d, 0\) && val != SDX_R_W4\(d, 1\)\)/if (0)/'
enc_mut enc_new_bit4    's/ & ~SDX_P4_POWER_PULSE\)$/)/'
enc_mut enc_pch_b2_any  's/ && !\(\(v \^ load\) & ~SDX_PCH_B2_BIT\);/;/'
enc_mut enc_pch_bit     's/#define SDX_PCH_B2_BIT(\s+)0x02u/#define SDX_PCH_B2_BIT${1}0x06u/'
enc_mut enc_pch_pin     's/ && !\(io_sel2 & SDX_PCH_GPIO49\);/;/'
enc_mut enc_pch_base    's/base >= 0x400u/base >= 0x80u/'
enc_mut enc_pch_gpio48  's/#define SDX_PCH_GPIO49(\s+)\(1u << 17\)/#define SDX_PCH_GPIO49${1}(1u << 16)/'
enc_mut enc_al_any      's/return v == SDX_ALERT_B1_OFF \|\| v == SDX_ALERT_B1_ON;/return v <= SDX_ALERT_B1_ON;/'
enc_mut enc_al_pin15    's/#define SDX_ALERT_B1_ON(\s+)0x04u/#define SDX_ALERT_B1_ON${1}0x84u/'
enc_mut enc_al_pin_in   's/ && !\(io_sel & SDX_ALERT_GPIO10\);/;/'
enc_mut enc_al_port     's/#define SDX_PCH_LVL_B1(\s+)0x09/#define SDX_PCH_LVL_B1${1}0x0a/'
enc_mut enc_allow_data 's/#define SDX_R_ALLOWED\t\t\(SDX_R_WCTL \| /#define SDX_R_ALLOWED\t\t(0x1fu | SDX_R_WCTL | /'

if [ "${1:-}" = --ko ]; then
  IMG=synology-dx-build:gcc16.2.0; TREE=$B/linux-6.18.58
  ko_mut() { # name, perl on synology_dx.c: must build, and the object check must reject it
    mk "$1" synology_dx.c "$2" || return
    if ! docker run --rm --user "$(id -u):$(id -g)" -v "$B:$B" -w "$W/$1" "$IMG" \
         make -s -C "$TREE" M="$W/$1" modules >"$W/$1/build.log" 2>&1; then
      echo "FAIL: ko mutant $1 did not build (see $W/$1/build.log)"; rc=1; return; fi
    if "$HERE/check-readonly.sh" ko "$W/$1/synology_dx.ko" >/dev/null; then echo "FAIL: ko mutant $1 accepted"; rc=1;
    else echo "ok: ko mutant $1 rejected"; rejected=$((rejected + 1)); fi
  }
  ko_mut ko_guard_off  's/ok = SDX_R_OK\(val\) \|\|/ok = (val \& 1) ||/'
  ko_mut ko_en_any     's/ok = val == SDX_EN_ALL_OUT \|\| val == SDX_EN_READ;/ok = true;/'
  ko_mut ko_inline     's/static noinline __attribute__\(\(__noipa__\)\) unsigned int sdx_pmp_write_checked/static inline unsigned int sdx_pmp_write_checked/'
  ko_mut ko_no_master  's/SDX_DEC\(p->page_raw\[0\]\) == SDX_DX1215_MASTER_P0 &&/(p->hostno >= 0) \&\&/'
  ko_mut ko_read_is_write 's/tf\.command = ATA_CMD_PMP_READ;/tf.command = ATA_CMD_PMP_WRITE;/; s/BUILD_BUG_ON\(ATA_CMD_PMP_READ != 0xE4\);//'
  ko_mut ko_ds_guard_off 's/if \(!sdx_ds_addr_ok\(addr\)\) \{/if (addr == 1) {/'
  ko_mut ko_ds_func_off  's/if \(!sdx_ds_func_ok\(func\)\) \{/if (func == 1) {/'
  ko_mut ko_ds_extra     's/if \(!sdx_ds_addr_ok\(addr\)\) \{/if (!sdx_ds_addr_ok(addr) \&\& addr != 0x07071000u) {/'
  ko_mut ko_w1_guard_off 's/sdx_w1_ok\(val, SDX_DEC\(p->page_raw\[1\]\)\)\);/(val >> 16) == 2);/'
  ko_mut ko_pch_guard_off 's/!sdx_pch_b2_ok\(v, sdx_pch\.load_b2\)/(v == 1)/'
  ko_mut ko_pch_pin_off   's/if \(!sdx_pch_pin_ok\(use, io\)\) \{/if (use == 1 \&\& io == 2) {/'
  ko_mut ko_pch_outb_put  's/^(\tif \(sdx_pch\.users\)$)/\toutb(0, sdx_pch.base + SDX_PCH_LVL2_B2);\n$1/'
  ko_mut ko_pch_outl      's/outb\(v, sdx_pch\.base \+ SDX_PCH_LVL2_B2\);/outl(v, sdx_pch.base + SDX_PCH_LVL2);/'
fi
echo "mutants: $made made, $rejected rejected"
exit $rc
