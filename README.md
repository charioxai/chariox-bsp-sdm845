<!-- SPDX-FileCopyrightText: Chariox contributors -->
<!-- SPDX-License-Identifier: GPL-2.0-only -->

# chariox-bsp-sdm845

The public board support material for Chariox phones on the Qualcomm SDM845 (first device: OnePlus 6,
"enchilada", Mobian kernel `linux-image-6.12-sdm845`). Everything here is licensed **GPL-2.0-only** (see
`LICENSE`; `calls-4g/` carries one GPL-2.0-or-later program), because it changes or builds Linux kernel code.

Chariox itself (the kernel, clients, generic Linux phone code) is in the open source repository
`charioxai/chariox`. The device pack that turns a OnePlus 6 into a Chariox phone is in a separate repository; it
uses the modules published here and never contains GPL code.

## What is in it

| Path | What |
| --- | --- |
| `call-audio/patches/0001..0007` | Linux kernel patches on Mobian `qcom-linux` tag `mobian/sdm845-6.12.49-1`: APR service lifetime, q6 AFE pseudo ports, q6cvs/q6voice in-call record and playback, sdm845 voice back ends, two wcd934x fixes. They let the phone's own software hear and speak into a cellular call. |
| `call-audio/build-modules.sh` | Builds the patched sound modules on the phone for its exact kernel build (writes `.ko`, `MANIFEST`, `SHA256SUMS`). |
| `call-audio/call-audio-modules.sh` | Installs or removes those modules on the phone (refuses a different kernel build). |
| `call-audio/gen-symvers.py` | Rebuilds `Module.symvers` for out-of-tree module builds. |
| `call-audio/test/` | Live call-audio test on the phone and its prompt generator (espeak-ng at test time only). |
| `charger/` | PMI8998 charger driver fix (JEITA warm limit, charge inhibit, USB-C current, health report): patch, cross build, install/rollback, tests. Not yet released to phones (held rows 1399/1119). |
| `calls-4g/` | `81voltd` 1.2.0 (by Richard Acayan, GPL-2.0-or-later, source included) with `only-ims.patch`: it answers the modem's request for the connection that carries calls over 4G and refuses every other one, so emergency calls stay on the ordinary network. `build.sh --out DIR` builds it for the phone image, `build.sh --test` tests it. |
| `tools/check-licences.sh` | Proves every file is GPL-2.0-only (81voltd: -or-later) and carries its SPDX lines. |
| `tools/make-release.sh` | Builds a release: the modules for one phone kernel plus the complete source of the same commit. |

Device tree, firmware recipes, ambient light, rotation and suspend work are reserved for later; there are none yet.

## Releases (the GPL source offer)

Each tag `vX.Y.Z` publishes two files and their checksums:

- `chariox-bsp-sdm845-vX.Y.Z-call-audio-modules.tar.xz`: the built modules, their `MANIFEST` (kernel release,
  build string, vermagic, patches) and `SHA256SUMS`, this licence, and `BSP_RELEASE` naming the commit;
- `chariox-bsp-sdm845-vX.Y.Z-source.tar.xz`: the complete corresponding source of that commit.

The phone image build pins one tag and its commit and verifies the module checksums before it packs them.

## History

The call-audio files come from the open source `charioxai/chariox` repository (`devices/oneplus6/call-audio/`, commit
`b8f9cdc9e0185a973a92d72155dd618e4e628013`); the charger fix was developed alongside it and had not been published
before.
