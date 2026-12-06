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
           │ mgmt0 = 10.13.37.137         SSH tunnel: localhost:8787 ─▶ VM:8787
  ┌────────┼───────────────────────────────────────────────────────────────┐
  │        ▼                              Kali arm64 VM (generic kernel)     │
  │  nftables (default-deny): SSH + ARTEX only from the management net       │
  │                                                                          │
  │  Docker ── ARTEX ───────────────────────────────────────────────────┐   │
  │   postgres · artex (UI 127.0.0.1:8787) · artex-runner ·              │   │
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
(pinned by MAC → `mgmt0` via systemd-networkd). This network carries **only** SSH and the
tunnelled ARTEX UI. Target networks arrive on *separate* passed-through USB interfaces and never
touch `mgmt0`.

## Guest firewall

An nftables table `inet cidercell` (it coexists with Docker's rules rather than flushing them):

- **input:** SSH only from the management net on `mgmt0`; everything else dropped.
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

The VM is headless. `bin/start.sh` opens an SSH tunnel so `http://localhost:8787` on your Mac
reaches ARTEX's UI (which binds to `127.0.0.1` inside the VM). You never browse to the VM's IP,
and the UI is never exposed on any network.
