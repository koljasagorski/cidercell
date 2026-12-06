#!/usr/bin/env bash
# Docker Engine from the Kali repositories (ARTEX needs Engine 24+, Compose v2, buildx).
# get.docker.com does not support Kali, ARTEX' own install.sh uses the same packages.
. "$(dirname "$0")/lib.sh"

apt_install docker.io docker-cli docker-compose docker-buildx

# Docker's default pools (172.17-31.x, 192.168.x) collide with many customer LANs.
# ARTEX creates one network per task, so give Docker its own, unlikely range.
DOCKER_POOL="${DOCKER_POOL:-10.213.0.0/16}"
DOCKER_BIP="${DOCKER_BIP:-10.212.255.1/24}"
install -d -m 755 /etc/docker
cat > /etc/docker/daemon.json.new <<JSON
{
  "bip": "$DOCKER_BIP",
  "default-address-pools": [ { "base": "$DOCKER_POOL", "size": 24 } ],
  "log-driver": "json-file",
  "log-opts": { "max-size": "10m", "max-file": "3" }
}
JSON
if ! cmp -s /etc/docker/daemon.json.new /etc/docker/daemon.json 2>/dev/null; then
  mv /etc/docker/daemon.json.new /etc/docker/daemon.json
  DOCKER_RESTART=1
else
  rm -f /etc/docker/daemon.json.new
fi

systemctl enable --now docker.service >/dev/null
if [ "${DOCKER_RESTART:-0}" = 1 ]; then systemctl restart docker.service; fi
usermod -aG docker "$CC_USER"

docker version --format 'engine {{.Server.Version}}' >/dev/null
docker compose version >/dev/null || die "docker compose v2 plugin missing"
docker buildx version >/dev/null || die "docker buildx missing"
ok "docker: $(docker version --format '{{.Server.Version}}'), $(docker compose version --short) compose, buildx $(docker buildx version | awk '{print $2}')"
