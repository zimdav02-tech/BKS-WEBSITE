import assert from "node:assert/strict";
import test from "node:test";
import { changedFields, formatAuditWhen, moduleLabel } from "../src/lib/audit-admin.ts";
import { auditCsv, auditPdf, auditXlsx } from "../src/lib/audit-export.ts";

test("a department change shows the previous and new values", () => {
  const changes = changedFields({
    before: { department: "operations", password: "hidden" },
    after: { department: "finance", password: "hidden" },
  });
  assert.deepEqual(changes, [{ field: "department", before: "operations", after: "finance" }]);
});

test("module labels and Lusaka time", () => {
  assert.equal(moduleLabel("airport_transfers"), "Airport transfers");
  assert.equal(moduleLabel("payments"), "Payments");
  assert.match(formatAuditWhen("2026-12-18T08:30:00.000Z"), /18 Dec 2026/);
  assert.match(formatAuditWhen("2026-12-18T08:30:00.000Z"), /10:30/);
});

test("exports carry the BKS heading and the selected rows", () => {
  const document = {
    title: "Audit log",
    generatedAt: "18 Dec 2026, 10:30",
    period: "All dates",
    filters: "None",
    generatedBy: "Authorised administrator",
    rows: [
      {
        id: "1",
        createdAt: "2026-12-18T08:30:00.000Z",
        actorId: null,
        actorEmail: "admin@example.com",
        actorRole: "admin",
        department: "administration",
        action: "bookings.created",
        entityType: "bookings",
        entityId: "BKS-1",
        outcome: "recorded",
        details: {},
      },
    ],
  };
  assert.match(auditCsv(document), /BKS Investment Group/);
  assert.match(auditCsv(document), /bookings.created/);
  const pdf = Buffer.from(auditPdf(document));
  assert.equal(pdf.subarray(0, 4).toString(), "%PDF");
  const book = auditXlsx(document);
  assert.ok(book.byteLength > 100);
});
