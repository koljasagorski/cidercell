#!/usr/bin/env bash
# Shared helpers for cidercell host scripts. Source it, do not run it.
# shellcheck disable=SC2034  # variables are consumed by the sourcing scripts

CC_ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"

if [ -t 1 ]; then
  _c() { printf '\033[%sm' "$1"; }
else
  _c() { :; }
fi
info() { printf '%s[*]%s %s\n' "$(_c 36)" "$(_c 0)" "$*"; }
ok()   { printf '%s[+]%s %s\n' "$(_c 32)" "$(_c 0)" "$*"; }
warn() { printf '%s[!]%s %s\n' "$(_c 33)" "$(_c 0)" "$*" >&2; }
die()  { printf '%s[x]%s %s\n' "$(_c 31)" "$(_c 0)" "$*" >&2; exit 1; }

need() {
  local c
  for c in "$@"; do
    command -v "$c" >/dev/null 2>&1 || die "missing dependency: $c"
  done
}

# Defaults first, then cidercell.conf.example values are mirrored here so the
# scripts work without any config file. cidercell.conf overrides them.
cc_load_config() {
  VM_NAME="cidercell"; VM_RAM_MB=8192; VM_CPUS=4; VM_DISK_GB=64
  VM_USER="cider"; VM_HOSTNAME="cidercell"
  VM_HOME="$HOME/VMs/cidercell"; KALI_RELEASE="2026.3"
  MGMT_SUBNET="10.13.37.0/24"; MGMT_HOST_IP="10.13.37.1"; MGMT_VM_IP="10.13.37.137"
  MGMT_DHCP_END="10.13.37.127"; MGMT_MAC="02:c1:de:ce:11:01"
  USB_SHARE_SLOTS=3; USB_DEVICES=""
  ARTEX_REPO="https://github.com/BaaRai/ARTEX.git"; ARTEX_REF="v0.7.1"
  ARTEX_COMMIT="6479ed70f339057118e32b93df238850eed658b7"; ARTEX_UI_PORT=8787
  LLM_BACKEND="cloud"; MLX_PORT=8080; MLX_MODEL="mlx-community/Qwen3-8B-4bit"
  MOD_WEB=1; MOD_AD=1; MOD_WIFI=1; MOD_CREDS=1; MOD_SECRETS=1; MOD_MLX=0; MOD_KRITIS_REPORTING=0
  MOD_WORKER_PLUS=1; MOD_RAWOPS=0; WIFI_REGDOM="DE"; WIFI_RTL88XXAU_DKMS=0
  if [ -f "$CC_ROOT/cidercell.conf" ]; then
    # shellcheck source=/dev/null
    . "$CC_ROOT/cidercell.conf"
  fi
  KALI_DIR="${KALI_DIR:-$HOME/VMs/kali-$KALI_RELEASE}"
  CC_SSH_KEY="$VM_HOME/ssh/id_ed25519"
  CC_KNOWN_HOSTS="$VM_HOME/ssh/known_hosts"
  CC_RUN="$VM_HOME/run"
  CC_LOG="$VM_HOME/logs"
  CC_SECRETS="$VM_HOME/secrets"
}

# SSH into the VM with the dedicated key. Extra args are passed to ssh.
cc_ssh() {
  ssh -i "$CC_SSH_KEY" \
      -o IdentitiesOnly=yes \
      -o UserKnownHostsFile="$CC_KNOWN_HOSTS" \
      -o StrictHostKeyChecking=accept-new \
      -o ConnectTimeout=5 \
      -o ServerAliveInterval=15 \
      "$VM_USER@$MGMT_VM_IP" "$@"
}

cc_scp() {
  scp -q -i "$CC_SSH_KEY" -o IdentitiesOnly=yes \
      -o UserKnownHostsFile="$CC_KNOWN_HOSTS" -o StrictHostKeyChecking=accept-new "$@"
}

# VM state as reported by utmctl: started, stopped, paused, ... or "missing".
cc_vm_status() {
  utmctl status "$VM_NAME" 2>/dev/null || echo missing
}

# Wait until a command succeeds, up to $1 seconds.
cc_wait_for() {
  local timeout="$1"; shift
  local start=$SECONDS
  until "$@" >/dev/null 2>&1; do
    if (( SECONDS - start >= timeout )); then return 1; fi
    sleep 2
  done
}
