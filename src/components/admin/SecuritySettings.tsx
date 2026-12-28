import { useEffect, useState } from "react";
import { toast } from "sonner";
import { AdminPageHeading, AdminPanel, AdminSkeleton } from "@/components/admin/AdminUI";
import { Button } from "@/components/ui/button";
import { Input } from "@/components/ui/input";
import { Label } from "@/components/ui/label";
import { Switch } from "@/components/ui/switch";
import { supabase } from "@/integrations/supabase/client";
import { useMyRoles } from "@/hooks/useAdmin";

type Settings = {
  captcha_enabled: boolean;
  disposable_email_block: boolean;
  registration_limit: number;
  registration_window_minutes: number;
  login_limit: number;
  login_window_minutes: number;
  login_cooldown_minutes: number;
  admin_login_limit: number;
  login_ip_limit: number;
  verification_request_limit: number;
  email_verification_required: boolean;
  admin_mfa_required: boolean;
  suspicious_detection: boolean;
};

export function SecuritySettings() {
  const access = useMyRoles();
  const [settings, setSettings] = useState<Settings | null>(null);
  const [domain, setDomain] = useState("");
  const [error, setError] = useState<string | null>(null);

  useEffect(() => {
    if (!access.isSuperAdmin) return;
    void supabase.rpc("get_security_settings" as never).then((result) => {
      if (result.error) setError(result.error.message);
      else setSettings(result.data as Settings);
    });
  }, [access.isSuperAdmin]);

  if (access.loading) return <AdminSkeleton />;
  if (!access.isSuperAdmin) {
    return (
      <AdminPanel>
        <p className="text-sm text-muted-foreground">
          Authentication and security settings are limited to the Super Administrator.
        </p>
      </AdminPanel>
    );
  }
  if (error) {
    return (
      <AdminPanel>
        <p className="text-sm text-muted-foreground">{error}</p>
      </AdminPanel>
    );
  }
  if (!settings) return <AdminSkeleton />;

  function patch<K extends keyof Settings>(key: K, value: Settings[K]) {
    setSettings((current) => (current ? { ...current, [key]: value } : current));
  }

  return (
    <div className="space-y-7">
      <AdminPageHeading
        eyebrow="Administration"
        title="Authentication and Security"
        description="Control registration checks, sign-in limits, verification and Super Administrator multi-factor authentication."
      />
      <AdminPanel className="space-y-4">
        {(
          [
            ["captcha_enabled", "CAPTCHA protection"],
            ["disposable_email_block", "Block temporary email domains"],
            ["email_verification_required", "Require email verification"],
            ["admin_mfa_required", "Require Super Administrator MFA"],
            ["suspicious_detection", "Flag suspicious activity"],
          ] as const
        ).map(([key, label]) => (
          <label key={key} className="flex items-center justify-between gap-3 text-sm">
            <span>{label}</span>
            <Switch checked={settings[key]} onCheckedChange={(value) => patch(key, value)} />
          </label>
        ))}
        <div className="grid gap-3 sm:grid-cols-2">
          {(
            [
              ["registration_limit", "Registration attempts"],
              ["registration_window_minutes", "Registration window (minutes)"],
              ["login_limit", "Failed sign-in attempts"],
              ["login_window_minutes", "Sign-in window (minutes)"],
              ["login_cooldown_minutes", "Sign-in cooldown (minutes)"],
              ["admin_login_limit", "Administrator sign-in attempts"],
              ["login_ip_limit", "Network sign-in attempts"],
              ["verification_request_limit", "Verification email requests"],
            ] as const
          ).map(([key, label]) => (
            <label key={key} className="grid gap-1 text-sm">
              <Label>{label}</Label>
              <Input
                type="number"
                value={settings[key]}
                onChange={(event) => patch(key, Number(event.target.value))}
              />
            </label>
          ))}
        </div>
        <Button
          variant="gold"
          onClick={() => {
            void supabase
              .rpc("update_security_settings" as never, { _settings: settings } as never)
              .then((result) => {
                if (result.error) toast.error(result.error.message);
                else toast.success("Security settings saved");
              });
          }}
        >
          Save settings
        </Button>
      </AdminPanel>
      <AdminPanel className="space-y-3">
        <h2 className="font-display text-lg font-bold">Temporary email domains</h2>
        <div className="flex flex-col gap-2 sm:flex-row">
          <Input
            value={domain}
            onChange={(event) => setDomain(event.target.value)}
            placeholder="example-temp-mail.com"
          />
          <Button
            variant="outline"
            onClick={() => {
              void supabase
                .rpc("add_disposable_email_domain" as never, { _domain: domain } as never)
                .then((result) => {
                  if (result.error) toast.error(result.error.message);
                  else {
                    toast.success("Domain added");
                    setDomain("");
                  }
                });
            }}
          >
            Add domain
          </Button>
        </div>
      </AdminPanel>
    </div>
  );
}
