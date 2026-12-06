# cidercell artex-worker-plus: ARTEX per-task worker with internal-network tooling.
#
# Drop-in for artex-worker:local, selected via ARTEX_WORKER_IMAGE. It keeps the
# upstream worker contract: uid/gid 10001, /workspace, artex-exec-wrap, no setuid
# binaries. The runner still starts it read-only, with cap_drop ALL, on the task's
# internal network; the only way out is the scope-gated egress proxy. TCP tools reach
# targets through it via `pc <tool> ...` (proxychains over the task's SOCKS5 proxy).
# Raw-socket work (ARP, SYN/UDP scans, Responder, mitm6) is impossible here by design.
FROM artex-worker:local AS upstream

FROM kalilinux/kali-rolling
RUN set -eux; \
    apt-get update; \
    apt-get install -y --no-install-recommends \
      bash ca-certificates curl dnsutils git iputils-ping jq netcat-openbsd nmap \
      openssh-client perl python3 procps proxychains4 \
      netexec python3-impacket impacket-scripts bloodhound.py certipy-ad \
      enum4linux-ng python3-ldapdomaindump smbclient ldap-utils \
      nuclei httpx-toolkit ffuf sqlmap seclists wordlists; \
    rm -rf /var/lib/apt/lists/*; \
    groupadd -g 10001 exec; \
    useradd -u 10001 -g 10001 -d /home/exec -m -s /bin/bash exec; \
    mkdir -p /workspace /home/exec /usr/local/lib/artex-pycache; \
    chown -R 10001:10001 /workspace /home/exec; \
    find / -xdev -perm /6000 -type f -exec chmod a-s {} +

COPY --from=upstream /usr/local/bin/artex-exec-wrap /usr/local/bin/artex-exec-wrap
COPY pc /usr/local/bin/pc
RUN chmod 0755 /usr/local/bin/artex-exec-wrap /usr/local/bin/pc

USER 10001:10001
WORKDIR /workspace
ENV HOME=/home/exec \
    LANG=C.UTF-8 \
    TERM=xterm \
    WORDLISTS_DIR=/usr/share/seclists \
    FFUF_WORDLISTS_DIR=/usr/share/seclists
CMD ["sleep", "infinity"]
