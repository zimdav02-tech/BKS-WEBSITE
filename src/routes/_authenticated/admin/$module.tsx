import { createFileRoute, Link, notFound } from "@tanstack/react-router";
import { Database } from "lucide-react";
import { Button } from "@/components/ui/button";
import { AdminPageHeading, AdminPanel } from "@/components/admin/AdminUI";
import { EmployeeAdmin } from "@/components/admin/EmployeeAdmin";
import { TransfersDashboard } from "@/components/admin/TransfersDashboard";
import { LogisticsDashboard } from "@/components/admin/LogisticsDashboard";
import { CustomersDashboard } from "@/components/admin/CustomersDashboard";
import { SupportDashboard } from "@/components/admin/SupportDashboard";
import { ReportsDashboard } from "@/components/admin/ReportsDashboard";
import { NotificationsCentre } from "@/components/admin/NotificationsCentre";
import { SecurityMonitoring } from "@/components/admin/SecurityMonitoring";
import { SecuritySettings } from "@/components/admin/SecuritySettings";
import { AuditLogPanel } from "@/components/admin/AuditLogPanel";
import { moduleDetails } from "@/components/admin/admin-config";

const LIVE_HINT: Record<
  string,
  { note: string; to: "/admin/bookings" | "/admin/operations"; label: string }
> = {
  payments: {
    note: "Payment checks that are already recorded sit on the booking.",
    to: "/admin/bookings",
    label: "Open bookings",
  },
  calendar: {
    note: "Today's schedule is listed on the operations centre.",
    to: "/admin/operations",
    label: "Open operations",
  },
  requests: {
    note: "Open requests are listed on the operations centre.",
    to: "/admin/operations",
    label: "Open operations",
  },
};

export const Route = createFileRoute("/_authenticated/admin/$module")({
  beforeLoad: ({ params }) => {
    if (!moduleDetails[params.module]) throw notFound();
  },
  head: ({ params }) => {
    const module = moduleDetails[params.module];
    const title = module?.title ?? "Admin Module";
    const description = module?.description ?? "BKS administration module.";
    return {
      meta: [
        { title: `${title} | BKS Admin` },
        { name: "description", content: description },
        { property: "og:title", content: `${title} | BKS Admin` },
        { property: "og:description", content: description },
        { property: "og:type", content: "website" },
        { name: "twitter:card", content: "summary_large_image" },
      ],
    };
  },
  component: AdminModulePage,
});

function AdminModulePage() {
  const { module: key } = Route.useParams();
  const module = moduleDetails[key];
  if (!module) return null;
  const hint = LIVE_HINT[key];
  if (key === "employees") return <EmployeeAdmin />;
  if (key === "transfers") return <TransfersDashboard />;
  if (key === "logistics") return <LogisticsDashboard />;
  if (key === "customers") return <CustomersDashboard />;
  if (key === "support") return <SupportDashboard />;
  if (key === "reports") return <ReportsDashboard />;
  if (key === "notifications") return <NotificationsCentre />;
  if (key === "security") return <SecurityMonitoring />;
  if (key === "settings") return <SecuritySettings />;
  if (key === "audit-logs") return <AuditLogPanel />;

  return (
    <div className="space-y-7">
      <AdminPageHeading
        eyebrow="Not built yet"
        title={module.title}
        description={module.description}
      />
      <AdminPanel className="min-h-80">
        <div className="flex flex-col items-center justify-center py-16 text-center">
          <span className="grid size-14 place-items-center rounded-lg bg-accent">
            <Database className="size-6" />
          </span>
          <h2 className="mt-5 font-display text-lg font-bold">
            {module.title} has no workspace yet
          </h2>
          <p className="mt-2 max-w-md text-sm text-muted-foreground">
            This page does not load records and does not change anything in the database. There is
            nothing to refresh until the module is built.
          </p>
          {hint && <p className="mt-3 max-w-md text-sm text-muted-foreground">{hint.note}</p>}
          <div className="mt-5 flex flex-wrap justify-center gap-2">
            <Button asChild variant="outline">
              <Link to="/admin">Back to dashboard</Link>
            </Button>
            {hint?.to === "/admin/bookings" ? (
              <Button asChild variant="gold">
                <Link to="/admin/bookings">{hint.label}</Link>
              </Button>
            ) : hint ? (
              <Button asChild variant="gold">
                <Link to="/admin/operations">{hint.label}</Link>
              </Button>
            ) : null}
          </div>
        </div>
      </AdminPanel>
    </div>
  );
}
