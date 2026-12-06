#!/usr/bin/env bash
# Run all provisioning steps in order. Idempotent; exit code 100 = reboot and rerun.
#   sudo ./run.sh            all steps
#   sudo ./run.sh 30-artex   only the named steps
set -uo pipefail
cd "$(dirname "$0")" || exit 1
LOG_DIR=/var/log/cidercell
mkdir -p "$LOG_DIR"
LOG="$LOG_DIR/provision-$(date +%Y%m%d-%H%M%S).log"
steps=("$@")
[ "${#steps[@]}" -gt 0 ] || steps=(00-base 10-firewall 20-docker 30-artex 40-tools 50-wifi 60-shared 70-rawops)
for s in "${steps[@]}"; do
  printf '\n\033[35m=== %s ===\033[0m\n' "$s" | tee -a "$LOG"
  bash "./$s.sh" 2>&1 | tee -a "$LOG"
  rc=${PIPESTATUS[0]}
  if [ "$rc" -ne 0 ]; then
    echo "step $s exited with $rc (log: $LOG)" | tee -a "$LOG"
    exit "$rc"
  fi
done
echo "all steps done (log: $LOG)" | tee -a "$LOG"
