import { createFileRoute } from "@tanstack/react-router";
import { FinanceTransactionsPage } from "@/components/finance/FinancePages";

export const Route = createFileRoute("/_authenticated/finance/transactions")({
  component: () => <FinanceTransactionsPage />,
});
