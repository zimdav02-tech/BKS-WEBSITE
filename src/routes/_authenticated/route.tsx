import { createFileRoute, Outlet, redirect } from "@tanstack/react-router";
import { supabase } from "@/integrations/supabase/client";
import { safeReturnPath } from "@/lib/customer-booking";

export const Route = createFileRoute("/_authenticated")({
  ssr: false,
  beforeLoad: async ({ location }) => {
    const { data, error } = await supabase.auth.getUser();
    if (error || !data.user) {
      const next = safeReturnPath(`${location.pathname}${location.searchStr}`);
      throw redirect({ to: "/auth", search: next ? { redirect: next } : {} });
    }
    return { user: data.user };
  },
  component: () => <Outlet />,
});
