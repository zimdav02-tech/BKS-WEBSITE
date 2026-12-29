import assert from "node:assert/strict";
import test from "node:test";
import {
  canAccessConsole,
  canAccessFinancePortal,
  isFinancePortalOnly,
} from "../src/lib/access.ts";
import { FINANCE_EMAIL, maskAccountNumber, parseStatementCsv } from "../src/lib/finance.ts";

test("finance portal accounts land on /finance and stay out of the admin console", () => {
  assert.equal(FINANCE_EMAIL, "zambiainfoaccessbankplc@gmail.com");
  assert.equal(canAccessFinancePortal(["finance_admin"]), true);
  assert.equal(canAccessFinancePortal(["finance"]), false);
  assert.equal(canAccessConsole(["finance_admin"], "approved"), false);
  assert.equal(isFinancePortalOnly(["finance_admin"]), true);
  assert.equal(isFinancePortalOnly(["super_admin"]), false);
});

test("account numbers are masked in the interface", () => {
  assert.equal(maskAccountNumber("1234567890"), "******7890");
  assert.equal(maskAccountNumber("12 3456 7890"), "******7890");
});

test("statement import reads bank csv rows", () => {
  const rows = parseStatementCsv(
    "date,amount,direction,description,reference\n2026-12-20,2500,credit,Airport receipt,ZN-1001",
  );
  assert.equal(rows.length, 1);
  assert.equal(rows[0]?.bank_reference, "ZN-1001");
  assert.equal(rows[0]?.amount, 2500);
});
