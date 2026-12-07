#!/usr/bin/env bash
# Provision the running VM over SSH: copy provision/ into the guest, push the settings
# from cidercell.conf, run the steps, reboot when a step asks for it (exit 100) and
# continue. Safe to rerun at any time.
#
#   bin/provision.sh              all steps
#   bin/provision.sh 30-artex     only these steps
#   bin/provision.sh --verify     only the smoke test (provision/verify.sh)
set -euo pipefail
. "$(dirname "$0")/lib.sh"
cc_load_config
need ssh scp

[ "$(cc_vm_status)" = "started" ] || die "VM '$VM_NAME' is not running (bin/start.sh)"
cc_wait_for 120 cc_ssh true || die "no SSH to $MGMT_VM_IP"

REMOTE_DIR="/home/$VM_USER/cidercell-provision"
mkdir -p "$CC_LOG"

push() {
  cc_ssh "rm -rf '$REMOTE_DIR' && mkdir -p '$REMOTE_DIR'"
  cc_scp -r "$CC_ROOT/provision/." "$VM_USER@$MGMT_VM_IP:$REMOTE_DIR/"
  # Settings for the guest: no secrets in here.
  cc_ssh "sudo install -d -m 755 /etc/cidercell && sudo tee /etc/cidercell/cidercell.env >/dev/null" <<EOF
CC_USER=$VM_USER
MGMT_SUBNET=$MGMT_SUBNET
MGMT_HOST_IP=$MGMT_HOST_IP
MGMT_VM_IP=$MGMT_VM_IP
ARTEX_UI_PORT=$ARTEX_UI_PORT
HOST_UID=$(id -u)
HOST_GID=$(id -g)
ARTEX_REPO=$ARTEX_REPO
ARTEX_REF=$ARTEX_REF
ARTEX_COMMIT=$ARTEX_COMMIT
LLM_BACKEND=$LLM_BACKEND
MLX_PORT=$MLX_PORT
MLX_MODEL=$MLX_MODEL
MOD_WEB=$MOD_WEB
MOD_AD=$MOD_AD
MOD_WIFI=$MOD_WIFI
MOD_CREDS=$MOD_CREDS
MOD_SECRETS=$MOD_SECRETS
MOD_WORKER_PLUS=${MOD_WORKER_PLUS:-1}
MOD_RAWOPS=${MOD_RAWOPS:-0}
WIFI_REGDOM=${WIFI_REGDOM:-}
WIFI_RTL88XXAU_DKMS=${WIFI_RTL88XXAU_DKMS:-0}
EOF
}

if [ "${1:-}" = "--verify" ]; then
  push
  cc_ssh "sudo bash '$REMOTE_DIR/verify.sh'" | tee "$CC_LOG/verify-$(date +%Y%m%d-%H%M%S).md"
  exit 0
fi

for attempt in 1 2 3; do
  push
  set +e
  cc_ssh "sudo bash '$REMOTE_DIR/run.sh' $*"
  rc=$?
  set -e
  if [ "$rc" -eq 100 ]; then
    warn "guest asked for a reboot (attempt $attempt)"
    cc_ssh "sudo systemctl reboot" || true
    sleep 10
    cc_wait_for 360 cc_ssh true || die "VM did not come back after reboot"
    continue
  fi
  break
done
cc_ssh "sudo sh -c 'cat \$(ls -t /var/log/cidercell/provision-*.log | head -1)'" \
  > "$CC_LOG/provision-$(date +%Y%m%d-%H%M%S).log" 2>/dev/null || true
[ "$rc" -eq 0 ] || die "provisioning failed (rc=$rc), log in $CC_LOG"

# Fetch the ARTEX one-time setup token for the operator, without printing it.
if cc_ssh "test -s /var/lib/cidercell/artex-setup-token" 2>/dev/null; then
  ( umask 077; cc_ssh "cat /var/lib/cidercell/artex-setup-token" > "$CC_SECRETS/artex-setup-token" )
  ok "ARTEX setup token stored in $CC_SECRETS/artex-setup-token (mode 600)"
fi
ok "provisioning complete. Smoke test: bin/provision.sh --verify"
