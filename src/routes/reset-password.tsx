import { createFileRoute, Link, useNavigate } from "@tanstack/react-router";
import { Eye, EyeOff, KeyRound } from "lucide-react";
import { useEffect, useState } from "react";
import { toast } from "sonner";
import { Button } from "@/components/ui/button";
import { Input } from "@/components/ui/input";
import { Label } from "@/components/ui/label";
import { supabase } from "@/integrations/supabase/client";
import { destinationForAccess, loadMyStaffAccess } from "@/hooks/useAdmin";
import { readAuthCallbackError, recoveryLinkPresent } from "@/lib/customer-auth";
import { FINANCE_EMAIL } from "@/lib/finance";
import { passwordLooksValid } from "@/lib/security-input";

export const Route = createFileRoute("/reset-password")({
  ssr: false,
  head: () => ({
    meta: [
      { title: "Reset password | BKS" },
      {
        name: "description",
        content: "Securely choose a new password for your BKS account.",
      },
      { property: "og:title", content: "Reset your BKS password" },
      { property: "og:description", content: "Secure BKS account recovery." },
      { property: "og:type", content: "website" },
      { name: "twitter:card", content: "summary_large_image" },
    ],
  }),
  component: ResetPasswordPage,
});

function ResetPasswordPage() {
  const navigate = useNavigate();
  const [financeSetup] = useState(
    () => new URL(window.location.href).searchParams.get("setup") === "finance",
  );
  const [visible, setVisible] = useState(false);
  const [ready, setReady] = useState(false);
  const [checking, setChecking] = useState(true);
  const [linkError, setLinkError] = useState<string | null>(null);
  const [loading, setLoading] = useState(false);

  useEffect(() => {
    let active = true;
    // Capture the recovery markers before the auth client consumes and clears the URL.
    const arrivedFromRecovery = recoveryLinkPresent();
    const callbackError = readAuthCallbackError();
    if (callbackError) {
      setLinkError(callbackError);
      setChecking(false);
      return;
    }

    const { data: subscription } = supabase.auth.onAuthStateChange((event, session) => {
      if (!active) return;
      if (event === "PASSWORD_RECOVERY" || (arrivedFromRecovery && session)) {
        setReady(true);
        setChecking(false);
      }
    });

    (async () => {
      const code = new URL(window.location.href).searchParams.get("code");
      if (code) {
        const { error } = await supabase.auth.exchangeCodeForSession(code);
        if (!active) return;
        if (error) {
          setLinkError(error.message);
          setChecking(false);
          return;
        }
      }

      const { data } = await supabase.auth.getSession();
      if (!active) return;
      if (arrivedFromRecovery && data.session) {
        setReady(true);
        setChecking(false);
        return;
      }
      if (!arrivedFromRecovery) setChecking(false);
    })();

    const timeout = window.setTimeout(() => {
      if (active) setChecking(false);
    }, 4000);

    return () => {
      active = false;
      window.clearTimeout(timeout);
      subscription.subscription.unsubscribe();
    };
  }, []);

  async function submit(event: React.FormEvent<HTMLFormElement>) {
    event.preventDefault();
    const form = new FormData(event.currentTarget);
    const password = String(form.get("password"));
    if (financeSetup && !passwordLooksValid(password)) {
      toast.error("Use a password between 8 and 72 characters.");
      return;
    }
    if (password !== String(form.get("confirm"))) {
      toast.error("Passwords do not match");
      return;
    }
    setLoading(true);
    const { data: sessionData } = await supabase.auth.getSession();
    if (!sessionData.session) {
      setLoading(false);
      setReady(false);
      toast.error("Password could not be updated", {
        description: "This recovery link is invalid or has expired. Request a new link.",
      });
      return;
    }
    if (financeSetup) {
      const {
        data: { user },
      } = await supabase.auth.getUser();
      const pending =
        user?.email_confirmed_at &&
        user.email?.toLowerCase() === FINANCE_EMAIL &&
        (
          await supabase
            .from("finance_portal_accounts")
            .select("must_change_password")
            .eq("user_id", user.id)
            .maybeSingle()
        ).data?.must_change_password;
      if (!pending) {
        setLoading(false);
        setReady(false);
        setLinkError("This setup link is no longer valid. Sign in or request a new link.");
        return;
      }
    }
    const { error } = await supabase.auth.updateUser({ password });
    setLoading(false);
    if (error) {
      toast.error("Password could not be updated", { description: error.message });
      return;
    }
    const access = await loadMyStaffAccess();
    if (access.financeAccessDenied || (financeSetup && !access.isFinanceAdmin)) {
      await supabase.auth.signOut();
      toast.error("Finance access is unavailable. Contact the administrator.");
      navigate({ to: "/auth", replace: true });
      return;
    }
    toast.success(financeSetup ? "Password created" : "Password updated");
    navigate({ to: destinationForAccess(access) });
  }

  return (
    <main className="grid min-h-screen place-items-center bg-muted/40 px-4">
      <div className="w-full max-w-md rounded-lg border bg-card p-7 shadow-soft">
        <span className="grid size-11 place-items-center rounded-lg bg-primary text-primary-foreground">
          <KeyRound />
        </span>
        <h1 className="mt-5 font-display text-2xl font-bold">
          {financeSetup ? "Create your Finance password" : "Choose a new password"}
        </h1>
        <p className="mt-2 text-sm text-muted-foreground">
          Use at least eight characters and keep your account secure.
        </p>
        {checking ? (
          <p className="mt-7 text-sm text-muted-foreground">Checking your recovery link…</p>
        ) : ready ? (
          <form className="mt-7 grid gap-4" onSubmit={submit}>
            <div className="grid gap-2">
              <Label htmlFor="password">New password</Label>
              <div className="relative">
                <Input
                  id="password"
                  name="password"
                  type={visible ? "text" : "password"}
                  minLength={8}
                  required
                  autoComplete="new-password"
                  className="pr-10"
                />
                <Button
                  type="button"
                  variant="ghost"
                  size="icon"
                  className="absolute right-0 top-0"
                  onClick={() => setVisible((value) => !value)}
                  aria-label={visible ? "Hide password" : "Show password"}
                >
                  {visible ? <EyeOff /> : <Eye />}
                </Button>
              </div>
            </div>
            <div className="grid gap-2">
              <Label htmlFor="confirm">Confirm password</Label>
              <Input
                id="confirm"
                name="confirm"
                type={visible ? "text" : "password"}
                minLength={8}
                required
                autoComplete="new-password"
              />
            </div>
            <Button type="submit" variant="gold" size="lg" disabled={loading}>
              {loading ? "Updating…" : financeSetup ? "Create password" : "Update password"}
            </Button>
          </form>
        ) : (
          <div className="mt-7 rounded-md bg-muted p-4 text-sm">
            {linkError ?? "This recovery link is invalid or has expired."}{" "}
            <Link to="/auth" className="font-semibold underline">
              Request a new link
            </Link>
            .
          </div>
        )}
      </div>
    </main>
  );
}
