#!/bin/sh
set -eu
cd "$(dirname "$0")/.."
sudo -u postgres psql -c "DROP DATABASE IF EXISTS bks_finance_email;"
sudo -u postgres psql -c "CREATE DATABASE bks_finance_email;"
sudo -u postgres psql -d bks_finance_email -v ON_ERROR_STOP=1 -f tests/role-access-bootstrap.sql
for file in supabase/migrations/*.sql; do
  case "$file" in
    *20261229150000_designated_finance_email.sql) continue ;;
    *20261229160000_finance_password_claim.sql) continue ;;
    *20261230110000_administrative_finance_seed.sql) continue ;;
    *20261230120000_finance_standard_signup.sql) continue ;;
    *20261230140000_finance_verified_access.sql) continue ;;
  esac
  echo "Applying $file"
  sudo -u postgres psql -d bks_finance_email -v ON_ERROR_STOP=1 -f "$file"
done
sudo -u postgres psql -d bks_finance_email -v ON_ERROR_STOP=1 -f tests/finance-email-claim.sql
sudo -u postgres psql -d bks_finance_email -v ON_ERROR_STOP=1 -f supabase/migrations/20261229150000_designated_finance_email.sql
sudo -u postgres psql -d bks_finance_email -v ON_ERROR_STOP=1 -f supabase/migrations/20261229160000_finance_password_claim.sql
sudo -u postgres psql -d bks_finance_email -v ON_ERROR_STOP=1 -f supabase/migrations/20261230110000_administrative_finance_seed.sql
sudo -u postgres psql -d bks_finance_email -v ON_ERROR_STOP=1 -f supabase/migrations/20261230120000_finance_standard_signup.sql
sudo -u postgres psql -d bks_finance_email -v ON_ERROR_STOP=1 -f supabase/migrations/20261230140000_finance_verified_access.sql
sudo -u postgres psql -d bks_finance_email -v ON_ERROR_STOP=1 -f tests/finance-email-claim-after.sql
echo FINANCE_EMAIL_CLAIM_OK
