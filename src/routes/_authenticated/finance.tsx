import { createFileRoute, redirect } from "@tanstack/react-router";
import { FinanceShell } from "@/components/finance/FinanceShell";
import { loadMyStaffAccess } from "@/hooks/useAdmin";
import { canAccessFinancePortal } from "@/lib/access";

export const Route = createFileRoute("/_authenticated/finance")({
  ssr: false,
  beforeLoad: async () => {
    let access = await loadMyStaffAccess();
    for (let attempt = 0; access.financeAccessPending && attempt < 4; attempt += 1) {
      await new Promise((resolve) => setTimeout(resolve, 200 * (attempt + 1)));
      access = await loadMyStaffAccess();
    }
    if (access.financeAccessPending || access.financeAccessDenied) throw redirect({ to: "/auth" });
    if (!canAccessFinancePortal(access.roles)) {
      throw redirect({ to: access.isStaff ? "/admin" : "/portal" });
    }
    return { staffAccess: access };
  },
  head: () => ({
    meta: [
      { title: "Finance Portal | BKS Investment Group" },
      {
        name: "description",
        content:
          "BKS Finance Portal for bank accounts, verified transactions, approvals and financial reports.",
      },
    ],
  }),
  component: FinanceShell,
});
