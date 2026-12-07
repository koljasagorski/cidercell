# Troubleshooting

Logs live in `$HOME/VMs/cidercell/logs/`. Most host-side scripts are idempotent — rerun them.
The guest provisioning steps are too: `bin/provision.sh 00-base` and friends can be rerun safely.

## The VM boots but has no network / SSH is dead

Symptom: `bin/start.sh` hangs waiting for SSH; the UTM console shows a login prompt, so the VM
*did* boot.

cidercell pins the management interface with **systemd-networkd** files
(`/etc/systemd/network/{10-cidercell-mgmt.link,20-cidercell-mgmt.network}`) precisely so this
doesn't happen on reboot. If you see it anyway, check inside the VM (console, or
`utmctl exec cidercell` via the guest agent):

```sh
networkctl status mgmt0           # should be "routable", carrier up
ip -br addr show mgmt0            # should show 10.13.37.137/24
ls /run/systemd/network/         # should contain the generated .network
```

Historical cause worth knowing: the Kali **cloud image** only brings networking up through
netplan at cloud-init time. On a plain reboot `/run/systemd/network` was empty and `mgmt0` came
up DOWN. The fix (now baked into `00-base.sh`) is to stop relying on netplan at boot and write
authoritative networkd files, and to disable cloud-init's network layer
(`/etc/cloud/cloud.cfg.d/99-cidercell-disable-net.cfg`).

Quick manual recovery from the console: `sudo systemctl restart systemd-networkd`.

## After the kernel swap the VM won't come back

cidercell replaces Kali's **cloud** kernel with the **generic** arm64 kernel (the cloud kernel
has no modules for USB, Wi-Fi, xHCI or 9p — none of the passthrough features would work).
`00-base.sh` does this safely: it keeps the cloud kernel as a fallback, writes a generic
initramfs with the virtio/usb/9p drivers via dracut, points GRUB at the generic entry, reboots,
verifies, and only *then* purges the cloud kernel.

Two gotchas that are already handled, listed so you recognise them:

- **GRUB didn't switch kernels.** Kali nests kernels under an *"Advanced options"* submenu, so a
  title-based `GRUB_DEFAULT` doesn't match. cidercell sets `GRUB_DISABLE_SUBMENU=true` and selects
  the generic entry by its stable id (`gnulinux-<kver>-advanced-<uuid>`). If you ever see the VM
  reboot three times and give up (`rc=100`), it booted the wrong kernel each time — check
  `uname -r` and `grep GRUB_DEFAULT /etc/default/grub`.
- **dracut failed on the cloud kernel.** `dracut --regenerate-all` tries to build the cloud
  kernel's initrd too and fails on the missing `9pnet_virtio`. cidercell only builds the generic
  kernel's initrd: `dracut --force /boot/initrd.img-<genericver> <genericver>`.

If the VM is truly wedged (no console, no SSH): `bin/destroy-vm.sh` and start over from
`bin/create-vm.sh`. The base image is cached, so a rebuild is quick.

## utmctl start fails with OSStatus -10004

`utmctl start --hide` is intermittently flaky. `bin/start.sh` falls back to a plain
`utmctl start`. If you hit it manually, just run `utmctl start cidercell` without `--hide`.

## Kali image checksum / signature fails

`bin/fetch-kali.sh` refuses to proceed on a bad hash. Re-download — a truncated file is the
usual cause. For the installer image (`--installer`) it also requires a **VALIDSIG** from the
pinned Kali signing key; a plain "good signature" from some other imported key is rejected by
design.

## ARTEX UI not reachable at http://10.13.37.137:8787

The VM is **headless**, but ARTEX is published on the VM's management IP, so you browse to it
directly over the host-only vmnet — no SSH tunnel. Check, in order:

```sh
ping -c1 10.13.37.137                                  # is the VM up on the mgmt net?
ssh cider@10.13.37.137 'sudo nft list chain inet cidercell input | grep 8787'    # input allows the UI?
ssh cider@10.13.37.137 'sudo nft list chain inet cidercell ui_guard'             # prerouting guard present?
ssh cider@10.13.37.137 'cd /opt/artex && docker compose ps'                      # containers healthy?
ssh cider@10.13.37.137 'grep ARTEX_BIND_ADDR /opt/artex/.env'                    # bound to 10.13.37.137?
```

ARTEX binds to the **management IP only** (`ARTEX_BIND_ADDR=10.13.37.137`). The firewall accepts
port 8787 on `mgmt0` from the management subnet, and the `ui_guard` prerouting chain drops UI
traffic from any other interface before Docker's DNAT — so the UI is never exposed on a target
interface or the internet. If `ARTEX_BIND_ADDR` still reads `127.0.0.1`, re-run
`bin/provision.sh 30-artex` to re-bind it.

## USB device not showing up in the VM

See [usb-passthrough.md](usb-passthrough.md). In short: the device must be **connected** to the
VM in UTM (SPICE USB redirection), the VM must be on the **generic** kernel, and the driver must
exist. Verify with `lsusb`, `ip link`, `iw dev` inside the VM — function test only, no scanning.

## gitleaks blocks your commit

Good — that's the point. If it's a false positive (e.g. a documented public key fingerprint),
add a trailing `# ... gitleaks:allow` comment on that line, as done for the pinned Kali key.
