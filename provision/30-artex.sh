#!/usr/bin/env bash
# ARTEX: clone at the pinned tag, verify the commit, configure .env, build all four
# images (panel, runner, worker, egress proxy) and start the stack with Docker Compose.
# The sandbox stays exactly as upstream ships it: ARTEX_SANDBOX=required.
. "$(dirname "$0")/lib.sh"

ARTEX_DIR=/opt/artex
ARTEX_REPO="${ARTEX_REPO:-https://github.com/BaaRai/ARTEX.git}"
ARTEX_REF="${ARTEX_REF:-v0.7.1}"
ARTEX_COMMIT="${ARTEX_COMMIT:-6479ed70f339057118e32b93df238850eed658b7}"
LLM_BACKEND="${LLM_BACKEND:-cloud}"
MLX_PORT="${MLX_PORT:-8080}"
MLX_MODEL="${MLX_MODEL:-mlx-community/Qwen3-8B-4bit}"
MOD_WORKER_PLUS="${MOD_WORKER_PLUS:-0}"

apt_install git openssl curl
command -v docker >/dev/null || die "docker missing: run 20-docker.sh first"

# --- source at the pinned commit -------------------------------------------
if [ ! -d "$ARTEX_DIR/.git" ]; then
  info "cloning ARTEX $ARTEX_REF"
  git clone --quiet "$ARTEX_REPO" "$ARTEX_DIR"
fi
git config --global --add safe.directory "$ARTEX_DIR"
cd "$ARTEX_DIR"
git fetch --quiet --tags origin
git -c advice.detachedHead=false checkout --quiet "$ARTEX_REF"
HEAD_COMMIT="$(git rev-parse HEAD)"
[ "$HEAD_COMMIT" = "$ARTEX_COMMIT" ] || die "ARTEX $ARTEX_REF is $HEAD_COMMIT, expected $ARTEX_COMMIT (tag moved?)"
ok "ARTEX source at $ARTEX_REF ($HEAD_COMMIT)"

# --- .env --------------------------------------------------------------------
set_env() { # KEY VALUE: replace or append, leave other lines alone
  local tmp; tmp="$(mktemp)"
  awk -v k="$1" -v v="$2" '$0 ~ "^" k "=" {print k "=" v; f=1; next} {print} END {if (!f) print k "=" v}' .env > "$tmp"
  cat "$tmp" > .env; rm -f "$tmp"
}
get_env() { awk -F= -v k="$1" '$1 == k {sub(/^[^=]*=/, ""); print; exit}' .env; }

if [ ! -f .env ]; then
  cp .env.example .env
fi
chmod 600 .env
chown "$CC_USER:$CC_USER" .env
if [ "$(get_env POSTGRES_PASSWORD)" = "change-me-please" ] || [ -z "$(get_env POSTGRES_PASSWORD)" ]; then
  set_env POSTGRES_PASSWORD "$(openssl rand -hex 24)"
fi
[ -n "$(get_env ARTEX_RUNNER_TOKEN)" ] || set_env ARTEX_RUNNER_TOKEN "$(openssl rand -hex 32)"
set_env ARTEX_BIND_ADDR "$MGMT_VM_IP"     # UI reachable from the Mac on the mgmt net (no tunnel)
set_env ARTEX_SANDBOX required            # upstream default, stated explicitly
set_env ARTEX_VERSION "$(git describe --tags --always)"
set_env ARTEX_REVISION "$HEAD_COMMIT"

if [ "$LLM_BACKEND" = "mlx" ]; then
  # mlx_lm.server speaks the OpenAI chat API on the Mac's vmnet address.
  set_env ARTEX_LLM_PROVIDER openai
  set_env ARTEX_LLM_BASE_URL "http://$MGMT_HOST_IP:$MLX_PORT/v1"
  set_env ARTEX_LLM_MODEL "$MLX_MODEL"
  set_env ARTEX_LLM_PRIVATE_ENDPOINTS "$MGMT_HOST_IP:$MLX_PORT"
  [ -n "$(get_env OPENAI_API_KEY)" ] || set_env OPENAI_API_KEY "mlx-local-no-key"
  ok "LLM backend: MLX on the host ($MLX_MODEL)"
else
  ok "LLM backend: cloud. Enter the API key in the ARTEX UI (System > LLM) or in $ARTEX_DIR/.env"
fi

if [ "$MOD_WORKER_PLUS" = 1 ]; then
  set_env ARTEX_WORKER_IMAGE cidercell/artex-worker-plus:local
else
  set_env ARTEX_WORKER_IMAGE artex-worker:local
fi

install -d -o "$CC_USER" -g "$CC_USER" data keys
chown -R "$CC_USER:$CC_USER" "$ARTEX_DIR"

# --- build (only when the commit changed or an image is missing) -------------
images_ok=1
for img in artex:local artex-runner:local artex-worker:local artex-egress-proxy:local; do
  docker image inspect "$img" >/dev/null 2>&1 || images_ok=0
done
if [ "$images_ok" = 0 ] || [ "$(cat "$CC_STATE/artex-built" 2>/dev/null)" != "$HEAD_COMMIT" ]; then
  info "building ARTEX images (first build takes a while)"
  # ARTEX's Dockerfile.runner defaults ARG TARGETARCH=amd64 and cross-compiles the Go runner
  # from it. On Apple Silicon that yields an amd64 binary that dies with "exec format error".
  # Force the guest's native architecture for every image.
  ARCH="$(dpkg --print-architecture)"   # arm64 here; matches Go GOARCH
  export DOCKER_DEFAULT_PLATFORM="linux/$ARCH"
  docker compose build --build-arg TARGETOS=linux --build-arg TARGETARCH="$ARCH" artex artex-runner
  docker compose --profile build-only build --build-arg TARGETOS=linux --build-arg TARGETARCH="$ARCH" artex-worker artex-egress-proxy
  echo "$HEAD_COMMIT" > "$CC_STATE/artex-built"
else
  ok "ARTEX images up to date"
fi

if [ "$MOD_WORKER_PLUS" = 1 ]; then
  info "building cidercell/artex-worker-plus:local"
  docker build -q -t cidercell/artex-worker-plus:local "$CC_PROV_DIR/artex-worker-plus" >/dev/null
fi

docker compose up -d --remove-orphans
info "waiting for ARTEX health"
health="http://$MGMT_VM_IP:$ARTEX_UI_PORT/api/health"
for _ in $(seq 1 90); do
  if curl -fsS "$health" >/dev/null 2>&1; then break; fi
  sleep 2
done
curl -fsS "$health" >/dev/null || die "ARTEX did not become healthy: docker compose logs --tail=120 artex"
ok "ARTEX healthy on $MGMT_VM_IP:$ARTEX_UI_PORT (sandbox: $(get_env ARTEX_SANDBOX))"

# The one-time setup token: stored for the host, never printed.
token="$(docker compose logs artex 2>/dev/null | grep -i 'setup token' | tail -1 | grep -oE '[A-Za-z0-9_-]{16,}' | tail -1 || true)"
if [ -n "$token" ]; then
  umask 077
  printf '%s\n' "$token" > "$CC_STATE/artex-setup-token"
  chown "$CC_USER:$CC_USER" "$CC_STATE/artex-setup-token"
  ok "setup token saved to $CC_STATE/artex-setup-token (mode 600)"
fi
