#!/usr/bin/env bash
# Non-invasive smoke test: every tool starts and reports a version, devices are listed.
# No scans, no traffic to any target.
set -uo pipefail
# A non-interactive SSH shell may not include /usr/local/bin, where `go install` puts kerbrute.
export PATH="/usr/local/sbin:/usr/local/bin:$PATH"
# shellcheck source=/dev/null
[ -f /var/lib/cidercell/modules ] && . /var/lib/cidercell/modules
# shellcheck source=/dev/null
[ -f /etc/cidercell/cidercell.env ] && . /etc/cidercell/cidercell.env
MGMT_VM_IP="${MGMT_VM_IP:-10.13.37.137}"
ARTEX_UI_PORT="${ARTEX_UI_PORT:-8787}"

row() { printf '| %-18s | %-8s | %-6s | %s |\n' "$1" "$2" "$3" "$4"; }
check() { # name module binary cmd...
  local name="$1" mod="$2" bin="$3"; shift 3
  if ! command -v "$bin" >/dev/null 2>&1; then row "$name" "$mod" "MISSING" "-"; return; fi
  local out ver
  out="$(timeout 20 "$@" 2>&1 </dev/null || true)"
  ver="$(printf '%s\n' "$out" | grep -m1 -oE '[vV]?[0-9]+\.[0-9]+(\.[0-9]+)?([.+~-][0-9A-Za-z.+~-]*)?' || true)"
  row "$name" "$mod" "OK" "${ver:-runs (no version string)}"
}
on() { [ "${1:-1}" = 1 ]; }

echo "## Tools"
row TOOL MODULE STATUS VERSION; echo "|---|---|---|---|"
if on "${MOD_WEB:-1}"; then
  check nuclei web nuclei nuclei -version -disable-update-check
  check httpx web httpx-toolkit httpx-toolkit -version -disable-update-check
  check katana web katana katana -version -disable-update-check
  check ffuf web ffuf ffuf -V
  check dalfox web dalfox dalfox version
  check sqlmap web sqlmap sqlmap --version
  check subfinder web subfinder subfinder -version -disable-update-check
  check dnsx web dnsx dnsx -version -disable-update-check
fi
if on "${MOD_AD:-1}"; then
  check netexec ad nxc nxc --version
  check impacket ad impacket-secretsdump impacket-secretsdump -h
  check bloodhound-python ad bloodhound-python bloodhound-python --help
  check responder ad responder responder --version
  check mitm6 ad mitm6 mitm6 --help
  check certipy-ad ad certipy-ad certipy-ad --version
  check kerbrute ad kerbrute kerbrute version
  check enum4linux-ng ad enum4linux-ng enum4linux-ng -h
  check ldapdomaindump ad ldapdomaindump ldapdomaindump --help
  check masscan ad masscan masscan --version
fi
if on "${MOD_WIFI:-1}"; then
  check aircrack-ng wifi aircrack-ng aircrack-ng --help
  check hcxdumptool wifi hcxdumptool hcxdumptool -v
  check hcxtools wifi hcxpcapngtool hcxpcapngtool -v
fi
if on "${MOD_CREDS:-1}"; then
  check hashcat creds hashcat hashcat --version
  check john creds john john --list=build-info
fi
if on "${MOD_SECRETS:-1}"; then
  check trufflehog secrets trufflehog trufflehog --version
  check gitleaks secrets gitleaks gitleaks version
fi
check docker core docker docker --version
check "docker compose" core docker docker compose version

echo; echo "## ARTEX"
if curl -fsS "http://$MGMT_VM_IP:$ARTEX_UI_PORT/api/health" >/dev/null 2>&1; then echo "health: OK"; else echo "health: DOWN"; fi
( cd /opt/artex 2>/dev/null && docker compose ps --format '{{.Service}}: {{.State}}' 2>/dev/null )
grep -E '^(ARTEX_SANDBOX|ARTEX_BIND_ADDR|ARTEX_WORKER_IMAGE|ARTEX_LLM_PROVIDER)=' /opt/artex/.env 2>/dev/null

echo; echo "## Kernel and devices"
uname -r
lsusb 2>/dev/null | grep -v 'root hub' || true
/usr/local/bin/cidercell-net list 2>/dev/null || ip -br link
iw dev 2>/dev/null || true
