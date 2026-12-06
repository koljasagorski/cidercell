#!/usr/bin/env bash
# Pentest tool modules for the operator, each switchable (MOD_*=0 skips it).
# Kali packages first; kerbrute (not packaged) via a pinned `go install`.
# Nothing is emulated: whatever has no arm64 build is reported by verify.sh.
. "$(dirname "$0")/lib.sh"

MOD_WEB="${MOD_WEB:-1}"; MOD_AD="${MOD_AD:-1}"; MOD_WIFI="${MOD_WIFI:-1}"
MOD_CREDS="${MOD_CREDS:-1}"; MOD_SECRETS="${MOD_SECRETS:-1}"
KERBRUTE_VERSION="${KERBRUTE_VERSION:-v1.0.3}"

apt_refresh
pkgs=()
[ "$MOD_WEB" = 1 ]     && pkgs+=(nuclei httpx-toolkit katana ffuf dalfox sqlmap subfinder dnsx)
[ "$MOD_AD" = 1 ]      && pkgs+=(netexec python3-impacket impacket-scripts bloodhound.py responder mitm6 \
                                certipy-ad enum4linux-ng python3-ldapdomaindump masscan golang-go)
[ "$MOD_WIFI" = 1 ]    && pkgs+=(aircrack-ng hcxdumptool hcxtools)
[ "$MOD_CREDS" = 1 ]   && pkgs+=(hashcat pocl-opencl-icd john)
[ "$MOD_SECRETS" = 1 ] && pkgs+=(trufflehog gitleaks)
if [ "${#pkgs[@]}" -gt 0 ]; then apt_install "${pkgs[@]}"; fi

if [ "$MOD_AD" = 1 ]; then
  if [ "$(cat "$CC_STATE/kerbrute-version" 2>/dev/null)" != "$KERBRUTE_VERSION" ] || ! command -v kerbrute >/dev/null; then
    info "go install kerbrute@$KERBRUTE_VERSION"
    GOBIN=/usr/local/bin GOPATH=/root/go GOFLAGS=-trimpath go install "github.com/ropnop/kerbrute@$KERBRUTE_VERSION"
    echo "$KERBRUTE_VERSION" > "$CC_STATE/kerbrute-version"
  fi
fi

printf 'MOD_WEB=%s MOD_AD=%s MOD_WIFI=%s MOD_CREDS=%s MOD_SECRETS=%s\n' \
  "$MOD_WEB" "$MOD_AD" "$MOD_WIFI" "$MOD_CREDS" "$MOD_SECRETS" > "$CC_STATE/modules"
ok "tool modules installed: $(cat "$CC_STATE/modules")"
