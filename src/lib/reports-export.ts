import { jsPDF } from "jspdf";
import autoTable from "jspdf-autotable";
import * as XLSX from "xlsx";
import type { ReportDocument } from "./reports-admin.ts";

function csvCell(value: string) {
  if (/[",\n]/.test(value)) return `"${value.replaceAll('"', '""')}"`;
  return value;
}

export function reportCsv(document: ReportDocument) {
  const lines = [
    "BKS Investment Group",
    document.title,
    `Generated,${csvCell(document.generatedAt)}`,
    `Period,${csvCell(document.period)}`,
    `Filters,${csvCell(document.filters)}`,
    `Currency,${csvCell(document.currencyNote)}`,
    "",
    "Summary",
    "Item,Value",
    ...document.summary.map((item) => `${csvCell(item.label)},${csvCell(item.value)}`),
    "",
    "Details",
    document.columns.map(csvCell).join(","),
    ...document.rows.map((row) => row.map(csvCell).join(",")),
  ];
  return lines.join("\n");
}

function brandedRows(document: ReportDocument) {
  return [
    ["BKS Investment Group"],
    [document.title],
    ["Generated", document.generatedAt],
    ["Period", document.period],
    ["Filters", document.filters],
    ["Currency", document.currencyNote],
    [],
    ["Summary"],
    ["Item", "Value"],
    ...document.summary.map((item) => [item.label, item.value]),
  ];
}

export function reportWorkbook(document: ReportDocument) {
  const book = XLSX.utils.book_new();
  const summary = XLSX.utils.aoa_to_sheet(brandedRows(document));
  const details = XLSX.utils.aoa_to_sheet([
    ["BKS Investment Group"],
    [document.title],
    ["Generated", document.generatedAt],
    ["Period", document.period],
    ["Filters", document.filters],
    [],
    document.columns,
    ...document.rows,
  ]);
  summary["!cols"] = [{ wch: 36 }, { wch: 48 }];
  details["!cols"] = document.columns.map(() => ({ wch: 22 }));
  XLSX.utils.book_append_sheet(book, summary, "Summary");
  XLSX.utils.book_append_sheet(book, details, "Details");
  return book;
}

export function reportXlsx(document: ReportDocument) {
  return XLSX.write(reportWorkbook(document), { bookType: "xlsx", type: "array" }) as ArrayBuffer;
}

export function reportPdf(document: ReportDocument) {
  const pdf = new jsPDF({ unit: "pt", format: "a4" });
  pdf.setFillColor(254, 211, 32);
  pdf.rect(0, 0, pdf.internal.pageSize.getWidth(), 72, "F");
  pdf.setTextColor(2, 2, 2);
  pdf.setFont("helvetica", "bold");
  pdf.setFontSize(16);
  pdf.text("BKS Investment Group", 40, 30);
  pdf.setFontSize(12);
  pdf.text(document.title, 40, 52);
  pdf.setFont("helvetica", "normal");
  pdf.setFontSize(9);
  pdf.setTextColor(2, 2, 2);
  const intro = [
    `Generated: ${document.generatedAt}`,
    `Period: ${document.period}`,
    `Filters: ${document.filters}`,
    document.currencyNote,
  ];
  let cursor = 96;
  for (const line of intro) {
    const wrapped = pdf.splitTextToSize(line, 515);
    pdf.text(wrapped, 40, cursor);
    cursor += wrapped.length * 12;
  }
  autoTable(pdf, {
    startY: cursor + 8,
    head: [["Item", "Value"]],
    body: document.summary.map((item) => [item.label, item.value]),
    theme: "grid",
    styles: { fontSize: 9, textColor: [2, 2, 2] },
    headStyles: { fillColor: [2, 2, 2], textColor: [254, 211, 32] },
  });
  const afterSummary =
    (pdf as jsPDF & { lastAutoTable?: { finalY: number } }).lastAutoTable?.finalY ?? cursor;
  autoTable(pdf, {
    startY: afterSummary + 18,
    head: [document.columns.length ? document.columns : ["Details"]],
    body: document.rows.length ? document.rows : [["No matching records"]],
    theme: "grid",
    styles: { fontSize: 8, textColor: [2, 2, 2], overflow: "linebreak" },
    headStyles: { fillColor: [254, 211, 32], textColor: [2, 2, 2] },
  });
  return pdf.output("arraybuffer");
}

export function reportFilename(
  section: string,
  extension: string,
  from?: string | null,
  to?: string | null,
) {
  const period = from && to ? `${from}-to-${to}` : "all-dates";
  return `bks-${section}-report-${period}.${extension}`;
}
