<!-- SPDX-FileCopyrightText: Chariox contributors -->
<!-- SPDX-License-Identifier: GPL-2.0-only -->

# Wi-Fi driver for the OnePlus 6 (`ath10k_core.ko`)

On this phone the Wi-Fi runs inside the modem. When ath10k takes the Wi-Fi unit down while the phone is still connected to an access point (AP), the modem's firmware can assert and the whole modem restarts: a running call is lost.

| Patch | What the AP does | Before | After |
| --- | --- | --- | --- |
| `0001` | changes its bandwidth | unit down and up while connected | unit stays, only the bandwidth towards the AP changes; 2.4 GHz never offers 40 MHz |
| `0002` | announces another channel | unit down and up while connected | the phone leaves in the normal order and connects again on the new channel |

`0001` also carries mainline commit 487e8a8c3421 (group keys). Mainline has no fix for `0002`.

## Build

`build-module.sh TREE OUT` cross-builds the module and writes the folder for the phone. The build refuses a wrong vermagic. Built modules are never committed.

## Install and the way back

On the phone, as root:

```sh
OUT/wifi-module.sh check      # changes nothing
OUT/wifi-module.sh install    # then restart the phone
OUT/wifi-module.sh proof      # after the restart
```

The way back needs no network and no other file:

```sh
/var/lib/chariox-wifi-driver/kit/wifi-module.sh undo    # then restart the phone
```

`install` keeps the driver that was there, with its checksum, in `/var/lib/chariox-wifi-driver/before`; `undo` checks it and puts it back. It accepts only the kernel's own driver or a build named in `replaces`. The kernel's own file is never touched. A power cut during `undo` leaves a module list that works; run `undo` again.

A new kernel package keeps the name `6.12-sdm845` but not the symbol checksums, and a module in `updates` would still win: no Wi-Fi. `install` therefore writes `/etc/kernel/postinst.d/00-chariox-wifi-driver`. It takes the driver out when a kernel package is installed; the kernel's own one works after the next start. Build this one again for the new kernel.

 Symbol checksums are compared with the phone's own modules first.

## Not covered

- Wi-Fi Direct, or a hotspot that shares the channel with the connection: a bandwidth change still takes the unit down and up as before and can crash the modem.
- `tools/make-release.sh` packs the call-audio modules only. This driver is not in a release; build it with `build-module.sh`.

## Tests

- `test/wifi-module-test.sh NEW BEFORE STOCK`: install, way back, damage, power cuts in `undo`, a new kernel package and proof in a made-up root. It needs about 40 s.
- The same steps across three starts of a virtual machine with the phone's kernel and no network: driver of today, new driver, driver of today again.
- Simulated radio (mac80211_hwsim) with the phone's kernel, 3 kinds of channel announcement, 12 each. Before: the unit goes down while connected in 36 of 36. With the `0002` flag change: in 0 of 36, and the phone connects again each time, after at most 9 s.

The simulation shows the order in mac80211 only. It runs neither ath10k nor the modem's firmware. On the phone a gap of about 3.5 s is expected, not measured.
