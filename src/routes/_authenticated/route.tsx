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
    const profile = await supabase
      .from("profiles")
      .select("status")
      .eq("id", data.user.id)
      .maybeSingle();
    if (profile.data?.status === "suspended" || profile.data?.status === "anonymised") {
      await supabase.auth.signOut();
      throw redirect({ to: "/auth" });
    }
    if (!data.user.email_confirmed_at && data.user.app_metadata?.provider === "email") {
      await supabase.auth.signOut();
      throw redirect({ to: "/auth" });
    }
    return { user: data.user };
  },
  component: () => <Outlet />,
});
