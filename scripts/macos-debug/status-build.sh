#!/bin/zsh
# Show Craft debug-build progress for kdeconnect-kde

set -euo pipefail

ROOT="$(cd "$(dirname "$0")/../.." && pwd)"
LOG="${ROOT}/build-macos/logs/craft-kdeconnect.log"
PID_FILE="${ROOT}/build-macos/logs/craft-kdeconnect.pid"
CRAFT_APP="/Users/dominiklieger/_Apps/CraftRoot/Applications/KDE/KDE Connect.app"
DEBUG_APP="${ROOT}/build-macos/KDE Connect Debug.app"

echo "=== Craft Build Status ==="
if [[ -f "${PID_FILE}" ]]; then
  PID="$(cat "${PID_FILE}")"
  if kill -0 "${PID}" 2>/dev/null; then
    echo "Status: RUNNING (pid ${PID})"
    ps -p "${PID}" -o etime=,command= 2>/dev/null || true
  else
    echo "Status: process ended (pid ${PID})"
  fi
else
  echo "Status: no pid file"
fi

if [[ -f "${LOG}" ]]; then
  echo ""
  echo "--- last progress lines ---"
  grep -E 'Progress:|Craft all succeeded:|FAILED|error:|kdeconnect-kde' "${LOG}" | tail -20
  echo ""
  echo "Log: ${LOG}"
fi

echo ""
if [[ -d "${CRAFT_APP}" ]]; then
  echo "Craft bundle: ${CRAFT_APP} (vorhanden)"
else
  echo "Craft bundle: noch nicht installiert"
fi
if [[ -d "${DEBUG_APP}" ]]; then
  echo "Debug bundle: ${DEBUG_APP} (vorhanden)"
else
  echo "Debug bundle: noch nicht verlinkt"
fi
