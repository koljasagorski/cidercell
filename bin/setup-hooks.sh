#!/usr/bin/env bash
# Point git at the versioned hooks in .githooks (gitleaks + personal-path guard).
set -euo pipefail
cd "$(dirname "$0")/.."
command -v gitleaks >/dev/null 2>&1 || { echo "Install gitleaks first: brew install gitleaks" >&2; exit 1; }
chmod +x .githooks/*
git config core.hooksPath .githooks
echo "[+] git hooks enabled (core.hooksPath=.githooks)"
