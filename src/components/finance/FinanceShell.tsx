import { useCallback, useEffect, useMemo, useState } from "react";
import { Link, Outlet, useNavigate, useRouterState } from "@tanstack/react-router";
import { useQueryClient } from "@tanstack/react-query";
import {
  Bell,
  BookOpenCheck,
  Building2,
  FileClock,
  LayoutDashboard,
  LogOut,
  Menu,
  Receipt,
  ShieldCheck,
  Landmark,
} from "lucide-react";
import { toast } from "sonner";
import { Button } from "@/components/ui/button";
import { Sheet, SheetContent, SheetHeader, SheetTitle, SheetTrigger } from "@/components/ui/sheet";
import { supabase } from "@/integrations/supabase/client";
import { useMyRoles } from "@/hooks/useAdmin";
import { useFinanceRealtime, useFinanceState } from "@/hooks/useFinance";
import { canAccessFinancePortal } from "@/lib/access";
import { cn } from "@/lib/utils";

const NAV = [
  { title: "Overview", to: "/finance", icon: LayoutDashboard },
  { title: "Bank Accounts", to: "/finance/accounts", icon: Landmark },
  { title: "Transactions", to: "/finance/transactions", icon: Receipt },
  { title: "Approvals", to: "/finance/approvals", icon: BookOpenCheck },
  { title: "Notifications", to: "/finance/notifications", icon: Bell },
  { title: "Financial Reports", to: "/finance/reports", icon: Building2 },
  { title: "Audit Logs", to: "/finance/audit", icon: FileClock },
  { title: "Profile & Security", to: "/finance/profile", icon: ShieldCheck },
] as const;

function FinanceNav({ onNavigate }: { onNavigate?: () => void }) {
  const pathname = useRouterState({ select: (state) => state.location.pathname });
  return (
    <nav aria-label="Finance modules" className="space-y-1">
      {NAV.map((item) => {
        const active =
          item.to === "/finance" ? pathname === "/finance" : pathname.startsWith(item.to);
        return (
          <Link
            key={item.to}
            to={item.to}
            onClick={onNavigate}
            className={cn(
              "flex min-h-11 items-center gap-3 rounded-lg px-3 text-sm font-medium",
              active
                ? "bg-primary text-primary-foreground shadow-soft"
                : "text-muted-foreground hover:bg-accent hover:text-accent-foreground",
            )}
          >
            <item.icon className="size-4 shrink-0" />
            <span>{item.title}</span>
          </Link>
        );
      })}
    </nav>
  );
}

export function FinanceShell() {
  const navigate = useNavigate();
  const queryClient = useQueryClient();
  const { loading, roles, isFinanceAdmin, financeAccessPending } = useMyRoles();
  const state = useFinanceState();
  const live = useFinanceRealtime();
  const [mobileOpen, setMobileOpen] = useState(false);
  const pathname = useRouterState({ select: (s) => s.location.pathname });
  const allowed = canAccessFinancePortal(roles);

  const signOut = useCallback(async () => {
    await queryClient.cancelQueries();
    queryClient.clear();
    await supabase.auth.signOut();
    navigate({ to: "/auth", replace: true });
  }, [navigate, queryClient]);

  useEffect(() => {
    if (!loading && !financeAccessPending && !allowed) {
      toast.error("Finance Portal access required");
      navigate({ to: "/portal", replace: true });
    }
  }, [allowed, financeAccessPending, loading, navigate]);

  useEffect(() => {
    if (state.data?.must_change_password && pathname !== "/finance/profile") {
      navigate({ to: "/finance/profile", replace: true });
    }
  }, [navigate, pathname, state.data?.must_change_password]);

  const title = useMemo(
    () =>
      NAV.find((item) =>
        item.to === "/finance" ? pathname === "/finance" : pathname.startsWith(item.to),
      )?.title,
    [pathname],
  );

  if (loading || financeAccessPending || !allowed || !isFinanceAdmin) {
    return (
      <div className="grid min-h-screen place-items-center bg-muted/40">
        <div className="size-8 animate-spin rounded-full border-2 border-primary border-t-transparent" />
      </div>
    );
  }

  return (
    <div className="min-h-screen bg-muted/40">
      <aside className="fixed inset-y-0 left-0 z-40 hidden w-72 flex-col border-r border-sidebar-border bg-sidebar lg:flex">
        <div className="flex h-20 items-center border-b border-sidebar-border px-5">
          <Link to="/finance" className="flex items-center gap-3">
            <span className="grid size-10 place-items-center rounded-lg bg-primary font-display text-sm font-extrabold text-primary-foreground">
              BKS
            </span>
            <span className="font-display text-sm font-bold leading-tight">
              Finance
              <br />
              Portal
            </span>
          </Link>
        </div>
        <div className="flex-1 overflow-y-auto px-3 py-5">
          <FinanceNav />
        </div>
        <div className="border-t border-sidebar-border p-3">
          <Button
            variant="ghost"
            className="h-11 w-full justify-start"
            onClick={() => void signOut()}
          >
            <LogOut /> Sign out
          </Button>
        </div>
      </aside>
      <div className="min-w-0 lg:pl-72">
        <header className="glass-panel sticky top-0 z-30 border-b">
          <div className="flex h-16 items-center gap-3 px-4 sm:px-6">
            <Sheet open={mobileOpen} onOpenChange={setMobileOpen}>
              <SheetTrigger asChild>
                <Button
                  variant="ghost"
                  size="icon"
                  className="size-11 lg:hidden"
                  aria-label="Open navigation"
                >
                  <Menu />
                </Button>
              </SheetTrigger>
              <SheetContent side="left" className="flex w-[min(20rem,100vw)] flex-col p-0">
                <SheetHeader className="border-b p-5 text-left">
                  <SheetTitle>BKS Finance Portal</SheetTitle>
                </SheetHeader>
                <div className="min-h-0 flex-1 overflow-y-auto p-3">
                  <FinanceNav onNavigate={() => setMobileOpen(false)} />
                </div>
              </SheetContent>
            </Sheet>
            <div>
              <p className="text-sm font-semibold">{title ?? "Finance Portal"}</p>
              <p className="text-[11px] text-muted-foreground">
                {live === "live" ? "Live updates on" : "Connecting live updates"}
              </p>
            </div>
          </div>
        </header>
        <main className="mx-auto w-full min-w-0 max-w-[100rem] px-4 py-6 sm:px-6 lg:px-8">
          {state.data?.must_change_password && (
            <p className="mb-4 rounded-lg border border-primary/40 bg-primary/10 p-3 text-sm">
              Change the initial password before using the rest of the Finance Portal.
            </p>
          )}
          <Outlet />
        </main>
      </div>
    </div>
  );
}
