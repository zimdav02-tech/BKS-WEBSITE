import { createFileRoute, redirect } from "@tanstack/react-router";
import { PortalShell } from "@/components/portal/PortalShell";
import { loadMyStaffAccess } from "@/hooks/useAdmin";

export const Route = createFileRoute("/_authenticated/portal")({
  ssr: false,
  beforeLoad: async () => {
    let access = await loadMyStaffAccess();
    for (let attempt = 0; access.financeAccessPending && attempt < 4; attempt += 1) {
      await new Promise((resolve) => setTimeout(resolve, 200 * (attempt + 1)));
      access = await loadMyStaffAccess();
    }
    if (access.financeAccessPending) throw redirect({ to: "/auth" });
    if (access.isFinanceAdmin && !access.isSuperAdmin) {
      throw redirect({ to: "/finance" });
    }
  },
  component: PortalShell,
});
