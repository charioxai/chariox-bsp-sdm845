#!/usr/bin/env bash
# SPDX-FileCopyrightText: Chariox contributors
# SPDX-License-Identifier: GPL-2.0-only
# Licence check of the public BSP: every file is GPL-2.0-only and every file that can carry comments says so.
set -euo pipefail
here=$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")/.." && pwd)
exec python3 -I "$here/tools/check_licences.py" --policy bsp --repo "$here"
