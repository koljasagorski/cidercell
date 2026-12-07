#!/usr/bin/env bash
# Host firewall of the VM (nftables), coexisting with Docker's own rules.
#
# - Own table "inet cidercell", reloaded atomically; never "flush ruleset",
#   which would wipe Docker's chains.
# - Input: SSH and the ARTEX UI only from the management network on mgmt0.
#   ARTEX publishes its UI bound to the mgmt IP ($MGMT_VM_IP). Because Docker's
#   DNAT in nat/prerouting bypasses the input chain, a dedicated prerouting
#   guard (chain ui_guard) drops UI traffic arriving on anything but mgmt0/lo
#   before that DNAT, so the panel is never reachable from a target interface.
# - Target interfaces: inbound closed by default. `cidercell-net open <if>`
#   opens one for tools that need listeners (Responder, mitm6, ntlmrelayx).
# - Forward: no routing between the management network and target networks;
#   only Docker bridges may forward (ARTEX workers reach targets via NAT).
. "$(dirname "$0")/lib.sh"

apt_install nftables

# When the rawops MCP helper is enabled, ARTEX containers reach it on the host via
# host.docker.internal (the docker0 bip). Open that one port to the docker bridges only;
# with rawops off the port isn't even listening, so we keep it closed.
ARTEX_UI_PORT="${ARTEX_UI_PORT:-8787}"
RAWOPS_PORT="${RAWOPS_PORT:-8799}"
if [ "${MOD_RAWOPS:-0}" = 1 ]; then
  # Guard FIRST so an opened target interface (@open_ifaces accept, below) can never expose the
  # MCP control port to a target network; then allow it from the docker bridges only.
  RAWOPS_GUARD="tcp dport $RAWOPS_PORT iifname != { \"docker0\", \"br-*\", \"lo\" } drop"
  RAWOPS_INPUT="iifname { \"docker0\", \"br-*\" } tcp dport $RAWOPS_PORT accept"
else
  RAWOPS_GUARD="# rawops disabled (MOD_RAWOPS=0)"
  RAWOPS_INPUT="# rawops disabled (MOD_RAWOPS=0): the MCP port stays closed"
fi

install -d -m 755 /etc/cidercell
cat > /etc/cidercell/firewall.nft <<EOF
#!/usr/sbin/nft -f
# Managed by cidercell (provision/10-firewall.sh). Do not add "flush ruleset".
table inet cidercell
delete table inet cidercell
table inet cidercell {
  set mgmt_net4 {
    type ipv4_addr; flags interval
    elements = { $MGMT_SUBNET }
  }
  # Interfaces the operator opened for inbound traffic (cidercell-net open).
  set open_ifaces {
    type ifname
  }
  # Interfaces the operator brought up with DHCP (cidercell-net up <if> dhcp);
  # DHCP client replies are accepted only on these, not on every interface.
  set dhcp_ifaces {
    type ifname
  }

  chain input {
    type filter hook input priority filter - 10; policy drop;
    ct state established,related accept
    ct state invalid drop
    iifname "lo" accept
    meta l4proto ipv6-icmp accept
    icmp type { echo-request, destination-unreachable, time-exceeded } limit rate 20/second accept
    iifname "mgmt0" ip saddr @mgmt_net4 tcp dport 22 accept
    # ARTEX web UI from the Mac over the host-only mgmt net (no SSH tunnel). This covers the
    # docker-proxy / locally-delivered path; the DNAT path is handled in ui_guard (below),
    # because Docker's prerouting DNAT bypasses this input chain entirely.
    iifname "mgmt0" ip saddr @mgmt_net4 tcp dport $ARTEX_UI_PORT accept
    # DHCP / DHCPv6 replies only on interfaces the operator brought up with DHCP
    iifname @dhcp_ifaces udp sport 67 udp dport 68 accept
    iifname @dhcp_ifaces udp sport 547 udp dport 546 accept
    # Keep the MCP control port off target networks even once an interface is opened
    $RAWOPS_GUARD
    iifname @open_ifaces accept
    # containers may reach the VM's DNS resolver only
    iifname { "docker0", "br-*" } meta l4proto { tcp, udp } th dport 53 accept
    # ... and the rawops MCP helper, when enabled
    $RAWOPS_INPUT
    limit rate 5/minute log prefix "cidercell-drop-in: " level info
  }

  chain forward {
    type filter hook forward priority filter - 10; policy accept;
    # Docker bridges may use mgmt0 (internet) and any target NIC.
    iifname "mgmt0" oifname { "docker0", "br-*" } accept
    oifname "mgmt0" iifname { "docker0", "br-*" } accept
    # Nothing else is routed into or out of the management network.
    iifname "mgmt0" counter drop
    oifname "mgmt0" counter drop
  }

  # ARTEX publishes its UI with Docker, which installs a DNAT rule in nat/prerouting
  # (priority -100, matching "! -i docker0"). That DNAT fires for a packet addressed to
  # the mgmt IP no matter which NIC it arrived on, and the rewritten packet then takes the
  # forward path -- never the input chain. So a host on a passed-through TARGET network
  # could otherwise reach the panel at $MGMT_VM_IP:$ARTEX_UI_PORT. Drop that here, in a
  # hook at priority -150 (before dstnat), scoped to the UI address+port on every interface
  # except mgmt0 and loopback. The VM's own health check reaches the UI via lo; the Mac via
  # mgmt0; a target NIC is dropped before DNAT can forward it to the container.
  chain ui_guard {
    type filter hook prerouting priority -150; policy accept;
    ip daddr $MGMT_VM_IP tcp dport $ARTEX_UI_PORT iifname != { "mgmt0", "lo" } drop
  }
}
EOF
chmod 644 /etc/cidercell/firewall.nft

cat > /etc/systemd/system/cidercell-firewall.service <<'EOF'
[Unit]
Description=cidercell nftables rules (coexist with Docker)
Wants=network-pre.target
Before=network-pre.target docker.service

[Service]
Type=oneshot
RemainAfterExit=yes
ExecStart=/usr/sbin/nft -f /etc/cidercell/firewall.nft
ExecReload=/usr/sbin/nft -f /etc/cidercell/firewall.nft
ExecStop=/usr/sbin/nft delete table inet cidercell

[Install]
WantedBy=multi-user.target
EOF

# The stock nftables.service flushes the whole ruleset on reload: keep it off.
systemctl disable --now nftables.service >/dev/null 2>&1 || true
systemctl daemon-reload
nft -c -f /etc/cidercell/firewall.nft
systemctl enable cidercell-firewall.service >/dev/null
systemctl restart cidercell-firewall.service

install -m 755 "$CC_PROV_DIR/files/cidercell-net" /usr/local/bin/cidercell-net
ok "firewall active (nft table inet cidercell); helper: cidercell-net"
