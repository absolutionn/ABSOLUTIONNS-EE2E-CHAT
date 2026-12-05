# E2EE Webchat (OPZIS Coursework — Theme 7, Variant 7)

## Environment & Versions
- OS / Shell: EndeavourOS Linux (`x86_64`), Bash
- Go: `1.27.4` (`net/http`, `github.com/coder/websocket`)
- Node.js: `v26.13.1` (ES Modules, built-in Web Crypto API & `node:test`)
- k6: `v2.4.0`
- Browser E2E: Playwright + Chromium (`devDependency` only)

## Setup (Clean State)

    go mod download
    npm install
    npx playwright install chromium
    chmod +x scripts/*.sh

## Running Tests
- Unit (Go + `gofmt` + JS crypto + coverage): `./scripts/test-unit.sh`
- Integration + race detector (`-race`): `./scripts/test-integration.sh`
- End-to-End (Playwright Chromium): `./scripts/test-e2e.sh`
- Load (k6, local `127.0.0.1:18080`, 1 smoke + 3 main runs): `./scripts/test-load.sh`

All scripts are non-interactive, exit with `0` on pass (non-zero on fail), save machine-readable outputs to `artifacts/`, and automatically stop temporary server processes via `trap`.

## Cleanup
Temporary server binaries and background processes are cleaned up automatically by the scripts. To wipe generated outputs: `rm -rf artifacts/*`.

## Security Testing (Lab 11)

Local, non-interactive SAST, DAST, SCA, and secret scanning scripts (prepared for CI in Lab 12):

- `./scripts/test-security-sast.sh [out_dir]` — runs `gosec` (Go), `semgrep` (`p/golang`, `p/javascript`), `govulncheck`, `npm audit`, and `gitleaks` (with narrow `.gitleaks.toml` allowlist).
- `./scripts/test-security-dast.sh [out_dir]` — builds and runs the server locally on `127.0.0.1:18080`, executes headless OWASP ZAP passive + bounded active scan (`configs/zap-dast.yaml`), runs manual threat-model probes (security headers, `405`, path traversal, `404`, cross-origin WS `403`), and cleans up via `trap`.

Saved baseline (`6d43fd9`), pre-suppression (`1aa9a2c`), final (`a973d35`), and isolated JS control reports are stored under `artifacts/sec/`.
