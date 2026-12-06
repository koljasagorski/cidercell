# Security Policy

cidercell builds an **offensive-security lab**. That makes two things especially important:
you keep the blast radius inside the VM, and you handle any weakness in cidercell itself
responsibly.

## Reporting a vulnerability

Please report security issues in cidercell **privately**, not as public issues:

- Open a [GitHub Security Advisory](https://github.com/koljasagorski/cidercell/security/advisories/new), or
- email the maintainer (see the git history / profile) with `cidercell security` in the subject.

Include what you found, how to reproduce it, and the impact. Please give us a reasonable
window to fix it before public disclosure. There is no bug-bounty programme; this is a
hobby/community project.

## Scope

In scope:
- The provisioning scripts, the launcher app, the rawops MCP server, the firewall rules
  and anything that could let the VM's isolation fail (host reachable from a target
  network, secrets leaking into the repo, the agent escaping its intended boundary).

Out of scope:
- Vulnerabilities in ARTEX itself (report to the [ARTEX project](https://github.com/BaaRai/ARTEX)),
  in Kali, UTM, QEMU or Docker — report those upstream.
- Findings that require you to already have root in the VM you control.

## Design assumptions (please don't file these as bugs)

- The VM is **hostile by design**: it runs attacker tooling. It is isolated from the host
  by a management-only network and a default-deny guest firewall, not trusted.
- `MOD_RAWOPS` deliberately gives an autonomous agent raw-packet reach. It is **off by
  default**, scope-gated, token-authenticated and audit-logged. Turning it on, and arming
  active attacks, is an explicit operator decision that requires written authorization for
  the target network.
- Secrets live only in mode-0600 files inside the VM and in `$HOME/VMs/cidercell` on the
  host. The repo contains only `*.example` files. A real secret in the repo **is** a bug —
  please report it.

## Supported versions

This project tracks `main`. Security fixes land there; there are no long-term support
branches.
