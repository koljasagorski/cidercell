#!/usr/bin/env bash
# Base system: full upgrade, robust management networking, swap the cloud kernel for
# the generic arm64 kernel (needed for USB-NIC, Wi-Fi, xHCI and 9p), firmware, tools.
#
# Two hard lessons are baked in here:
#  - The cloud image applies its network only through netplan at cloud-init time; on a
#    plain reboot /run/systemd/network stays empty and mgmt0 comes up DOWN. We therefore
#    write authoritative systemd-networkd files and stop relying on netplan at boot.
#  - A blind "purge cloud kernel + reboot" left the VM wedged. We keep the cloud kernel
#    as a fallback, point GRUB_DEFAULT at the generic entry by its exact title, boot it,
#    verify, and only then remove the cloud kernel.
. "$(dirname "$0")/lib.sh"

GEN_KVER="7.1.5+kali-arm64"      # generic kernel flavour (no -cloud-)
DRIVERS="virtio_pci virtio_blk virtio_net virtio_scsi 9pnet_virtio 9p xhci_pci usbcore usbhid"

apt_refresh
info "full upgrade"
apt-get -y -q -o Dpkg::Options::=--force-confdef -o Dpkg::Options::=--force-confold full-upgrade

apt_install linux-image-arm64 linux-headers-arm64 \
  firmware-misc-nonfree firmware-realtek firmware-mediatek firmware-atheros \
  usbutils pciutils ethtool iw rfkill wireless-regdb net-tools iproute2 tcpdump \
  curl wget git jq vim-tiny tmux htop unzip rsync ca-certificates gnupg bindfs \
  qemu-guest-agent openssh-server isc-dhcp-client

# --- management networking: authoritative, netplan-independent -----------------
# Rename the first virtio NIC (matched by MAC) to mgmt0 and give it the static address
# directly through systemd-networkd, so every boot brings it up without netplan.
MGMT_IP4="${MGMT_VM_IP:-10.13.37.137}"
MGMT_PREFIX="${MGMT_SUBNET##*/}"; MGMT_PREFIX="${MGMT_PREFIX:-24}"
MGMT_GW="${MGMT_HOST_IP:-10.13.37.1}"
MGMT_MAC="${MGMT_MAC:-02:c1:de:ce:11:01}"
install -d -m 755 /etc/systemd/network
cat > /etc/systemd/network/10-cidercell-mgmt.link <<EOF
[Match]
MACAddress=$MGMT_MAC
[Link]
Name=mgmt0
EOF
cat > /etc/systemd/network/20-cidercell-mgmt.network <<EOF
[Match]
Name=mgmt0
[Network]
Address=$MGMT_IP4/$MGMT_PREFIX
Gateway=$MGMT_GW
DNS=$MGMT_GW
IPv6AcceptRA=no
LinkLocalAddressing=no
EOF
# Stop cloud-init and netplan from fighting networkd on later boots.
install -d -m 755 /etc/cloud/cloud.cfg.d
echo 'network: {config: disabled}' > /etc/cloud/cloud.cfg.d/99-cidercell-disable-net.cfg
rm -f /etc/netplan/50-cloud-init.yaml
systemctl enable systemd-networkd >/dev/null 2>&1 || true
systemctl restart systemd-networkd 2>/dev/null || true
ok "management networking pinned to systemd-networkd (mgmt0 = $MGMT_IP4/$MGMT_PREFIX)"

# Keep newly plugged interfaces silent: no IPv6 SLAAC/RA unless the operator asks.
cat > /etc/sysctl.d/60-cidercell.conf <<'EOF'
# cidercell: a freshly plugged target NIC must not talk on its own.
net.ipv6.conf.default.accept_ra = 0
net.ipv6.conf.default.autoconf = 0
EOF
sysctl -q --system >/dev/null 2>&1 || true

# NetworkManager would auto-DHCP every new NIC; keep it off.
systemctl disable --now NetworkManager.service >/dev/null 2>&1 || true

# --- kernel: serial console + generic-kernel initramfs with early drivers ------
if [ ! -f /etc/cidercell/kernel-prepared ]; then
  info "preparing generic kernel: serial console + early drivers"
  if [ -f /etc/default/grub ]; then
    sed -i 's|^GRUB_CMDLINE_LINUX_DEFAULT=.*|GRUB_CMDLINE_LINUX_DEFAULT="quiet console=tty0 console=ttyAMA0,115200"|' /etc/default/grub
    grep -q '^GRUB_CMDLINE_LINUX_DEFAULT=' /etc/default/grub || \
      echo 'GRUB_CMDLINE_LINUX_DEFAULT="quiet console=tty0 console=ttyAMA0,115200"' >> /etc/default/grub
    sed -i 's/^GRUB_TIMEOUT=.*/GRUB_TIMEOUT=3/' /etc/default/grub
  fi
  if command -v dracut >/dev/null 2>&1; then
    install -d /etc/dracut.conf.d
    printf '# cidercell: carry virtio/usb/9p so the generic kernel finds root and so\n# passed-through USB and the VirtFS share work.\nhostonly="no"\nadd_drivers+=" %s "\n' "$DRIVERS" \
      > /etc/dracut.conf.d/90-cidercell.conf
    # Only the generic kernel; the cloud kernel has no 9p module and dracut would fail.
    dracut --force "/boot/initrd.img-$GEN_KVER" "$GEN_KVER"
  elif [ -f /etc/initramfs-tools/initramfs.conf ]; then
    sed -i 's/^MODULES=.*/MODULES=most/' /etc/initramfs-tools/initramfs.conf
    sed -i '/# cidercell$/d' /etc/initramfs-tools/modules
    for m in $DRIVERS; do echo "$m # cidercell" >> /etc/initramfs-tools/modules; done
    update-initramfs -u -k "$GEN_KVER"
  fi
  touch /etc/cidercell/kernel-prepared
fi

# --- boot the generic kernel ---------------------------------------------------
if uname -r | grep -q -- '-cloud-'; then
  [ -f "/boot/vmlinuz-$GEN_KVER" ] || die "generic kernel /boot/vmlinuz-$GEN_KVER missing"
  # Kali nests kernels under an "Advanced options" submenu, so a title-based default
  # does not match. Disable the submenu and select the generic entry by its stable
  # GRUB id (gnulinux-<kver>-advanced-<machine-uuid>), which we read from grub.cfg.
  if grep -q '^GRUB_DISABLE_SUBMENU' /etc/default/grub; then
    sed -i 's|^GRUB_DISABLE_SUBMENU.*|GRUB_DISABLE_SUBMENU=true|' /etc/default/grub
  else
    echo 'GRUB_DISABLE_SUBMENU=true' >> /etc/default/grub
  fi
  gen_id="$(grep -oE "gnulinux-${GEN_KVER//+/\\+}-advanced-[0-9a-f-]+" /boot/grub/grub.cfg | head -1)"
  [ -n "$gen_id" ] || die "could not find the generic kernel GRUB id in grub.cfg"
  sed -i "s|^GRUB_DEFAULT=.*|GRUB_DEFAULT=\"$gen_id\"|" /etc/default/grub
  grep -q '^GRUB_DEFAULT=' /etc/default/grub || echo "GRUB_DEFAULT=\"$gen_id\"" >> /etc/default/grub
  update-grub
  warn "on the cloud kernel ($(uname -r)); rebooting into $GEN_KVER ($gen_id)"
  exit "$CC_REBOOT_RC"
fi
ok "generic kernel active: $(uname -r)"

# Generic kernel verified as running: remove the cloud kernel and make generic the
# default again (only one kernel left, so index 0 is unambiguous).
mapfile -t cloud_pkgs < <(dpkg-query -W -f='${Status} ${Package}\n' 'linux-image-*cloud*' 2>/dev/null \
                          | awk '/install ok installed/ {print $4}')
if [ "${#cloud_pkgs[@]}" -gt 0 ]; then
  info "removing the now-unused cloud kernel: ${cloud_pkgs[*]}"
  echo "linux-base linux-base/removing-running-kernel boolean false" | debconf-set-selections
  apt-get purge -y -q "${cloud_pkgs[@]}" || warn "cloud kernel purge reported an error (non-fatal)"
  sed -i 's|^GRUB_DEFAULT=.*|GRUB_DEFAULT=0|' /etc/default/grub
  update-grub
fi

systemctl enable --now qemu-guest-agent >/dev/null 2>&1 || true
ok "base system ready on $(uname -r)"
