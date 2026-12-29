# Kernel distribution

How the gemini kernel is built, packaged, verified, updated and rolled back.
Everything is reproducible from this repository plus the pinned pmaports checkout
(`scripts/setup-build.sh`). Nothing below touches the phone unless a step says so.

## What is shipped

| Package | Source of truth | Notes |
|---|---|---|
| `linux-postmarketos-qcom-msm8996` 7.4.0-r100 | `pmaports/device/testing/linux-postmarketos-qcom-msm8996/` (APKBUILD, config) + `patches/kernel/` | Linux 7.4 from kernel.org plus our series |
| `device-xiaomi-gemini` 3-r100 | `pmaports/device/testing/device-xiaomi-gemini/` | Selects the LG Display board file (`deviceinfo_dtb`) and loads the panel module in the initramfs |

`pkgrel` is 100 so that our packages always sort above the stock `-r0` of the same
version. When the kernel version moves (7.4.1 and later), keep `pkgrel=100` and rebase the
series; bump `pkgrel` for every rebuild that changes the output.

Boot image, initramfs and modules are produced by the normal pmOS tooling from these two
packages. The earlier hand-patched initramfs (dwc3 re-bind, firmware timeout) and the
hand-built cmdline are no longer needed: the USB PHY clock fix is in the kernel
(patch 0070) and the firmware fallback is disabled in the config.

## Patch series (`patches/kernel/`)

All patches are `git format-patch` output against the upstream tag `v7.4`. 0001-0065 are carried over
from the msm8996-mainline fork (`v6.19.5-msm8996`), which has no 7.x branch: charger, fuel gauge, camera,
haptics and the board files. The table lists our own patches, from 0066 on. Review authorship and the
copyright line in the panel driver before sending anything upstream.

| # | Subject | Scope | Upstream readiness |
|---|---|---|---|
| 0066 | power: supply: qcom_fg: initialise SRAM state before registering the supply | Fixes a WARN on every boot | Ready; small bug fix |
| 0067 | backlight: qcom-wled: do not enable the OVP IRQ twice | Bug fix | Ready |
| 0068 | arm64: dts: msm8996: add the APSS watchdog | SoC-wide | Check the timeout and clock against other qcom boards first |
| 0069 | arm64: dts: msm8996: mark the CPU power collapse state local-timer-stop | SoC-wide; fixes a boot hang with PSCI cpuidle | Ready; tested on one unit only |
| 0070 | arm64: dts: msm8996-xiaomi-gemini: enable the USB PHY reference clock early | Board | Needs a review of the "iface" clock trick; may belong in the SoC file |
| 0071 | arm64: dts: msm8996-xiaomi-gemini: describe the two wired WLED strings | Board | Ready |
| 0072 | drm/panel: add LG Display TD4322 command-mode panel driver | New driver | Needs a DT binding document and a real copyright review |
| 0073 | arm64: dts: qcom: add msm8996-xiaomi-gemini-lgd for LG Display panel units | Board variant | Depends on 0072 |
| 0074 | power: supply: qcom-smbchg: add charge_behaviour inhibit-charge | Feature | Ready |
| 0075 | arm64: dts: msm8996-xiaomi-common: clock the codec during capture | Bug fix; capture alone recorded silence | Needs a Signed-off-by |
| 0076 | ASoC: qcom: apq8096: support the quaternary MI2S playback port | Machine driver | Needs a Signed-off-by |
| 0077 | arm64: dts: msm8996-xiaomi-gemini: add the loudspeaker | Board | Depends on 0076; needs a Signed-off-by |
| 0078 | power: supply: qcom-smbchg: keep charging on a DCP when the USB bus suspends | Fix | Not yet tested on the phone; needs a Signed-off-by |
| 0079 | usb: tusb320, dwc3: prefer device mode on a dual role port | Fix | Host mode still works for accessories (untested); device mode came up on every r107 boot so far; needs a Signed-off-by |
| 0080 | clk: qcom: cpu-8996: move off the ACD leg while the PLL speeds up | Backport (69ead47d97b2) | The big cluster ran at half speed after stepping up to 1708 MHz or more; fixed on r107 |
| 0081 | ASoC: codecs: wcd9335: disconnect TX ports after the DSP stops | Fix | About one recording in three was silent; tested as a module; needs a Signed-off-by |
| 0082 | arm64: dts: qcom: msm8996: describe the crypto BAM | Fix | The crypto engine never started; tested; needs a Signed-off-by |
| 0083 | arm64: dts: qcom: msm8996-xiaomi-common: keep modem memory in RAM | Fix | The regions had no RAM behind them on 3 GiB phones; rmtfs tested, modem not started; needs a Signed-off-by |
| 0084 | firmware: psci: accept firmware that is always in OSI mode | Fix | Needed for 0085; tested; needs a Signed-off-by |
| 0085 | arm64: dts: qcom: msm8996: add cluster idle states | Fix | CPU clusters power down when idle, about 5 mA; tested; needs a Signed-off-by |
| 0086 | Input: synaptics-rmi4: follow the panel | Fix | Touch is part of the display chip and flooded interrupts with the screen off; tested; needs a Signed-off-by |
| 0087 | arm64: dts: msm8996-xiaomi-gemini-lgd: enable touch | Board | Depends on 0086; needs a Signed-off-by |
| 0088 | slimbus: qcom-ngd-ctrl: handle a failed DMA setup | Bug fix | Needs a Signed-off-by |
| 0089 | drm/fb-helper: keep a blanked display off on lastclose | Bug fix | Needs a Signed-off-by |
| 0090 | drm/msm: drop the bandwidth vote while the GPU is off | Power | Needed once 0091 adds votes; needs a Signed-off-by |
| 0091 | arm64: dts: msm8996: add GPU memory bandwidth | Board | Values of the vendor kernel; needs a Signed-off-by |
| 0092 | soc: qcom: add CPR3 for the CPU supply of MSM8996 | New driver | CPU voltages from the fuses of the chip, as the vendor kernel does; needs a DT binding document and a review |
| 0093 | clk: qcom: cpu-8996: keep the cluster awake while the rate changes | Fix | Needs a Signed-off-by |
| 0094 | cpuidle: psci: do not save the CPU for a state that keeps it | Fix | Needs a Signed-off-by |
| 0095 | PCI: qcom: add devices whose link comes up late | Fix | The Wi-Fi card is missing on about 1 boot in 8 because its link comes up after the kernel stops waiting; tested with a link held back on purpose; needs a Signed-off-by |
| 0096 | regulator: qcom_spmi: do not wait on jiffies for the SAW | Bug fix | Needs a Signed-off-by |
| 0097 | ASoC: qdsp6: q6asm-dai: close a stopped stream in prepare | Fix | One capture overrun made that microphone unusable until reboot; fixed on r107 (21 forced overruns); needs a Signed-off-by |
| 0098 | dt-bindings: input: add the header for Qualcomm SPMI haptics (from b15a2e9e8) | Port to 7.4 | Local |
| 0099 | PCI: qcom: late link: 7.4 has no link up interrupt to rely on | Port to 7.4 | Local |
| 0100 | arm64: dts: qcom: msm8996-xiaomi-gemini: leave the crypto engine to the secure world | Port to 7.4 | Local |
| 0101 | arm64: dts: qcom: msm8996: follow the renamed TE pin state | Port to 7.4 | Local |

The r119 patches that 7.4 already contains were removed: the SLIMbus controller and PCM position
backports (0017-0027 of the old series).

Dropped: the PCIe link-retry patch. It was safe but never recovered a natural link
failure (see `docs/bringup-findings.md`).

Kernel config delta against stock pmOS: `CONFIG_QCOM_TSENS=y`,
`CONFIG_ARM_PSCI_CPUIDLE=y`, `CONFIG_CPU_IDLE_GOV_TEO=y`,
`CONFIG_DRM_PANEL_LGD_TD4322=m`, `# CONFIG_FW_LOADER_USER_HELPER_FALLBACK is not set`. For a Thread border router:
`CONFIG_USB_ACM=m`, `CONFIG_IP_SET=m` with all set types, `CONFIG_NETFILTER_XT_SET=m`,
`CONFIG_NETFILTER_XT_TARGET_MARK=m`, `CONFIG_NETFILTER_XT_MATCH_PKTTYPE=m`,
`CONFIG_IPV6_ROUTER_PREF=y`, `CONFIG_IPV6_ROUTE_INFO=y`, `CONFIG_IPV6_MROUTE=y`.

## Building

```
scripts/build.sh            # sync-pmaports + kernel + rootfs + boot image
scripts/check-kernel-config.sh
```

`scripts/sync-pmaports.sh` copies `pmaports/` and `patches/kernel/` into the pinned
pmaports checkout and refreshes the checksums, then copies the APKBUILDs back so the
tracked files always carry the right sums. After changing a patch, run it and commit the
`pmaports/` change with it.

Packages end up in `.build/pmb-work/packages/v26.06/aarch64/`. They are signed with the
local key `pmos@local-6adf4a39` (public half in `pmaports/keys/`). **Back up the private
key** (`.build/pmb-work/config_abuild/`): if it is regenerated, every installed phone stops
trusting new packages. Installed images already carry the public key.

## Verifying a build

1. `scripts/check-kernel-config.sh` – static config checks.
2. RAM boot, no flash: `fastboot boot .build/images/boot.img` on a phone that already holds the
   matching rootfs (the image names the root by UUID).
3. `ssh <phone> 'sh -s' < tests/kernel-smoke.sh` – 20 on-device checks (display, USB, thermal,
   watchdog, idle, charger, Wi-Fi, Bluetooth, GPU node, VPN module). The Wi-Fi PCIe check
   fails on about 1 boot in 8 (known issue); re-run it after a reboot before blaming the kernel.

## Updating a running phone

The phone trusts our key, so a normal `apk` upgrade works. This changes the root
filesystem and stages `/boot/boot.img`; it does not change what the bootloader loads.

Copy the three packages from `.build/pmb-work/packages/v26.06/aarch64/` to the phone and
install them (this path is not yet tested end to end on a real phone):

```
scp linux-postmarketos-qcom-msm8996-*.apk device-xiaomi-gemini-*.apk \
    device-xiaomi-gemini-nonfree-firmware-*.apk <phone>:
ssh <phone> sudo apk add ./linux-postmarketos-qcom-msm8996-*.apk ./device-xiaomi-gemini-*.apk \
    ./device-xiaomi-gemini-nonfree-firmware-*.apk
```

Writing the Android `boot` partition is a separate, explicit step on the phone:

```
sudo gemini-boot-update            # shows image vs partition hashes, writes nothing
sudo gemini-boot-update --yes      # backs up the partition, writes, reads back and compares
sudo reboot
```

`gemini-boot-update` only ever touches `/dev/disk/by-partlabel/boot`, keeps a full backup in
`/var/lib/boot-backup/`, restores it automatically if the read-back differs, and refuses an
image that is not an Android boot image or does not fit the partition.

Note: until the new packages are installed, the `/boot/boot.img` on a phone built before
this change carries the JDI board file and would leave the display dead. Always install
the new packages first and check the dry-run output.

## Rollback

* Boot partition: `sudo gemini-boot-update --restore /var/lib/boot-backup/boot-<stamp>.img --yes`
  from a working system.
* If the phone does not come up: from fastboot, `fastboot flash boot <known-good boot.img>`
  (for example the image you flashed originally).
  `fastboot boot` of a known-good image works without flashing anything.
* Packages: `apk add linux-postmarketos-qcom-msm8996=<old version>` from the cached `.apk`,
  then `gemini-boot-update`.

Never touch `aboot`, `xbl`, `persist`, `modemst`, `fsg` or the GPTs, and never relock the
bootloader.

## Known limits

* Core deep sleep is off (`rootfs-overlay/etc/local.d/deep-sleep.start`). With it on, a CPU sometimes does not
  wake up again and the phone freezes. Cause not found on 6.19.5, not tested on 7.4. It would save about 0.07 W.
* The crypto engine is disabled for gemini (`CRYPTO_DEV_QCE` off, nodes off): upstream marks the driver as broken.
* The motion sensors are off: the QRTR changes of the fork that they need were not carried over.
* `uname -r` is `7.4.0` for every build, so the modules directory does not change between
  kernel builds. A boot partition from one build with modules from another works only because
  the config is the same; always update both together.
* The LG Display board file is the default. A JDI-panel unit needs
  `deviceinfo_dtb="qcom/msm8996-xiaomi-gemini"` in the device package.
* The Wi-Fi PCIe link failure (about 1 boot in 8): `0095` adds the card when its
  link comes up late. Not seen yet on a boot that failed by itself; `wifi-guard` stays.
* The server configuration in `rootfs-overlay/` (services, `battery-mode`, SSH policy) is
  not yet an apk; it is applied when the image is built.
