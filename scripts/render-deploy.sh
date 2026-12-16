#!/usr/bin/env bash
set -euo pipefail

IMAGE_REF="${1:?Usage: render-deploy.sh <ghcr.io/owner/image@sha256:...> [out_json]}"
OUT_JSON="${2:-artifacts/deploy-result.json}"
TIMEOUT_SEC="${DEPLOY_TIMEOUT_SEC:-300}"

: "${RENDER_API_KEY:?RENDER_API_KEY must be set in CI secrets}"
: "${RENDER_SERVICE_ID:?RENDER_SERVICE_ID must be set in CI secrets}"

if [[ "$IMAGE_REF" != *"@sha256:"* ]]; then
  echo "ERROR: IMAGE_REF must pin an immutable @sha256: digest (got: $IMAGE_REF)" >&2
  exit 1
fi

mkdir -p "$(dirname "$OUT_JSON")"

echo "Triggering Render deploy for immutable digest: $IMAGE_REF"
CREATE_RESP=$(curl -fsS --max-time 30 \
  -X POST "https://api.render.com/v1/services/${RENDER_SERVICE_ID}/deploys" \
  -H "Authorization: Bearer ${RENDER_API_KEY}" \
  -H "Content-Type: application/json" \
  -d "{\"imageUrl\":\"${IMAGE_REF}\"}")

DEPLOY_ID=$(node -e 'const d = JSON.parse(process.argv[1]); console.log(d.id || "");' "$CREATE_RESP")
if [[ -z "$DEPLOY_ID" ]]; then
  echo "ERROR: Render API did not return deploy id: $CREATE_RESP" >&2
  exit 1
fi
echo "Queued Render deployment ID: $DEPLOY_ID"

DEADLINE=$(( $(date +%s) + TIMEOUT_SEC ))
FINAL_STATUS="unknown"
while true; do
  STATUS_RESP=$(curl -fsS --max-time 20 \
    -H "Authorization: Bearer ${RENDER_API_KEY}" \
    "https://api.render.com/v1/services/${RENDER_SERVICE_ID}/deploys/${DEPLOY_ID}")
  FINAL_STATUS=$(node -e 'const d = JSON.parse(process.argv[1]); console.log(d.status || "unknown");' "$STATUS_RESP")
  echo "[$(date -u +%H:%M:%SZ)] deploy=${DEPLOY_ID} status=${FINAL_STATUS}"

  if [[ "$FINAL_STATUS" == "live" ]]; then
    break
  fi
  case "$FINAL_STATUS" in
    build_failed|update_failed|canceled|deactivated|pre_deploy_failed)
      echo "ERROR: Render deployment ended with failure status: $FINAL_STATUS" >&2
      exit 1
      ;;
  esac
  if (( $(date +%s) >= DEADLINE )); then
    echo "ERROR: Render deployment timed out after ${TIMEOUT_SEC}s (last status: $FINAL_STATUS)" >&2
    exit 1
  fi
  sleep 5
done

node - "$DEPLOY_ID" "$FINAL_STATUS" "$IMAGE_REF" "$OUT_JSON" << 'NODE'
const fs = require("fs");
const [deployId, status, imageRef, outPath] = process.argv.slice(2);
fs.writeFileSync(outPath, JSON.stringify({
  deployId,
  status,
  imageRef,
  finishedAt: new Date().toISOString(),
}, null, 2) + "\n");
NODE

echo "Deployment live: id=${DEPLOY_ID} image=${IMAGE_REF}"
