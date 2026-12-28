#!/bin/sh
set -eu
cd "$(dirname "$0")/.."
sudo -u postgres psql -c "DROP DATABASE IF EXISTS bks_login_limit;"
sudo -u postgres psql -c "CREATE DATABASE bks_login_limit;"
sudo -u postgres psql -d bks_login_limit -v ON_ERROR_STOP=1 -f tests/role-access-bootstrap.sql
for file in supabase/migrations/*.sql; do
  echo "Applying $file"
  sudo -u postgres psql -d bks_login_limit -v ON_ERROR_STOP=1 -f "$file"
done
sudo -u postgres psql -d bks_login_limit -v ON_ERROR_STOP=1 -f tests/security-hardening.sql
sudo -u postgres psql -d bks_login_limit -v ON_ERROR_STOP=1 -f tests/login-rate-limit.sql
echo "login rate limit sql passed"
