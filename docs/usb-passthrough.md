# USB passthrough (target NICs & USB-Wi-Fi)

Local pentests need real network interfaces: a USB Ethernet adapter on the target LAN, or a
USB-Wi-Fi adapter for wireless work. cidercell passes these through to the VM with QEMU's SPICE
USB redirection. **This is why cidercell uses the QEMU backend** — Apple Virtualization cannot do
it.

> Function test only. "The device is recognised, the driver binds, the tool shows its version."
> Do **not** scan, attack or put a card into monitor mode against a network you don't own.

## Prerequisites

- The VM runs the **generic** kernel (`uname -r` → `7.1.5+kali-arm64`, no `-cloud-`). The cloud
  kernel has no USB/Wi-Fi modules. `00-base.sh` handles the swap.
- `bin/create-vm.sh` already enabled USB 3.0 sharing (3 redirection slots) on the VM.

## Connecting a device (UTM)

cidercell drives this from `bin/start.sh` where it can, but the SPICE redirection menu is a GUI
affordance. Manually:

1. Plug the adapter into the Mac.
2. In UTM, with the VM running, open the **USB** toolbar menu (the plug icon).
3. Click your device to redirect it into the VM. Click again to release it back to macOS.

From the CLI you can also use `utmctl` USB commands where supported; otherwise the toolbar menu
is the reliable path.

## Verifying inside the VM (non-invasive)

```sh
ssh cider@10.13.37.137
lsusb                     # the device appears with its vendor:product id
ip -br link               # a new interface shows up (e.g. wlan0 / enx...)
iw dev                    # for Wi-Fi: the phy and interface are listed
dmesg | tail -20          # which driver bound, firmware load result
ethtool -i <iface>        # driver name and version
```

That is the whole acceptance test: **recognised + driver bound**. No traffic required.

## Bringing a target interface up (operator, deliberate)

Target interfaces stay down and silent by default. When you're ready to work an *authorised*
target, use the helper (it refuses to touch `mgmt0`):

```sh
sudo cidercell-net list                 # show target-eligible interfaces
sudo cidercell-net up   <iface>         # bring it up
sudo cidercell-net open <iface>         # let the firewall pass traffic on it
# ... work ...
sudo cidercell-net close <iface>
sudo cidercell-net down  <iface>
```

For Wi-Fi monitor mode (again, only on networks you own):

```sh
sudo cidercell-net monitor <iface>      # switch to monitor mode
sudo cidercell-net managed <iface>      # back to managed mode
```

## Drivers & firmware

`00-base.sh` installs `firmware-{misc-nonfree,realtek,mediatek,atheros}` and the generic kernel
carries the common in-tree USB-Wi-Fi drivers (MediaTek `mt76x2u`/`mt7921u`, Realtek
`rtw88_8812au`, …). `provision/50-wifi.sh` checks which are present and can optionally build the
out-of-tree `realtek-rtl88xxau-dkms` (`WIFI_RTL88XXAU_DKMS=1`) for older RTL8812AU/8814AU cards.

Set your regulatory domain in `cidercell.conf` (`WIFI_REGDOM="DE"`).

## Known-good hardware

The README has a compatibility table. If you test an adapter, please file a
**hardware compatibility report** (issue template) so the table grows — include `lsusb`,
`ip link` and `iw dev` output.
