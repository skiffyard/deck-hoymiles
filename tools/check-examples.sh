#!/usr/bin/env bash
# SPDX-License-Identifier: LGPL-3.0-only
# SPDX-FileCopyrightText: Copyright (C) 2026 mplx <mplx@jennifer-lang.dev>
#
# hoymiles overrides the shared example runner.
#
# Every example talks to a real DTU on the local network, so running them in
# CI would fail on an address that is not there. What CI can check is that each
# one still parses against the current language and the deck's surface, which
# catches an example left behind by a rename; `jennifer lint` in the test
# workflow reaches undefined calls too.
#
# Usage: tools/check-examples.sh
set -euo pipefail
cd "$(dirname "$0")/.."
exec env EXAMPLES_SKIP_RUN=1 tools/check-examples-shared.sh
