# Workflows

- `ci.yml` runs on every push and pull request:
  - **shellcheck** over every tracked shell script
  - **gitleaks** over the full history
  - **python** byte-compiles the rawops MCP server
