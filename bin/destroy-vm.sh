#!/usr/bin/env bash
# Remove the cidercell VM from UTM. Host-side credentials and logs in $VM_HOME stay,
# unless you pass --purge.
#
#   bin/destroy-vm.sh            delete the VM registration and its disks
#   bin/destroy-vm.sh --purge    also delete $HOME/VMs/cidercell (keys, seed, logs)
set -euo pipefail
. "$(dirname "$0")/lib.sh"
cc_load_config
need utmctl

status="$(cc_vm_status)"
if [ "$status" = "missing" ]; then
  ok "no VM named '$VM_NAME' registered"
else
  if [ "$status" != "stopped" ]; then
    info "stopping VM"
    utmctl stop --kill "$VM_NAME" >/dev/null 2>&1 || true
    cc_wait_for 30 sh -c "[ \"\$(utmctl status '$VM_NAME' 2>/dev/null)\" = stopped ]" || true
  fi
  utmctl delete "$VM_NAME"
  ok "VM '$VM_NAME' deleted from UTM"
fi

# A tunnel from a previous session would dangle: close it.
[ -S "$CC_RUN/tunnel.sock" ] && { ssh -S "$CC_RUN/tunnel.sock" -O exit cidercell >/dev/null 2>&1 || true; rm -f "$CC_RUN/tunnel.sock"; }

if [ "${1:-}" = "--purge" ]; then
  rm -rf "$VM_HOME"
  ok "purged $VM_HOME"
else
  ok "kept $VM_HOME (SSH key, console password, logs). --purge removes it."
fi
