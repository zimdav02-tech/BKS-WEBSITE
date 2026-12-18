import assert from "node:assert/strict";
import test from "node:test";
import * as XLSX from "xlsx";
import { canViewReports, navItemVisible } from "../src/lib/access.ts";
import {
  buildReportDocument,
  lusakaDate,
  periodChange,
  reportMoney,
  reportPresetRange,
} from "../src/lib/reports-admin.ts";
import { reportCsv, reportPdf, reportWorkbook } from "../src/lib/reports-export.ts";

test("report navigation follows the reporting roles", () => {
  assert.equal(canViewReports(["super_admin"]), true);
  assert.equal(canViewReports(["admin"]), true);
  assert.equal(canViewReports(["finance"]), true);
  assert.equal(canViewReports(["manager"]), true);
  assert.equal(canViewReports(["operations"]), true);
  assert.equal(canViewReports(["support"]), true);
  assert.equal(canViewReports(["driver"]), false);
  assert.equal(canViewReports(["housekeeping"]), false);
  assert.equal(canViewReports(["customer"]), false);
  assert.equal(navItemVisible("/admin/reports", ["support"]), true);
  assert.equal(navItemVisible("/admin/reports", ["operations"]), true);
  assert.equal(navItemVisible("/admin/reports", ["driver"]), false);
  assert.equal(navItemVisible("/admin/reports", ["housekeeping"]), false);
});

test("reporting periods use the Lusaka calendar and a Monday week", () => {
  const morning = new Date("2026-12-18T06:30:00Z");
  assert.equal(lusakaDate(morning), "2026-12-18");
  assert.deepEqual(reportPresetRange("today", morning), { from: "2026-12-18", to: "2026-12-18" });
  assert.deepEqual(reportPresetRange("week", morning), { from: "2026-12-14", to: "2026-12-18" });
  assert.deepEqual(reportPresetRange("month", morning), { from: "2026-12-01", to: "2026-12-18" });
  assert.deepEqual(reportPresetRange("quarter", morning), { from: "2026-10-01", to: "2026-12-18" });
  assert.deepEqual(reportPresetRange("year", morning), { from: "2026-01-01", to: "2026-12-18" });
  const lateEvening = new Date("2026-12-18T22:30:00Z");
  assert.equal(lusakaDate(lateEvening), "2026-12-19");
});

test("comparison text is calculated from the two periods", () => {
  assert.equal(periodChange(110, 100), "Up 10% on the previous period");
  assert.equal(periodChange(80, 100), "Down 20% on the previous period");
  assert.equal(periodChange(5, 0), "No earlier activity to compare");
  assert.equal(periodChange(4, null), "No earlier period to compare");
});

test("verified money is labelled separately from a quote", () => {
  assert.equal(reportMoney(400, "ZMW"), "ZMW 400.00");
  const document = buildReportDocument(
    {
      period: { from: "2026-12-01", to: "2026-12-18" },
      currencyNote: "Amounts stay in their recorded currency.",
      finance: {
        quoted: 1500,
        outstanding: 1100,
        byCurrency: [{ currency: "ZMW", verified: 400, pending: 100, refunded: 25 }],
        rows: [
          {
            reference: "PAY-OK",
            amount: 400,
            currency: "ZMW",
            status: "approved",
            customer: "Report Customer",
          },
        ],
      },
    },
    "finance",
    "18 Dec 2026, 08:00 CAT",
  );
  assert.equal(
    document.summary.some(
      (item) => item.label.startsWith("Verified") && item.value === "ZMW 400.00",
    ),
    true,
  );
  assert.equal(
    document.summary.some(
      (item) => item.label === "Quoted booking value" && item.value === "ZMW 1,500.00",
    ),
    true,
  );
  assert.equal(
    document.summary.some(
      (item) => item.value === "ZMW 1,500.00" && item.label.includes("Verified"),
    ),
    false,
  );
  const csv = reportCsv(document);
  assert.match(csv, /^BKS Investment Group/);
  assert.match(csv, /PAY-OK/);
  assert.match(csv, /18 Dec 2026, 08:00 CAT/);
  const book = reportWorkbook(document);
  const summary = XLSX.utils.sheet_to_json<(string | number)[]>(book.Sheets.Summary, { header: 1 });
  assert.equal(summary[0]?.[0], "BKS Investment Group");
  const pdf = new Uint8Array(reportPdf(document));
  assert.equal(String.fromCharCode(...pdf.slice(0, 5)), "%PDF-");
});
