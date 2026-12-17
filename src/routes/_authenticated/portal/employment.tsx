import { useState } from "react";
import { createFileRoute, Link } from "@tanstack/react-router";
import { useMutation, useQuery, useQueryClient } from "@tanstack/react-query";
import { toast } from "sonner";
import { supabase } from "@/integrations/supabase/client";
import type { Database } from "@/integrations/supabase/types";
import { Button } from "@/components/ui/button";
import { Label } from "@/components/ui/label";
import { Textarea } from "@/components/ui/textarea";
import { PageHeading, PanelCard } from "@/components/portal/ui";

type Department = Database["public"]["Enums"]["staff_department"];
type RequestedRole = "manager" | "finance" | "operations" | "support" | "driver" | "housekeeping";

const ROLES: { role: RequestedRole; department: Department; label: string }[] = [
  { role: "finance", department: "finance", label: "Finance" },
  { role: "operations", department: "operations", label: "Operations" },
  { role: "manager", department: "operations", label: "Operations manager" },
  { role: "support", department: "support", label: "Support" },
  { role: "driver", department: "operations", label: "Driver" },
  { role: "housekeeping", department: "housekeeping", label: "Housekeeping" },
];

export const Route = createFileRoute("/_authenticated/portal/employment")({
  ssr: false,
  head: () => ({
    meta: [
      { title: "Employee application | BKS" },
      {
        name: "description",
        content: "Apply for a BKS staff role. A new application does not grant staff access.",
      },
    ],
  }),
  component: EmploymentPage,
});

function EmploymentPage() {
  const queryClient = useQueryClient();
  const [choice, setChoice] = useState(ROLES[1].role);
  const [note, setNote] = useState("");
  const application = useQuery({
    queryKey: ["portal", "employment"],
    queryFn: async () => {
      const { data: auth } = await supabase.auth.getUser();
      if (!auth.user) return null;
      const { data, error } = await supabase
        .from("employee_profiles")
        .select("employment_status, department, requested_role, application_note")
        .eq("user_id", auth.user.id)
        .maybeSingle();
      if (error) throw error;
      return data;
    },
  });
  const submit = useMutation({
    mutationFn: async () => {
      const selected = ROLES.find((item) => item.role === choice) ?? ROLES[0];
      const { error } = await supabase.rpc("submit_employee_application", {
        _department: selected.department,
        _requested_role: selected.role,
        _note: note,
      });
      if (error) throw error;
    },
    onSuccess: () => {
      toast.success("Application submitted", {
        description:
          "It stays pending until an administrator assigns a role. You still use the customer portal.",
      });
      void queryClient.invalidateQueries({ queryKey: ["portal", "employment"] });
    },
    onError: (error: Error) =>
      toast.error("Application was not submitted", { description: error.message }),
  });

  const status = application.data?.employment_status;

  return (
    <div className="space-y-6">
      <PageHeading
        title="Apply to work at BKS"
        description="This is separate from a customer booking account. Submitting an application does not open the admin console or grant a staff role."
      />
      <PanelCard>
        {application.isLoading ? (
          <p className="text-sm text-muted-foreground">Loading your application…</p>
        ) : application.isError ? (
          <p className="text-sm text-destructive">
            Employee applications are not available until the database update is applied.
          </p>
        ) : status === "pending" ? (
          <p>
            Your application for {application.data?.requested_role} in{" "}
            {application.data?.department} is pending. You can keep using your customer portal.
            Staff tools stay closed until an administrator approves it.
          </p>
        ) : status === "approved" ? (
          <p>
            This account has been approved. Sign out and sign in again to open the workspace for
            your role.
          </p>
        ) : status === "suspended" ? (
          <p>This employee account is suspended and cannot open a departmental workspace.</p>
        ) : (
          <form
            className="space-y-4"
            onSubmit={(event) => {
              event.preventDefault();
              submit.mutate();
            }}
          >
            {status === "rejected" && (
              <p className="text-sm text-muted-foreground">
                The previous application was rejected. You can apply again.
              </p>
            )}
            <div>
              <Label htmlFor="employee-role">Department and role</Label>
              <select
                id="employee-role"
                className="mt-1 h-11 w-full rounded-md border border-input bg-background px-3 text-sm"
                value={choice}
                onChange={(event) => setChoice(event.target.value as RequestedRole)}
              >
                {ROLES.map((item) => (
                  <option key={item.role + item.department} value={item.role}>
                    {item.label}
                  </option>
                ))}
              </select>
            </div>
            <div>
              <Label htmlFor="employee-note">Note for the reviewer</Label>
              <Textarea
                id="employee-note"
                value={note}
                onChange={(event) => setNote(event.target.value)}
              />
            </div>
            <Button type="submit" disabled={submit.isPending}>
              Submit application
            </Button>
          </form>
        )}
        <p className="mt-4 text-sm">
          <Link to="/portal" className="underline">
            Back to the customer portal
          </Link>
        </p>
      </PanelCard>
    </div>
  );
}
