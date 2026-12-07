# UTM setup & the manual steps

cidercell scripts almost everything through `utmctl` and AppleScript, but a few things are
GUI-only in UTM. This page lists exactly what is automated and what you do by hand.

## Install UTM

```sh
brew install --cask utm
```

(or download from <https://mac.getutm.app>). cidercell was built against **UTM 5.0.9**.

## What `bin/create-vm.sh` does for you

Run after `bin/fetch-kali.sh`:

```sh
bin/create-vm.sh
```

It automatically:

1. Generates an SSH keypair and a console password in `$HOME/VMs/cidercell` (mode 0600).
2. Renders the cloud-init NoCloud seed (`user-data` / `network-config` / `meta-data`) and builds
   a `seed` disk.
3. Clones and resizes the verified Kali qcow2 base image to `VM_DISK_GB`.
4. Creates the VM in UTM via AppleScript with the **QEMU** backend.
5. Reconfigures it (`--reconfigure` to redo later): USB 3.0 sharing (3 redirection slots),
   clipboard sharing off, the VirtFS `share` directory, `VM_RAM_MB` RAM and `VM_CPUS` vCPUs, and
   the management network NIC with the pinned MAC.

So the VM, its disks, USB sharing, networking and RAM/CPU are all set up without you touching the
UTM GUI.

## The manual bits

### 1. First UTM launch / permissions

The first time UTM runs it may ask for permission to use the network (vmnet) and to control
automation (AppleScript). Grant these, or `utmctl`/`create-vm.sh` can't drive it.

### 2. USB passthrough is a GUI affordance

Redirecting a physical USB device into the running VM is done from UTM's **USB toolbar menu**
(the plug icon) — click the device to attach, click again to release. See
[usb-passthrough.md](usb-passthrough.md). There is no fully headless way to pick an arbitrary USB
device for SPICE redirection; the menu is the reliable path.

### 3. Watching the console

The VM is headless (no desktop), but UTM still gives you a **serial console** window. cidercell
adds `console=ttyAMA0,115200` to the kernel command line precisely so that if networking ever
fails you can still log in on that console and fix it. You normally never need it — you work
through SSH and the ARTEX UI on the management net.

## Normal operation (no GUI)

Day to day you don't open UTM at all:

```sh
bin/start.sh        # boot VM, wait for SSH, open ARTEX at http://10.13.37.137:8787
bin/stop.sh         # clean guest shutdown
```

…or just open **`~/Applications/cidercell.app`** (built by `launcher/build.sh`) and quit it — it
runs `start.sh` on open and `stop.sh` on quit. No autostart.

## Resources & network, at a glance

| | |
|---|---|
| Backend | QEMU (required for USB passthrough) |
| Guest | Kali Linux arm64, generic kernel |
| RAM / vCPU / disk | `VM_RAM_MB` (8192) / `VM_CPUS` (4) / `VM_DISK_GB` (64), tunable |
| Management net | UTM Shared/vmnet `10.13.37.0/24`, host `.1`, VM `.137` (`mgmt0`) |
| ARTEX UI | `http://10.13.37.137:8787` from the Mac (bound to the mgmt IP, no tunnel) |
| Credentials & logs | `$HOME/VMs/cidercell/` (keys, console password, logs) — never in git |

## Rebuild / teardown

```sh
bin/destroy-vm.sh            # remove the VM + disks from UTM (keeps keys/logs)
bin/destroy-vm.sh --purge    # also delete $HOME/VMs/cidercell
```

The Kali base image stays cached, so recreating is quick.
