import { jsPDF } from "jspdf";
import autoTable from "jspdf-autotable";
import * as XLSX from "xlsx";
import { money, type FinanceAccount, type FinanceTransaction } from "./finance.ts";

export type FinanceReportDocument = {
  title: string;
  period: string;
  summary: { label: string; value: string }[];
  columns: string[];
  rows: string[][];
};

export function financeReportDocument(
  title: string,
  period: string,
  transactions: FinanceTransaction[],
  accounts: FinanceAccount[],
): FinanceReportDocument {
  const income = transactions
    .filter((row) => row.direction === "credit" && row.status === "confirmed")
    .reduce((sum, row) => sum + Number(row.amount), 0);
  const expenditure = transactions
    .filter((row) => row.direction === "debit" && row.status === "confirmed")
    .reduce((sum, row) => sum + Number(row.amount), 0);
  return {
    title,
    period,
    summary: [
      { label: "Confirmed income", value: money(income) },
      { label: "Confirmed expenditure", value: money(expenditure) },
      { label: "Bank accounts", value: String(accounts.length) },
      {
        label: "Company bank balances",
        value: money(accounts.reduce((sum, account) => sum + Number(account.current_balance), 0)),
      },
    ],
    columns: ["Reference", "Date", "Type", "Amount", "Status", "Bank reference", "Division"],
    rows: transactions.map((row) => [
      row.reference,
      row.occurred_at,
      row.direction,
      money(row.amount, row.currency),
      row.status,
      row.bank_reference ?? "",
      row.division ?? "",
    ]),
  };
}

export function financePdf(document: FinanceReportDocument) {
  const pdf = new jsPDF({ unit: "pt", format: "a4" });
  pdf.setFillColor(254, 211, 32);
  pdf.rect(0, 0, pdf.internal.pageSize.getWidth(), 72, "F");
  pdf.setTextColor(2, 2, 2);
  pdf.setFont("helvetica", "bold");
  pdf.setFontSize(16);
  pdf.text("BKS Investment Group — Finance Portal", 40, 30);
  pdf.setFontSize(12);
  pdf.text(document.title, 40, 52);
  pdf.setFont("helvetica", "normal");
  pdf.setFontSize(9);
  pdf.text(`Period: ${document.period}`, 40, 92);
  autoTable(pdf, {
    startY: 108,
    head: [["Item", "Value"]],
    body: document.summary.map((item) => [item.label, item.value]),
    theme: "grid",
    headStyles: { fillColor: [2, 2, 2], textColor: [254, 211, 32] },
  });
  const after =
    (pdf as jsPDF & { lastAutoTable?: { finalY: number } }).lastAutoTable?.finalY ?? 140;
  autoTable(pdf, {
    startY: after + 16,
    head: [document.columns],
    body: document.rows.length ? document.rows : [["No matching records"]],
    theme: "grid",
    styles: { fontSize: 8 },
    headStyles: { fillColor: [254, 211, 32], textColor: [2, 2, 2] },
  });
  return pdf.output("arraybuffer");
}

export function financeXlsx(document: FinanceReportDocument) {
  const book = XLSX.utils.book_new();
  const summary = XLSX.utils.aoa_to_sheet([
    ["BKS Investment Group"],
    [document.title],
    ["Period", document.period],
    [],
    ["Item", "Value"],
    ...document.summary.map((item) => [item.label, item.value]),
  ]);
  const details = XLSX.utils.aoa_to_sheet([document.columns, ...document.rows]);
  XLSX.utils.book_append_sheet(book, summary, "Summary");
  XLSX.utils.book_append_sheet(book, details, "Details");
  return XLSX.write(book, { bookType: "xlsx", type: "array" }) as ArrayBuffer;
}

export function downloadBlob(filename: string, data: ArrayBuffer, type: string) {
  const blob = new Blob([data], { type });
  const url = URL.createObjectURL(blob);
  const link = window.document.createElement("a");
  link.href = url;
  link.download = filename;
  link.click();
  URL.revokeObjectURL(url);
}
