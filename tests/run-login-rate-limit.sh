#!/bin/sh
set -eu
cd "$(dirname "$0")/.."
sudo -u postgres psql -c "DROP DATABASE IF EXISTS bks_login_limit;"
sudo -u postgres psql -c "CREATE DATABASE bks_login_limit;"
sudo -u postgres psql -d bks_login_limit -v ON_ERROR_STOP=1 -f tests/role-access-bootstrap.sql
# Bootstrap the original schema, then follow Cloud's Drizzle order: 0024
# (managed Auth hardening) must precede 0026 (separate IP/account limits).
for file in supabase/migrations/*.sql; do
  case "$file" in
    supabase/migrations/20261228*) break ;;
  esac
  echo "Applying $file"
  sudo -u postgres psql -d bks_login_limit -v ON_ERROR_STOP=1 -f "$file"
done
for file in drizzle/migrations/*.sql; do
  case "$file" in
    drizzle/migrations/00[01]?_*|drizzle/migrations/002[0-3]_*) continue ;;
  esac
  sudo -u postgres psql -d bks_login_limit -v ON_ERROR_STOP=1 -f "$file"
done
# Managed Supabase installs pgcrypto in extensions, not public.
sudo -u postgres psql -d bks_login_limit -v ON_ERROR_STOP=1 \
  -c 'CREATE SCHEMA IF NOT EXISTS extensions; ALTER EXTENSION pgcrypto SET SCHEMA extensions;'
sudo -u postgres psql -d bks_login_limit -v ON_ERROR_STOP=1 -f tests/security-hardening.sql
sudo -u postgres psql -d bks_login_limit -v ON_ERROR_STOP=1 -f tests/login-rate-limit.sql
echo "login rate limit sql passed"
