import { createFileRoute } from "@tanstack/react-router";
import { FinanceNotificationsPage } from "@/components/finance/FinancePages";

export const Route = createFileRoute("/_authenticated/finance/notifications")({
  component: FinanceNotificationsPage,
});
