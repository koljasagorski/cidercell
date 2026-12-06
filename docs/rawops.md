# rawops — letting the ARTEX agent run raw-packet / layer-2 tools

`MOD_RAWOPS` is cidercell's **Stufe 2**: it lets the autonomous ARTEX agent run the tools you
reach for *"when a network cable is plugged in"* — the ones that need `CAP_NET_RAW` /
`CAP_NET_ADMIN` and therefore cannot run inside ARTEX's per-task worker sandbox:

- `nmap -sS` / `-sU` / `-O` (SYN, UDP and OS-detection scans)
- `arp-scan` (layer-2 host discovery)
- `responder` (LLMNR/NBT-NS/mDNS — analyze or, if armed, active poisoning)
- `mitm6` (DHCPv6 primary-DNS takeover — active, arming required)
- `tcpdump` captures

> **Stufe 1** (TCP/UDP against targets through the scope-gated egress proxy — SMB, LDAP,
> Kerberos, ADCS, credential spraying, lateral movement) is already covered by the
> `artex-worker-plus` image (`MOD_WORKER_PLUS`) and needs none of this. rawops is only for the
> raw-packet tier.

## Why a separate service instead of patching ARTEX

The original design principle is *"the ARTEX sandbox stays unchanged"* (`ARTEX_SANDBOX=required`,
a throwaway worker per task, `cap_drop: ALL`). Giving every worker `NET_RAW` would throw that
away. Instead cidercell runs **one** narrow, hardened helper and lets ARTEX talk to it as a
**remote MCP server**:

```
┌─ ARTEX worker (sandbox, cap_drop ALL) ──┐      ┌─ cidercell-rawops (systemd) ─────────┐
│  agent decides "arp-scan eth-target"    │ MCP  │  CAP_NET_RAW + CAP_NET_ADMIN only    │
│  calls the rawops MCP tool  ────────────┼─────▶│  scope check → run tool → audit log  │
└─────────────────────────────────────────┘ HTTP └──────────────────────────────────────┘
```

The worker still has no raw-socket capability of its own. Everything the agent does at layer 2
goes through one boundary that is **scope-checked, token-authenticated and fully logged**.

## Safety model

| Control | What it does |
|---|---|
| **Feature flag** | `MOD_RAWOPS=0` by default. Nothing is installed or exposed unless you opt in. |
| **Scope file** | `/etc/cidercell/rawops-scope` — IPs/CIDRs you approve. Every IP target is checked against it. The agent **cannot** edit it. |
| **Arming file** | Active attacks (Responder poisoning, mitm6) refuse to run unless `/etc/cidercell/rawops-armed` contains the exact line `I HAVE WRITTEN AUTHORIZATION`. Listen-only (analyze, captures, discovery) works without it. |
| **Interface guard** | The management interface (`mgmt0`) and loopback can never be targets. |
| **Interface scope** | Layer-2 tools (arp-scan, Responder, mitm6) act on a whole segment, so they refuse unless the interface's own subnet is fully inside an approved scope network. |
| **Bearer token** | `/etc/cidercell/rawops.token` (generated, 0640). ARTEX sends it on every MCP call; the check is constant-time. |
| **Audit log** | `/var/log/cidercell/rawops-audit.jsonl` — every tool invocation, every auth rejection. |
| **Least privilege** | Runs as the `rawops` system user with only three capabilities, `NoNewPrivileges`, `ProtectSystem=strict`, `ProtectHome`. Not root. |

## Enabling it

1. In your `cidercell.conf` (git-ignored): `MOD_RAWOPS=1`.
2. Provision: `bin/provision.sh 70-rawops` (or a full run).
3. Define your scope **in the VM** — only networks you are authorised to test:
   ```sh
   ssh cider@10.13.37.137
   sudo tee /etc/cidercell/rawops-scope <<'SCOPE'
   203.0.113.0/24
   SCOPE
   ```
4. Grab the bearer token and the bind host:
   ```sh
   sudo cat /etc/cidercell/rawops.token
   cat /var/lib/cidercell/rawops-host    # usually the docker bridge gateway, e.g. 172.17.0.1
   ```

## Registering it in ARTEX

In the ARTEX UI (reached through the SSH tunnel at `http://localhost:8787`) open
**System → MCP** and add a remote (Streamable HTTP) server:

- **URL:** `http://host.docker.internal:8799/mcp`
  (ARTEX containers reach the VM host via `host.docker.internal`; the service binds to the
  docker bridge gateway so only the panel and localhost can reach it.)
- **Header:** `Authorization: Bearer <the token from step 4>`

The agent then sees tools like `list_interfaces`, `scope_show`, `nmap_scan`, `arp_scan`,
`responder_start`, `mitm6_start`, `capture_start`, and the `job_*` controls for the
long-running ones.

## Arming an active attack (deliberate, per engagement)

```sh
# Only with signed authorization for the target network:
echo 'I HAVE WRITTEN AUTHORIZATION' | sudo tee /etc/cidercell/rawops-armed
# ... run the engagement ...
sudo rm /etc/cidercell/rawops-armed      # disarm again when done
```

## Turning it off

```sh
sudo systemctl disable --now 'cidercell-rawops@*'
```
Set `MOD_RAWOPS=0` to keep it off on future provisioning runs.
