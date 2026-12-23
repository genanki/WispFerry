#!/bin/bash
# SPDX-License-Identifier: PolyForm-Noncommercial-1.0.0
# Run make build first. No account or signing identity is required.
set -euo pipefail
cd -P "$(dirname "$0")/.."
umask 022
exec /usr/bin/python3 -I -B Packaging/package.py
