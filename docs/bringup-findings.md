# Bring-up findings (2026-10-27)

Status: **flashed** (boot + userdata) and runs as a headless
server: SSH over USB and Wi-Fi, NetworkManager, deep CPU idle, thermal sensing,
a hardware watchdog, and a switchable battery bypass. Evidence comes from
`fastboot boot` runs read back through ramoops/pstore and from the live system.

## Flashed images

Flashed with `fastboot flash boot` and `fastboot flash userdata` only; `aboot`, `xbl`,
`persist`, `modemst`, `fsg` and the GPTs were not touched. Production cmdline, no
debug arguments, no `cpuidle.off`.

## How the evidence was collected

- The bootloader (LK) injects a `ramoops@92900000` node, so a stock-DTB kernel
  logs the whole boot into that 1 MiB RAM region. After a hang, a reset to
  fastboot followed by a boot of any kernel with pstore/ramoops enabled
  exposes the previous kernel's log in `/sys/fs/pstore/console-ramoops-0`.
  A long power-button hold is a full PMIC reset and wipes this log.
- Adding a second ramoops node makes ramoops probe twice and the second probe
  steals the console zone. Do not do that.
- From a running system, `sudo` + `reboot(RESTART2, "bootloader")` returns to
  fastboot with no key combination:
  `python3 -c 'import ctypes; ctypes.CDLL(None).syscall(142,0xfee1dead,672274793,0xA1B2C3D4,b"bootloader")'`.
  **Run `sync` first**: a raw reboot syscall lost a freshly written file once.
- A RAM-booted kernel leaves the stale fastboot picture on the panel, so verify
  over USB networking, not on screen.
- Tools: `scripts/sync-pmaports.sh`, `scripts/make-images.sh`.

## Root causes and fixes

| Symptom | Root cause | Fix |
|---|---|---|
| Silent total hang at 0.864 s after RPM regulators | PSCI idle: mainline defines one state (`standalone-power-collapse`) without `local-timer-stop`, but the per-CPU arch timer stops in power collapse | `patches/kernel/0004` adds `local-timer-stop`; `CONFIG_ARM_PSCI_CPUIDLE=y` (running governor: `menu`; TEO is built in). Idle test: 4 cores spent ~98 % of idle time in state1 and survived a load soak. Previously worked around with `cpuidle.off=1`. |
| Hang at ~24 s in `clk_propagate_rate_change` | Seen only with the old cpuidle/clock state | No longer reproduced; cpufreq works (idle 307-422 MHz, up to 1.59/2.15 GHz) |
| No USB gadget (`QUSB2PHY pll lock failed`) | PHY initialised before UFS is up | `patches/kernel/0005` (USB PHY reference clock). The stock initramfs works with it (see `docs/kernel.md`) |
| Initramfs stuck ~60 s | JDI panel module waits for a panel the unit does not have | LGD TD4322 driver (`0007`) and a separate board file `msm8996-xiaomi-gemini-lgd.dts` (`0008`) |
| Wi-Fi took ~200 s | `FW_LOADER_USER_HELPER_FALLBACK` waits 60 s per missing firmware file | Fallback disabled in the kernel config |
| Kernel WARN `sram_requests=-1` in `qcom_fg_sram_read` | `qcom_fg` registered the power supply before initialising its SRAM state | `0001` |
| WLED OVP IRQ enabled twice | Driver bug | `0002` |
| No watchdog | No node in the DTS | `0003` adds `qcom,kpss-wdt`; `watchdogd` pets `/dev/watchdog0` |
| `sudo` refused ("/etc must be owned by root") | `cp -a` of the overlay stamped uid 1000 on `/`, `/etc`, `/usr` | `make-images.sh` extracts with `tar --owner=0` and prints an owner check |
| Root filesystem stayed 2.9 GB | `resize2fs` refuses to run unless the fs was recently `e2fsck -f`'d | `make-images.sh` runs `e2fsck -fy` |
| Screen never blanked | Console blank timeout is reset from 60 s to 300 s ~5 s after boot by something not identified | `screenwake.py` re-asserts 60 s every 10 s. The timeout is stable at runtime; only boot resets it. |
| Phone shut itself off under load | Most likely `thermal-guard` (booted with `androidboot.mode=charger` afterwards); the syslog is RAM only so it could not be proven | Guard now logs to `/var/lib/thermal-guard.log`, syncs, needs two bad readings, battery limit 55 C |

## Open issue: Wi-Fi PCIe link

`qcom-pcie 600000.pcie: Phy link never came up` happens on roughly 1 boot in 8
(sometimes more). The QCA6174 is then absent from the bus for the whole boot;
Bluetooth from the same chip (UART) still works. The same failure was reported
in 2022 (pmaports issue #1869).

Ruled out: the sleep clock `divclk4`, a 300 ms regulator startup delay, a bus
reset plus rescan, the reference clock gate, and a driver retry that power
cycles the endpoint and PHY (a patch that was safe but never recovered a natural
failure; dropped from the distribution series). `pcie-qcom` has
`suppress_bind_attrs`, so userspace cannot unbind and rebind it.

Findings from r107: on a bad boot the card had power, clock and a trained link, only
later than the 1 s that the driver waits. On one of two bad boots it showed up after a
plain rescan; resetting it first (PERST#) makes it answer `ffffffff`, so the older
"rescan does not help" results may be due to the resets before them. The bootstrap line
(GPIO 46) of the vendor kernel is high on good and bad boots alike. The vendor kernel waits 10 ms after PERST# before link training,
mainline does not: without the wait the first detection failed in 3 of 3 boots (link after
12.6 ms), with it the link was up within 4 ms in 3 of 3. **It does not fix the missing
card**: r108 with the wait failed once in 3 boots. A plain rescan 30 s later found the card.
`patches/kernel/0031` now keeps checking the link for 30 s and rescans by itself.
Why the link is late is not known.

Mitigation: `wifi-guard` reboots if `0000:01:00.0` is missing 90 s after boot,
at most twice in a row (counter in `/var/lib/wifi-guard`). Not yet seen firing
on real hardware. A reboot fixes it about 90 % of the time.

## Hardware facts (this unit)

- Panel: **LGD TD4322** command-mode (`mdss_mdp.panel=...lgd_fhd_td4322_cmd`), not the JDI R63452 in the stock DTS. Touch (Synaptics TD4322A2, 1080x1920, 10 fingers) works with `patches/kernel/0034` and `0035`: it follows the panel, so it is off while the screen is off.
- UFS: Toshiba THGLF2G9J8LBATRH; `userdata` is ~54.8 GiB; `/` is 52.6 GB after the initramfs resize.
- Charger: `qcom-smbchg` (PMI8994). On a PC USB port it reports SDP with a 500 mA input limit. On a wall charger (DCP) it reached 1.78 A into the battery at 10 %, but it can also stay off: a 0 or 2 mA request from the USB gadget suspends the input. `patches/kernel/0013` ignores those requests on a DCP (not yet tested on the phone). Unbinding the gadget alone reproduces it, and the NetworkManager tethering script does that on every link change. The `usb-guard` service turns the input back on, and also rebinds a gadget left without a controller; both were tested on the phone. It also creates a missing gadget and starts the DHCP server (both tested); its link and address repairs are untested.
- CPU clock: the big cluster ran at exactly half the rate at 1708 MHz and above when it stepped up from another rate above 600 MHz (also at 1632 MHz from 1036 MHz). Going there directly from 556 MHz gave full speed at every step up to 2150 MHz, 4 of 4 times. The ACD latches at half rate when the PLL speeds up underneath it; `patches/kernel/0015` (backport) fixes it: on r107 every step runs at full speed from any start. `cpucap` still limits the cluster to 1.55 GHz for heat.
- Microphone, silent start: about one recording in three was silent for its whole length on r107. The stop trigger disconnected the codec port while the DSP was still reading from it; the DSP lets go only in the shutdown or next prepare of its own DAI. `patches/kernel/0028` disconnects the port in the next prepare instead. With it 1296 of 1296 starts and restarts on all three microphones had sound, with the bus allowed to sleep. `underflow error on TX port` is still logged when a stream stops; it is harmless. The bus may sleep again; the keep-awake udev rule is gone.
- Microphone, dead after an overrun: if a recording could not keep up once, that PCM failed to open (`DSP returned error[9]`) until reboot. `patches/kernel/0016` fixes it: 21 forced overruns on r107, recording continued every time.
- SLIMbus crash at boot: once in about 20 boots `qcom_slim_ngd_runtime_resume` used a NULL register base and udev, sshd and the rest never started (ping still answered). The driver registered its callbacks before it was set up. `patches/kernel/0019`-`0027` backport the upstream fixes. After a hang, boot through fastboot and read `/sys/fs/pstore`.
- Crypto engine: works with `patches/kernel/0029` (16 BAM channels, 4 execution environments, read from the hardware). 464 comparisons with software and one NIST vector were right. It is slower than the CPU (AES-CBC 29 against 151 MB/s), and the kernel prefers the CPU.
- Memory: this phone has 3 GiB, with no RAM at 0xe0000000-0xffffffff. The modem regions were there; `patches/kernel/0030` moves them.
- Motion sensors: `sns-reg` needs the calibration file of this phone, `persist/sensors/sns.reg`, as `/lib/firmware/qcom/sensors/sns.reg-xiaomi,gemini` (`scripts/pull-stock-firmware.sh`). Then accelerometer, gyroscope, compass, light/proximity and pressure sensors appear in `/sys/bus/iio`. Readings not checked.
- PMIC overheat alarm: needs `CONFIG_QCOM_SPMI_VADC`, off until r107.
- Button lights: not working. The driver fails first because the LEDs have no `color`; with it, the LP5562 does not answer at 0x30, with the enable line high or low and with nine unused board supplies on. The phone is all original, so the chip should be there. 0x58 and 0x0e on that bus are probably second addresses of the vibration and speaker chips.
- Bluetooth: `Frame reassembly failed (-84)` once per boot, between the two firmware downloads. Harmless. Ignoring input during the speed change does not help.
- Notification light: the RGB LED at the top left is on the PMI8994 and works: `/sys/class/leds/rgb:status`, `multi_intensity` is in the order blue, green, red (0-511).
- Idle power on battery, r108, screen off (one run, 8 s per step, turned off one after the other): everything on 280-300 mA, USB network and Wi-Fi off 190 mA, two fast cores off as well 165 mA. The screen seems to cost about 185 mA. The SoC never enters `vlow` or `vmin` (`/sys/kernel/debug/qcom_stats`).
- Idle power after the fixes: about 155 mA with everything on and the screen off (15 runs of 10 s, 144-219 mA). Compared with above: Wi-Fi power saving, no bus held at maximum, and cluster idle states (`patches/kernel/0032`, `0033`; those alone about 5 mA). `vlow` and `vmin` still need a system idle state, with the MPM to wake up from it.
- Bus votes: the kernel keeps every bus at its maximum until all its users have a driver (`sync_state() pending due to c00000.video-codec`). `venus_core` was blacklisted for a lean server, so that never happened. With the driver loaded the votes drop and the phone uses 20-25 mA less. `83000.rng` holds back only the clock controller; giving it a driver saved nothing.
- Do not read `/sys/kernel/debug/regmap/6400000.clock-controller/registers`: it panics the kernel (SError).
- USB-C role: the TUSB320L starts as plain dual role, so against a Mac the phone sometimes became the host: no USB network, and it powered the Mac at up to 1.5 A from the battery. The port should prefer device mode (Try.SNK) and be the host only for accessories. `usb-prefer-device` (run by `usb-guard`) sets that on any kernel, but too late if the phone already booted as host: on r1 and r101 the 5 V output can then stay on until a reset. `patches/kernel/0014` sets it at probe and fixes the stuck output; r107 came up in device mode on every boot so far. Host mode with an accessory is untested.
- GPU: Adreno 530. The splash screen opens it before the root filesystem is there, so the firmware is in the initramfs (`30-gpu-firmware.files`); loading it from there was tested. Rendering has not been tested.
- Display: only ~5 `pp done time out, lm=2` messages per boot (at boot, 3 when the panel blanks, 1 on wake). Harmless; the command-mode panel misses its frame-done signal across on/off transitions.
- DSPs: `adsp` and `slpi` run and are unused on a headless server. Stopping them saved only ~1-2 C and ~7 mA, so it is not automated. The modem stays offline.
- Camera modules are blacklisted from autoload (`/etc/modprobe.d/headless-blacklist.conf`); remove lines to re-enable.
- Wi-Fi: QCA6174 on PCIe, `ath10k`. The generic fallback `board.bin` gives a very weak radio (-84 dBm next to the access point, no 5 GHz); the phone's own `modem/image/bdwlan30.bin` fixes it (`scripts/pull-stock-firmware.sh`, `docs/eduroam.md`). Regulatory domain FR, power save on (45-75 mA less, pings 40-75 ms).
- Access: `ssh sacca@172.16.42.1`; the password is in `.build/credentials/user-password.txt` and also works for `sudo`. SSH password login is enabled in the overlay as a temporary measure. After each flash, remove the stale host key: `ssh-keygen -f ~/.ssh/known_hosts.gemini -R 172.16.42.1`.

## Battery bypass

`patches/kernel/0009` adds the standard `charge_behaviour` property (`auto`,
`inhibit-charge`) to `qcom-smbchg`. It clears `CHG_EN_BIT` in `BAT_IF_CMD_CHG`,
re-applies on USB source detect, and reports "Not charging". JEITA, termination
and thermal shutdown are untouched. It defaults to `auto` on every boot.

On a 500 mA SDP port, inhibit holds the battery level while the cable carries
the idle load; under a 4-core load the battery supplied ~1.2 A on top of the
input and sagged from 3.97 V to 3.68 V.

`battery-mode [status|auto|bypass|limit LOW HIGH]` (root to change) persists the
mode in `/etc/conf.d/battery-mode`. The `battery-mode` service enforces it every
30 s: `bypass` charges again below `FLOOR` (20 %) until `FLOOR+10`; `limit`
holds the battery between LOW and HIGH. Stopping the service restores `auto`.

## Services and settings in the overlay

`screenwake` (any key wakes the screen, the power key toggles it, blank timeout
60 s), `watchdogd`, `thermal-guard` (poweroff above 55 C battery / 95 C CPU,
log in `/var/lib/thermal-guard.log`), `battery-mode`, `wifi-guard`, `savetime`
(saves the time every 5 minutes and restores it at boot, until chrony steps it), `cpucap`
(big cluster capped at 1.55 GHz via `/etc/conf.d/cpucap`).

## Not done / untested

- Soak: days of idle with deep idle enabled. The old hang was probably an idle bug; one load soak is not proof.
- Full DCP charge: termination, temperature and plug cycles with patch `0013` (follow `tests/charging.md`).
- `wifi-guard` on a real link failure.
- GPU rendering, USB host-mode Ethernet.
- The patch `0004` (`local-timer-stop`) is validated on this unit only.
- Upstream candidates, if wanted: `0007` (panel), `0001` and `0002` (small fixes), `0003` (watchdog, check timeouts), `0009` (charge_behaviour). See the readiness table in `docs/kernel.md`.
