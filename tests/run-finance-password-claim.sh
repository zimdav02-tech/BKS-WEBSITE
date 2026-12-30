#!/bin/sh
set -eu
cd "$(dirname "$0")/.."
sudo -u postgres psql -c "DROP DATABASE IF EXISTS bks_finance_claim;"
sudo -u postgres psql -c "CREATE DATABASE bks_finance_claim;"
sudo -u postgres psql -d bks_finance_claim -v ON_ERROR_STOP=1 -f tests/role-access-bootstrap.sql
for file in supabase/migrations/*.sql; do
  if [ "$file" = "supabase/migrations/20261230120000_finance_standard_signup.sql" ]; then
    sudo -u postgres psql -d bks_finance_claim -v ON_ERROR_STOP=1 -f tests/finance-pending-upgrade.sql
  fi
  echo "Applying $file"
  sudo -u postgres psql -d bks_finance_claim -v ON_ERROR_STOP=1 -f "$file"
done
sudo -u postgres psql -d bks_finance_claim -v ON_ERROR_STOP=1 -f tests/finance-password-claim.sql
sudo -u postgres psql -d bks_finance_claim -v ON_ERROR_STOP=1 -f tests/finance-verified-access.sql
echo FINANCE_PASSWORD_CLAIM_OK
