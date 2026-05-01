#!/usr/bin/env bash
# Provision tenant_paperclip schema in Supabase + dump info needed for Dokploy deploy.
# Run: ssh root@31.97.69.56 'bash -s' < provision-paperclip-tenant.sh
set -uo pipefail
trap 'echo "ERROR at line $LINENO (exit=$?)"' ERR

SLUG="paperclip"
NAME="Paperclip"
SCHEMA="tenant_${SLUG}"

echo "==> 1. Locating supabase-core under /etc/dokploy/compose"
SUPABASE_DIR=""
for d in $(find /etc/dokploy/compose -maxdepth 3 -type d -name "code" 2>/dev/null); do
  if [ -f "$d/scripts/create-tenant.sh" ] && [ -f "$d/.env" ]; then
    SUPABASE_DIR="$d"
    break
  fi
done
if [ -z "$SUPABASE_DIR" ]; then echo "ERROR: not found"; exit 1; fi
echo "    $SUPABASE_DIR"
cd "$SUPABASE_DIR"

# Safe .env reader (no source — .env has bad lines)
get_env() {
  awk -F= -v k="$1" '
    $0 ~ "^[[:space:]]*"k"=" {
      sub("^[[:space:]]*"k"=", "")
      gsub(/^["\047]|["\047]$/, "")
      print
      exit
    }' .env
}

echo
echo "==> 2. Reading vars from .env"
POSTGRES_PASSWORD=$(get_env POSTGRES_PASSWORD)
POOLER_TENANT_ID=$(get_env POOLER_TENANT_ID)
JWT_SECRET=$(get_env JWT_SECRET)
ANON_KEY=$(get_env ANON_KEY)
SERVICE_ROLE_KEY=$(get_env SERVICE_ROLE_KEY)
if [ -z "$POSTGRES_PASSWORD" ]; then echo "ERROR: POSTGRES_PASSWORD missing"; exit 1; fi
echo "    OK (pwd_len=${#POSTGRES_PASSWORD} pooler_tenant=${POOLER_TENANT_ID:-MISSING})"

echo
echo "==> 3. Locating db container"
DB_CONTAINER=$(docker ps --format '{{.Names}}' | grep -Ei 'supabase-db|^supabase.*db$' | head -1)
POOLER_CONTAINER=$(docker ps --format '{{.Names}}' | grep -Ei 'supavisor|pooler' | head -1)
echo "    db:     ${DB_CONTAINER:-NONE}"
echo "    pooler: ${POOLER_CONTAINER:-NONE}"
if [ -z "$DB_CONTAINER" ]; then echo "ERROR: db container not found"; docker ps; exit 1; fi

# psql wrapper — NO -i flag; stderr to stdout for visibility.
PSQL_FILE() {
  # runs SQL piped via stdin to psql via temp file inside container
  local sqlfile="$1"
  docker cp "$sqlfile" "$DB_CONTAINER:/tmp/_paperclip.sql" >/dev/null
  docker exec -e PGPASSWORD="$POSTGRES_PASSWORD" "$DB_CONTAINER" \
    psql -U postgres -d postgres -v ON_ERROR_STOP=1 -f /tmp/_paperclip.sql 2>&1
  local rc=$?
  docker exec "$DB_CONTAINER" rm -f /tmp/_paperclip.sql >/dev/null 2>&1 || true
  return $rc
}

PSQL_C() {
  docker exec -e PGPASSWORD="$POSTGRES_PASSWORD" "$DB_CONTAINER" \
    psql -U postgres -d postgres -v ON_ERROR_STOP=1 -tAc "$1" 2>&1
}

echo
echo "==> 4. Provisioning tenant (idempotent)"
TMPSQL=$(mktemp)
{
  echo "INSERT INTO public.tenants (slug, name, schema_name)"
  echo "  VALUES ('$SLUG', '$NAME', '$SCHEMA')"
  echo "  ON CONFLICT (slug) DO UPDATE SET name = EXCLUDED.name;"
  echo "CREATE SCHEMA IF NOT EXISTS $SCHEMA;"
} > "$TMPSQL"
PSQL_FILE "$TMPSQL" || { echo "ERROR running base SQL"; exit 1; }
rm -f "$TMPSQL"

# Skip example tenant-template.sql — Paperclip owns its schema via Drizzle migrations.
# Drop legacy `projects` table from earlier template runs so the migration bootstrap sees an empty schema.
echo "==> 5. Cleaning legacy template artifacts (Paperclip migrates its own schema)"
TMPSQL=$(mktemp)
{
  echo "DROP TABLE IF EXISTS $SCHEMA.projects CASCADE;"
} > "$TMPSQL"
PSQL_FILE "$TMPSQL" | tail -5 || true
rm -f "$TMPSQL"

echo
echo "==> 6. Verifying"
PSQL_C "\\dn $SCHEMA"
PSQL_C "SELECT id, slug, schema_name FROM public.tenants WHERE slug='$SLUG';"

echo
echo "==> 7. Network detection"
SUPABASE_NETWORK=$(docker network ls --format '{{.Name}}' | grep -Ei '^supabase|supabase_default|supabase-core' | head -1)
echo "    network: ${SUPABASE_NETWORK:-NONE}"

# URL-encode password
ENC_PWD=$(python3 -c 'import urllib.parse,sys; print(urllib.parse.quote(sys.argv[1], safe=""))' "$POSTGRES_PASSWORD")
SP="options=-csearch_path%3D${SCHEMA}%2Cpublic"

echo
cat <<EOF
================ COPY-PASTE BACK TO CLAUDE ================

DATABASE_URL_POOLER=postgresql://postgres.${POOLER_TENANT_ID}:${ENC_PWD}@${POOLER_CONTAINER:-MISSING}:6543/postgres?${SP}
DATABASE_URL_DIRECT=postgresql://postgres:${ENC_PWD}@${DB_CONTAINER}:5432/postgres?${SP}

SUPABASE_NETWORK=${SUPABASE_NETWORK}
POOLER_TENANT_ID=${POOLER_TENANT_ID}
DB_CONTAINER=${DB_CONTAINER}
POOLER_CONTAINER=${POOLER_CONTAINER}

============================================================
EOF
