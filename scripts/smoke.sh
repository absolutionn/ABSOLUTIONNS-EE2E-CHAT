#!/usr/bin/env bash
set -euo pipefail

BASE_URL="${1:?Usage: smoke.sh <base_url> [expected_commit] [timeout_sec]}"
EXPECTED_COMMIT="${2:-}"
TIMEOUT_SEC="${3:-90}"
BASE_URL="${BASE_URL%/}"

echo "=== SMOKE TARGET: $BASE_URL (expected commit: ${EXPECTED_COMMIT:-any}, timeout: ${TIMEOUT_SEC}s) ==="

DEADLINE=$(( $(date +%s) + TIMEOUT_SEC ))
READY_BODY=""
while true; do
  if READY_BODY=$(curl -fsS --max-time 10 "${BASE_URL}/ready" 2>/dev/null); then
    echo "Ready check OK: $READY_BODY"
    break
  fi
  if (( $(date +%s) >= DEADLINE )); then
    echo "ERROR: Service at ${BASE_URL}/ready did not become ready within ${TIMEOUT_SEC}s" >&2
    exit 1
  fi
  sleep 3
done

VERSION_BODY=$(curl -fsS --max-time 10 "${BASE_URL}/version")
echo "Version check: $VERSION_BODY"

node - "$VERSION_BODY" "$EXPECTED_COMMIT" << 'NODE'
const info = JSON.parse(process.argv[2]);
const expected = process.argv[3];
if (!info.commit || info.commit === "dev") {
  console.error("WARNING: running dev build commit:", info.commit);
}
if (expected && info.commit !== expected && !info.commit.startsWith(expected) && !expected.startsWith(info.commit)) {
  console.error(`ERROR: commit mismatch! got=${info.commit}, expected=${expected}`);
  process.exit(1);
}
console.log(`Verified commit match: ${info.commit}`);
NODE

# Check security headers on GET /
HEADERS=$(curl -fsS -D - -o /dev/null --max-time 10 "${BASE_URL}/")
echo "$HEADERS" | grep -iq '^x-content-type-options: nosniff'
echo "$HEADERS" | grep -iq '^x-frame-options: DENY'
echo "$HEADERS" | grep -iq '^content-security-policy:.*default-src '\''self'\'''
echo "Security headers OK"

# Check 405 Method Not Allowed on GET /api/rooms
CODE_405=$(curl -sS -o /dev/null -w '%{http_code}' --max-time 10 "${BASE_URL}/api/rooms")
if [[ "$CODE_405" != "405" ]]; then
  echo "ERROR: GET /api/rooms returned $CODE_405, expected 405" >&2
  exit 1
fi
echo "Method restriction (405) OK"

# Create synthetic room
ROOM_ID=$(curl -fsS --max-time 10 -X POST "${BASE_URL}/api/rooms" \
  | node -e 'const d = JSON.parse(require("fs").readFileSync(0,"utf8")); if (!/^[a-f0-9]{32}$/.test(d.roomId)) process.exit(1); console.log(d.roomId);')
echo "Synthetic room created: $ROOM_ID"

# Verify forged cross-origin WS is rejected with 403 (CSWSH check via curl)
CODE_403=$(curl -sS --max-time 10 -o /dev/null -w '%{http_code}' \
  -H "Connection: Upgrade" \
  -H "Upgrade: websocket" \
  -H "Sec-WebSocket-Version: 13" \
  -H "Sec-WebSocket-Key: dGhlIHNhbXBsZSBub25jZQ==" \
  -H "Origin: https://evil.example" \
  "${BASE_URL}/ws?room=${ROOM_ID}")
if [[ "$CODE_403" != "403" ]]; then
  echo "ERROR: Forged Origin WS expected 403, got $CODE_403" >&2
  exit 1
fi
echo "CSWSH forged Origin check (403) OK"

# Connect valid WS, verify peers=1 status frame, close, and confirm RAM cleanup (404)
node - "$BASE_URL" "$ROOM_ID" << 'NODE'
const [baseUrl, roomId] = process.argv.slice(2);
const wsUrl = baseUrl.replace(/^http/, "ws") + `/ws?room=${roomId}`;

await new Promise((resolve, reject) => {
  const timer = setTimeout(() => reject(new Error("WS status timeout")), 10000);
  const ws = new WebSocket(wsUrl);
  ws.addEventListener("message", (ev) => {
    const msg = JSON.parse(String(ev.data));
    if (msg.type === "status" && msg.peers === 1) {
      ws.addEventListener("close", () => { clearTimeout(timer); resolve(); }, { once: true });
      ws.close(1000, "smoke-done");
    }
  });
  ws.addEventListener("error", (err) => {
    clearTimeout(timer);
    reject(new Error(`WS error: ${err.message || "connection failed"}`));
  });
});
console.log("WebSocket status (peers=1) OK and disconnected");

let afterRes;
for (let i = 0; i < 25; i++) {
  afterRes = await fetch(`${baseUrl}/ws?room=${roomId}`);
  if (afterRes.status === 404) break;
  await afterRes.body?.cancel();
  await new Promise((r) => setTimeout(r, 200));
}
if (afterRes.status !== 404) {
  throw new Error(`Expected synthetic room cleanup (404), got ${afterRes.status}`);
}
console.log("Synthetic room RAM cleanup (404) OK");
NODE

echo "=== SMOKE PASSED ==="
