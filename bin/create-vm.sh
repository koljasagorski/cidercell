#!/usr/bin/env bash
# Create the cidercell UTM VM (QEMU backend) from the verified Kali cloud image.
#
# What it does, all outside the repo except ./shared:
#   1. dedicated SSH key + random console password  -> $VM_HOME/{ssh,secrets} (0600)
#   2. cloud-init NoCloud seed (user, key, static mgmt IP) -> $VM_HOME/seed
#   3. root disk = clone of the base image, grown to $VM_DISK_GB
#   4. UTM VM via AppleScript: aarch64, HVF, UEFI, VirtIO disks, shared network
#      on $MGMT_SUBNET, VirtFS share = ./shared, USB 3.0 sharing slots
#
# Needs: UTM, qemu-img (brew install qemu), Homebrew openssl, hdiutil.
# The first run triggers a macOS prompt allowing your terminal to control UTM.
set -euo pipefail
. "$(dirname "$0")/lib.sh"
cc_load_config
need utmctl osascript qemu-img hdiutil ssh-keygen
OPENSSL=/opt/homebrew/bin/openssl
[ -x "$OPENSSL" ] || die "Homebrew openssl required (brew install openssl) for SHA-512 crypt"
PLISTBUDDY=/usr/libexec/PlistBuddy

BASE="$KALI_DIR/kali-base-arm64.qcow2"
[ -f "$BASE" ] || die "base image missing: run bin/fetch-kali.sh first"
# Bundle path of the registered VM (AppleScript "file" must be converted outside "tell").
vm_bundle_path() {
  osascript -e "tell application \"UTM\" to set f to file of virtual machine named \"$VM_NAME\"" \
            -e 'POSIX path of f' | sed 's:/*$::'
}

# Settings AppleScript cannot express: edit config.plist, then reload. Idempotent.
reconfigure() {
  local vm_file cfg
  vm_file="$(vm_bundle_path)"
  [ -d "$vm_file" ] || die "VM bundle not found (got: $vm_file)"
  echo "$vm_file" > "$VM_HOME/run/bundle-path"
  [ "$(cc_vm_status)" = "stopped" ] || die "stop the VM before reconfiguring it"
  cfg="$vm_file/config.plist"
  pb_set() { # key type value
    "$PLISTBUDDY" -c "Set $1 $3" "$cfg" >/dev/null 2>&1 \
      || "$PLISTBUDDY" -c "Add $1 $2 $3" "$cfg" >/dev/null 2>&1 \
      || die "could not set $1 in $cfg"
  }
  pb_set :Input:UsbSharing bool true
  pb_set :Input:UsbBusSupport string 3.0
  pb_set :Input:MaximumUsbShare integer "$USB_SHARE_SLOTS"
  pb_set :Sharing:ClipboardSharing bool false   # no clipboard bridge into the pentest VM
  pb_set :Sharing:DirectoryShareMode string VirtFS
  pb_set :System:MemorySize integer "$VM_RAM_MB"
  pb_set :System:CPUCount integer "$VM_CPUS"
  plutil -lint -s "$cfg" || die "config.plist is invalid after editing"
  osascript -e "tell application \"UTM\" to reload configuration of virtual machine named \"$VM_NAME\"" >/dev/null
  # Shared folder: only ./shared of this repo, never the home directory.
  osascript - "$CC_ROOT/shared" "$VM_NAME" <<'APPLESCRIPT' >/dev/null
on run argv
  set shareDir to POSIX file (item 1 of argv)
  tell application "UTM" to update registry (virtual machine named (item 2 of argv)) with {shareDir}
end run
APPLESCRIPT
  ok "UTM settings applied: USB 3.0 sharing ($USB_SHARE_SLOTS slots), no clipboard, VirtFS=./shared, ${VM_RAM_MB} MiB, ${VM_CPUS} vCPU"
}

if [ "${1:-}" = "--reconfigure" ]; then
  reconfigure
  exit 0
fi

[ "$(cc_vm_status)" = "missing" ] || die "a VM named '$VM_NAME' already exists (bin/destroy-vm.sh removes it; --reconfigure reapplies settings)"

umask 077
mkdir -p "$VM_HOME"/{ssh,seed,secrets,run,logs,stage}
chmod 700 "$VM_HOME" "$VM_HOME"/{ssh,seed,secrets,run,logs,stage}

# --- 1. credentials ------------------------------------------------------
if [ ! -f "$CC_SSH_KEY" ]; then
  ssh-keygen -q -t ed25519 -N "" -C "cidercell-operator" -f "$CC_SSH_KEY"
  ok "created dedicated SSH key: $CC_SSH_KEY"
fi
: > "$CC_KNOWN_HOSTS"   # new VM, new host key
PWFILE="$CC_SECRETS/console-password"
if [ ! -f "$PWFILE" ]; then
  "$OPENSSL" rand -base64 18 | tr -d '\n' > "$PWFILE"
  ok "generated console password: $PWFILE (mode 600)"
fi
PW_HASH="$("$OPENSSL" passwd -6 -stdin < "$PWFILE")"
PUBKEY="$(cat "$CC_SSH_KEY.pub")"

# --- 2. cloud-init seed --------------------------------------------------
SEED_SRC="$VM_HOME/seed/cidata"
rm -rf "$SEED_SRC"; mkdir -p "$SEED_SRC"
render() {
  sed -e "s|__HOSTNAME__|$VM_HOSTNAME|g" \
      -e "s|__USER__|$VM_USER|g" \
      -e "s|__PASSWORD_HASH__|$PW_HASH|g" \
      -e "s|__SSH_PUBKEY__|$PUBKEY|g" \
      -e "s|__MGMT_MAC__|$MGMT_MAC|g" \
      -e "s|__MGMT_VM_IP__|$MGMT_VM_IP|g" \
      -e "s|__MGMT_PREFIX__|${MGMT_SUBNET#*/}|g" \
      -e "s|__MGMT_HOST_IP__|$MGMT_HOST_IP|g" \
      -e "s|__INSTANCE_ID__|cidercell-$(date +%Y%m%d%H%M%S)|g" \
      "$1"
}
TPL="$CC_ROOT/provision/cloud-init"
render "$TPL/user-data.tmpl"      > "$SEED_SRC/user-data"
render "$TPL/network-config.tmpl" > "$SEED_SRC/network-config"
render "$TPL/meta-data.tmpl"      > "$SEED_SRC/meta-data"
if grep -q '__[A-Z_]*__' "$SEED_SRC"/*; then die "unrendered placeholder in seed"; fi
rm -f "$VM_HOME/seed/seed.iso" "$VM_HOME/stage/seed.qcow2"
hdiutil makehybrid -quiet -iso -joliet -default-volume-name cidata \
  -o "$VM_HOME/seed/seed.iso" "$SEED_SRC"
# UTM treats fixed drives as qcow2; cloud-init finds the "cidata" label on any block device.
qemu-img convert -f raw -O qcow2 "$VM_HOME/seed/seed.iso" "$VM_HOME/stage/seed.qcow2"
ok "cloud-init seed ready"

# --- 3. root disk --------------------------------------------------------
rm -f "$VM_HOME/stage/root.qcow2"
cp -c "$BASE" "$VM_HOME/stage/root.qcow2" 2>/dev/null || cp "$BASE" "$VM_HOME/stage/root.qcow2"
qemu-img resize -q "$VM_HOME/stage/root.qcow2" "${VM_DISK_GB}G"
ok "root disk staged (${VM_DISK_GB} GiB virtual)"

# --- 4. UTM VM -----------------------------------------------------------
mkdir -p "$CC_ROOT/shared"
info "creating VM '$VM_NAME' in UTM (QEMU backend)"
osascript - "$VM_NAME" "$VM_RAM_MB" "$VM_CPUS" "$VM_HOME/stage/root.qcow2" \
  "$VM_HOME/stage/seed.qcow2" "$MGMT_MAC" "$MGMT_SUBNET" "$MGMT_DHCP_END" <<'APPLESCRIPT' >/dev/null
on run argv
  set {vmName, ramMB, cpuN, rootPath, seedPath, macAddr, subnet, dhcpEnd} to argv
  set rootDisk to POSIX file rootPath
  set seedDisk to POSIX file seedPath
  tell application "UTM"
    make new virtual machine with properties {backend:qemu, configuration:{name:vmName, notes:"cidercell: Kali arm64 + ARTEX. Managed by bin/*.sh, do not autostart.", architecture:"aarch64", memory:(ramMB as integer), cpu cores:(cpuN as integer), hypervisor:true, uefi:true, rng device:true, balloon device:false, directory share mode:VirtFS, drives:{{interface:VirtIO, source:rootDisk}, {interface:VirtIO, source:seedDisk}}, network interfaces:{{hardware:"virtio-net-pci", mode:shared, address:macAddr, vlan guest address:subnet, vlan dhcp end address:dhcpEnd}}, displays:{{hardware:"virtio-gpu-pci"}}}}
  end tell
end run
APPLESCRIPT
ok "VM created: $(vm_bundle_path)"
reconfigure

rm -f "$VM_HOME/stage/root.qcow2" "$VM_HOME/stage/seed.qcow2"
ok "done. Next: bin/start.sh, then bin/provision.sh"
