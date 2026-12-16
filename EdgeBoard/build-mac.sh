#!/bin/bash
set -eu
cd "$(dirname "$0")"
export PLATFORMIO_CORE_DIR="$PWD/.core"
.venv/bin/pio run -j 6
