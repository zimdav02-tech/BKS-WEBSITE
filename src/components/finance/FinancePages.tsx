import { useEffect, useMemo, useState } from "react";
import { Bar, BarChart, CartesianGrid, XAxis, YAxis } from "recharts";
import { toast } from "sonner";
import { Button } from "@/components/ui/button";
import { Input } from "@/components/ui/input";
import { Label } from "@/components/ui/label";
import { ChartContainer, ChartTooltip, ChartTooltipContent } from "@/components/ui/chart";
import { AdminPageHeading, AdminPanel, StatusDot } from "@/components/admin/AdminUI";
import { supabase } from "@/integrations/supabase/client";
import {
  useFinanceAccounts,
  useFinanceAction,
  useFinanceAudit,
  useFinanceDashboard,
  useFinanceDivisions,
  useFinanceIntegrations,
  useFinanceState,
  useFinanceTransactionDetail,
  useFinanceTransactions,
  useUnreconciledPayments,
} from "@/hooks/useFinance";
import {
  FINANCE_DIVISIONS,
  FINANCE_REPORTS,
  FINANCE_STATUS_LABEL,
  money,
  parseStatementCsv,
  statusTone,
  type FinanceTransaction,
} from "@/lib/finance";
import { downloadBlob, financePdf, financeReportDocument, financeXlsx } from "@/lib/finance-export";
import { reportPresetRange } from "@/lib/reports-admin";

function ErrorText({ error }: { error: unknown }) {
  if (!error) return null;
  return (
    <p className="text-sm text-destructive">
      {error instanceof Error ? error.message : "Could not load finance records."}
    </p>
  );
}

export function FinanceDashboardPage() {
  const dash = useFinanceDashboard();
  const divisions = useFinanceDivisions();
  const data = dash.data;
  return (
    <div className="space-y-6">
      <AdminPageHeading
        eyebrow="Finance Portal"
        title="Financial overview"
        description="Balances and movements come from registered bank accounts and verified bank records. Booking totals and payment submissions are listed separately until they are reconciled."
      />
      <ErrorText error={dash.error} />
      {data && (
        <>
          <p className="rounded-lg border bg-card p-3 text-sm text-muted-foreground">
            {data.integration.note}
          </p>
          <div className="grid gap-4 sm:grid-cols-2 xl:grid-cols-5">
            {[
              ["Company bank balances", money(data.bank_balances)],
              ["Available funds", money(data.available_funds)],
              ["Incoming payments", money(data.incoming)],
              ["Outgoing payments", money(data.outgoing)],
              ["Pending transactions", `${data.pending} · ${money(data.pending_amount)}`],
            ].map(([label, value]) => (
              <AdminPanel key={label}>
                <p className="text-xs font-semibold text-muted-foreground">{label}</p>
                <p className="mt-2 font-display text-2xl font-bold">{value}</p>
              </AdminPanel>
            ))}
          </div>
          <div className="grid gap-4 lg:grid-cols-3">
            {[
              ["Today", data.daily],
              ["This week", data.weekly],
              ["This month", data.monthly],
            ].map(([label, summary]) => (
              <AdminPanel key={String(label)}>
                <h2 className="font-display text-lg font-bold">{label as string}</h2>
                <p className="mt-2 text-sm">
                  Income {money((summary as typeof data.daily).income)}
                </p>
                <p className="text-sm">
                  Expenditure {money((summary as typeof data.daily).expenditure)}
                </p>
                <p className="text-sm text-muted-foreground">
                  {(summary as typeof data.daily).confirmed} confirmed ·{" "}
                  {(summary as typeof data.daily).pending} pending
                </p>
              </AdminPanel>
            ))}
          </div>
          <AdminPanel>
            <h2 className="mb-4 font-display text-lg font-bold">Income versus expenditure</h2>
            <ChartContainer
              config={{
                income: { label: "Income", color: "#FED320" },
                expenditure: { label: "Expenditure", color: "#020202" },
              }}
              className="h-72"
            >
              <BarChart data={data.chart}>
                <CartesianGrid vertical={false} />
                <XAxis dataKey="day" />
                <YAxis />
                <ChartTooltip content={<ChartTooltipContent />} />
                <Bar dataKey="income" fill="#FED320" radius={4} />
                <Bar dataKey="expenditure" fill="#020202" radius={4} />
              </BarChart>
            </ChartContainer>
          </AdminPanel>
          <AdminPanel>
            <h2 className="mb-4 font-display text-lg font-bold">Account summaries</h2>
            <div className="grid gap-3 md:grid-cols-2">
              {data.accounts.length === 0 && (
                <p className="text-sm text-muted-foreground">
                  No bank accounts have been registered yet.
                </p>
              )}
              {data.accounts.map((account) => (
                <div key={account.id} className="rounded-lg border p-4">
                  <p className="font-semibold">{account.bank_name}</p>
                  <p className="text-sm text-muted-foreground">
                    {account.account_name} · {account.account_number_masked}
                  </p>
                  <p className="mt-2 text-sm">
                    Balance {money(account.current_balance, account.currency)}
                  </p>
                  <p className="text-sm">
                    Available {money(account.available_funds, account.currency)}
                  </p>
                </div>
              ))}
            </div>
          </AdminPanel>
          <AdminPanel>
            <h2 className="mb-4 font-display text-lg font-bold">Division activity</h2>
            <p className="mb-3 text-sm text-muted-foreground">
              Submitted payments are not treated as received funds until they match a confirmed bank
              transaction.
            </p>
            <div className="overflow-x-auto">
              <table className="w-full text-left text-sm">
                <thead>
                  <tr className="border-b text-muted-foreground">
                    <th className="py-2">Division</th>
                    <th>Verified incoming</th>
                    <th>Submitted payments</th>
                    <th>Reconciled to bank</th>
                  </tr>
                </thead>
                <tbody>
                  {FINANCE_DIVISIONS.map((division) => {
                    const bank = divisions.data?.verified_bank.find(
                      (row) => row.division === division.id,
                    );
                    const submitted = divisions.data?.submitted_payments.find(
                      (row) => row.division === division.id,
                    );
                    return (
                      <tr key={division.id} className="border-b">
                        <td className="py-2">{division.label}</td>
                        <td>{money(bank?.incoming ?? 0)}</td>
                        <td>{money(submitted?.submitted ?? 0)}</td>
                        <td>{money(submitted?.reconciled_to_bank ?? 0)}</td>
                      </tr>
                    );
                  })}
                </tbody>
              </table>
            </div>
          </AdminPanel>
        </>
      )}
    </div>
  );
}

export function FinanceAccountsPage() {
  const accounts = useFinanceAccounts();
  const integrations = useFinanceIntegrations();
  const action = useFinanceAction();
  const [selected, setSelected] = useState<string | null>(null);
  const selectedAccount =
    accounts.data?.find((account) => account.id === selected) ?? accounts.data?.[0];
  const history = useFinanceTransactions("all", selectedAccount?.id);

  async function register(form: FormData) {
    try {
      await action.mutateAsync({
        name: "finance_register_account",
        args: {
          _bank_name: String(form.get("bank_name") ?? ""),
          _account_name: String(form.get("account_name") ?? ""),
          _account_number: String(form.get("account_number") ?? ""),
          _branch: String(form.get("branch") ?? ""),
          _currency: String(form.get("currency") ?? "ZMW"),
          _opening_balance: Number(form.get("opening_balance") ?? 0),
          _low_balance_threshold: Number(form.get("low_balance_threshold") ?? 5000),
        },
      });
      toast.success("Bank account registered");
    } catch (error) {
      toast.error(error instanceof Error ? error.message : "Could not register the account");
    }
  }

  async function importStatement(file: File) {
    if (!selectedAccount) return;
    const rows = parseStatementCsv(await file.text());
    try {
      const result = (await action.mutateAsync({
        name: "finance_import_statement",
        args: { _account_id: selectedAccount.id, _filename: file.name, _rows: rows },
      })) as { inserted: number; skipped: number };
      toast.success(`Imported ${result.inserted} statement lines`);
    } catch (error) {
      toast.error(error instanceof Error ? error.message : "Could not import the statement");
    }
  }

  return (
    <div className="space-y-6">
      <AdminPageHeading
        eyebrow="Bank Accounts"
        title="Company bank accounts"
        description="Register BKS accounts, monitor balances, and import statements when a direct bank connection is unavailable."
      />
      <ErrorText error={accounts.error} />
      <div className="grid gap-6 xl:grid-cols-[22rem_1fr]">
        <AdminPanel>
          <h2 className="font-display text-lg font-bold">Register account</h2>
          <form
            className="mt-4 grid gap-3"
            onSubmit={(event) => {
              event.preventDefault();
              void register(new FormData(event.currentTarget));
              event.currentTarget.reset();
            }}
          >
            <Label htmlFor="bank_name">Bank name</Label>
            <Input id="bank_name" name="bank_name" required />
            <Label htmlFor="account_name">Account name</Label>
            <Input id="account_name" name="account_name" required />
            <Label htmlFor="account_number">Account number</Label>
            <Input id="account_number" name="account_number" required />
            <Label htmlFor="branch">Branch</Label>
            <Input id="branch" name="branch" />
            <Label htmlFor="currency">Currency</Label>
            <Input id="currency" name="currency" defaultValue="ZMW" />
            <Label htmlFor="opening_balance">Opening balance from bank records</Label>
            <Input
              id="opening_balance"
              name="opening_balance"
              type="number"
              step="0.01"
              defaultValue="0"
            />
            <Label htmlFor="low_balance_threshold">Low balance threshold</Label>
            <Input
              id="low_balance_threshold"
              name="low_balance_threshold"
              type="number"
              step="0.01"
              defaultValue="5000"
            />
            <Button type="submit" variant="gold" disabled={action.isPending}>
              Save account
            </Button>
          </form>
        </AdminPanel>
        <div className="space-y-4">
          {(accounts.data ?? []).map((account) => (
            <button
              key={account.id}
              type="button"
              onClick={() => setSelected(account.id)}
              className="w-full rounded-lg border bg-card p-4 text-left shadow-soft"
            >
              <p className="font-semibold">
                {account.bank_name} · {account.account_number_masked}
              </p>
              <p className="text-sm text-muted-foreground">
                {account.account_name} · {account.branch || "No branch recorded"} ·{" "}
                {account.currency}
              </p>
              <p className="mt-2 text-sm">
                Balance {money(account.current_balance, account.currency)}
              </p>
            </button>
          ))}
          {selectedAccount && (
            <AdminPanel>
              <h2 className="font-display text-lg font-bold">Statement import</h2>
              <p className="mt-2 text-sm text-muted-foreground">
                Import a CSV with date, amount, direction, description and bank reference. Live bank
                APIs stay unused until an authorised integration is configured and tested.
              </p>
              <Input
                className="mt-3"
                type="file"
                accept=".csv,text/csv"
                onChange={(event) => {
                  const file = event.target.files?.[0];
                  if (file) void importStatement(file);
                }}
              />
              <div className="mt-4 space-y-2">
                {(history.data ?? []).map((row) => (
                  <div
                    key={row.id}
                    className="flex flex-wrap items-center justify-between gap-2 border-b py-2 text-sm"
                  >
                    <span>
                      {row.reference} · {row.description}
                    </span>
                    <span>
                      {row.direction} {money(row.amount, row.currency)}
                    </span>
                    <StatusDot
                      label={FINANCE_STATUS_LABEL[row.status]}
                      tone={statusTone(row.status)}
                    />
                  </div>
                ))}
              </div>
            </AdminPanel>
          )}
          <AdminPanel>
            <h2 className="font-display text-lg font-bold">Bank integration status</h2>
            {(integrations.data ?? []).map((item) => (
              <p key={item.id} className="mt-2 text-sm">
                {item.provider_name}: {item.status.replaceAll("_", " ")}. {item.notes}
              </p>
            ))}
          </AdminPanel>
        </div>
      </div>
    </div>
  );
}

function TransactionTable({
  rows,
  onOpen,
}: {
  rows: FinanceTransaction[];
  onOpen: (id: string) => void;
}) {
  return (
    <div className="overflow-x-auto">
      <table className="w-full text-left text-sm">
        <thead>
          <tr className="border-b text-muted-foreground">
            <th className="py-2">Reference</th>
            <th>Account</th>
            <th>When</th>
            <th>Type</th>
            <th>Amount</th>
            <th>Status</th>
          </tr>
        </thead>
        <tbody>
          {rows.map((row) => (
            <tr key={row.id} className="cursor-pointer border-b" onClick={() => onOpen(row.id)}>
              <td className="py-2 font-medium">{row.reference}</td>
              <td>{row.account_number_masked ?? row.bank_name}</td>
              <td>{new Date(row.occurred_at).toLocaleString("en-GB")}</td>
              <td>{row.direction}</td>
              <td>{money(row.amount, row.currency)}</td>
              <td>
                <StatusDot label={FINANCE_STATUS_LABEL[row.status]} tone={statusTone(row.status)} />
              </td>
            </tr>
          ))}
        </tbody>
      </table>
      {rows.length === 0 && (
        <p className="py-6 text-sm text-muted-foreground">No transactions match this view.</p>
      )}
    </div>
  );
}

export function FinanceTransactionsPage({ approvalsOnly = false }: { approvalsOnly?: boolean }) {
  const [status, setStatus] = useState(approvalsOnly ? "pending" : "all");
  const [openId, setOpenId] = useState<string | null>(null);
  const accounts = useFinanceAccounts();
  const transactions = useFinanceTransactions(status);
  const detail = useFinanceTransactionDetail(openId);
  const payments = useUnreconciledPayments();
  const action = useFinanceAction();
  const rows = useMemo(() => {
    const list = transactions.data ?? [];
    if (!approvalsOnly) return list;
    return list.filter((row) => ["pending", "approved", "reversal_requested"].includes(row.status));
  }, [approvalsOnly, transactions.data]);

  async function run(name: string, args: Record<string, unknown>, success: string) {
    try {
      await action.mutateAsync({ name, args });
      toast.success(success);
    } catch (error) {
      toast.error(
        error instanceof Error ? error.message : "The finance action could not be completed",
      );
    }
  }

  return (
    <div className="space-y-6">
      <AdminPageHeading
        eyebrow={approvalsOnly ? "Approvals" : "Transactions"}
        title={approvalsOnly ? "Pending finance approvals" : "Central transaction register"}
        description="Confirming a payment requires a verified bank reference or imported statement line. Reversals keep the original record."
      />
      {!approvalsOnly && (
        <AdminPanel>
          <h2 className="font-display text-lg font-bold">Record a bank transaction</h2>
          <form
            className="mt-4 grid gap-3 md:grid-cols-2"
            onSubmit={(event) => {
              event.preventDefault();
              const form = new FormData(event.currentTarget);
              void run(
                "finance_record_transaction",
                {
                  _account_id: String(form.get("account_id") ?? ""),
                  _occurred_at: String(form.get("occurred_at") ?? new Date().toISOString()),
                  _direction: String(form.get("direction") ?? "credit"),
                  _amount: Number(form.get("amount") ?? 0),
                  _description: String(form.get("description") ?? ""),
                  _counterparty: String(form.get("counterparty") ?? ""),
                  _bank_reference: String(form.get("bank_reference") ?? ""),
                  _division: String(form.get("division") ?? ""),
                  _document_path: "",
                },
                "Transaction recorded as pending",
              );
            }}
          >
            <select name="account_id" required className="h-10 rounded-md border px-3 text-sm">
              <option value="">Bank account</option>
              {(accounts.data ?? []).map((account) => (
                <option key={account.id} value={account.id}>
                  {account.bank_name} {account.account_number_masked}
                </option>
              ))}
            </select>
            <Input name="occurred_at" type="datetime-local" required />
            <select name="direction" className="h-10 rounded-md border px-3 text-sm">
              <option value="credit">Credit</option>
              <option value="debit">Debit</option>
            </select>
            <Input name="amount" type="number" step="0.01" placeholder="Amount" required />
            <Input name="description" placeholder="Description" required />
            <Input name="counterparty" placeholder="Source or recipient" />
            <Input name="bank_reference" placeholder="Bank reference" />
            <select name="division" className="h-10 rounded-md border px-3 text-sm">
              <option value="">Division</option>
              {FINANCE_DIVISIONS.map((division) => (
                <option key={division.id} value={division.id}>
                  {division.label}
                </option>
              ))}
            </select>
            <Button type="submit" variant="gold">
              Record pending transaction
            </Button>
          </form>
        </AdminPanel>
      )}
      <AdminPanel>
        <div className="mb-4 flex flex-wrap gap-2">
          {[
            "all",
            "pending",
            "approved",
            "confirmed",
            "rejected",
            "reversal_requested",
            "reversed",
            "failed",
          ].map((item) => (
            <Button
              key={item}
              type="button"
              variant={status === item ? "gold" : "outline"}
              size="sm"
              onClick={() => setStatus(item)}
            >
              {item.replaceAll("_", " ")}
            </Button>
          ))}
        </div>
        <ErrorText error={transactions.error} />
        <TransactionTable rows={rows} onOpen={setOpenId} />
      </AdminPanel>
      {detail.data && (
        <AdminPanel>
          <h2 className="font-display text-lg font-bold">{detail.data.transaction.reference}</h2>
          <p className="mt-2 text-sm">{detail.data.transaction.description}</p>
          <p className="text-sm text-muted-foreground">
            {detail.data.transaction.counterparty || "No counterparty"} ·{" "}
            {detail.data.transaction.bank_reference || "No bank reference yet"}
          </p>
          <div className="mt-4 flex flex-wrap gap-2">
            <Button
              size="sm"
              onClick={() =>
                void run(
                  "finance_approve_transaction",
                  { _transaction_id: detail.data!.transaction.id },
                  "Approved",
                )
              }
            >
              Approve
            </Button>
            <Button
              size="sm"
              variant="outline"
              onClick={() => {
                const reason = window.prompt("Rejection reason");
                if (reason)
                  void run(
                    "finance_reject_transaction",
                    { _transaction_id: detail.data!.transaction.id, _reason: reason },
                    "Rejected",
                  );
              }}
            >
              Reject
            </Button>
            <Button
              size="sm"
              variant="gold"
              onClick={() => {
                const reference = window.prompt(
                  "Verified bank reference",
                  detail.data!.transaction.bank_reference ?? "",
                );
                if (reference !== null) {
                  void run(
                    "finance_confirm_transaction",
                    { _transaction_id: detail.data!.transaction.id, _bank_reference: reference },
                    "Confirmed against bank evidence",
                  );
                }
              }}
            >
              Confirm with bank evidence
            </Button>
            <Button
              size="sm"
              variant="outline"
              onClick={() => {
                const reason = window.prompt("Reversal reason");
                if (reason)
                  void run(
                    "finance_request_reversal",
                    { _transaction_id: detail.data!.transaction.id, _reason: reason },
                    "Reversal requested",
                  );
              }}
            >
              Request reversal
            </Button>
            <Button
              size="sm"
              variant="outline"
              onClick={() =>
                void run(
                  "finance_authorise_reversal",
                  { _transaction_id: detail.data!.transaction.id },
                  "Reversal authorised",
                )
              }
            >
              Authorise reversal
            </Button>
          </div>
          <div className="mt-4 space-y-2">
            {detail.data.history.map((event) => (
              <p key={String(event.id)} className="text-sm text-muted-foreground">
                {String(event.created_at)} · {String(event.action)} ·{" "}
                {String(event.previous_status ?? "—")} → {String(event.new_status ?? "—")}
              </p>
            ))}
          </div>
        </AdminPanel>
      )}
      <AdminPanel>
        <h2 className="font-display text-lg font-bold">Reconcile submitted payments</h2>
        <p className="mt-2 text-sm text-muted-foreground">
          Customer payments stay unreconciled until they match a confirmed incoming bank transaction
          of the same amount and currency.
        </p>
        <div className="mt-4 space-y-3">
          {(payments.data ?? []).slice(0, 12).map((payment) => (
            <div
              key={payment.id}
              className="flex flex-wrap items-center justify-between gap-2 rounded-lg border p-3 text-sm"
            >
              <span>
                {payment.reference || payment.id.slice(0, 8)} ·{" "}
                {money(payment.amount, payment.currency)} · {payment.status} · {payment.division}
              </span>
              <Button
                size="sm"
                variant="outline"
                onClick={() => {
                  const confirmed = (transactions.data ?? []).find(
                    (row) =>
                      row.status === "confirmed" &&
                      row.direction === "credit" &&
                      Number(row.amount) === Number(payment.amount),
                  );
                  if (!confirmed) {
                    toast.error("No confirmed bank credit matches this payment yet.");
                    return;
                  }
                  void run(
                    "finance_reconcile_payment",
                    { _payment_id: payment.id, _transaction_id: confirmed.id },
                    "Payment reconciled",
                  );
                }}
              >
                Match to bank record
              </Button>
            </div>
          ))}
        </div>
      </AdminPanel>
    </div>
  );
}

export function FinanceNotificationsPage() {
  const [rows, setRows] = useState<
    {
      id: string;
      title: string;
      description: string | null;
      created_at: string;
      is_read: boolean;
    }[]
  >([]);
  const dash = useFinanceDashboard();
  useEffect(() => {
    void supabase
      .from("notifications")
      .select("id, title, description, created_at, is_read")
      .order("created_at", { ascending: false })
      .limit(50)
      .then(({ data }) => setRows((data ?? []) as typeof rows));
  }, [dash.dataUpdatedAt]);
  return (
    <div className="space-y-6">
      <AdminPageHeading
        eyebrow="Notifications"
        title="Finance alerts"
        description="Incoming and outgoing payments, approvals, failures, reversals, low balances and unusual activity update here without a refresh."
      />
      <AdminPanel>
        {rows.map((row) => (
          <div key={row.id} className="border-b py-3">
            <p className="font-medium">{row.title}</p>
            <p className="text-sm text-muted-foreground">{row.description}</p>
          </div>
        ))}
        {rows.length === 0 && (
          <p className="text-sm text-muted-foreground">No finance notifications yet.</p>
        )}
      </AdminPanel>
    </div>
  );
}

export function FinanceReportsPage() {
  const accounts = useFinanceAccounts();
  const [kind, setKind] = useState<(typeof FINANCE_REPORTS)[number]["id"]>("daily");
  const range = reportPresetRange(kind === "monthly" ? "month" : "today");
  const transactions = useFinanceTransactions(
    kind === "pending"
      ? "pending"
      : kind === "completed"
        ? "confirmed"
        : kind === "reversed"
          ? "reversed"
          : "all",
  );

  function exportReport(format: "pdf" | "xlsx") {
    const report = FINANCE_REPORTS.find((item) => item.id === kind)!;
    const document = financeReportDocument(
      report.label,
      `${range.from} to ${range.to}`,
      transactions.data ?? [],
      accounts.data ?? [],
    );
    if (format === "pdf")
      downloadBlob(`bks-finance-${kind}.pdf`, financePdf(document), "application/pdf");
    else
      downloadBlob(
        `bks-finance-${kind}.xlsx`,
        financeXlsx(document),
        "application/vnd.openxmlformats-officedocument.spreadsheetml.sheet",
      );
  }

  return (
    <div className="space-y-6">
      <AdminPageHeading
        eyebrow="Reports"
        title="Financial reports"
        description="Download daily, monthly, balance, pending, completed, reversed and division reports from stored finance records."
      />
      <AdminPanel>
        <div className="flex flex-wrap gap-2">
          {FINANCE_REPORTS.map((report) => (
            <Button
              key={report.id}
              type="button"
              size="sm"
              variant={kind === report.id ? "gold" : "outline"}
              onClick={() => setKind(report.id)}
            >
              {report.label}
            </Button>
          ))}
        </div>
        <div className="mt-4 flex gap-2">
          <Button type="button" onClick={() => exportReport("pdf")}>
            Download PDF
          </Button>
          <Button type="button" variant="outline" onClick={() => exportReport("xlsx")}>
            Download Excel
          </Button>
        </div>
      </AdminPanel>
    </div>
  );
}

export function FinanceAuditPage() {
  const audit = useFinanceAudit();
  return (
    <div className="space-y-6">
      <AdminPageHeading
        eyebrow="Audit Logs"
        title="Immutable finance audit trail"
        description="Every financial action records the user, time, action, transaction reference and previous and new status. These records cannot be deleted."
      />
      <AdminPanel>
        <ErrorText error={audit.error} />
        {(audit.data ?? []).map((row) => (
          <div key={row.id} className="border-b py-3 text-sm">
            <p className="font-medium">{row.action}</p>
            <p className="text-muted-foreground">
              {row.actor_email} · {row.transaction_reference || "No transaction"} ·{" "}
              {row.previous_status || "—"} → {row.new_status || "—"} ·{" "}
              {new Date(row.created_at).toLocaleString("en-GB")}
            </p>
          </div>
        ))}
      </AdminPanel>
    </div>
  );
}

export function FinanceProfilePage() {
  const state = useFinanceState();
  const action = useFinanceAction();
  const [password, setPassword] = useState("");
  return (
    <div className="space-y-6">
      <AdminPageHeading
        eyebrow="Security"
        title="Profile and security settings"
        description="The Finance account uses the existing BKS sign-in. The first login requires a new password."
      />
      <AdminPanel>
        {state.data?.must_change_password ? (
          <p className="text-sm">Change the initial password to continue.</p>
        ) : (
          <p className="text-sm text-muted-foreground">
            The initial password has already been changed.
          </p>
        )}
        <form
          className="mt-4 grid max-w-md gap-3"
          onSubmit={(event) => {
            event.preventDefault();
            void (async () => {
              const { error } = await supabase.auth.updateUser({ password });
              if (error) {
                toast.error(error.message);
                return;
              }
              await action.mutateAsync({ name: "finance_complete_password_change" });
              toast.success("Password updated");
              setPassword("");
            })();
          }}
        >
          <Label htmlFor="new-password">New password</Label>
          <Input
            id="new-password"
            type="password"
            minLength={8}
            value={password}
            onChange={(event) => setPassword(event.target.value)}
            required
          />
          <Button type="submit" variant="gold">
            Update password
          </Button>
        </form>
      </AdminPanel>
    </div>
  );
}
