import { createFileRoute } from "@tanstack/react-router";
import { FinanceAuditPage } from "@/components/finance/FinancePages";

export const Route = createFileRoute("/_authenticated/finance/audit")({
  component: FinanceAuditPage,
});
