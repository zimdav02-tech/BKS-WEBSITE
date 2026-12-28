import { createFileRoute } from "@tanstack/react-router";
import { FinanceProfilePage } from "@/components/finance/FinancePages";

export const Route = createFileRoute("/_authenticated/finance/profile")({
  component: FinanceProfilePage,
});
