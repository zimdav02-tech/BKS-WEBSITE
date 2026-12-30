import { createFileRoute, Link, useNavigate } from "@tanstack/react-router";
import { useEffect, useRef, useState } from "react";
import { Eye, EyeOff } from "lucide-react";
import { toast } from "sonner";
import { supabase } from "@/integrations/supabase/client";
import { lovable } from "@/integrations/lovable";
import { destinationForAccess, loadMyStaffAccess } from "@/hooks/useAdmin";
import { safeReturnPath } from "@/lib/customer-booking";
import { FINANCE_EMAIL } from "@/lib/finance";
import {
  isEmailNotConfirmed,
  isInvalidCredentials,
  normalizeEmail,
  readAuthCallbackError,
} from "@/lib/customer-auth";
import { registerCustomer, requestAuthEmail, signInWithProtection } from "@/lib/security.functions";
import { Button } from "@/components/ui/button";
import { Input } from "@/components/ui/input";
import { Label } from "@/components/ui/label";
import { Tabs, TabsContent, TabsList, TabsTrigger } from "@/components/ui/tabs";

const RETURN_KEY = "bks-auth-redirect";

export const Route = createFileRoute("/auth")({
  ssr: false,
  validateSearch: (search: Record<string, unknown>): { redirect?: string } => {
    const redirectTo = safeReturnPath(typeof search.redirect === "string" ? search.redirect : null);
    return redirectTo ? { redirect: redirectTo } : {};
  },
  head: () => ({
    meta: [
      { title: "Sign in | BKS Customer Portal" },
      {
        name: "description",
        content:
          "Sign in or create a BKS Investment Group account to book services, upload payments and track every booking in real time.",
      },
      { property: "og:title", content: "BKS Customer Portal" },
      {
        property: "og:description",
        content: "Book, pay and track your BKS services in one place.",
      },
      { property: "og:type", content: "website" },
      { name: "twitter:card", content: "summary_large_image" },
    ],
  }),
  component: AuthPage,
});

function AuthPage() {
  const navigate = useNavigate();
  const { redirect: redirectTo } = Route.useSearch();
  const [loading, setLoading] = useState(false);
  const [showSignInPassword, setShowSignInPassword] = useState(false);
  const [showSignUpPassword, setShowSignUpPassword] = useState(false);
  const [resetEmail, setResetEmail] = useState("");
  const [showReset, setShowReset] = useState(false);
  const [pendingEmail, setPendingEmail] = useState("");
  const [signInEmail, setSignInEmail] = useState("");
  const [registerEmail, setRegisterEmail] = useState("");
  const isFinanceEmail = normalizeEmail(registerEmail) === FINANCE_EMAIL;
  const [authTab, setAuthTab] = useState("signin");
  const financePortal =
    authTab === "register" ? isFinanceEmail : normalizeEmail(signInEmail) === FINANCE_EMAIL;
  const signInFlight = useRef(false);
  const continueFlight = useRef<Promise<boolean> | null>(null);

  useEffect(() => {
    if (redirectTo) sessionStorage.setItem(RETURN_KEY, redirectTo);
  }, [redirectTo]);

  function continueAfterAuth() {
    if (!continueFlight.current) {
      continueFlight.current = settleSignedInAccess().finally(() => {
        continueFlight.current = null;
      });
    }
    return continueFlight.current;
  }

  async function settleSignedInAccess() {
    let access = await loadMyStaffAccess();
    for (let attempt = 0; access.financeAccessPending && attempt < 4; attempt += 1) {
      await new Promise((resolve) => setTimeout(resolve, 200 * (attempt + 1)));
      access = await loadMyStaffAccess();
    }
    const next = safeReturnPath(sessionStorage.getItem(RETURN_KEY));
    sessionStorage.removeItem(RETURN_KEY);
    if (access.financeAccessPending) {
      toast.error("Finance access could not be confirmed", {
        description: "Your session is still loading. Try signing in again.",
      });
      return false;
    }
    if (access.financeAccessDenied) {
      await supabase.auth.signOut();
      toast.error("Finance access is unavailable", {
        description: "Verify your email or contact the administrator.",
      });
      return false;
    }
    if (access.isFinanceAdmin && !access.isSuperAdmin) {
      navigate({ to: "/finance" });
      return true;
    }
    if (next && !access.isStaff) {
      window.location.assign(next);
      return true;
    }
    navigate({ to: destinationForAccess(access) });
    return true;
  }

  useEffect(() => {
    let active = true;
    const callbackError = readAuthCallbackError();
    if (callbackError) {
      toast.error("Email link could not be completed", { description: callbackError });
    }
    const { data: subscription } = supabase.auth.onAuthStateChange((event, session) => {
      if (!active || !session) return;
      if (event === "SIGNED_IN" || event === "INITIAL_SESSION" || event === "TOKEN_REFRESHED") {
        void continueAfterAuth();
      }
    });
    (async () => {
      for (let attempt = 0; attempt < 8 && active; attempt += 1) {
        const { data } = await supabase.auth.getSession();
        if (data.session) {
          await continueAfterAuth();
          return;
        }
        await new Promise((resolve) => setTimeout(resolve, 150 * (attempt + 1)));
      }
    })();
    return () => {
      active = false;
      subscription.subscription.unsubscribe();
    };
    // The stored return path is read once when a session is already present.
    // eslint-disable-next-line react-hooks/exhaustive-deps
  }, []);

  async function resendConfirmation(email: string): Promise<void> {
    const address = normalizeEmail(email);
    if (!address) return;
    setLoading(true);
    const result = await requestAuthEmail({
      data: {
        kind: "verification",
        email: address,
        redirectTo: `${window.location.origin}/auth`,
      },
    });
    setLoading(false);
    if (!result.ok) {
      toast.error("Verification email could not be sent", { description: result.message });
      return;
    }
    toast.success("Verification email sent", {
      description: result.message,
    });
  }

  async function handleSignIn(e: React.FormEvent<HTMLFormElement>): Promise<void> {
    e.preventDefault();
    if (signInFlight.current) return;
    signInFlight.current = true;
    const form = new FormData(e.currentTarget);
    const email = normalizeEmail(String(form.get("email") ?? ""));
    const password = String(form.get("password") ?? "");
    setLoading(true);
    const signedIn = await signInWithProtection({ data: { email, password } });
    if (!signedIn.ok) {
      signInFlight.current = false;
      setLoading(false);
      if (signedIn.message.toLowerCase().includes("not yet been verified")) {
        setPendingEmail(email);
        setSignInEmail(email);
        toast.error("Could not sign in", {
          description: signedIn.message,
          duration: 10000,
        });
        return;
      }
      toast.error("Could not sign in", { description: signedIn.message });
      return;
    }
    const session = await supabase.auth.setSession({
      access_token: signedIn.accessToken,
      refresh_token: signedIn.refreshToken,
    });
    if (session.error) {
      signInFlight.current = false;
      setLoading(false);
      toast.error("Could not sign in", { description: "Invalid login credentials" });
      return;
    }
    signInFlight.current = false;
    setLoading(false);
    if (await continueAfterAuth()) toast.success("Welcome back");
  }

  async function handleSignUp(e: React.FormEvent<HTMLFormElement>): Promise<void> {
    e.preventDefault();
    const form = new FormData(e.currentTarget);
    const email = normalizeEmail(String(form.get("email") ?? ""));
    const password = String(form.get("password") ?? "");
    if (email === FINANCE_EMAIL && password !== form.get("confirm")) {
      toast.error("Passwords do not match");
      return;
    }
    setLoading(true);
    const created = await registerCustomer({
      data: {
        name: String(form.get("name") ?? ""),
        email,
        password,
        redirectTo: `${window.location.origin}/auth`,
      },
    });
    if (!created.ok) {
      setLoading(false);
      toast.error("Could not create account", {
        description: created.message,
      });
      return;
    }

    // Supabase accepts a second signup for an unconfirmed email and sends another
    // message, but it keeps the password from the first registration. Checking the
    // submitted password stops the portal from claiming that a new password was saved.
    const probe = await supabase.auth.signInWithPassword({ email, password });
    if (!probe.error) {
      await supabase.auth.signOut();
    }
    setLoading(false);
    if (!probe.error || isEmailNotConfirmed(probe.error)) {
      setPendingEmail(email);
      setSignInEmail(email);
      setAuthTab("signin");
      toast.success(
        "Account created successfully! Please check your email and verify your email address before signing in.",
        { duration: 12000 },
      );
      return;
    }
    if (isInvalidCredentials(probe.error)) {
      toast.error("This email is already registered", {
        description:
          "The password does not match the account created earlier. Sign in with the original password, or reset your password.",
      });
      return;
    }
    toast.error("Could not finish registration", { description: probe.error.message });
  }

  async function handleGoogle(): Promise<void> {
    const result = await lovable.auth.signInWithOAuth("google", {
      redirect_uri: `${window.location.origin}/auth`,
    });
    if (result.error) {
      toast.error("Google sign-in failed");
      return;
    }
    if (result.redirected) return;
    await continueAfterAuth();
  }

  async function handleResetPassword(): Promise<void> {
    if (!resetEmail) return;
    setLoading(true);
    const result = await requestAuthEmail({
      data: {
        kind: "recovery",
        email: normalizeEmail(resetEmail),
        redirectTo: `${window.location.origin}/reset-password`,
      },
    });
    setLoading(false);
    if (!result.ok) {
      toast.error("Reset link could not be sent", { description: result.message });
      return;
    }
    toast.success("Password reset link sent", { description: result.message });
    setShowReset(false);
  }

  return (
    <div className="grid min-h-screen lg:grid-cols-2">
      <div className="hidden flex-col justify-between bg-gradient-ink p-12 text-ink-foreground lg:flex">
        <Link to="/" className="flex items-center gap-3">
          <span className="grid h-10 w-10 place-items-center rounded-xl bg-gradient-gold font-display text-sm font-bold text-primary-foreground">
            BKS
          </span>
          <span className="font-display font-bold">BKS Investment Group</span>
        </Link>
        <div>
          <h1 className="font-display text-4xl font-bold">
            Driven By <span className="text-gradient-gold">Excellence</span>
          </h1>
          <p className="mt-4 max-w-sm text-ink-foreground/70">
            One account for bookings, payments, invoices, support chat and live status across every
            BKS service.
          </p>
        </div>
        <p className="text-xs text-ink-foreground/40">
          © {new Date().getFullYear()} BKS Investment Group
        </p>
      </div>

      <div className="flex items-center justify-center p-6">
        <div className="w-full max-w-md">
          <Link to="/" className="text-sm text-muted-foreground hover:text-foreground lg:hidden">
            ← Back to site
          </Link>
          <h2 className="mt-6 font-display text-3xl font-bold">
            {financePortal ? "Finance portal" : "Customer portal"}
          </h2>
          <p className="mt-2 text-sm text-muted-foreground">
            {financePortal
              ? authTab === "register"
                ? "Create your password, then verify your email before signing in."
                : "Sign in to access the Finance Portal."
              : "Sign in to manage your bookings, or create a new account."}
          </p>

          <Tabs
            value={authTab}
            onValueChange={(tab) => {
              setAuthTab(tab);
              setRegisterEmail("");
            }}
            className="mt-8"
          >
            <TabsList className="grid w-full grid-cols-2">
              <TabsTrigger value="signin">Sign in</TabsTrigger>
              <TabsTrigger value="register">Register</TabsTrigger>
            </TabsList>

            <TabsContent value="signin">
              <p className="mt-6 rounded-lg border bg-muted/40 p-3 text-sm text-muted-foreground">
                Please verify your email address using the confirmation link sent to your registered
                email before signing in.
              </p>
              <form className="mt-4 grid gap-4" onSubmit={handleSignIn}>
                <div className="grid gap-2">
                  <Label htmlFor="si-email">Email</Label>
                  <Input
                    id="si-email"
                    name="email"
                    type="email"
                    required
                    autoComplete="email"
                    value={signInEmail}
                    onChange={(event) => setSignInEmail(event.target.value)}
                  />
                </div>
                <div className="grid gap-2">
                  <div className="flex items-center justify-between">
                    <Label htmlFor="si-password">Password</Label>
                    <Button
                      type="button"
                      variant="link"
                      className="h-auto p-0 text-xs"
                      onClick={() => setShowReset((value) => !value)}
                    >
                      Forgot password?
                    </Button>
                  </div>
                  <div className="relative">
                    <Input
                      id="si-password"
                      name="password"
                      type={showSignInPassword ? "text" : "password"}
                      required
                      autoComplete="current-password"
                      className="pr-10"
                    />
                    <Button
                      type="button"
                      variant="ghost"
                      size="icon"
                      className="absolute right-0 top-0"
                      onClick={() => setShowSignInPassword((value) => !value)}
                      aria-label={showSignInPassword ? "Hide password" : "Show password"}
                    >
                      {showSignInPassword ? <EyeOff /> : <Eye />}
                    </Button>
                  </div>
                </div>
                {showReset && (
                  <div className="grid gap-2 rounded-lg border bg-muted/40 p-3">
                    <Label htmlFor="reset-email">Account email</Label>
                    <Input
                      id="reset-email"
                      type="email"
                      value={resetEmail}
                      onChange={(event) => setResetEmail(event.target.value)}
                      placeholder="you@example.com"
                    />
                    <Button
                      type="button"
                      variant="outline"
                      disabled={loading || !resetEmail}
                      onClick={() => void handleResetPassword()}
                    >
                      Send reset link
                    </Button>
                  </div>
                )}
                <Button type="submit" variant="gold" size="lg" disabled={loading}>
                  {loading ? "Signing in…" : "Sign in"}
                </Button>
              </form>
              <div className="mt-4">
                <Button
                  type="button"
                  variant="outline"
                  className="w-full"
                  disabled={loading || !(pendingEmail || signInEmail)}
                  onClick={() => void resendConfirmation(pendingEmail || signInEmail)}
                >
                  Resend verification email
                </Button>
              </div>
            </TabsContent>

            <TabsContent value="register">
              <form className="mt-6 grid gap-4" onSubmit={handleSignUp}>
                {!isFinanceEmail && (
                  <div className="grid gap-2">
                    <Label htmlFor="su-name">Full name</Label>
                    <Input id="su-name" name="name" required autoComplete="name" />
                  </div>
                )}
                <div className="grid gap-2">
                  <Label htmlFor="su-email">Email</Label>
                  <Input
                    id="su-email"
                    name="email"
                    type="email"
                    required
                    autoComplete="email"
                    value={registerEmail}
                    onChange={(event) => setRegisterEmail(event.target.value)}
                  />
                </div>
                <div className="grid gap-2">
                  <Label htmlFor="su-password">Password</Label>
                  <div className="relative">
                    <Input
                      id="su-password"
                      name="password"
                      type={showSignUpPassword ? "text" : "password"}
                      required
                      minLength={8}
                      autoComplete="new-password"
                      className="pr-10"
                    />
                    <Button
                      type="button"
                      variant="ghost"
                      size="icon"
                      className="absolute right-0 top-0"
                      onClick={() => setShowSignUpPassword((value) => !value)}
                      aria-label={showSignUpPassword ? "Hide password" : "Show password"}
                    >
                      {showSignUpPassword ? <EyeOff /> : <Eye />}
                    </Button>
                  </div>
                </div>
                {isFinanceEmail && (
                  <div className="grid gap-2">
                    <Label htmlFor="su-confirm">Confirm password</Label>
                    <Input
                      id="su-confirm"
                      name="confirm"
                      type={showSignUpPassword ? "text" : "password"}
                      required
                      minLength={8}
                      autoComplete="new-password"
                    />
                  </div>
                )}
                <Button type="submit" variant="gold" size="lg" disabled={loading}>
                  {loading ? "Creating account…" : "Create account"}
                </Button>
              </form>
            </TabsContent>
          </Tabs>

          <div className="my-6 flex items-center gap-3 text-xs text-muted-foreground">
            <span className="h-px flex-1 bg-border" /> or <span className="h-px flex-1 bg-border" />
          </div>
          <Button variant="outline" size="lg" className="w-full" onClick={handleGoogle}>
            Continue with Google
          </Button>
        </div>
      </div>
    </div>
  );
}
