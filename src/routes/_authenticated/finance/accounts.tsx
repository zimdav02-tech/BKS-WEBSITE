import { createFileRoute } from "@tanstack/react-router";
import { FinanceAccountsPage } from "@/components/finance/FinancePages";

export const Route = createFileRoute("/_authenticated/finance/accounts")({
  component: FinanceAccountsPage,
});
