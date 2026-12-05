#!/usr/bin/env bash
set -euo pipefail

PROJ_DIR="$PWD"
OUT_DIR="$PROJ_DIR/${1:-artifacts/sec/final}"
mkdir -p "$OUT_DIR"

go build -o /tmp/e2ee-dast-bin ./cmd/server
ADDR="127.0.0.1:18080" WEB_DIR="$PROJ_DIR/web" /tmp/e2ee-dast-bin > "$OUT_DIR/dast-server.log" 2>&1 &
SRV_PID=$!
trap 'kill "$SRV_PID" 2>/dev/null || true; rm -f /tmp/e2ee-dast-bin' EXIT

for _ in $(seq 1 30); do
  curl -sf http://127.0.0.1:18080/health >/dev/null && break
  sleep 0.2
done

(
  cd /usr/share/zaproxy
  ZAP_REPORT_DIR="$OUT_DIR" \
    timeout 300s ./zap.sh -cmd -autorun "$PROJ_DIR/configs/zap-dast.yaml"
) > "$OUT_DIR/zap.log" 2>&1

{
  echo "=== MANUAL-1: Response headers on GET / ==="
  curl -sS -D - -o /dev/null http://127.0.0.1:18080/

  echo "=== MANUAL-2: Disallowed method GET /api/rooms (expect 405) ==="
  curl -sS -i http://127.0.0.1:18080/api/rooms

  echo "=== MANUAL-3: Path traversal probe GET /../../etc/passwd ==="
  curl -sS -i --path-as-is http://127.0.0.1:18080/../../etc/passwd

  echo "=== MANUAL-4: Missing room WS upgrade (expect 404) ==="
  curl -sS -i "http://127.0.0.1:18080/ws?room=nonexistent"

  echo "=== MANUAL-5: Forged cross-origin WS upgrade (expect 403 CSWSH block) ==="
  ROOM_ID=$(curl -sS -X POST http://127.0.0.1:18080/api/rooms | node -e 'console.log(JSON.parse(require("fs").readFileSync(0,"utf8")).roomId)')
  echo "Created synthetic room: $ROOM_ID"
  curl -sS -N --max-time 3 -i \
    -H "Connection: Upgrade" \
    -H "Upgrade: websocket" \
    -H "Sec-WebSocket-Version: 13" \
    -H "Sec-WebSocket-Key: dGhlIHNhbXBsZSBub25jZQ==" \
    -H "Origin: https://evil.example" \
    "http://127.0.0.1:18080/ws?room=$ROOM_ID"
  echo ""
} > "$OUT_DIR/manual-dast.log" 2>&1
