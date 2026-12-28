import { createFileRoute } from "@tanstack/react-router";
import { FinanceDashboardPage } from "@/components/finance/FinancePages";

export const Route = createFileRoute("/_authenticated/finance/")({
  component: FinanceDashboardPage,
});
