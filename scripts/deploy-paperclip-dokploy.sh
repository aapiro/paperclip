#!/usr/bin/env bash
# Configure env + domain + trigger deploy for paperclip compose in Dokploy.
# Run from your Mac: bash scripts/deploy-paperclip-dokploy.sh
set -euo pipefail

DOKPLOY_URL="https://vukum.com"
API_KEY="dogfay_appqjDjGkWXRoyrgiWRPTMXZnBnnFhjbnOtxnFvihfDFgmNGisdSxfQUzeWjFsnRDPs"
COMPOSE_ID="3aeml1ErPd9_nlmGKDNM5"

# --- Env values (review before running) ---
DATABASE_URL='postgresql://postgres.default-tenant-id:9eb850d25ebbd8234fcc8d470f0bab3af28b1f2809fc8162b22504dd626b9d70@supabase-pooler:6543/postgres?options=-csearch_path%3Dtenant_paperclip%2Cpublic'
PAPERCLIP_PUBLIC_URL='https://paperclip.vukum.com'
PAPERCLIP_HOST='paperclip.vukum.com'
BETTER_AUTH_SECRET='166c799b9bcbaeaebd09ba5c187084e01239c462e265ff24b17211f12d183855'
SUPABASE_NETWORK='compose-synthesize-bluetooth-circuit-lk1ge6_default'

API() {
  curl -s -X POST \
    -H "x-api-key: $API_KEY" \
    -H "Content-Type: application/json" \
    "$DOKPLOY_URL/api/trpc/$1" \
    --data-binary @-
}

show_status() { python3 -c 'import sys,json; d=json.load(sys.stdin); err=d.get("error"); print("ERROR:",err) if err else print("OK")'; }

echo "==> 1. Set env vars on compose"
ENV_BODY=$(python3 -c '
import json, sys
env = "\n".join([
    f"DATABASE_URL={sys.argv[1]}",
    f"PAPERCLIP_PUBLIC_URL={sys.argv[2]}",
    f"PAPERCLIP_HOST={sys.argv[3]}",
    f"BETTER_AUTH_SECRET={sys.argv[4]}",
    f"SUPABASE_NETWORK={sys.argv[5]}",
    ""
])
print(json.dumps({"json": {"composeId": sys.argv[6], "env": env}}))
' "$DATABASE_URL" "$PAPERCLIP_PUBLIC_URL" "$PAPERCLIP_HOST" "$BETTER_AUTH_SECRET" "$SUPABASE_NETWORK" "$COMPOSE_ID")

echo "$ENV_BODY" | API compose.update | show_status

echo
echo "==> 2. Trigger deploy"
echo "{\"json\":{\"composeId\":\"$COMPOSE_ID\"}}" | API compose.deploy | show_status

echo
echo "==> 3. Tail status (poll 10x, 6s interval)"
for i in {1..10}; do
  sleep 6
  STATUS=$(curl -s -H "x-api-key: $API_KEY" \
    "$DOKPLOY_URL/api/trpc/compose.one?input=%7B%22json%22%3A%7B%22composeId%22%3A%22$COMPOSE_ID%22%7D%7D" \
    | python3 -c 'import sys,json; print(json.load(sys.stdin).get("result",{}).get("data",{}).get("json",{}).get("composeStatus","?"))')
  echo "  [$i] composeStatus=$STATUS"
  [[ "$STATUS" == "done" || "$STATUS" == "error" ]] && break
done

echo
echo "==> Done. Check Dokploy UI for live logs:"
echo "  $DOKPLOY_URL"
echo
echo "Add DNS A record: paperclip.vukum.com -> 31.97.69.56"
echo "After DNS propagates, Traefik will issue Let's Encrypt cert automatically."
