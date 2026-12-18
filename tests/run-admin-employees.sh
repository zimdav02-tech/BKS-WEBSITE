#!/bin/sh
set -eu
cd "$(dirname "$0")/.."
sudo -u postgres psql -c "DROP DATABASE IF EXISTS bks_employees;"
sudo -u postgres psql -c "CREATE DATABASE bks_employees;"
sudo -u postgres psql -d bks_employees -v ON_ERROR_STOP=1 -f tests/role-access-bootstrap.sql
for file in supabase/migrations/*.sql; do
  echo "Applying $file"
  sudo -u postgres psql -d bks_employees -v ON_ERROR_STOP=1 -f "$file"
done
sudo -u postgres psql -d bks_employees -v ON_ERROR_STOP=1 -f tests/admin-employees.sql
