#!/usr/bin/env bash
# MLX model server on the host, bound ONLY to the vmnet bridge address (never 0.0.0.0).
#   mlx/serve.sh start | stop | status | cleanup
# The bridge address exists only while the VM runs, so bin/start.sh starts this
# after the VM is up. Models are cached in mlx/models (git-ignored).
set -euo pipefail
. "$(dirname "$0")/../bin/lib.sh"
cc_load_config

VENV="$CC_ROOT/mlx/.venv"
PIDFILE="$CC_RUN/mlx.pid"
export HF_HOME="$CC_ROOT/mlx/models"
mkdir -p "$CC_RUN" "$CC_LOG"

ours() { # pid -> is it our mlx server?
  [ -n "${1:-}" ] && ps -p "$1" -o command= 2>/dev/null | grep -q 'mlx_lm.server'
}
pid() { cat "$PIDFILE" 2>/dev/null || true; }

case "${1:-}" in
  start)
    [ -x "$VENV/bin/python" ] || die "MLX not installed: mlx/setup.sh"
    if ours "$(pid)"; then ok "MLX server already running (pid $(pid))"; exit 0; fi
    cc_wait_for 30 sh -c "ifconfig | grep -q 'inet $MGMT_HOST_IP '" \
      || die "vmnet bridge $MGMT_HOST_IP not up (is the VM running?)"
    nohup "$VENV/bin/python" -m mlx_lm.server --model "$MLX_MODEL" \
      --host "$MGMT_HOST_IP" --port "$MLX_PORT" >>"$CC_LOG/mlx.log" 2>&1 &
    echo $! > "$PIDFILE"
    if cc_wait_for 300 curl -fsS "http://$MGMT_HOST_IP:$MLX_PORT/v1/models"; then
      ok "MLX server on http://$MGMT_HOST_IP:$MLX_PORT/v1 ($MLX_MODEL)"
    else
      die "MLX server did not answer, see $CC_LOG/mlx.log"
    fi ;;
  stop)
    p="$(pid)"
    if ours "$p"; then kill "$p"; cc_wait_for 15 sh -c "! kill -0 $p" || kill -9 "$p" 2>/dev/null || true; ok "MLX server stopped"; fi
    rm -f "$PIDFILE" ;;
  cleanup)
    p="$(pid)"
    if [ -n "$p" ]; then
      if ours "$p"; then warn "stopping orphaned MLX server (pid $p)"; kill "$p" 2>/dev/null || true; fi
      rm -f "$PIDFILE"
    fi ;;
  status)
    if ours "$(pid)"; then echo "running (pid $(pid))"; else echo "stopped"; fi ;;
  *) echo "usage: $0 start|stop|status|cleanup" >&2; exit 1 ;;
esac
