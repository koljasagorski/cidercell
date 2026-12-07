#!/usr/bin/env bash
# Guest-side helpers for cidercell provisioning. Sourced by provision/*.sh (run as root).
# shellcheck disable=SC2034

set -euo pipefail
export DEBIAN_FRONTEND=noninteractive
export NEEDRESTART_MODE=a

CC_PROV_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
CC_STATE=/var/lib/cidercell
CC_ETC=/etc/cidercell
mkdir -p "$CC_STATE" "$CC_ETC"

info() { printf '\033[36m[*]\033[0m %s\n' "$*"; }
ok()   { printf '\033[32m[+]\033[0m %s\n' "$*"; }
warn() { printf '\033[33m[!]\033[0m %s\n' "$*" >&2; }
die()  { printf '\033[31m[x]\033[0m %s\n' "$*" >&2; exit 1; }

[ "$(id -u)" -eq 0 ] || die "run as root (sudo)"

# Settings pushed from the host (bin/provision.sh writes /etc/cidercell/cidercell.env).
if [ -f "$CC_ETC/cidercell.env" ]; then
  # shellcheck source=/dev/null
  . "$CC_ETC/cidercell.env"
fi
CC_USER="${CC_USER:-cider}"
MGMT_SUBNET="${MGMT_SUBNET:-10.13.37.0/24}"
MGMT_HOST_IP="${MGMT_HOST_IP:-10.13.37.1}"
MGMT_VM_IP="${MGMT_VM_IP:-10.13.37.137}"
ARTEX_UI_PORT="${ARTEX_UI_PORT:-8787}"

apt_install() {
  # Install only what is missing, so reruns are fast and quiet.
  local missing=() p
  for p in "$@"; do
    dpkg-query -W -f='${Status}' "$p" 2>/dev/null | grep -q "install ok installed" || missing+=("$p")
  done
  if [ "${#missing[@]}" -gt 0 ]; then
    info "apt install: ${missing[*]}"
    apt-get install -y -q --no-install-recommends "${missing[@]}"
  fi
}

apt_refresh() {
  # At most one apt update per 30 minutes.
  local stamp="$CC_STATE/apt-updated"
  if [ ! -f "$stamp" ] || [ -n "$(find "$stamp" -mmin +30)" ]; then
    apt-get update -q
    touch "$stamp"
  fi
}

# Exit code that tells bin/provision.sh to reboot the VM and run again.
CC_REBOOT_RC=100
