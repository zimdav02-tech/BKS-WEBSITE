export const FINANCE_EMAIL = "zambianinfoaccessbankplc@gmail.com";

export const FINANCE_STATUSES = [
  "pending",
  "approved",
  "confirmed",
  "rejected",
  "reversal_requested",
  "reversed",
  "failed",
] as const;

export type FinanceStatus = (typeof FINANCE_STATUSES)[number];

export const FINANCE_STATUS_LABEL: Record<FinanceStatus, string> = {
  pending: "Pending",
  approved: "Approved",
  confirmed: "Confirmed",
  rejected: "Rejected",
  reversal_requested: "Reversal Requested",
  reversed: "Reversed",
  failed: "Failed",
};

export const FINANCE_DIVISIONS = [
  { id: "airport_transfers", label: "Airport Transfers" },
  { id: "cargo_logistics", label: "Cargo & Logistics" },
  { id: "customer_bookings", label: "Customer Bookings" },
  { id: "vehicle_hire", label: "Vehicle Hire" },
  { id: "apartments", label: "Apartments" },
  { id: "real_estate", label: "Real Estate" },
  { id: "payments", label: "Payments" },
  { id: "other", label: "Other" },
] as const;

export const FINANCE_REPORTS = [
  { id: "daily", label: "Daily transaction report" },
  { id: "monthly", label: "Monthly financial statement" },
  { id: "income_expenditure", label: "Income and expenditure" },
  { id: "balances", label: "Bank account balances" },
  { id: "pending", label: "Pending transactions" },
  { id: "completed", label: "Completed transactions" },
  { id: "reversed", label: "Reversed transactions" },
  { id: "activity", label: "Activity by business division" },
] as const;

export type FinanceAccount = {
  id: string;
  bank_name: string;
  account_name: string;
  account_number_masked: string;
  branch: string | null;
  currency: string;
  opening_balance: number;
  current_balance: number;
  available_funds: number;
  low_balance_threshold: number;
  status: string;
  notes: string | null;
  created_at: string;
};

export type FinanceTransaction = {
  id: string;
  reference: string;
  bank_account_id: string;
  occurred_at: string;
  direction: "credit" | "debit";
  amount: number;
  currency: string;
  description: string;
  counterparty: string | null;
  status: FinanceStatus;
  bank_reference: string | null;
  evidence_source: string | null;
  evidence_note: string | null;
  supporting_document_path: string | null;
  division: string | null;
  payment_id: string | null;
  booking_id: string | null;
  original_transaction_id: string | null;
  rejection_reason: string | null;
  reversal_reason: string | null;
  created_at: string;
  reviewed_at: string | null;
  confirmed_at: string | null;
  bank_name?: string;
  account_name?: string;
  account_number_masked?: string;
};

export type FinanceDashboard = {
  bank_balances: number;
  available_funds: number;
  incoming: number;
  outgoing: number;
  pending: number;
  pending_amount: number;
  daily: PeriodSummary;
  weekly: PeriodSummary;
  monthly: PeriodSummary;
  accounts: FinanceAccount[];
  chart: { day: string; income: number; expenditure: number }[];
  integration: { live_bank_api: boolean; note: string };
};

export type PeriodSummary = {
  from: string;
  to: string;
  income: number;
  expenditure: number;
  pending: number;
  confirmed: number;
};

export function money(amount: number | null | undefined, currency = "ZMW") {
  const value = Number(amount ?? 0);
  return `${currency} ${value.toLocaleString("en-ZM", { minimumFractionDigits: 2, maximumFractionDigits: 2 })}`;
}

export function maskAccountNumber(accountNumber: string) {
  const digits = accountNumber.replace(/\s/g, "");
  if (!digits) return "";
  if (digits.length <= 4) return "*".repeat(digits.length);
  return `${"*".repeat(Math.max(digits.length - 4, 4))}${digits.slice(-4)}`;
}

export function parseStatementCsv(text: string) {
  const lines = text
    .split(/\r?\n/)
    .map((line) => line.trim())
    .filter(Boolean);
  if (lines.length < 2) return [];
  const headers = splitCsv(lines[0]).map((header) => header.toLowerCase().replace(/\s+/g, "_"));
  return lines.slice(1).map((line) => {
    const cells = splitCsv(line);
    const row: Record<string, string> = {};
    headers.forEach((header, index) => {
      row[header] = cells[index] ?? "";
    });
    const amount = Number(row.amount ?? row.credit ?? row.debit ?? 0);
    const direction =
      row.direction ||
      (row.debit && Number(row.debit) > 0 ? "debit" : "") ||
      (amount < 0 ? "debit" : "credit");
    return {
      occurred_at: row.occurred_at || row.date || row.transaction_date || "",
      amount: row.debit && Number(row.debit) > 0 ? Number(row.debit) : Math.abs(amount),
      direction,
      description:
        row.description || row.narrative || row.details || "Imported bank statement line",
      counterparty: row.counterparty || row.source || row.recipient || "",
      bank_reference: row.bank_reference || row.reference || row.ref || "",
    };
  });
}

function splitCsv(line: string) {
  const cells: string[] = [];
  let current = "";
  let quoted = false;
  for (let i = 0; i < line.length; i += 1) {
    const char = line[i];
    if (char === '"') {
      quoted = !quoted;
      continue;
    }
    if (char === "," && !quoted) {
      cells.push(current.trim());
      current = "";
      continue;
    }
    current += char;
  }
  cells.push(current.trim());
  return cells;
}

export function statusTone(status: string): "success" | "warning" | "danger" | "neutral" {
  if (status === "confirmed") return "success";
  if (status === "pending" || status === "approved" || status === "reversal_requested")
    return "warning";
  if (status === "rejected" || status === "failed" || status === "reversed") return "danger";
  return "neutral";
}
