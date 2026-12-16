#!/usr/bin/env bash
set -euo pipefail

export PATH="$(go env GOPATH)/bin:$HOME/.local/bin:$PATH"
OUT_DIR="${1:-artifacts/sec/final}"
mkdir -p "$OUT_DIR"

git rev-parse --short HEAD > "$OUT_DIR/revision.txt"
{
  echo "go: $(go version)"
  echo "node: $(node -v)"
  echo "gosec: $(gosec -version 2>&1 | tr '\n' ' ')"
  echo "semgrep: $(semgrep --version)"
  echo "govulncheck: $(govulncheck -version | head -n 1)"
  echo "gitleaks: $(gitleaks version)"
  echo "zaproxy: $(pacman -Q zaproxy 2>/dev/null || echo 'not-installed-on-runner')"
} > "$OUT_DIR/tool-versions.txt"

FAIL=0

timeout 120s gosec -fmt=json -out="$OUT_DIR/gosec.json" ./... > "$OUT_DIR/gosec.log" 2>&1 || FAIL=1
timeout 120s gosec -fmt=text ./... > "$OUT_DIR/gosec.txt" 2>&1 || true

timeout 180s semgrep scan --metrics=off \
  --config p/javascript --config p/golang \
  --exclude node_modules --exclude artifacts --exclude tests \
  --json --output "$OUT_DIR/semgrep.json" \
  cmd internal web > "$OUT_DIR/semgrep.log" 2>&1 || FAIL=1

timeout 120s govulncheck -json ./... > "$OUT_DIR/govulncheck.json" || FAIL=1
timeout 120s govulncheck ./... > "$OUT_DIR/govulncheck.log" 2>&1 || true

timeout 120s npm audit --json > "$OUT_DIR/npm-audit.json" || FAIL=1
timeout 120s npm audit > "$OUT_DIR/npm-audit.log" 2>&1 || true

timeout 120s gitleaks git -c .gitleaks.toml --report-format json --report-path "$OUT_DIR/gitleaks.json" -v . \
  > "$OUT_DIR/gitleaks.log" 2>&1 || FAIL=1

# Explicit policy gate: verify JSON reports are valid and open findings == 0
node - "$OUT_DIR" << 'NODE' || FAIL=1
const fs = require("fs");
const dir = process.argv[2];

const gosec = JSON.parse(fs.readFileSync(`${dir}/gosec.json`, "utf8"));
const gosecIssues = (gosec.Issues || []).length;

const semgrep = JSON.parse(fs.readFileSync(`${dir}/semgrep.json`, "utf8"));
const semgrepFindings = (semgrep.results || []).length;
const semgrepErrors = (semgrep.errors || []).length;

const npmAudit = JSON.parse(fs.readFileSync(`${dir}/npm-audit.json`, "utf8"));
const npmTotal = npmAudit.metadata?.vulnerabilities?.total ?? 0;

const gitleaksRaw = fs.readFileSync(`${dir}/gitleaks.json`, "utf8").trim();
const gitleaks = gitleaksRaw ? JSON.parse(gitleaksRaw) : [];
const gitleaksCount = Array.isArray(gitleaks) ? gitleaks.length : 0;

console.log(`SAST/SCA/Secrets gate: gosec=${gosecIssues}, semgrep=${semgrepFindings} (errors=${semgrepErrors}), npm=${npmTotal}, gitleaks=${gitleaksCount}`);
if (gosecIssues > 0 || semgrepFindings > 0 || semgrepErrors > 0 || npmTotal > 0 || gitleaksCount > 0) {
  process.exit(1);
}
NODE

exit "$FAIL"
