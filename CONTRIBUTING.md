# Contributing to cidercell

Thanks for wanting to help. cidercell is a scripted, reproducible Kali-in-a-VM pentest lab
for Apple Silicon. Contributions that keep it **reproducible, isolated and honest** are very
welcome.

## Ground rules

1. **Authorised use only.** cidercell is for security work you are allowed to do. Don't
   contribute features whose only purpose is to attack third parties, and don't open issues
   asking for help doing so.
2. **No real data in the repo.** Never commit real IPs, hostnames, customer or personal
   names, scan results, tokens, keys or personal `/Users/...` paths. Use RFC 5737
   (`203.0.113.0/24`, `198.51.100.0/24`) / RFC 1918 addresses, `example.com`, and `$HOME` or
   relative paths. A pre-commit hook and CI enforce this.
3. **Keep the host clean.** The host runs UTM, an optional MLX server and the launcher app —
   nothing else pentest-relevant. Features belong in the VM.
4. **Don't weaken the ARTEX worker sandbox.** `ARTEX_SANDBOX=required` and the per-task
   throwaway worker stay as upstream ships them. Give the agent more reach through a narrow,
   logged boundary (see `provision/rawops/`), not by loosening the sandbox.

## Development setup

```sh
git clone https://github.com/koljasagorski/cidercell
cd cidercell
bin/setup-hooks.sh          # installs the gitleaks + path-guard pre-commit hook
cp cidercell.conf.example cidercell.conf   # your local, git-ignored settings
```

Shell scripts must pass `shellcheck -x`. The rawops server must `python -m py_compile`.
CI runs both, plus gitleaks over the full history.

## Commits and PRs

- **Conventional Commits** in English: `feat:`, `fix:`, `docs:`, `refactor:`, `chore:` …
- Code and comments in English; keep them concise and explain *why*, not *what*.
- One logical change per PR. Describe what you tested (which Mac, which UTM, which stage).
- By contributing you agree your work is licensed under the project's Apache-2.0 licence.

## Good first contributions

- Hardware compatibility reports for USB Wi-Fi / NICs (use the issue template).
- New tool modules behind a feature flag.
- Docs: clearer setup steps, troubleshooting entries, diagrams.
