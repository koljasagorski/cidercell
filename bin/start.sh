#!/usr/bin/env bash
# Start cidercell: VM -> SSH -> (MLX) -> USB devices -> tunnel -> ARTEX health -> browser.
#
#   bin/start.sh                 everything, opens http://localhost:8787
#   bin/start.sh --no-browser    do not open the browser
#
# Leftovers of a crashed session (stale tunnel, MLX server, pid files) are cleaned
# up first. Nothing here installs autostart hooks of any kind.
set -euo pipefail
. "$(dirname "$0")/lib.sh"
cc_load_config
need utmctl ssh curl

OPEN_BROWSER=1
[ "${1:-}" = "--no-browser" ] && OPEN_BROWSER=0
mkdir -p "$CC_RUN" "$CC_LOG"
TUNNEL_SOCK="$CC_RUN/tunnel.sock"
UI_URL="http://localhost:$ARTEX_UI_PORT"

# --- 0. clean up after a crash --------------------------------------------
if [ -S "$TUNNEL_SOCK" ]; then
  if ssh -S "$TUNNEL_SOCK" -O check cidercell >/dev/null 2>&1; then
    info "closing tunnel left over from a previous session"
    ssh -S "$TUNNEL_SOCK" -O exit cidercell >/dev/null 2>&1 || true
  fi
  rm -f "$TUNNEL_SOCK"
fi
"$CC_ROOT/mlx/serve.sh" cleanup >/dev/null 2>&1 || true
if lsof -nP -iTCP:"$ARTEX_UI_PORT" -sTCP:LISTEN >/dev/null 2>&1; then
  die "local port $ARTEX_UI_PORT is busy: $(lsof -nP -iTCP:"$ARTEX_UI_PORT" -sTCP:LISTEN | awk 'NR==2 {print $1" pid "$2}')"
fi

# --- 1. VM --------------------------------------------------------------------
case "$(cc_vm_status)" in
  missing) die "VM '$VM_NAME' not found: bin/create-vm.sh" ;;
  started) ok "VM already running" ;;
  *)
    info "starting VM '$VM_NAME'"
    # utmctl may report OSStatus -10004 for --hide although the VM starts fine.
    utmctl start --hide "$VM_NAME" >/dev/null 2>&1 || utmctl start "$VM_NAME" >/dev/null 2>&1 || true
    cc_wait_for 30 sh -c "[ \"\$(utmctl status '$VM_NAME' 2>/dev/null)\" = started ]" \
      || die "VM did not start (open UTM to see why)"
    ok "VM started" ;;
esac
info "waiting for SSH on $MGMT_VM_IP"
cc_wait_for 180 cc_ssh true || die "no SSH to $MGMT_VM_IP after 3 minutes"
ok "SSH up"

# --- 2. optional MLX on the host (bound to the vmnet address only) -----------
if [ "$LLM_BACKEND" = "mlx" ] && [ "$MOD_MLX" = 1 ]; then
  "$CC_ROOT/mlx/serve.sh" start || warn "MLX server did not start; ARTEX will not reach its model"
fi

# --- 3. USB devices -----------------------------------------------------------
for dev in $USB_DEVICES; do
  if utmctl usb connect "$VM_NAME" "$dev" >/dev/null 2>&1; then
    ok "USB $dev connected to the VM"
  else
    warn "USB $dev not connected (plugged in? already attached?)"
  fi
done

# --- 4. tunnel to the ARTEX UI (it listens on the VM's loopback only) --------
ssh -f -N -M -S "$TUNNEL_SOCK" \
  -i "$CC_SSH_KEY" -o IdentitiesOnly=yes -o UserKnownHostsFile="$CC_KNOWN_HOSTS" \
  -o StrictHostKeyChecking=accept-new -o ExitOnForwardFailure=yes \
  -o ServerAliveInterval=15 -o ServerAliveCountMax=3 \
  -L "127.0.0.1:$ARTEX_UI_PORT:127.0.0.1:8787" \
  "$VM_USER@$MGMT_VM_IP"
ok "tunnel $UI_URL -> VM 127.0.0.1:8787"

info "waiting for ARTEX"
if cc_wait_for 180 curl -fsS "$UI_URL/api/health"; then
  ok "ARTEX is up: $UI_URL"
else
  die "ARTEX did not answer; check: ssh into the VM, cd /opt/artex && docker compose logs --tail=120 artex"
fi
date +%s > "$CC_RUN/session"

if [ -s "$CC_SECRETS/artex-setup-token" ] && [ ! -f "$CC_RUN/setup-done" ]; then
  info "first run: the setup token is in $CC_SECRETS/artex-setup-token"
fi
if [ "$OPEN_BROWSER" = 1 ]; then open "$UI_URL" || true; fi
