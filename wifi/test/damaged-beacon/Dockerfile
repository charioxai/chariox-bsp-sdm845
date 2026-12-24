# SPDX-FileCopyrightText: Chariox contributors
# SPDX-License-Identifier: GPL-2.0-only
FROM debian:bookworm
RUN dpkg --add-architecture arm64 && apt-get update -qq && apt-get install -y -qq --no-install-recommends make patch gcc-aarch64-linux-gnu bc bison flex libelf1 libssl3 openssl kmod python3-minimal cpio e2fsprogs qemu-system-arm >/dev/null
# the programs of the test machine, only unpacked
RUN mkdir -p /arm/deb && apt-get install -y -qq --no-install-recommends --download-only -o Dir::State::status=/dev/null -o Dir::Cache::archives=/arm/deb/ -o APT::Architecture=arm64 -o APT::Architectures::=arm64 busybox-static bash hostapd wpasupplicant iw iproute2 kmod >/dev/null
