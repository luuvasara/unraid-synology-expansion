# Changelog

Copied by the build from the <CHANGES> block of synology-expansion.plg; edit the .plg, not this file.

## 2026.12.18b
- Driver synology_dx 0.8.0, with builds for all three kernels (6.18.58, 6.18.60 and 6.18.64).
- DS2415+ front ALERT LED: new file /sys/kernel/synology_dx/unit/alert_led, 1 = on (the unit blinks it), 0 = off. Other values are refused. The driver switches the LED off when it loads and when it unloads. Synology Hardware 2026.12.18c drives it.
- DS2415+ bay LEDs: switching a controller's LEDs off (leds_enabled=0) no longer lights its four bays orange. Unloading the driver leaves every bay dark, with no orange flash.
- DS2415+ bay LEDs: per controller, green_blink (2 s on, 2 s off, for a spun-down disk) and locate (fast orange blink), one bit per bay, for Synology Hardware. Switching a controller off clears both.
- Tested on the DS2415+ with the 6.18.64 build; the 6.18.58 and 6.18.60 builds are not tested on hardware.
## 2026.12.18a
- New name: Synology Expansion (was Synology Expansion Unit Driver), in the Utilities menu, the page title, the Plugins page and its notifications. The plugin ID synology-expansion, its settings, the driver synology_dx and its paths stay as they are, so nothing needs to be moved or set again.
- The author is luuvasara, on the Plugins page and on the About tab ("Synology Expansion is by luuvasara."). The Plugins page said "synology-hardware project", the name of the companion plugin.
- Needs Unraid 7.3.4 or newer (was 7.0.0). The package has driver builds only for the kernels of Unraid 7.3.4 to 7.4.1; on an older release the plugin installed but loaded no driver, and said so in the syslog and a notification.
- This release also carries the changes of 2026.12.11a below, which was not published on its own.
- Driver unchanged (synology_dx 0.6.1).

## 2026.12.11a
- An update that brings a changed driver now replaces the loaded one only after everything the new one needs has been checked (the unit's port multipliers are found, the kernel address is valid). Before, the loaded driver was unloaded first, so a failed check left the unit without fan control and bay LEDs until a later load worked; the refusal now says that the loaded driver stays in use. If the new driver cannot be loaded after the old one was unloaded, the message says that no driver is loaded.
- Loading, unloading and the page's Apply for the bay LEDs now run one at a time. Before, removing the plugin while it was still loading the driver (right after an install or a boot) could leave the driver loaded without its plugin until the next reboot. The wait is limited to 60 seconds and the boot still does not wait for the loader.
- A port multiplier on the server that is not the expansion unit's (ex. another eSATA enclosure) is left out when the driver is loaded, with a line in the syslog that names it. Before, the driver was handed that port as well and refused to load at all.
- When the loader runs again and finds port multipliers that the loaded driver does not serve (ex. it was loaded while the unit was in standby, where one port multiplier answers, and the unit was switched on later), it says so, with what to do, in the syslog, in its status and in the page's "Loader result" line. It does not reload a working driver by itself.
- Install and update output shows the package description (it was empty).
- Texts say "supported: DX1215" where they said "tested: DX1215".
- About tab: links take the text colour and an underline, so they can be read on every theme.
- Driver unchanged (synology_dx 0.6.1).

## 2026.12.07a
- Driver builds for kernels 6.18.64-Unraid (Unraid 7.3.6 LTS and 7.4.1) and 6.18.60-Unraid (7.3.5 and 7.4.0), next to the 6.18.58-Unraid build for 7.3.4. Before, on these releases the loader found no build for the running kernel and loaded nothing (syslog and a notification said so), so fan level, alarms and bay LEDs were not available. Built the same way as the first: the kernel.org source and the kernel recipe from the release; each built kernel has the same address for every function as the release's System.map, and releases with the same kernel version have byte-identical recipes (7.4.1 = 7.3.6, 7.4.0 = 7.3.5). Driver unchanged (synology_dx 0.6.1). Tested on the DS2415+ under 7.3.6: the loader loads it and finds the expansion unit; the 6.18.60 build is not tested on hardware.
- README: a table of the Unraid versions and kernels that have a build.

## 2026.12.04a
- The plugin file names its issue tracker (support=), and the README starts with the plugin's name in bold (**Synology Expansion Unit Driver**), the form plugin managers such as Plugin Deck read as the plugin's title; before, they showed the file name synology-expansion. Nothing else changed.

## 2026.11.20a
- Standby detection: an expansion unit that is connected and has mains power but is switched off is now reported as such, in blue: "DX1215 connected, but switched off (standby)", with what to do (press the unit's power button). Before, the page said "found and responding" in green while every disk in the unit was missing from Unraid. How it is detected: the unit's master port multiplier still answers in standby and identifies the unit, and its power bit (status page 2 bit 5) reads 0; measured on the DS2415+/DX1215 on 2026-11-20, where only 1 of the 4 port multipliers answered and no disk was visible (switched on: 4 port multipliers, power bit 1). The check list says how many port multipliers have no power, the Power finding says standby, and the DX1215 bay table is replaced by a note, since no bay can be read. Driver unchanged (synology_dx 0.6.1).

## 2026.11.06a
- The page under Utilities now has tabs: Status (what it showed before) and a new About tab with the installed version and the latest changes, links, the author and the licence. Install and update now print the latest changes in a box.
- Screenshots in the README, and a link to the companion plugin, Synology Hardware, in the README and on the About tab. The driver is unchanged (synology_dx 0.6.1).

## 2026.10.26c
- Published: install and update from GitHub (https://github.com/luuvasara/unraid-synology-expansion). The .plg has its pluginURL, so Unraid's update check sees new versions; the package is downloaded from the repository's packages/ folder and checked against its MD5 before it is installed. Driver unchanged (synology_dx 0.6.1).

## 2026.10.26b
- Driver synology_dx 0.6.1: ds/pch shows lvl2_b2_written (the byte the driver wrote, its shadow) next to lvl2_b2_read. Measured on the DS2415+: after writing 0x3a (GPIO 49 high, orange lights) a read still gives 0x38, because the Avoton level register reads the pin input, not the output latch. 0.6.0 showed only the read value, as "lvl2_b2_now", which looked as if the write had not happened.

## 2026.10.26a
- Bay LEDs ON by default at boot: the loader sets leds_enabled=1 on the three DS2415+ 88SE9215 controllers and dx_leds_enabled=1 on the DX1215 (green = presence/activity). New settings on the page, DS2415+ bay LEDs and DX1215 bay LEDs (DS_LEDS / DX_LEDS in synology-expansion.cfg, "0" = off); Apply writes them to the running driver (sdx-load leds), no reload. The driver is now always loaded with ds_leds=1 (read-only attach until leds_enabled is written).
- Driver synology_dx 0.6.0: the DS2415+ orange LEDs work. As DSM's synobios does, the driver drives Avoton PCH GPIO 49 high (one byte at GPIOBASE+0x8a, bit 1 only, GPIOBASE from 00:1f.0 config 0x48, after checking the pin is a GPIO output and taking the I/O ports with request_region) while any 88SE9215 has its LEDs on, and puts the value found at load back when the last is switched off and at unload. State: /sys/kernel/synology_dx/ds/pch_led_enable and ds/pch.
- Orange (fault) is driven from disk health by the Synology Hardware plugin's daemon (which owns the fan policy too); this plugin only switches the LEDs on and shows them.
- Page: a Bay LEDs table (DS2415+ bays 1-12, DX1215 bays 1-12: disk, green, orange, the health verdict), and the checks list now shows the DS LED, PCH GPIO 49 and DX LED lines with their live values. Bay numbers confirmed at the box by blink count (DS bay = 4 x controller + port + 1, DX bay = 3 x EMID + port + 1).

## 2026.10.25d
- Driver synology_dx 0.5.0: disk LEDs. DX1215: per port multiplier, page 1 of its GPIO (disk-LED mask bit 6, orange fault bits 0-2) as /sys/kernel/synology_dx/hostN/led_mask and fault, and unit/dx_leds_enabled for all four at once; written in one libata EH round with readback, bit 5 (buzzer) never set, bits 3, 4, 7 kept. Unload writes back the page 1 values found at load.
- DS2415+ internal bays (88SE9215 GPIO, off unless DS_LEDS="1" in /boot/config/plugins/synology-expansion/synology-expansion.cfg): /sys/kernel/synology_dx/ds/<pci>/ with gpio_oe, gpio_out, gpio_func, saved, ports, leds_enabled and fault_mask; read only until written; unload writes back the values found at load. This belongs to the main unit and lives in this driver for now.
- Nothing is lit by the driver on its own: the LEDs change only when one of the files above is written.

## 2026.10.25c
- Author shown in the Plugins list: "synology-hardware project" (same wording as the Synology Hardware plugin).

## 2026.10.25b
- New name and ID: "Synology Expansion Unit Driver", plugin ID synology-expansion (was synology-dx). Remove the old synology-dx plugin before installing (both would load and unload the same driver); if it is still present, the loader warns (syslog and notification) and loads the driver only once. The driver itself is unchanged (synology_dx 0.4.0), and so are its paths /sys/kernel/synology_dx/ and hwmon synology_dx, which the Synology Hardware plugin reads.
- Plugins list: title and a one-sentence description (README.md in the plugin directory, the webGui's own mechanism).
- The page (Utilities, Synology Expansion Unit Driver) now says in plain words whether the driver works: a coloured verdict (loaded and responding / no expansion unit / not loaded and why / fan alarm), the list of what was checked with the measured values (kernel build, checksum, vermagic, port multipliers found, kernel address, master port multiplier, unit identified, register reads and restore, fan level), the findings in words with where each meaning comes from, and the raw dump folded away. Help button explains it all.
- The loader records each step it verified in /var/run/synology-expansion/checks for the page. Syslog tag and runtime dir follow the new ID.
- Tests: page rendering for six states (loaded, no build, no unit, fan alarm, alarm during a stop test, driver missing, a failed register read) with four library mutants; loader tests extended (checks file, old plugin present).

## 2026.10.25a (as synology-dx)
- First version. Kernel module synology_dx 0.4.0 for 6.18.58-Unraid (Unraid 7.3.4).
- At every boot and install the loader (scripts/sdx-load, run detached so it never holds up the boot) checks that a build for the running kernel exists, matches its sha256 and its vermagic, finds the DX1215 hosts in sysfs (ahci ports with a port multiplier), takes ata_exec_internal from /proc/kallsyms and loads the module. No build, mismatch or failure: not loaded, syslog (tag synology-dx) and an Unraid notification.
- The module: GPIO page reads of the four 88SM9705 PMPs inside libata EH, fan level writes on the EMID-0 master only (full/middle/low, readback, FULL on failure), time-limited STOP test, fan1/fan2 alarms. /sys/kernel/synology_dx/unit/ and hwmon "synology_dx" (fan1_alarm, fan2_alarm, pwm1 255/128/64, pwm1_enable).
- Remove: rmmod (the module writes back the fan level it read at load), removepkg.
- Status page Utilities, Synology DX1215: loader result and the unit summary. Fan policy stays in synology-hw.
