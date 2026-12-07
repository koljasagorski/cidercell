#!/usr/bin/env bash
# Stop cidercell: MLX -> VM (clean guest shutdown, forced after a timeout).
#
#   bin/stop.sh            graceful shutdown (up to 60 s, then power off)
#   bin/stop.sh --force    power off immediately
set -euo pipefail
. "$(dirname "$0")/lib.sh"
cc_load_config
need utmctl ssh

FORCE=0
[ "${1:-}" = "--force" ] && FORCE=1
TUNNEL_SOCK="$CC_RUN/tunnel.sock"

# Older versions tunnelled the UI over SSH; close any leftover socket.
if [ -S "$TUNNEL_SOCK" ]; then
  ssh -S "$TUNNEL_SOCK" -O exit cidercell >/dev/null 2>&1 || true
  rm -f "$TUNNEL_SOCK"
fi

"$CC_ROOT/mlx/serve.sh" stop >/dev/null 2>&1 || true

status="$(cc_vm_status)"
if [ "$status" = "started" ] || [ "$status" = "paused" ]; then
  if [ "$FORCE" = 0 ]; then
    info "shutting down the guest"
    cc_ssh "sudo systemctl poweroff" >/dev/null 2>&1 || utmctl stop --request "$VM_NAME" >/dev/null 2>&1 || true
    if ! cc_wait_for 60 sh -c "[ \"\$(utmctl status '$VM_NAME' 2>/dev/null)\" = stopped ]"; then
      warn "guest did not stop within 60 s, powering off"
      FORCE=1
    fi
  fi
  if [ "$FORCE" = 1 ]; then utmctl stop --force "$VM_NAME" >/dev/null 2>&1 || true; fi
  ok "VM stopped"
else
  ok "VM not running ($status)"
fi
rm -f "$CC_RUN/session"
