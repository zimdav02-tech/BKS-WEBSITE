#!/bin/sh
set -eu
cd "$(dirname "$0")/.."
sudo -u postgres psql -c "DROP DATABASE IF EXISTS bks_security;"
sudo -u postgres psql -c "CREATE DATABASE bks_security;"
sudo -u postgres psql -d bks_security -v ON_ERROR_STOP=1 -f tests/role-access-bootstrap.sql
for file in supabase/migrations/*.sql; do
  echo "Applying $file"
  sudo -u postgres psql -d bks_security -v ON_ERROR_STOP=1 -f "$file"
done
sudo -u postgres psql -d bks_security -v ON_ERROR_STOP=1 -f tests/security-rls-storage.sql
echo "Security storage and RLS checks passed"
