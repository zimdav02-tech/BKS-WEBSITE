#!/bin/sh
set -eu
cd "$(dirname "$0")/.."
sudo -u postgres psql -c "DROP DATABASE IF EXISTS bks_customer_deletion;"
sudo -u postgres psql -c "CREATE DATABASE bks_customer_deletion;"
sudo -u postgres psql -d bks_customer_deletion -v ON_ERROR_STOP=1 -f tests/role-access-bootstrap.sql
for file in supabase/migrations/*.sql; do
  echo "Applying $file"
  sudo -u postgres psql -d bks_customer_deletion -v ON_ERROR_STOP=1 -f "$file"
done
sudo -u postgres psql -d bks_customer_deletion -v ON_ERROR_STOP=1 -f tests/customer-deletion.sql
echo "customer deletion sql passed"
