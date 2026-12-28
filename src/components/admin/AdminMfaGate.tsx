import { useEffect, useState } from "react";
import { toast } from "sonner";
import { Button } from "@/components/ui/button";
import { Input } from "@/components/ui/input";
import { Label } from "@/components/ui/label";
import { supabase } from "@/integrations/supabase/client";

export function AdminMfaGate({ children }: { children: React.ReactNode }) {
  const [ready, setReady] = useState(false);
  const [needed, setNeeded] = useState(false);
  const [factorId, setFactorId] = useState<string | null>(null);
  const [qr, setQr] = useState<string | null>(null);
  const [code, setCode] = useState("");
  const [notice, setNotice] = useState<string | null>(null);

  useEffect(() => {
    let active = true;
    (async () => {
      const assurance = await supabase.auth.mfa.getAuthenticatorAssuranceLevel();
      const factors = await supabase.auth.mfa.listFactors();
      if (!active) return;
      const verified = factors.data?.totp?.find((factor) => factor.status === "verified");
      if (assurance.data?.currentLevel === "aal2") {
        setNeeded(false);
        setReady(true);
        return;
      }
      if (verified) {
        setFactorId(verified.id);
        setNeeded(true);
        setReady(true);
        return;
      }
      const enrolled = await supabase.auth.mfa.enroll({
        factorType: "totp",
        friendlyName: "BKS Super Admin",
      });
      if (!active) return;
      if (enrolled.error || !enrolled.data) {
        setNotice(
          "Multi-factor authentication is required for the Super Administrator. Enable MFA in the authentication provider, then reload this page.",
        );
        setNeeded(true);
        setReady(true);
        return;
      }
      setFactorId(enrolled.data.id);
      setQr(enrolled.data.totp.qr_code);
      setNeeded(true);
      setReady(true);
    })();
    return () => {
      active = false;
    };
  }, []);

  if (!ready) {
    return (
      <div className="grid min-h-screen place-items-center text-sm">
        Checking administrator security…
      </div>
    );
  }
  if (!needed) return children;

  return (
    <div className="grid min-h-screen place-items-center bg-muted/40 p-6">
      <div className="w-full max-w-md rounded-xl border bg-background p-6">
        <h1 className="font-display text-2xl font-bold">Confirm administrator security</h1>
        <p className="mt-2 text-sm text-muted-foreground">
          Super Administrator access requires a multi-factor code before the console opens.
        </p>
        {notice && <p className="mt-3 text-sm">{notice}</p>}
        {qr && (
          <img
            src={qr}
            alt="Authenticator QR code"
            className="mx-auto mt-4 h-40 w-40 bg-white p-2"
          />
        )}
        {factorId && (
          <form
            className="mt-4 grid gap-3"
            onSubmit={(event) => {
              event.preventDefault();
              void (async () => {
                const challenge = await supabase.auth.mfa.challenge({ factorId });
                if (challenge.error || !challenge.data) {
                  toast.error(challenge.error?.message ?? "The security check could not start.");
                  return;
                }
                const verified = await supabase.auth.mfa.verify({
                  factorId,
                  challengeId: challenge.data.id,
                  code,
                });
                if (verified.error) {
                  toast.error("That code was not accepted.");
                  return;
                }
                setNeeded(false);
              })();
            }}
          >
            <Label htmlFor="mfa-code">Authenticator code</Label>
            <Input
              id="mfa-code"
              inputMode="numeric"
              autoComplete="one-time-code"
              value={code}
              onChange={(event) => setCode(event.target.value)}
            />
            <Button type="submit" variant="gold">
              Confirm code
            </Button>
          </form>
        )}
      </div>
    </div>
  );
}
