#!/bin/bash
# Start replaced /Applications/KDE Connect.app (Craft Debug build) with continuous logs.
# Double-click alone is NOT enough: this app needs CraftRoot libs + QT_LOGGING_RULES.

set -euo pipefail

ROOT="$(cd "$(dirname "$0")/../.." && pwd)"
CRAFTROOT="/Users/dominiklieger/_Apps/CraftRoot"
LOG_DIR="${HOME}/Library/Logs"
LOG_FILE="${LOG_DIR}/kdeconnect-debug.log"
PID_FILE="${LOG_DIR}/kdeconnect-debug.pid"

BUNDLE="/Applications/KDE Connect.app"
if [[ "${1:-}" == "--bundle" && -n "${2:-}" ]]; then
  BUNDLE="$2"
  shift 2
fi

BIN="${BUNDLE}/Contents/MacOS/KDE Connect"
if [[ ! -x "${BIN}" ]]; then
  echo "Binary fehlt: ${BIN}" >&2
  exit 1
fi

mkdir -p "${LOG_DIR}" "${CRAFTROOT}/lib"

# Ensure core lib is visible under CraftRoot/lib (absolute install names)
APP_FW="${BUNDLE}/Contents/Frameworks"
if [[ -d "${APP_FW}" ]]; then
  shopt -s nullglob
  for f in "${APP_FW}"/libkdeconnect*.dylib; do
    ln -sfn "${f}" "${CRAFTROOT}/lib/$(basename "${f}")"
  done
  shopt -u nullglob
fi

# Stop previous instances of this app
if pgrep -qf "${BUNDLE}/Contents/MacOS/"; then
  echo "Beende laufende Instanz ..."
  osascript -e 'tell application "KDE Connect" to quit' 2>/dev/null || true
  sleep 1
  pkill -f "${BUNDLE}/Contents/MacOS/" 2>/dev/null || true
  sleep 1
fi
if [[ -f "${PID_FILE}" ]]; then
  OLD_PID="$(cat "${PID_FILE}" 2>/dev/null || true)"
  if [[ -n "${OLD_PID}" ]] && kill -0 "${OLD_PID}" 2>/dev/null; then
    kill "${OLD_PID}" 2>/dev/null || true
    sleep 1
  fi
  rm -f "${PID_FILE}"
fi

# Orphan private dbus-daemons from prior quits (PPID 1) block clean relaunch / leave stale sockets.
if pgrep -qf "${CRAFTROOT}/bin/dbus-daemon"; then
  echo "Beende verwaiste Craft dbus-daemon Prozesse ..."
  pkill -f "${CRAFTROOT}/bin/dbus-daemon" 2>/dev/null || true
  sleep 1
fi

# Craft runtime env
export CRAFT_PYTHON_BIN="${CRAFT_PYTHON_BIN:-/usr/local/bin/python3}"
export PATH="/usr/local/bin:/opt/homebrew/bin:/usr/bin:/bin:/usr/sbin:/sbin:${PATH:-}"
PS1="${PS1:-}"
set +u
# shellcheck disable=SC1091
source "${CRAFTROOT}/craft/craftenv.sh"
set -u

# Explicit for dbushelper (Finder/Dock often lack these; script must always set them)
export craftRoot="${craftRoot:-${CRAFTROOT}/craft}"
export KDEROOT="${KDEROOT:-${CRAFTROOT}}"

export DYLD_LIBRARY_PATH="${CRAFTROOT}/lib:${APP_FW}:${DYLD_LIBRARY_PATH:-}"
export DYLD_FRAMEWORK_PATH="${CRAFTROOT}/lib:${DYLD_FRAMEWORK_PATH:-}"
export QT_PLUGIN_PATH="${CRAFTROOT}/plugins:${QT_PLUGIN_PATH:-}"
export QML2_IMPORT_PATH="${CRAFTROOT}/qml:${QML2_IMPORT_PATH:-}"
export QML_IMPORT_PATH="${CRAFTROOT}/qml:${QML_IMPORT_PATH:-}"
export XDG_DATA_DIRS="${CRAFTROOT}/share:${XDG_DATA_DIRS:-/usr/local/share:/usr/share}"
export XDG_CONFIG_DIRS="${CRAFTROOT}/etc/xdg:${XDG_CONFIG_DIRS:-/etc/xdg}"

export QT_LOGGING_RULES='*.debug=false;qt.qpa.*=false;kdeconnect.*.debug=true;kdeconnect.core.debug=true;kdeconnect.plugin.*.debug=true;qt.network.ssl.debug=true'
export QT_MESSAGE_PATTERN='[%{time yyyy-MM-dd hh:mm:ss.zzz}] [%{if-debug}D%{endif}%{if-info}I%{endif}%{if-warning}W%{endif}%{if-critical}C%{endif}%{if-fatal}F%{endif}] %{category}: %{message}'
export NSAppSleepDisabled=YES

# Let the app start its private dbus cleanly (craftenv / leftovers break sessionBus())
unset DBUS_SESSION_BUS_ADDRESS || true
unset DBUS_LAUNCHD_SESSION_BUS_SOCKET || true
launchctl unsetenv DBUS_LAUNCHD_SESSION_BUS_SOCKET 2>/dev/null || true
rm -f /tmp/private_dbus_address

{
  echo ""
  echo "===== KDE Connect debug start $(date '+%Y-%m-%d %H:%M:%S %z') ====="
  echo "bundle=${BUNDLE}"
  echo "binary=${BIN}"
  echo "craftroot=${CRAFTROOT}"
  echo "QT_LOGGING_RULES=${QT_LOGGING_RULES}"
  echo "user=$(id -un) host=$(hostname)"
  sw_vers 2>/dev/null || true
  echo "====="
} >> "${LOG_FILE}"

echo "Starte: ${BIN}"
echo "Logs:   ${LOG_FILE}"
echo "Live:   tail -f \"${LOG_FILE}\""
echo "Hinweis: Menueleisten-App (kein Dock-Icon). Pruefen: Activity Monitor / Port 1716."

# Double-fork so the process is not tied to this shell/session.
# Env vars (Craft, QT_LOGGING_RULES, DYLD_*) are inherited before exec.
DETACH="${ROOT}/scripts/macos-debug/detach-exec.py"
python3 "${DETACH}" "${LOG_FILE}" "${BIN}" "$@" >/dev/null
sleep 0.5
REAL_PID="$(ps aux | awk 'index($0, "/Applications/KDE Connect.app/Contents/MacOS/KDE Connect") && $0 !~ /(awk|detach-exec|run-kdeconnect|dbus-daemon)/ {print $2; exit}')"
if [[ -z "${REAL_PID}" ]]; then
  echo "Start fehlgeschlagen - siehe ${LOG_FILE}" >&2
  exit 1
fi
echo "${REAL_PID}" > "${PID_FILE}"
echo "pid=$(cat "${PID_FILE}")"
