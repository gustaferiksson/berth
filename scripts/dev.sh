#!/usr/bin/env bash
# Builds Debug incrementally and launches it with hot reload (docs/DEVELOPING.md).
#   scripts/dev.sh [--real] [app arguments…]
# Without --real the app runs as dev.gustaf.berth.dev, so it never touches dev.gustaf.berth defaults.
set -euo pipefail
cd "$(dirname "$0")/.."
ROOT="$PWD"
DERIVED="$ROOT/.build-dev"

BUNDLE_ID=dev.gustaf.berth.dev
if [[ "${1:-}" == --real ]]; then
  BUNDLE_ID=dev.gustaf.berth
  shift
fi

echo "▸ Building the hot reload library…"
swift build --package-path scripts/hot-reload --scratch-path "$DERIVED/hot-reload" -c debug --quiet

echo "▸ Building Debug (log: .build-dev/build.log)…"
if ! CONFIGURATION=Debug DERIVED_DATA="$DERIVED" ./build.sh \
  PRODUCT_BUNDLE_IDENTIFIER="$BUNDLE_ID" \
  CODE_SIGN_IDENTITY=- DEVELOPMENT_TEAM= OTHER_CODE_SIGN_FLAGS= CODE_SIGN_INJECT_BASE_ENTITLEMENTS=YES \
  ENABLE_HARDENED_RUNTIME=NO \
  EMIT_FRONTEND_COMMAND_LINES=YES COMPILATION_CACHE_ENABLE_CACHING=NO SWIFT_TREAT_WARNINGS_AS_ERRORS=NO \
  'OTHER_LDFLAGS=$(inherited) -Xlinker -interposable' >"$DERIVED/build.log" 2>&1; then
  grep -E "error:|BUILD FAILED" "$DERIVED/build.log" || tail -40 "$DERIVED/build.log"
  exit 1
fi

echo "▸ Launching ${BUNDLE_ID}; save a Swift file under Sources to reload"
exec env -i PATH=/usr/bin:/bin NO_CACHING=1 \
  BERTH_HOT_RELOAD="$DERIVED/hot-reload/debug/libBerthHotReload.dylib" \
  INJECTION_DIRECTORIES="$ROOT/Sources,$ROOT/Shared,$ROOT/Packages/BerthCore/Sources,$ROOT/Packages/BerthUI/Sources" \
  "$DERIVED/Build/Products/Debug/Berth.app/Contents/MacOS/Berth" -HotReloadingBuildLogsDir "$DERIVED/Logs/Build/latest" "$@"
