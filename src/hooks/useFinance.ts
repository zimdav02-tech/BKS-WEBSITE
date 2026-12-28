import { useMutation, useQuery, useQueryClient } from "@tanstack/react-query";
import { supabase } from "@/integrations/supabase/client";
import { useRealtimeInvalidate } from "@/hooks/useRealtime";
import type { FinanceAccount, FinanceDashboard, FinanceTransaction } from "@/lib/finance";

const LIVE_TABLES = [
  "finance_transactions",
  "finance_bank_accounts",
  "finance_audit_logs",
  "notifications",
  "payments",
] as const;

export function useFinanceRealtime() {
  return useRealtimeInvalidate("finance-live", LIVE_TABLES);
}

async function rpc<T>(name: string, args?: Record<string, unknown>) {
  const { data, error } = await supabase.rpc(name as never, (args ?? {}) as never);
  if (error) throw error;
  return data as T;
}

export function useFinanceState() {
  return useQuery({
    queryKey: ["finance", "state"],
    queryFn: () =>
      rpc<{
        allowed: boolean;
        must_change_password: boolean;
        is_finance_admin: boolean;
        is_super_admin: boolean;
      }>("finance_portal_state"),
  });
}

export function useFinanceDashboard() {
  return useQuery({
    queryKey: ["finance", "dashboard"],
    queryFn: () => rpc<FinanceDashboard>("finance_dashboard"),
  });
}

export function useFinanceAccounts() {
  return useQuery({
    queryKey: ["finance", "accounts"],
    queryFn: () => rpc<FinanceAccount[]>("finance_list_accounts"),
  });
}

export function useFinanceTransactions(status = "all", accountId?: string) {
  return useQuery({
    queryKey: ["finance", "transactions", status, accountId ?? ""],
    queryFn: () =>
      rpc<FinanceTransaction[]>("finance_list_transactions", {
        _status: status,
        _account_id: accountId,
      }),
  });
}

export function useFinanceAccountActivity(accountId: string | null) {
  return useQuery({
    queryKey: ["finance", "account", accountId],
    enabled: !!accountId,
    queryFn: () =>
      rpc<{ account: FinanceAccount; transactions: FinanceTransaction[] }>(
        "finance_account_activity",
        { _account_id: accountId },
      ),
  });
}

export function useFinanceTransactionDetail(id: string | null) {
  return useQuery({
    queryKey: ["finance", "transaction", id],
    enabled: !!id,
    queryFn: () =>
      rpc<{ transaction: FinanceTransaction; history: Record<string, unknown>[] }>(
        "finance_transaction_detail",
        { _transaction_id: id },
      ),
  });
}

export function useFinanceDivisions() {
  return useQuery({
    queryKey: ["finance", "divisions"],
    queryFn: () =>
      rpc<{
        verified_bank: { division: string; incoming: number; outgoing: number }[];
        submitted_payments: {
          division: string;
          submitted: number;
          approved_internally: number;
          reconciled_to_bank: number;
        }[];
      }>("finance_division_activity"),
  });
}

export function useUnreconciledPayments() {
  return useQuery({
    queryKey: ["finance", "unreconciled"],
    queryFn: () =>
      rpc<
        {
          id: string;
          reference: string | null;
          amount: number;
          currency: string;
          status: string;
          division: string;
          created_at: string;
        }[]
      >("finance_unreconciled_payments"),
  });
}

export function useFinanceAudit() {
  return useQuery({
    queryKey: ["finance", "audit"],
    queryFn: () =>
      rpc<
        {
          id: string;
          actor_email: string | null;
          action: string;
          transaction_reference: string | null;
          previous_status: string | null;
          new_status: string | null;
          created_at: string;
        }[]
      >("finance_audit_log", { _limit: 200 }),
  });
}

export function useFinanceIntegrations() {
  return useQuery({
    queryKey: ["finance", "integrations"],
    queryFn: () =>
      rpc<
        {
          id: string;
          provider_name: string;
          integration_kind: string;
          status: string;
          notes: string | null;
        }[]
      >("finance_integration_status"),
  });
}

export function useFinanceAction() {
  const queryClient = useQueryClient();
  return useMutation({
    mutationFn: async ({ name, args }: { name: string; args?: Record<string, unknown> }) =>
      rpc(name, args),
    onSuccess: async () => {
      await queryClient.invalidateQueries({ queryKey: ["finance"] });
    },
  });
}
