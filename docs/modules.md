# Feature modules

Everything optional in cidercell is a flag in `cidercell.conf` (copy it from
`cidercell.conf.example`; it is git-ignored). Flip a flag, rerun the relevant provisioning step.

| Flag | Default | What it adds | Provisioning step |
|---|---|---|---|
| `MOD_WORKER_PLUS` | `1` | **Stufe 1.** `artex-worker-plus` image: netexec, impacket, bloodhound-python, certipy-ad, enum4linux-ng, ldapdomaindump, smbclient, ldap-utils, proxychains4 — SMB/AD/LDAP/Kerberos/ADCS/lateral, run through the task SOCKS proxy with `pc <tool>`. | `30-artex` |
| `MOD_RAWOPS` | `0` | **Stufe 2.** Raw-packet / L2 tools for the agent via a hardened MCP service (nmap `-sS`/`-sU`/`-O`, arp-scan, Responder, mitm6, tcpdump). See [rawops.md](rawops.md). | `70-rawops` |
| `MOD_WEB` | `1` | Web tooling (nikto, whatweb, ffuf, gobuster, sqlmap, nuclei, …). | `40-tools` |
| `MOD_AD` | `1` | Active-Directory CLI tooling in the VM proper (in addition to worker-plus). | `40-tools` |
| `MOD_WIFI` | `1` | Wi-Fi tooling (aircrack-ng, hcxtools, …) + driver checks. | `40-tools`, `50-wifi` |
| `MOD_CREDS` | `1` | Credential tooling (hashcat, john, hydra). | `40-tools` |
| `MOD_SECRETS` | `1` | Secret-scanning tooling (trufflehog, gitleaks). | `40-tools` |
| `MOD_MLX` | `0` | Point ARTEX at a host MLX server instead of a cloud LLM. Ask-before-enable. | host-side, `30-artex` |
| `WIFI_RTL88XXAU_DKMS` | `0` | Build the out-of-tree Realtek 88XXAU DKMS driver for older cards. | `50-wifi` |

Other knobs in `cidercell.conf`: VM sizing (`VM_RAM_MB`, `VM_CPUS`, `VM_DISK_GB`), the pinned
ARTEX ref (`ARTEX_REF` / `ARTEX_COMMIT`), the LLM backend (`LLM_BACKEND=cloud|mlx`), the Wi-Fi
regulatory domain (`WIFI_REGDOM`), and the management network addressing.

## Applying a change

```sh
vim cidercell.conf           # e.g. set MOD_RAWOPS=1
bin/provision.sh 70-rawops   # run just the affected step (all steps are idempotent)
# or a full re-run:
bin/provision.sh
```

## The two tiers of "local pentest", at a glance

- **Stufe 1 — through the proxy.** The ARTEX worker reaches targets over its scope-gated egress
  proxy (SOCKS5/HTTP, TCP + UDP). Anything that is "connect to a port and speak a protocol"
  (SMB, LDAP, Kerberos, HTTP, databases) works here, inside the sandbox. `MOD_WORKER_PLUS`.
- **Stufe 2 — raw packets.** Anything that needs to craft or sniff raw frames (SYN/OS/UDP scans,
  ARP, LLMNR/NBT-NS poisoning, DHCPv6 takeover, packet capture) needs `CAP_NET_RAW`, which the
  sandbox drops. That goes through the `cidercell-rawops` boundary. `MOD_RAWOPS`.
