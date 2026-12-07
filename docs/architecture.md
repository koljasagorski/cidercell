# Architecture

cidercell keeps a hard line between the **host** (your Mac, which stays clean) and the **VM**
(a hostile-by-design Kali box that runs all the attacker tooling).

```
                         macOS host (Apple Silicon)
  ┌──────────────────────────────────────────────────────────────────────┐
  │  UTM / QEMU                     cidercell.app (menu bar)   MLX (opt.)  │
  │  (headless Kali VM)             start.sh / stop.sh         mlx_lm.server│
  │        │                              │                        │       │
  │        │  vmnet "Shared" 10.13.37.0/24 (management only)       │       │
  │        │  host 10.13.37.1  ──────────────────────────────── bound to   │
  │        │                                                   10.13.37.1  │
  └────────┼───────────────────────────────────────────────────────────────┘
           │ mgmt0 = 10.13.37.137   Mac browser ─▶ http://10.13.37.137:8787
  ┌────────┼───────────────────────────────────────────────────────────────┐
  │        ▼                              Kali arm64 VM (generic kernel)     │
  │  nftables (default-deny): SSH + ARTEX only from the management net       │
  │                                                                          │
  │  Docker ── ARTEX ───────────────────────────────────────────────────┐   │
  │   postgres · artex (UI 10.13.37.137:8787) · artex-runner ·           │   │
  │   artex-worker(+plus) · artex-egress-proxy (scope-gated SOCKS/HTTP)  │   │
  │                                                                      │   │
  │  cidercell-rawops (opt., MOD_RAWOPS): CAP_NET_RAW/ADMIN, MCP to ARTEX│   │
  │                                                                      │   │
  │  Passed-through USB ──▶ target NICs / USB-Wi-Fi (operator-opened)    │   │
  └──────────────────────────────────────────────────────────────────────┘
```

## Host side (stays clean)

- **UTM + QEMU.** QEMU, not Apple Virtualization — only QEMU can pass through arbitrary USB
  devices (Wi-Fi adapters, USB-NICs), which is the whole point of a *local* pentest box.
- **Launcher app** (`~/Applications/cidercell.app`): starts the VM on open, stops it on quit.
  No autostart, no LaunchAgent — the only way cidercell runs is you opening it.
- **Optional MLX server** for local LLM inference, bound to the management address (never
  `0.0.0.0`), so the VM's agent can use a local model instead of a cloud API.
- Nothing pentest-relevant otherwise. The attack tools are *in the VM*.

## The management network

A dedicated UTM "Shared" (vmnet) network, `10.13.37.0/24`. The host is `.1`, the VM is `.137`
(pinned by MAC → `mgmt0` via systemd-networkd). This host-only network carries **only** SSH and
the ARTEX UI. Target networks arrive on *separate* passed-through USB interfaces and never touch
`mgmt0`.

## Guest firewall

An nftables table `inet cidercell` (it coexists with Docker's rules rather than flushing them):

- **input:** SSH and the ARTEX UI (port 8787) only from the management net on `mgmt0`;
  everything else dropped.
- **forward:** Docker bridges route as normal; nothing is allowed to route *into* the management
  net from a target interface.
- Target interfaces stay **down and silent** until the operator explicitly opens one with the
  `cidercell-net` helper (which refuses to touch `mgmt0`).

## ARTEX, unchanged

ARTEX runs from its upstream Docker Compose at a pinned tag. `ARTEX_SANDBOX=required`; each task
gets a throwaway worker with `cap_drop: ALL`; outbound traffic is forced through the scope-gated
egress proxy. cidercell does **not** patch ARTEX or loosen that sandbox.

- **Stufe 1 (TCP/UDP internal):** the `artex-worker-plus` image adds SMB/AD/LDAP/Kerberos/ADCS
  tooling that the agent runs *through the task's SOCKS proxy* (`pc <tool>`).
- **Stufe 2 (raw packets):** the separate `cidercell-rawops` MCP service — see
  [rawops.md](rawops.md).

## Reaching the UI

The VM is headless. ARTEX publishes its UI bound to the VM's management IP alone
(`10.13.37.137:8787`), so you browse to **`http://10.13.37.137:8787`** on your Mac directly — no
SSH tunnel. Two firewall rules keep it on the host-only management network: an `input` rule that
accepts the port only from the mgmt subnet on `mgmt0`, and a **prerouting guard** that drops UI
traffic arriving on any other interface *before* Docker's DNAT can forward it to the container
(Docker's published-port DNAT bypasses the `input` chain, so the guard is what actually isolates
the panel from a passed-through target NIC). It is never reachable from a target interface or the
internet. `bin/start.sh` (and the launcher's *Open ARTEX UI*) open that URL for you.
