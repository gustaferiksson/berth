#!/usr/bin/env bash
# Renders BerthUI views from invented fixtures to PNG in dark and light, without launching the app (docs/DEVELOPING.md).
#   scripts/render-views.sh [output folder]
set -euo pipefail
cd "$(dirname "$0")/.."
OUT="${1:-$PWD/.build-render}"
mkdir -p "$OUT"
OUT="$(cd "$OUT" && pwd)"
BERTH_RENDER_OUT="$OUT" swift test --package-path Packages/BerthUI --quiet
echo "▸ $OUT/berth-render"
