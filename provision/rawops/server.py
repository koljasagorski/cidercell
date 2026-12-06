#!/usr/bin/env python3
"""cidercell-rawops: a hardened MCP (Streamable HTTP) server that lets the ARTEX agent
drive raw-packet / layer-2 pentest tools the sandboxed worker cannot run itself.

Security model
--------------
* Runs as a dedicated systemd service IN THE VM, on the target network, holding only
  CAP_NET_RAW + CAP_NET_ADMIN (no full root). The ARTEX worker sandbox is untouched.
* Bearer token required on every request (shared with ARTEX's MCP config).
* Every target must be inside an operator-approved scope (/etc/cidercell/rawops-scope).
  The agent cannot widen the scope; only the operator edits that file.
* The management interface and the host are never valid targets.
* Poisoning modes (Responder/mitm6 active, ARP spoof) are refused unless the operator
  armed them in /etc/cidercell/rawops-armed. Analyze/listen-only works without arming.
* Every call is written to an append-only JSONL audit log.

This file is intentionally dependency-light: the official `mcp` SDK for the protocol,
everything else from the standard library.
"""
from __future__ import annotations

import hmac
import ipaddress
import json
import os
import re
import shlex
import signal
import subprocess
import time
import uuid
from datetime import datetime, timezone
from pathlib import Path

from mcp.server.fastmcp import FastMCP
from starlette.middleware.base import BaseHTTPMiddleware
from starlette.responses import JSONResponse

ETC = Path("/etc/cidercell")
SCOPE_FILE = ETC / "rawops-scope"
ARMED_FILE = ETC / "rawops-armed"
TOKEN_FILE = ETC / "rawops.token"
AUDIT_LOG = Path("/var/log/cidercell/rawops-audit.jsonl")
MGMT_IFACE = os.environ.get("CC_MGMT_IFACE", "mgmt0")
JOB_DIR = Path("/run/cidercell-rawops/jobs")


def _ensure_job_dir() -> None:
    # systemd gives us RuntimeDirectory=cidercell-rawops; create the jobs subdir lazily so a
    # bare import (tests, --help) never fails on a read-only /run.
    try:
        JOB_DIR.mkdir(parents=True, exist_ok=True)
    except OSError:
        pass

IFACE_RE = re.compile(r"^[A-Za-z0-9._-]{1,15}$")

mcp = FastMCP("cidercell-rawops")


# --------------------------------------------------------------------------- utils
def _audit(event: str, **fields) -> None:
    rec = {"ts": datetime.now(timezone.utc).isoformat(), "event": event, **fields}
    try:
        AUDIT_LOG.parent.mkdir(parents=True, exist_ok=True)
        with AUDIT_LOG.open("a") as fh:
            fh.write(json.dumps(rec) + "\n")
    except OSError:
        pass


def _scope_networks() -> list[ipaddress._BaseNetwork]:
    nets = []
    if SCOPE_FILE.exists():
        for line in SCOPE_FILE.read_text().splitlines():
            line = line.split("#", 1)[0].strip()
            if not line:
                continue
            try:
                nets.append(ipaddress.ip_network(line, strict=False))
            except ValueError:
                continue
    return nets


def _in_scope(target: str) -> bool:
    """True only if the ENTIRE target (a single IP or a whole CIDR) lies inside an approved
    scope network. A hostname/URL is never auto-approved. A CIDR must be fully contained, so
    a target like 203.0.113.0/8 cannot ride in on a /24 scope entry's base address."""
    try:
        net = ipaddress.ip_network(target, strict=False)
    except ValueError:
        return False
    return any(net.version == s.version and net.subnet_of(s) for s in _scope_networks())


def _armed() -> bool:
    return ARMED_FILE.exists() and ARMED_FILE.read_text().strip() == "I HAVE WRITTEN AUTHORIZATION"


def _target_iface_ok(iface: str) -> bool:
    if not IFACE_RE.match(iface) or iface in (MGMT_IFACE, "lo"):
        return False
    return Path(f"/sys/class/net/{iface}").exists()


def _iface_networks(iface: str) -> list[ipaddress.IPv4Network]:
    """The IPv4 networks configured on an interface (from `ip -o -4 addr`)."""
    nets: list[ipaddress.IPv4Network] = []
    try:
        p = subprocess.run(["ip", "-o", "-4", "addr", "show", "dev", iface],
                           capture_output=True, text=True, timeout=5, check=False)
    except (OSError, subprocess.SubprocessError):
        return nets
    for line in p.stdout.splitlines():
        m = re.search(r"\binet\s+(\d+\.\d+\.\d+\.\d+/\d+)", line)
        if m:
            try:
                nets.append(ipaddress.ip_network(m.group(1), strict=False))
            except ValueError:
                pass
    return nets


def _iface_subnet_in_scope(iface: str) -> bool:
    """True only if the interface has at least one IPv4 network and every one of them lies
    fully inside an approved scope network. Fail-closed: an interface with no IPv4 (not yet on
    the target subnet) is not in scope, so layer-2 tools that act on the whole segment refuse."""
    nets = _iface_networks(iface)
    if not nets:
        return False
    scope = _scope_networks()
    return all(any(n.version == s.version and n.subnet_of(s) for s in scope) for n in nets)


def _run(argv: list[str], timeout: int = 180) -> dict:
    _audit("run", argv=argv)
    try:
        p = subprocess.run(argv, capture_output=True, text=True, timeout=timeout, check=False)
        out = (p.stdout or "") + (p.stderr or "")
        return {"ok": p.returncode == 0, "exit": p.returncode, "output": out[-60000:]}
    except subprocess.TimeoutExpired as e:
        return {"ok": False, "exit": None, "output": f"timeout after {timeout}s\n{e.stdout or ''}"}
    except FileNotFoundError:
        return {"ok": False, "exit": None, "output": f"tool not installed: {argv[0]}"}


def _spawn_job(kind: str, argv: list[str]) -> dict:
    """Start a long-running tool in the background, capturing output to a job file."""
    job_id = f"{kind}-{uuid.uuid4().hex[:8]}"
    out_path = JOB_DIR / f"{job_id}.log"
    _audit("job_start", job=job_id, argv=argv)
    _ensure_job_dir()
    fh = out_path.open("wb")
    proc = subprocess.Popen(argv, stdout=fh, stderr=subprocess.STDOUT, start_new_session=True)
    (JOB_DIR / f"{job_id}.pid").write_text(str(proc.pid))
    (JOB_DIR / f"{job_id}.cmd").write_text(shlex.join(argv))
    return {"job_id": job_id, "pid": proc.pid, "log": str(out_path)}


def _job_pid(job_id: str) -> int | None:
    pf = JOB_DIR / f"{job_id}.pid"
    if not pf.exists():
        return None
    try:
        return int(pf.read_text().strip())
    except ValueError:
        return None


# --------------------------------------------------------------------------- tools
@mcp.tool()
def list_interfaces() -> str:
    """List network interfaces in the VM with state, driver and USB id. The management
    interface is marked and is never a valid target for the raw tools."""
    rows = []
    for d in sorted(Path("/sys/class/net").iterdir()):
        name = d.name
        if name == "lo":
            continue
        state = (d / "operstate").read_text().strip() if (d / "operstate").exists() else "?"
        drv = ""
        drv_link = d / "device" / "driver"
        if drv_link.exists():
            drv = os.path.basename(os.path.realpath(drv_link))
        rows.append({"iface": name, "state": state, "driver": drv,
                     "mgmt": name == MGMT_IFACE, "usable_target": _target_iface_ok(name)})
    return json.dumps(rows, indent=2)


@mcp.tool()
def scope_show() -> str:
    """Show the operator-approved target scope and whether active/poisoning modes are armed.
    The agent cannot change these; ask the operator to edit /etc/cidercell/rawops-scope."""
    nets = [str(n) for n in _scope_networks()]
    return json.dumps({"scope": nets, "armed_for_active_attacks": _armed(),
                       "mgmt_iface": MGMT_IFACE}, indent=2)


@mcp.tool()
def nmap_scan(target: str, profile: str = "discovery") -> str:
    """Run nmap against an in-scope target. profile: discovery | tcp_syn | tcp_connect |
    udp_top | os_detect | full_tcp. Raw profiles (SYN/OS/UDP) need CAP_NET_RAW, which the
    ARTEX worker lacks; this service has it. target must be a single IP or CIDR in scope."""
    try:
        target_net = ipaddress.ip_network(target, strict=False)
    except ValueError:
        return json.dumps({"ok": False, "output": "target must be a single IP or a CIDR, not a hostname"})
    if not _in_scope(target):
        return json.dumps({"ok": False, "output": f"{target} is not fully inside the approved scope (scope_show)"})
    target = str(target_net)  # pass the normalized value to nmap, never the raw string
    profiles = {
        "discovery": ["-sn", "-PR"],
        "tcp_syn": ["-sS", "-T3", "--top-ports", "1000"],
        "tcp_connect": ["-sT", "-T3", "--top-ports", "1000"],
        "udp_top": ["-sU", "-T3", "--top-ports", "50"],
        "os_detect": ["-sS", "-O", "-T3", "--top-ports", "100"],
        "full_tcp": ["-sS", "-T3", "-p-"],
    }
    if profile not in profiles:
        return json.dumps({"ok": False, "output": f"unknown profile; choose one of {list(profiles)}"})
    return json.dumps(_run(["nmap", *profiles[profile], "-oN", "-", target], timeout=1800))


@mcp.tool()
def arp_scan(interface: str) -> str:
    """ARP-scan the local segment on a target interface (layer 2 host discovery).
    Passive to the extent arp-scan is; needs CAP_NET_RAW."""
    if not _target_iface_ok(interface):
        return json.dumps({"ok": False, "output": f"{interface} is not a usable target interface"})
    if not _iface_subnet_in_scope(interface):
        return json.dumps({"ok": False, "output": f"{interface}'s subnet is not fully inside the "
                           "approved scope (arp-scan --localnet would touch the whole segment)"})
    return json.dumps(_run(["arp-scan", "--interface", interface, "--localnet", "--retry", "2"], timeout=300))


@mcp.tool()
def responder_start(interface: str, analyze: bool = True) -> str:
    """Start Responder on a target interface. analyze=True (default) only observes LLMNR/
    NBT-NS/mDNS queries and does not answer them. analyze=False actively poisons and
    requires the operator to have armed the service (scope_show). Returns a job id."""
    if not _target_iface_ok(interface):
        return json.dumps({"ok": False, "output": f"{interface} is not a usable target interface"})
    if not _iface_subnet_in_scope(interface):
        return json.dumps({"ok": False, "output": f"{interface}'s subnet is not fully inside the "
                           "approved scope; Responder acts on the whole L2 segment"})
    if not analyze and not _armed():
        return json.dumps({"ok": False, "output": "active poisoning is not armed; operator must "
                           "write authorization into /etc/cidercell/rawops-armed first"})
    argv = ["responder", "-I", interface]
    argv += ["-A"] if analyze else []
    return json.dumps(_spawn_job("responder", argv))


@mcp.tool()
def mitm6_start(interface: str, target_domain: str) -> str:
    """Start mitm6 (DHCPv6 primary-DNS takeover) on a target interface for an AD domain.
    Active attack: requires the service to be armed by the operator. Returns a job id."""
    if not _target_iface_ok(interface):
        return json.dumps({"ok": False, "output": f"{interface} is not a usable target interface"})
    if not _iface_subnet_in_scope(interface):
        return json.dumps({"ok": False, "output": f"{interface}'s subnet is not fully inside the "
                           "approved scope; mitm6 acts on the whole L2 segment"})
    if not _armed():
        return json.dumps({"ok": False, "output": "mitm6 is an active attack; operator must arm "
                           "the service (/etc/cidercell/rawops-armed) first"})
    if not re.match(r"^[A-Za-z0-9.-]{1,253}$", target_domain):
        return json.dumps({"ok": False, "output": "invalid domain"})
    return json.dumps(_spawn_job("mitm6", ["mitm6", "-i", interface, "-d", target_domain]))


@mcp.tool()
def capture_start(interface: str, bpf: str = "") -> str:
    """Start a tcpdump capture on a target interface, optionally filtered by a BPF
    expression (e.g. 'port 445 or port 88'). Returns a job id; the pcap is in the job log
    directory. Listen-only, no arming required."""
    if not _target_iface_ok(interface):
        return json.dumps({"ok": False, "output": f"{interface} is not a usable target interface"})
    # A BPF token must not start with '-' (that would become a tcpdump flag, e.g. -z postrotate).
    if bpf and not re.fullmatch(r"[A-Za-z0-9()._:/][A-Za-z0-9 ()._:/-]{0,199}", bpf):
        return json.dumps({"ok": False, "output": "BPF filter contains unsupported characters or a leading '-'"})
    pcap = JOB_DIR / f"cap-{uuid.uuid4().hex[:8]}.pcap"
    argv = ["tcpdump", "-i", interface, "-n", "-w", str(pcap)]
    if bpf:
        # End-of-options marker + the whole filter as ONE argument: tcpdump can only read it as
        # a capture expression, never as a flag. Do not shlex.split it into separate tokens.
        argv += ["--", bpf]
    job = _spawn_job("tcpdump", argv)
    job["pcap"] = str(pcap)
    return json.dumps(job)


@mcp.tool()
def job_list() -> str:
    """List background jobs (Responder, mitm6, captures) and whether they are still running."""
    jobs = []
    for pidf in sorted(JOB_DIR.glob("*.pid")):
        job_id = pidf.stem
        pid = _job_pid(job_id)
        running = pid is not None and Path(f"/proc/{pid}").exists()
        cmd = (JOB_DIR / f"{job_id}.cmd").read_text() if (JOB_DIR / f"{job_id}.cmd").exists() else ""
        jobs.append({"job_id": job_id, "pid": pid, "running": running, "cmd": cmd})
    return json.dumps(jobs, indent=2)


@mcp.tool()
def job_output(job_id: str, tail_lines: int = 200) -> str:
    """Return the most recent output lines of a background job."""
    if not re.match(r"^[A-Za-z0-9-]{1,40}$", job_id):
        return "invalid job id"
    log = JOB_DIR / f"{job_id}.log"
    if not log.exists():
        return "no such job"
    lines = log.read_text(errors="replace").splitlines()
    return "\n".join(lines[-tail_lines:])


@mcp.tool()
def job_stop(job_id: str) -> str:
    """Stop a background job (and its process group)."""
    if not re.match(r"^[A-Za-z0-9-]{1,40}$", job_id):
        return "invalid job id"
    pid = _job_pid(job_id)
    if pid is None:
        return "no such job"
    _audit("job_stop", job=job_id, pid=pid)
    try:
        os.killpg(os.getpgid(pid), signal.SIGTERM)
        time.sleep(1)
        if Path(f"/proc/{pid}").exists():
            os.killpg(os.getpgid(pid), signal.SIGKILL)
    except ProcessLookupError:
        pass
    return f"stopped {job_id}"


# --------------------------------------------------------------------------- auth
class BearerAuth(BaseHTTPMiddleware):
    def __init__(self, app, token: str):
        super().__init__(app)
        self._token = token

    async def dispatch(self, request, call_next):
        auth = request.headers.get("authorization", "")
        expected = f"Bearer {self._token}"
        if not self._token or not hmac.compare_digest(auth, expected):
            _audit("auth_reject", path=request.url.path, peer=request.client.host if request.client else "?")
            return JSONResponse({"error": "unauthorized"}, status_code=401)
        return await call_next(request)


def main() -> None:
    token = TOKEN_FILE.read_text().strip() if TOKEN_FILE.exists() else ""
    if not token:
        raise SystemExit(f"no bearer token in {TOKEN_FILE}; provisioning generates it")
    host = os.environ.get("CC_RAWOPS_HOST", "127.0.0.1")
    port = int(os.environ.get("CC_RAWOPS_PORT", "8799"))
    mcp.settings.host = host
    mcp.settings.port = port
    _ensure_job_dir()
    mcp.settings.streamable_http_path = "/mcp"
    # Keep DNS-rebinding protection on, but allow the hostname ARTEX containers use to reach
    # the VM host (host.docker.internal) in addition to loopback.
    ts = mcp.settings.transport_security
    ts.allowed_hosts = ["host.docker.internal:*", "127.0.0.1:*", "localhost:*", "[::1]:*"]
    ts.allowed_origins = ["http://host.docker.internal:*", "http://127.0.0.1:*",
                          "http://localhost:*", "http://[::1]:*"]
    app = mcp.streamable_http_app()
    app.add_middleware(BearerAuth, token=token)
    _audit("startup", host=host, port=port)
    import uvicorn
    uvicorn.run(app, host=host, port=port, log_level="warning")


if __name__ == "__main__":
    main()
