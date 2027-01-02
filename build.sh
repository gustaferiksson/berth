#!/usr/bin/env bash
# Build Berth.app into ./dist. Ad-hoc signed unless .env sets a team identity.
# Requires: Xcode, xcodegen (brew install xcodegen).
set -euo pipefail
cd "$(dirname "$0")"

if [[ -f .env ]]; then
  set -a
  source ./.env
  set +a
fi

CONFIGURATION="${CONFIGURATION:-Release}"
DERIVED_DATA="${DERIVED_DATA:-.build}"
PERF_ARGS=()
if [[ -n "${PERF:-}" ]]; then
  CONFIGURATION=Release
  CODE_SIGN_IDENTITY=-
  DERIVED_DATA=.build-perf
  PERF_ARGS=( SWIFT_ACTIVE_COMPILATION_CONDITIONS=DEBUG ENABLE_DEBUG_DYLIB=NO ENABLE_HARDENED_RUNTIME=NO STRIP_INSTALLED_PRODUCT=NO COPY_PHASE_STRIP=NO )
fi
SIGN_ID="${CODE_SIGN_IDENTITY:--}"
SIGN_ARGS=( "CODE_SIGN_IDENTITY=${SIGN_ID}" )
if [[ "$SIGN_ID" != "-" ]]; then
  SIGN_ARGS+=( "CODE_SIGN_STYLE=Manual" "DEVELOPMENT_TEAM=${DEVELOPMENT_TEAM:?set DEVELOPMENT_TEAM in .env}" "CODE_SIGN_INJECT_BASE_ENTITLEMENTS=NO" )
  # Notarization needs a secure timestamp; Debug skips the round trip to Apple on every re-sign.
  [[ "$CONFIGURATION" == "Release" ]] && SIGN_ARGS+=( "OTHER_CODE_SIGN_FLAGS=--timestamp" )
fi

MARKETING_VERSION="${MARKETING_VERSION:-$(git describe --tags --always --dirty 2>/dev/null || echo dev)-local}"
SIGN_ARGS+=( "MARKETING_VERSION=${MARKETING_VERSION}" )
[[ -n "${CURRENT_PROJECT_VERSION:-}" ]] && SIGN_ARGS+=( "CURRENT_PROJECT_VERSION=${CURRENT_PROJECT_VERSION}" )

echo "▸ Generating Xcode project…"
xcodegen generate --quiet

CACHE_ROOT="${BERTH_BUILD_CACHE:-$HOME/Library/Caches/dev.gustaf.berth.build}"
mkdir -p "$CACHE_ROOT/SourcePackages" "$CACHE_ROOT/CAS"

# Concurrent resolves into one checkout corrupt it, so they take turns.
LOCK="$CACHE_ROOT/resolve.lock"
until mkdir "$LOCK" 2>/dev/null; do
  [[ -n "$(find "$LOCK" -maxdepth 0 -mmin +10)" ]] && rmdir "$LOCK" 2>/dev/null
  sleep 1
done
trap 'rmdir "$LOCK" 2>/dev/null || true' EXIT
xcodebuild -resolvePackageDependencies -project Berth.xcodeproj -scheme Berth \
  -clonedSourcePackagesDirPath "$CACHE_ROOT/SourcePackages" -skipPackagePluginValidation -skipMacroValidation -quiet
rmdir "$LOCK"
trap - EXIT

echo "▸ Building (${CONFIGURATION})…  signing identity: ${SIGN_ID}"
xcodebuild \
  -project Berth.xcodeproj \
  -scheme Berth \
  -configuration "${CONFIGURATION}" \
  -derivedDataPath "$DERIVED_DATA" \
  -clonedSourcePackagesDirPath "$CACHE_ROOT/SourcePackages" \
  -destination 'platform=macOS,arch=arm64' \
  -skipPackagePluginValidation \
  -skipMacroValidation \
  -disableAutomaticPackageResolution \
  -quiet \
  "${SIGN_ARGS[@]}" \
  ${PERF_ARGS[@]+"${PERF_ARGS[@]}"} \
  ONLY_ACTIVE_ARCH=YES \
  COMPILER_INDEX_STORE_ENABLE=NO \
  COMPILATION_CACHE_ENABLE_CACHING="$([[ -n "${CI:-}" ]] && echo NO || echo YES)" \
  COMPILATION_CACHE_CAS_PATH="$CACHE_ROOT/CAS" \
  COMPILATION_CACHE_LIMIT_SIZE=8589934592 \
  "$@" \
  build

[[ "$CONFIGURATION" != "Release" || -n "${PERF:-}" ]] && exit 0
mkdir -p dist
rm -rf dist/Berth.app
cp -R .build/Build/Products/Release/Berth.app dist/Berth.app

echo "✅ Built dist/Berth.app"
[[ "$SIGN_ID" != "-" ]] && echo "   Notarize: ./notarize.sh"
echo "   Launch: open dist/Berth.app"
echo "   Test:   swift test --package-path Packages/BerthCore"
