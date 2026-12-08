#!/bin/zsh
# After successful Craft build: expose a separate Debug.app under build-macos/

set -euo pipefail

ROOT="$(cd "$(dirname "$0")/../.." && pwd)"
CRAFT_APP="/Users/dominiklieger/_Apps/CraftRoot/Applications/KDE/KDE Connect.app"
DEBUG_APP="${ROOT}/build-macos/KDE Connect Debug.app"
LOG_DIR="${ROOT}/build-macos/logs"

if [[ ! -d "${CRAFT_APP}" ]]; then
  echo "Craft-App fehlt: ${CRAFT_APP}" >&2
  echo "Zuerst muss 'craft kde/applications/kdeconnect-kde' erfolgreich durchlaufen." >&2
  exit 1
fi

mkdir -p "${ROOT}/build-macos"
rm -rf "${DEBUG_APP}"
# Symlink keeps updates from Craft without copying hundreds of MB
ln -s "${CRAFT_APP}" "${DEBUG_APP}"

# Marker file with build info
{
  echo "created=$(date '+%Y-%m-%d %H:%M:%S %z')"
  echo "craft_bundle=${CRAFT_APP}"
  echo "debug_bundle=${DEBUG_APP}"
  echo "srcDir=/Users/dominiklieger/_Apps/kdeconnect-kde"
  echo "buildType=Debug"
  /usr/libexec/PlistBuddy -c 'Print :CFBundleShortVersionString' "${CRAFT_APP}/Contents/Info.plist" 2>/dev/null | sed 's/^/version=/' || true
} > "${LOG_DIR}/debug-bundle.info"

echo "Debug-Bundle bereit:"
echo "  ${DEBUG_APP}"
echo "Starten mit:"
echo "  ${ROOT}/scripts/macos-debug/run-kdeconnect-debug.sh"
