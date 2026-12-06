#!/usr/bin/env bash
# Host <-> VM exchange folder: the repo's ./shared via VirtFS (9p tag "share"),
# mounted at /mnt/cidercell-share and remapped with bindfs to ~/shared so the
# operator owns the files on both sides. Only ./shared is shared, never $HOME.
. "$(dirname "$0")/lib.sh"

HOST_UID="${HOST_UID:-501}"; HOST_GID="${HOST_GID:-20}"
apt_install bindfs
uid="$(id -u "$CC_USER")"; gid="$(id -g "$CC_USER")"
home="$(getent passwd "$CC_USER" | cut -d: -f6)"
install -d -m 755 /mnt/cidercell-share
install -d -o "$CC_USER" -g "$CC_USER" "$home/shared"

sed -i '/# cidercell-share$/d' /etc/fstab
cat >> /etc/fstab <<FSTAB
share /mnt/cidercell-share 9p trans=virtio,version=9p2000.L,msize=262144,rw,nofail,x-systemd.device-timeout=10s 0 0 # cidercell-share
/mnt/cidercell-share $home/shared fuse.bindfs map=$HOST_UID/$uid:@$HOST_GID/@$gid,x-systemd.requires=/mnt/cidercell-share,nofail 0 0 # cidercell-share
FSTAB
systemctl daemon-reload
mount /mnt/cidercell-share 2>/dev/null || true
mount "$home/shared" 2>/dev/null || true
if mountpoint -q "$home/shared"; then ok "shared folder mounted at $home/shared"; else warn "shared folder not mounted (VirtFS share configured in UTM?)"; fi
