#!/bin/bash
# Durable Craft build of local kdeconnect-kde (Debug)
ROOT="/Users/dominiklieger/_Apps/kdeconnect-kde"
CRAFTROOT="/Users/dominiklieger/_Apps/CraftRoot"
LOGDIR="${ROOT}/build-macos/logs"
mkdir -p "${LOGDIR}"
LOG="${LOGDIR}/craft-kdeconnect.log"
PID_FILE="${LOGDIR}/craft-kdeconnect.pid"

export CRAFT_PYTHON_BIN="/usr/local/bin/python3"
export PATH="/usr/local/bin:/opt/homebrew/bin:/usr/bin:/bin:/usr/sbin:/sbin"
# craftenv touches PS1; ensure it exists under set -u
PS1="${PS1:-}"
export PS1

set +u
source "${CRAFTROOT}/craft/craftenv.sh"
set -u

cd "${CRAFTROOT}"
echo $$ > "${PID_FILE}"
{
  echo ""
  echo "===== craft build start $(date '+%Y-%m-%d %H:%M:%S %z') pid=$$ ====="
} >> "${LOG}"

set +e
craft kde/applications/kdeconnect-kde >> "${LOG}" 2>&1
RC=$?
set -e

{
  echo "===== craft build end $(date '+%Y-%m-%d %H:%M:%S %z') exit=${RC} ====="
} >> "${LOG}"

if [ "${RC}" -eq 0 ]; then
  "${ROOT}/scripts/macos-debug/finish-install.sh" >> "${LOG}" 2>&1 || true
fi
exit "${RC}"
