#!/usr/bin/env bash
# USB Wi-Fi: make sure drivers and firmware for common injection-capable chipsets
# are present in the generic Kali kernel. No radio is touched here.
. "$(dirname "$0")/lib.sh"

[ "${MOD_WIFI:-1}" = 1 ] || { ok "wifi module disabled, skipping"; exit 0; }
uname -r | grep -q -- '-cloud-' && die "cloud kernel still active; run 00-base.sh and reboot first"

apt_install firmware-misc-nonfree firmware-realtek firmware-mediatek firmware-atheros wireless-regdb iw

# chipset -> in-kernel module
declare -A drivers=(
  [MT7612U]=mt76x2u
  [MT7610U]=mt76x0u
  [MT7921AU]=mt7921u
  [RTL8812AU]=rtw88_8812au
  [RTL8821AU]=rtw88_8821au
  [RTL8812BU]=rtw88_8822bu
  [AR9271]=ath9k_htc
  [RT3070/RT5370]=rt2800usb
)
for chip in "${!drivers[@]}"; do
  m="${drivers[$chip]}"
  if modinfo "$m" >/dev/null 2>&1; then ok "$chip: $m present"; else warn "$chip: $m missing in $(uname -r)"; fi
done | sort

# Optional out-of-tree RTL8812AU driver (aircrack-ng fork) for better injection.
if [ "${WIFI_RTL88XXAU_DKMS:-0}" = 1 ]; then
  apt_install dkms "linux-headers-$(uname -r)" realtek-rtl88xxau-dkms
  ok "realtek-rtl88xxau-dkms installed (replaces rtw88_8812au when loaded)"
fi

if [ -n "${WIFI_REGDOM:-}" ]; then
  echo "options cfg80211 ieee80211_regdom=$WIFI_REGDOM" > /etc/modprobe.d/cidercell-regdom.conf
  ok "regulatory domain: $WIFI_REGDOM"
fi
