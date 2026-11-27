#!/usr/bin/env bash
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
PROJECT_DIR="$(cd "${SCRIPT_DIR}/.." && pwd)"
cd "${PROJECT_DIR}"

APP_NAME="${APP_NAME:-Macool}"
BIN_NAME="${BIN_NAME:-Macool}"
BUNDLE_ID="${BUNDLE_ID:-io.github.ximmmi.macool}"
VERSION="${VERSION:-1.0.0}"
BUILD_NUMBER="${BUILD_NUMBER:-1}"
SIGNING_IDENTITY="${SIGNING_IDENTITY:--}"
SWIFT_BUILD_FLAGS="${SWIFT_BUILD_FLAGS:-}"

APP_BUNDLE="${PROJECT_DIR}/build/${APP_NAME}.app"
CONTENTS_DIR="${APP_BUNDLE}/Contents"
MACOS_DIR="${CONTENTS_DIR}/MacOS"
RESOURCES_DIR="${CONTENTS_DIR}/Resources"
SDK_VER="$(xcrun --show-sdk-version)"

BUILD_ARGS=(-c release)
if [[ -n "${SWIFT_BUILD_FLAGS}" ]]; then
    # shellcheck disable=SC2206
    BUILD_ARGS+=(${SWIFT_BUILD_FLAGS})
fi

echo "==> Building ${BIN_NAME} v${VERSION} (${BUILD_NUMBER}) (release, minos=14.0, sdk=${SDK_VER})..."
swift build "${BUILD_ARGS[@]}" \
    -Xlinker -platform_version -Xlinker macos -Xlinker 14.0 -Xlinker "${SDK_VER}"

BIN_DIR="$(swift build "${BUILD_ARGS[@]}" --show-bin-path)"
BIN_PATH="${BIN_DIR}/${BIN_NAME}"
if [[ ! -x "${BIN_PATH}" ]]; then
    echo "ERROR: Built binary not found at ${BIN_PATH}" >&2
    exit 1
fi

echo "==> Verifying Mach-O LC_BUILD_VERSION..."
otool -l "${BIN_PATH}" | grep -A4 LC_BUILD_VERSION || true

echo "==> Assembling ${APP_BUNDLE}..."
rm -rf "${APP_BUNDLE}"
mkdir -p "${MACOS_DIR}" "${RESOURCES_DIR}"

cp "${BIN_PATH}" "${MACOS_DIR}/${BIN_NAME}"
chmod +x "${MACOS_DIR}/${BIN_NAME}"
cp "${PROJECT_DIR}/Resources/Info.plist" "${CONTENTS_DIR}/Info.plist"
printf 'APPL????' > "${CONTENTS_DIR}/PkgInfo"

# Inject version, build number, executable, display name, and bundle identifier cleanly
PLIST="${CONTENTS_DIR}/Info.plist"
/usr/libexec/PlistBuddy -c "Set :CFBundleExecutable ${BIN_NAME}" "${PLIST}"
/usr/libexec/PlistBuddy -c "Set :CFBundleIdentifier ${BUNDLE_ID}" "${PLIST}"
/usr/libexec/PlistBuddy -c "Set :CFBundleName ${APP_NAME}" "${PLIST}"
/usr/libexec/PlistBuddy -c "Set :CFBundleDisplayName ${APP_NAME}" "${PLIST}"
/usr/libexec/PlistBuddy -c "Set :CFBundleShortVersionString ${VERSION}" "${PLIST}"
/usr/libexec/PlistBuddy -c "Set :CFBundleVersion ${BUILD_NUMBER}" "${PLIST}"

if [[ -f "${PROJECT_DIR}/Resources/AppIcon.icns" ]]; then
    cp "${PROJECT_DIR}/Resources/AppIcon.icns" "${RESOURCES_DIR}/AppIcon.icns"
fi

# Embed any SwiftPM resource bundle(s) if present
shopt -s nullglob
for res_bundle in "${BIN_DIR}"/*.bundle; do
    echo "==> Embedding SwiftPM resource bundle: $(basename "${res_bundle}")"
    cp -R "${res_bundle}" "${RESOURCES_DIR}/"
done
shopt -u nullglob

echo "==> Signing ${APP_BUNDLE} (identity=${SIGNING_IDENTITY})..."
if [[ "${SIGNING_IDENTITY}" == "-" ]]; then
    codesign --force --deep --sign - \
        --requirements "=designated => identifier \"${BUNDLE_ID}\"" \
        "${APP_BUNDLE}"
else
    codesign --force --deep --options runtime --timestamp \
        --sign "${SIGNING_IDENTITY}" \
        "${APP_BUNDLE}"
fi

echo "==> Verifying signature..."
codesign --verify --deep --strict "${APP_BUNDLE}"
codesign -d -r - "${APP_BUNDLE}" 2>&1 || true

echo "==> Done! App bundle ready at: ${APP_BUNDLE}"
echo "    Launch with: open \"${APP_BUNDLE}\""
