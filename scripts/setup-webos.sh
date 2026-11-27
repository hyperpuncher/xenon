#!/usr/bin/env bash
set -euo pipefail

bash scripts/setup-toolchain.sh
bash scripts/setup-platform.sh
bash scripts/setup-nfs.sh
bash scripts/setup-subtitles.sh
