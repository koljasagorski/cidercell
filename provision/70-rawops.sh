#!/usr/bin/env bash
# Stufe 2: cidercell-rawops. A hardened MCP server that lets the ARTEX agent run
# raw-packet / layer-2 tools (nmap -sS/-O/-sU, arp-scan, Responder, mitm6, tcpdump)
# the sandboxed worker cannot run itself. Off by default (MOD_RAWOPS=0).
#
# It does NOT touch the ARTEX worker sandbox. ARTEX connects to it as a remote MCP
# server (System -> MCP). See docs/rawops.md for the registration and the risks.
. "$(dirname "$0")/lib.sh"

[ "${MOD_RAWOPS:-0}" = 1 ] || { ok "rawops module disabled (MOD_RAWOPS=0), skipping"; exit 0; }
uname -r | grep -q -- '-cloud-' && die "generic kernel required; run 00-base.sh and reboot first"

warn "MOD_RAWOPS=1: enabling raw-packet tools for the ARTEX AGENT."
warn "This lets the autonomous agent send layer-2 traffic on target interfaces."
warn "Active poisoning (Responder active, mitm6) stays disarmed until you write"
warn "authorization into /etc/cidercell/rawops-armed. Use only with signed scope."

apt_install python3 python3-venv nmap arp-scan tcpdump responder mitm6 ca-certificates
# responder/mitm6 pull most AD deps; nmap raw needs the caps the service holds.

id rawops >/dev/null 2>&1 || useradd --system --home /nonexistent --shell /usr/sbin/nologin rawops
install -d -m 755 /opt/cidercell/rawops
install -m 644 "$CC_PROV_DIR/rawops/server.py" /opt/cidercell/rawops/server.py

# venv with the MCP SDK + uvicorn, pinned.
if [ ! -x /opt/cidercell/rawops/.venv/bin/python ]; then
  python3 -m venv /opt/cidercell/rawops/.venv
fi
/opt/cidercell/rawops/.venv/bin/pip install --quiet --upgrade pip
/opt/cidercell/rawops/.venv/bin/pip install --quiet "mcp==1.26.0" "uvicorn==0.40.0" "starlette>=0.40"

install -d -m 750 -o rawops -g rawops /var/log/cidercell
install -d -m 755 /etc/cidercell
# Bearer token shared with ARTEX's MCP config.
if [ ! -s /etc/cidercell/rawops.token ]; then
  umask 077; openssl rand -hex 32 > /etc/cidercell/rawops.token
fi
chown rawops:rawops /etc/cidercell/rawops.token
chmod 640 /etc/cidercell/rawops.token
# Operator-managed scope + arming files (start empty / disarmed).
[ -f /etc/cidercell/rawops-scope ] || cat > /etc/cidercell/rawops-scope <<'SCOPE'
# cidercell rawops target scope. One IP or CIDR per line. The ARTEX agent may only
# touch targets inside these ranges. Only the operator edits this file.
# Example (RFC 5737 documentation range):
# 203.0.113.0/24
SCOPE
# Active attacks (Responder active, mitm6) require this exact line, written by hand:
#   echo 'I HAVE WRITTEN AUTHORIZATION' | sudo tee /etc/cidercell/rawops-armed
rm -f /etc/cidercell/rawops-armed

# ARTEX containers reach the host via host.docker.internal (the docker0 bip). Bind to all
# interfaces inside the VM, because the port must be reachable from the docker bridges. The
# exposure is contained by an EXPLICIT firewall guard in 10-firewall.sh:
#   tcp dport 8799 iifname != { docker0, br-*, lo } drop   (placed before @open_ifaces accept)
# so even after the operator opens a target interface, 8799 is dropped on it; only the docker
# bridges and localhost reach the service, and every call still needs the bearer token.
BIND="0.0.0.0"
install -m 644 "$CC_PROV_DIR/rawops/cidercell-rawops.service" /etc/systemd/system/cidercell-rawops@.service
systemctl daemon-reload
# Clean up any stale instance from an earlier run (e.g. a bad "linkdown" instance).
systemctl disable --now 'cidercell-rawops@*' >/dev/null 2>&1 || true
systemctl enable "cidercell-rawops@${BIND}.service" >/dev/null 2>&1 || true
# restart (not just start) so a redeploy of server.py actually takes effect.
systemctl restart "cidercell-rawops@${BIND}.service"

# Smoke test with a real MCP initialize handshake (a plain GET on a streamable-HTTP/SSE
# endpoint is not a meaningful check).
sleep 2
init='{"jsonrpc":"2.0","id":1,"method":"initialize","params":{"protocolVersion":"2025-06-18","capabilities":{},"clientInfo":{"name":"provision","version":"0"}}}'
if curl -s --max-time 8 "http://127.0.0.1:8799/mcp" \
      -H "Authorization: Bearer $(cat /etc/cidercell/rawops.token)" \
      -H "Content-Type: application/json" -H "Accept: application/json, text/event-stream" \
      -d "$init" 2>/dev/null | grep -q '"serverInfo"'; then
  ok "rawops MCP server answered an initialize handshake (bind $BIND, firewalled + token)"
else
  warn "rawops MCP server did not answer yet; check: systemctl status cidercell-rawops@${BIND}"
fi
printf '%s\n' "$BIND" > /var/lib/cidercell/rawops-host
ok "rawops ready. Register it in ARTEX (docs/rawops.md): URL http://host.docker.internal:8799/mcp"
