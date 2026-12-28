import { createFileRoute } from "@tanstack/react-router";
import { FinanceReportsPage } from "@/components/finance/FinancePages";

export const Route = createFileRoute("/_authenticated/finance/reports")({
  component: FinanceReportsPage,
});
