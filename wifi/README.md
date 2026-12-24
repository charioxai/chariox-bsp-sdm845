<!-- SPDX-FileCopyrightText: Chariox contributors -->
<!-- SPDX-License-Identifier: GPL-2.0-only -->

# Wi-Fi modules for the OnePlus 6 (`ath10k_core.ko`, `mac80211.ko`)

On this phone the Wi-Fi runs inside the modem. When ath10k takes the Wi-Fi unit down while the phone is still connected to an access point (AP), the modem's firmware can assert and the whole modem restarts: a running call is lost.

| Patch | What the AP does | Before | After |
| --- | --- | --- | --- |
| `0001` | changes its bandwidth | unit down and up while connected | unit stays, only the bandwidth towards the AP changes; 2.4 GHz never offers 40 MHz |
| `0002` | announces another channel | unit down and up while connected | the phone leaves in the normal order and connects again on the new channel |
| `0003` | gets wider than it was at connection time | (after `0001`) unit stays narrow and, from reading, cannot receive wide frames | the phone leaves in the normal order and connects again with the new width |
| `0004` | anything that makes the phone leave or change the AP | the driver waits 3 s for an answer about the deleted pairwise key that the firmware never gives | the key is overwritten, like the group key since 487e8a8c3421 |

`0001` also carries mainline commit 487e8a8c3421 (group keys). Mainline has no fix for `0002`.

## Damaged beacons (`mac80211/`)

One AP sends beacons in which the two VHT elements start one byte too early, in the place of the last byte of the extended capabilities, on 2.4 and on 5 GHz; its probe responses are whole. The driver passes frames on as they come. The VHT elements are then read one byte off and not found. mac80211 notes that the last element does not end with the frame ("corrupt beacon"), and still took the missing elements for a change from VHT to HT: every move to 5 GHz ended at the first beacon.

`mac80211/0001` keeps the connection as it is when a beacon cannot be read to its end. A whole beacon without VHT is believed at once, as before. Mainline has no fix for this (December 2026).

## Build

`build-module.sh TREE OUT` cross-builds `ath10k_core.ko` and `mac80211.ko` and writes the folder for the phone. The build refuses a wrong vermagic. Built modules are never committed.

## Install and the way back

On the phone, as root:

```sh
OUT/wifi-module.sh check      # changes nothing
OUT/wifi-module.sh install    # then restart the phone
OUT/wifi-module.sh proof      # after the restart: the loaded modules are these, by build identity
```

The way back needs no network and no other file:

```sh
/var/lib/chariox-wifi-driver/kit/wifi-module.sh undo    # then restart the phone
```

**The start after `install` is a trial**, because without Wi-Fi the phone cannot be reached. After one minute of Wi-Fi with an address and while no call is on, the phone starts its connection anew once by itself, so that it leaves the access point: only that uses the change `0004`. The modules stay when it then has Wi-Fi for another minute, the modem has not crashed and the proof is good. Otherwise, or after 5 minutes without Wi-Fi, the phone goes back and restarts once by itself, after a call that is running. When ModemManager does not answer, nobody can say whether there is a call, and the restart waits; the log says so. When ModemManager finds no modem for a minute or two, as after a crash of the modem, there can be no call. If two starts come to no decision (a crash while loading), the third goes back before the modules load. The two units of the trial are gone afterwards; `/var/lib/chariox-wifi-driver/trial.log` says what happened. A phone that is away from its Wi-Fi at that start goes back too: install again.

`install` keeps the modules that were there, with their checksums, in `/var/lib/chariox-wifi-driver/before`; `undo` checks them and puts them back, or uses the kernel's own one where there was none. It accepts only the kernel's own modules or a build named in `replaces`. The kernel's own files and other modules in `updates` are never touched. A power cut leaves a module list that works; run the same command again.

A new kernel package keeps the name `6.12-sdm845` but not the symbol checksums, and a module in `updates` would still win: no Wi-Fi. `install` therefore writes `/etc/kernel/postinst.d/00-chariox-wifi-driver`. It takes the modules out when a kernel package is installed; the kernel's own ones work after the next start. Build these again for the new kernel.

Symbol checksums are compared with the phone's own modules first.

## Not covered

- Wi-Fi Direct, or a hotspot that shares the channel with the connection: a bandwidth change still takes the unit down and up as before and can crash the modem.
- `tools/make-release.sh` packs the call-audio modules only. This driver is not in a release; build it with `build-module.sh`.

## Tests

- `test/damaged-beacon/run.sh TREE KERNEL OUT` (in the container of its `Dockerfile`, about 5 minutes): simulated radios with the phone's kernel and that same damage, `mac80211` before and after the patch. Single damaged beacons, 100 in a row, joining while every beacon is damaged: before, the connection is lost in all three; after, never. Whole beacons without VHT: both leave the AP. All 146 exported symbol checksums are unchanged.
- `0004` is built, not tried: no simulation runs the modem's firmware. Only the phone can show that the 3 s are gone.
- `test/wifi-module-test.sh NEW BEFORE STOCK`: install, trial start, way back, damage, power cuts at every step, a new kernel package and proof in a made-up root. It needs about 2 minutes.
- The same installer together with the one of the call sound modules, in both orders and across a kernel package: each leaves the other's modules alone.
- Real restarts of a virtual machine with the phone's kernel and a simulated radio. With an access point: Wi-Fi comes back by itself, the trial ends as good, and the way back restores every module. Without one: it goes back and restarts once, not again. Two crashes while starting: the next start runs the modules of before.
- Simulated radio (mac80211_hwsim) with the phone's kernel, 3 kinds of channel announcement, 12 each. Before: the unit goes down while connected in 36 of 36. With the `0002` flag change: in 0 of 36, and the phone connects again each time, after at most 9 s.
- The same radio, AP 20 or 40 MHz wide at connection time and 80 MHz later. Without `0003` the unit stayed narrower than the AP in 8 of 8; with it in 0 of 8, left in the normal order each time, connected again after at most 4 s, and not left again when the AP went narrow and wide once more. Lost frames were not shown: the simulated AP never sent wide ones.

The simulation shows the order in mac80211 only. It runs neither ath10k nor the modem's firmware. On the phone a gap of about 3.5 s is expected, not measured.
