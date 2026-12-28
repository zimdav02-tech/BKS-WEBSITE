import { createFileRoute, redirect } from "@tanstack/react-router";
import { PortalShell } from "@/components/portal/PortalShell";
import { loadMyStaffAccess } from "@/hooks/useAdmin";

export const Route = createFileRoute("/_authenticated/portal")({
  ssr: false,
  beforeLoad: async () => {
    const access = await loadMyStaffAccess();
    if (access.isFinanceAdmin && !access.isSuperAdmin) {
      throw redirect({ to: "/finance" });
    }
  },
  component: PortalShell,
});
