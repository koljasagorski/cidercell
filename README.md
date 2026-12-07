<p align="center">
  <img src="docs/assets/cidercell-logo.svg" alt="cidercell — kali-in-a-cell for apple silicon" width="100%">
</p>

```text
 ██████╗██╗██████╗ ███████╗██████╗  ██████╗███████╗██╗     ██╗
██╔════╝██║██╔══██╗██╔════╝██╔══██╗██╔════╝██╔════╝██║     ██║
██║     ██║██║  ██║█████╗  ██████╔╝██║     █████╗  ██║     ██║
██║     ██║██║  ██║██╔══╝  ██╔══██╗██║     ██╔══╝  ██║     ██║
╚██████╗██║██████╔╝███████╗██║  ██║╚██████╗███████╗███████╗███████╗
 ╚═════╝╚═╝╚═════╝ ╚══════╝╚═╝  ╚═╝ ╚═════╝╚══════╝╚══════╝╚══════╝
        press apples, not production systems.   // uid 1337
```

<p align="center">
  <a href="LICENSE"><img alt="License: Apache-2.0" src="https://img.shields.io/badge/license-Apache--2.0-39ff14?style=flat-square"></a>
  <img alt="Platform: macOS on Apple Silicon" src="https://img.shields.io/badge/platform-macOS%20%7C%20Apple%20Silicon-0b1410?style=flat-square&logo=apple">
  <img alt="Status: prototype" src="https://img.shields.io/badge/status-prototype-ffb000?style=flat-square">
</p>

**cidercell** turns an Apple Silicon Mac into a portable pentest rig: a Kali Linux arm64 VM
in UTM (QEMU backend) running the [ARTEX](https://github.com/BaaRai/ARTEX) LLM pentest agent
in its original Docker sandbox, with real USB network and Wi-Fi adapters passed straight
through to the guest.

## Why

macOS is a lovely place to write a report and a terrible place to run Responder. Your
toolkit wants Linux, raw sockets and a Wi-Fi chip that does monitor mode; your Mac wants to
stay clean. cidercell gives each side what it wants: a real Linux pentest toolkit on real
hardware, isolated in a VM you can rebuild in minutes, an LLM agent that does the busywork
inside disposable containers, and the option to run the model locally with MLX so nothing
leaves the laptop. Plug in the USB-RJ45 dongle, click the icon, start testing.

## Architecture

```mermaid
flowchart LR
  subgraph MAC["macOS host (Apple Silicon)"]
    APP["cidercell.app<br/>start / stop"]
    BROWSER["Browser<br/>10.13.37.137:8787"]
    MLX["MLX server (optional)<br/>10.13.37.1:8080"]
    UTM["UTM / QEMU + HVF"]
  end

  subgraph VM["Kali Linux arm64 VM · 10.13.37.137"]
    SSHD["sshd (mgmt only)"]
    subgraph DOCKER["Docker: ARTEX, ARTEX_SANDBOX=required"]
      PANEL["artex panel<br/>10.13.37.137:8787"]
      RUNNER["artex-runner"]
      WORKER["artex-worker<br/>one per task"]
      EGRESS["egress proxy<br/>scope-gated"]
    end
    TOOLS["Kali tools<br/>web · ad · wifi · creds · secrets"]
    NIC["target NIC<br/>(USB-RJ45)"]
    WLAN["wlan (USB)<br/>monitor / injection"]
  end

  TARGET[("authorized<br/>target network")]

  APP --> UTM
  BROWSER -- "mgmt net" --> PANEL
  BROWSER -. "SSH (admin)" .-> SSHD
  PANEL --> RUNNER --> WORKER --> EGRESS --> NIC --> TARGET
  PANEL -. "OpenAI-compatible API" .-> MLX
  UTM == "USB passthrough" ==> NIC
  UTM == "USB passthrough" ==> WLAN
  TOOLS --> NIC
  TOOLS --> WLAN
```

- **Host:** UTM, an optional MLX model server and a tiny launcher app. Nothing else is
  installed for the pentest itself.
- **VM:** Kali arm64, Docker, ARTEX and the tool modules. Passed-through USB devices land
  here.
- **ARTEX sandbox:** unchanged from upstream. Every agent command runs in a throwaway
  worker container with no capabilities, reaching targets only through a proxy that
  enforces the scope you approved.
- **Management network:** a private vmnet subnet (`10.13.37.0/24`) that only the Mac can
  reach. The ARTEX UI is published on this network (`10.13.37.137:8787`) and firewalled off
  every target interface, so you browse to it directly — no tunnel (see the note below).

## Feature modules

Every module can be switched on or off in `cidercell.conf`.

| Module | What you get | Status |
| --- | --- | --- |
| `web` | nuclei, httpx, katana, ffuf, dalfox, sqlmap, subfinder, dnsx | ✅ ready |
| `ad` | netexec, impacket, bloodhound-python, responder, mitm6, certipy-ad, kerbrute, enum4linux-ng, ldapdomaindump, masscan | ✅ ready |
| `wifi` | aircrack-ng, hcxdumptool, hcxtools, drivers and firmware for common injection chipsets | ✅ ready |
| `creds` | hashcat (CPU), john | ✅ ready |
| `secrets` | trufflehog, gitleaks | ✅ ready |
| `worker-plus` | **Stufe 1** — SMB/AD/LDAP/Kerberos/ADCS tooling the agent runs through the task's scope-gated SOCKS proxy (`pc <tool>`); the ARTEX sandbox stays unchanged | ✅ ready · on by default |
| `rawops` | **Stufe 2** — a separate, scope-gated, token-authenticated MCP helper that lets the agent run raw-packet / L2 tools (nmap `-sS`/`-sU`/`-O`, arp-scan, Responder, mitm6, tcpdump); see [docs/rawops.md](docs/rawops.md) | ✅ ready · off by default |
| `mlx` | local LLM on the host via `mlx_lm.server`, fully offline | 📋 planned |
| `kritis-reporting` | report templates for German critical-infrastructure audits | 📋 planned |

## Requirements

- Mac with Apple Silicon; developed and tested on an M5 with 16 GB RAM and macOS 27
- 16 GB RAM or more (VM default 8 GB, 6 GB when MLX runs on the host)
- About 40 GB free disk space
- [Homebrew](https://brew.sh): `brew install --cask utm` and `brew install qemu openssl gitleaks shellcheck`
- A USB-RJ45 adapter and/or a USB Wi-Fi adapter with monitor mode for hardware work

## Quickstart

```bash
git clone https://github.com/koljasagorski/cidercell && cd cidercell
bin/fetch-kali.sh    # download + verify the Kali arm64 cloud image
bin/create-vm.sh     # build the UTM VM (asks once for permission to control UTM)
bin/provision.sh     # kernel, firewall, Docker, ARTEX, tool modules
bin/start.sh         # boot, open ARTEX at http://10.13.37.137:8787
```

First-run niceties: `bin/setup-hooks.sh` installs the gitleaks pre-commit hook, and
`cp cidercell.conf.example cidercell.conf` gives you a local (git-ignored) settings file to tune
modules and VM size. Prefer the app? `launcher/build.sh` builds `~/Applications/cidercell.app`,
which runs `start.sh` on open and `stop.sh` on quit — no autostart.

> The VM is **headless**, but ARTEX's web UI is published on the VM's management IP, so you reach
> it directly at **`http://10.13.37.137:8787`** on your Mac — no SSH tunnel. An `mgmt0`-scoped
> input rule plus a prerouting guard (which drops UI traffic on any other interface before
> Docker's DNAT) keep it on the host-only management network, never on a target interface or the
> internet.

## Documentation

| Doc | What's in it |
|---|---|
| [docs/architecture.md](docs/architecture.md) | Host/VM split, networks, firewall, the two pentest tiers |
| [docs/utm-setup.md](docs/utm-setup.md) | What's automated vs. the manual UTM/GUI steps |
| [docs/usb-passthrough.md](docs/usb-passthrough.md) | Passing USB Wi-Fi / NICs through to the VM |
| [docs/modules.md](docs/modules.md) | Every feature flag and what it adds |
| [docs/rawops.md](docs/rawops.md) | Letting the agent run raw-packet / L2 tools, safely |
| [docs/troubleshooting.md](docs/troubleshooting.md) | Kernel swap, networking, UI access, hardware |

## Hardware compatibility

Only adapters that were tested with cidercell are listed. Tested something? Open a
[hardware report](../../issues/new/choose). PRs welcome.

| Adapter | Type | Chipset | Driver | Monitor mode | Injection | Status |
| --- | --- | --- | --- | --- | --- | --- |
| _nothing tested yet_ | | | | | | PRs welcome |

## Known limitations

- **USB passthrough is SPICE USB redirection.** It runs in user space: fine for Wi-Fi
  injection and gigabit-ish Ethernet, but not line rate, and some devices refuse to be
  captured.
- **arm64 only.** Tools without an arm64 build are documented, not emulated.
- **The Mac's internal Wi-Fi card cannot be passed through.** Bring a USB adapter.
- **ARTEX sandbox workers cannot send raw packets.** By design they drop all capabilities,
  so raw-packet / L2 tools (ARP, SYN/UDP scans, Responder, mitm6) are never available inside a
  worker. You run them yourself in the VM, or — opt-in — let the agent drive them through the
  separate, scope-gated, token-authenticated `rawops` helper (`MOD_RAWOPS`, off by default; see
  [docs/rawops.md](docs/rawops.md)).
- **The Kali cloud image's checksum file is not GPG-signed.** The SHA256 is verified over
  HTTPS; `bin/fetch-kali.sh --installer` offers the fully signed installer ISO instead.
- **Prototype.** Expect rough edges, and read the scripts before you run them.

## Legal & ethics

> **Use cidercell only against systems you own or are explicitly authorized, in writing, to
> test.** Unauthorized access to computer systems is a crime: in Germany under §§ 202a, 202b
> and 202c StGB (data espionage, interception, preparing those acts), elsewhere under
> comparable laws such as the U.S. Computer Fraud and Abuse Act or the U.K. Computer Misuse
> Act. Wi-Fi attacks against networks you do not control are illegal too.
>
> Get a signed scope and rules of engagement before you plug in. ARTEX' maintainers add their
> own usage terms; read them in the [ARTEX README](https://github.com/BaaRai/ARTEX#license-and-disclaimer).
>
> This software is provided "as is", without warranty of any kind. The authors accept no
> liability for damage or legal consequences arising from its use.

## Roadmap

- [x] Repository skeleton, gitleaks pre-commit hook
- [x] Verified Kali arm64 image download and qcow2 conversion
- [x] Scripted UTM VM creation (AppleScript + config.plist), cloud-init first boot
- [x] Provisioning: generic kernel, nftables, Docker, ARTEX pinned to `v0.7.1`
- [x] Tool modules `web`, `ad`, `wifi`, `creds`, `secrets`
- [x] `artex-worker-plus`: optional worker image with internal-network tooling over SOCKS (Stufe 1)
- [x] `rawops`: optional scope-gated MCP helper for agent raw-packet / L2 tools (Stufe 2)
- [x] Launcher app (start/stop on open/quit, crash recovery)
- [ ] Optional MLX backend on the host (scripted; not yet validated on-device)
- [ ] Hardware compatibility reports
- [ ] `kritis-reporting` templates

## Contributing

Issues and pull requests are welcome. Run `bin/setup-hooks.sh` once after cloning so that
every commit passes the gitleaks and personal-path checks, and keep shell scripts clean under
`shellcheck`. Never commit real IP addresses, hostnames, customer names, scan results or
secrets: use RFC 5737 / RFC 1918 addresses and `example.com` in examples.

## Credits

- [**ARTEX**](https://github.com/BaaRai/ARTEX), maintained by BaaRai and contributors as the
  community continuation of the original ARTEX by [**Autumn-27**](https://github.com/Autumn-27).
  cidercell clones ARTEX at provisioning time and does not include or modify its code
  (AGPL-3.0).
- [UTM](https://github.com/utmapp/UTM), [QEMU](https://www.qemu.org),
  [Kali Linux](https://www.kali.org) and [MLX](https://github.com/ml-explore/mlx).

## License

Copyright 2026 the cidercell authors. Licensed under the [Apache License 2.0](LICENSE).
ARTEX and every tool installed into the VM keep their own licenses.

<sub>No apples were harmed in the making of this VM. Some were pressed.</sub>
