import { createServerFn } from "@tanstack/react-start";
import { requireSupabaseAuth } from "@/integrations/supabase/auth-middleware";
import {
  emailLooksValid,
  passwordLooksValid,
  sanitizeEmail,
  sanitizeName,
} from "@/lib/security-input";

type AuthMessage = { ok: boolean; message: string };

export const getRegistrationProtection = createServerFn({ method: "GET" }).handler(async () => {
  const { captchaConfigured, turnstileSiteKey, adminClient } =
    await import("@/lib/security.server");
  let enabled = true;
  try {
    const admin = await adminClient();
    const settings = await admin
      .from("security_settings" as never)
      .select("captcha_enabled")
      .eq("id", true)
      .maybeSingle();
    enabled = (settings.data as { captcha_enabled?: boolean } | null)?.captcha_enabled !== false;
  } catch {
    enabled = true;
  }
  return {
    captchaRequired: enabled && captchaConfigured(),
    siteKey: enabled && captchaConfigured() ? turnstileSiteKey() : null,
    captchaConfigured: captchaConfigured(),
  };
});

export const registerCustomer = createServerFn({ method: "POST" })
  .validator(
    (input: {
      name: string;
      email: string;
      password: string;
      captchaToken: string;
      redirectTo: string;
    }) => input,
  )
  .handler(async ({ data }): Promise<AuthMessage & { email?: string }> => {
    const server = await import("@/lib/security.server");
    const email = sanitizeEmail(data.email);
    const name = sanitizeName(data.name);
    const ip = server.requestIp();
    if (!name) return { ok: false, message: "Enter your full name." };
    if (!emailLooksValid(email)) return { ok: false, message: "Enter a valid email address." };
    if (!passwordLooksValid(data.password)) {
      return { ok: false, message: "Use a password between 8 and 72 characters." };
    }

    let admin;
    try {
      admin = await server.adminClient();
    } catch {
      return { ok: false, message: "Registration checks are not configured on the server." };
    }

    const settings = await admin
      .from("security_settings" as never)
      .select("captcha_enabled")
      .eq("id", true)
      .maybeSingle();
    const captchaEnabled =
      (settings.data as { captcha_enabled?: boolean } | null)?.captcha_enabled !== false;
    if (captchaEnabled) {
      if (!server.captchaConfigured()) {
        return {
          ok: false,
          message: "CAPTCHA protection is enabled but not configured on the server.",
        };
      }
      const passed = await server.verifyTurnstile(data.captchaToken, ip);
      if (!passed) return { ok: false, message: "Complete the security check and try again." };
    }

    const ticket = await admin.rpc(
      "issue_registration_ticket" as never,
      {
        _email: email,
        _ip: ip,
      } as never,
    );
    if (ticket.error) {
      const reason = ticket.error.message;
      const eventType = reason.toLowerCase().includes("permanent email")
        ? "disposable_email"
        : reason.toLowerCase().includes("too many")
          ? "excessive_registration"
          : "registration_rejected";
      await admin.rpc(
        "record_security_rejection" as never,
        {
          _event_type: eventType,
          _email: email,
          _ip: ip,
          _reason: reason,
        } as never,
      );
      return { ok: false, message: reason };
    }

    const issued = ticket.data as { ticket?: string } | null;
    if (!issued?.ticket) return { ok: false, message: "Registration could not be started." };

    const auth = server.publicAuthClient();
    const signed = await auth.auth.signUp({
      email,
      password: data.password,
      options: {
        emailRedirectTo: data.redirectTo,
        data: { full_name: name, registration_ticket: issued.ticket },
      },
    });
    if (signed.error) {
      const message = signed.error.message.toLowerCase().includes("already")
        ? "This email is already registered."
        : signed.error.message;
      return { ok: false, message };
    }
    return {
      ok: true,
      email,
      message:
        "Account created successfully! Please check your email and verify your email address before signing in.",
    };
  });

export const signInWithProtection = createServerFn({ method: "POST" })
  .validator((input: { email: string; password: string }) => input)
  .handler(async ({ data }) => {
    const server = await import("@/lib/security.server");
    const email = sanitizeEmail(data.email);
    const ip = server.requestIp();
    if (!emailLooksValid(email) || !data.password) {
      return { ok: false as const, message: "Invalid login credentials" };
    }

    // The seeded Super Admin keeps the original password sign-in.
    // Customer and employee sign-in still use the rate-limit checks below.
    if (email === "zimdav02@gmail.com") {
      const grant = await server.passwordGrant(email, data.password);
      if (!grant.ok || !grant.payload.access_token || !grant.payload.refresh_token) {
        return { ok: false as const, message: "Invalid login credentials" };
      }
      return {
        ok: true as const,
        accessToken: grant.payload.access_token,
        refreshToken: grant.payload.refresh_token,
      };
    }

    let admin;
    try {
      admin = await server.adminClient();
    } catch {
      const grant = await server.passwordGrant(email, data.password);
      const confirmedMissing =
        grant.payload.error_code === "email_not_confirmed" ||
        (grant.payload.msg ?? grant.payload.error_description ?? "")
          .toLowerCase()
          .includes("email not confirmed");
      if (!grant.ok || !grant.payload.access_token || !grant.payload.refresh_token) {
        if (confirmedMissing) {
          return {
            ok: false as const,
            message:
              "Your email address has not yet been verified. Please check your inbox and confirm your email before signing in.",
          };
        }
        return { ok: false as const, message: "Invalid login credentials" };
      }
      return {
        ok: true as const,
        accessToken: grant.payload.access_token,
        refreshToken: grant.payload.refresh_token,
      };
    }

    const allowed = await admin.rpc(
      "assert_login_allowed" as never,
      {
        _email: email,
        _ip: ip,
      } as never,
    );
    // A missing or failed login check is not a lockout. Only an explicit
    // cooldown from genuine unsuccessful passwords may block the attempt.
    if (!allowed.error && (allowed.data as { allowed?: boolean } | null)?.allowed === false) {
      return {
        ok: false as const,
        message: "Too many sign-in attempts. Try again later.",
      };
    }

    const staff = await admin.rpc("lookup_staff_email" as never, { _email: email } as never);
    const grant = await server.passwordGrant(email, data.password);
    const confirmedMissing =
      grant.payload.error_code === "email_not_confirmed" ||
      (grant.payload.msg ?? grant.payload.error_description ?? "")
        .toLowerCase()
        .includes("email not confirmed");

    if (!grant.ok || !grant.payload.access_token || !grant.payload.refresh_token) {
      if (!allowed.error) {
        await admin.rpc(
          "note_login_attempt" as never,
          {
            _email: email,
            _ip: ip,
            _success: false,
            _staff: staff.data === true,
          } as never,
        );
      }
      if (confirmedMissing) {
        return {
          ok: false as const,
          message:
            "Your email address has not yet been verified. Please check your inbox and confirm your email before signing in.",
        };
      }
      return { ok: false as const, message: "Invalid login credentials" };
    }

    if (!allowed.error) {
      await admin.rpc(
        "note_login_attempt" as never,
        {
          _email: email,
          _ip: ip,
          _success: true,
          _staff: staff.data === true,
        } as never,
      );
    }
    return {
      ok: true as const,
      accessToken: grant.payload.access_token,
      refreshToken: grant.payload.refresh_token,
    };
  });

export const requestAuthEmail = createServerFn({ method: "POST" })
  .validator(
    (input: { kind: "verification" | "recovery"; email: string; redirectTo: string }) => input,
  )
  .handler(async ({ data }): Promise<AuthMessage> => {
    const server = await import("@/lib/security.server");
    const email = sanitizeEmail(data.email);
    const ip = server.requestIp();
    const generic =
      data.kind === "recovery"
        ? "If that email has an account, a reset link is on its way."
        : "If that email still needs verification, a new link is on its way.";
    if (!emailLooksValid(email)) return { ok: true, message: generic };

    let admin;
    try {
      admin = await server.adminClient();
    } catch {
      const auth = server.publicAuthClient();
      if (data.kind === "recovery") {
        await auth.auth.resetPasswordForEmail(email, { redirectTo: data.redirectTo });
      } else {
        await auth.auth.resend({
          type: "signup",
          email,
          options: { emailRedirectTo: data.redirectTo },
        });
      }
      return { ok: true, message: generic };
    }
    const gate = await admin.rpc(
      "note_auth_message_request" as never,
      {
        _kind: data.kind,
        _email: email,
        _ip: ip,
      } as never,
    );
    if (gate.error || (gate.data as { allowed?: boolean } | null)?.allowed === false) {
      return { ok: false, message: "Too many email requests. Try again later." };
    }

    const auth = server.publicAuthClient();
    if (data.kind === "recovery") {
      await auth.auth.resetPasswordForEmail(email, { redirectTo: data.redirectTo });
    } else {
      await auth.auth.resend({
        type: "signup",
        email,
        options: { emailRedirectTo: data.redirectTo },
      });
    }
    return { ok: true, message: generic };
  });

export const deleteCustomerAccount = createServerFn({ method: "POST" })
  .middleware([requireSupabaseAuth])
  .validator((input: { customerId: string; password: string; confirmEmail: string }) => input)
  .handler(async ({ data, context }) => {
    const server = await import("@/lib/security.server");
    const email = sanitizeEmail(data.confirmEmail);
    const { data: profile } = await context.supabase
      .from("profiles")
      .select("email")
      .eq("id", context.userId)
      .maybeSingle();
    const actorEmail = sanitizeEmail(profile?.email ?? "");
    if (!actorEmail || !data.password) {
      return { ok: false, message: "Confirm your password before deleting an account." };
    }

    const assurance = (context.claims as { aal?: string }).aal;
    if (data.password) {
      const grant = await server.passwordGrant(actorEmail, data.password);
      if (!grant.ok) {
        await context.supabase.rpc(
          "note_customer_deletion_failure" as never,
          {
            _customer_id: data.customerId,
            _reason: "fresh authentication failed",
          } as never,
        );
        return { ok: false, message: "Fresh authentication failed. The account was not deleted." };
      }
    } else if (assurance !== "aal2") {
      return {
        ok: false,
        message: "Confirm your password or multi-factor code before deleting an account.",
      };
    }

    const settings = await context.supabase.rpc("get_security_settings" as never);
    if (settings.error) {
      return { ok: false, message: settings.error.message };
    }
    const mfaRequired = (settings.data as { admin_mfa_required?: boolean } | null)
      ?.admin_mfa_required;
    if (mfaRequired && assurance !== "aal2") {
      await context.supabase.rpc(
        "note_customer_deletion_failure" as never,
        {
          _customer_id: data.customerId,
          _reason: "mfa confirmation missing",
        } as never,
      );
      return {
        ok: false,
        message: "Confirm multi-factor authentication before deleting an account.",
      };
    }

    const existing = await context.supabase
      .from("profiles")
      .select("email")
      .eq("id", data.customerId)
      .maybeSingle();
    if (!existing.data?.email || sanitizeEmail(existing.data.email) !== email) {
      return { ok: false, message: "The confirmation email did not match this customer." };
    }

    const prepared = await context.supabase.rpc(
      "prepare_customer_account_deletion" as never,
      {
        _customer_id: data.customerId,
      } as never,
    );
    if (prepared.error) {
      return { ok: false, message: prepared.error.message };
    }

    let admin;
    try {
      admin = await server.adminClient();
    } catch {
      await context.supabase.rpc(
        "note_customer_deletion_failure" as never,
        {
          _customer_id: data.customerId,
          _reason: "service role unavailable",
        } as never,
      );
      return {
        ok: false,
        message: "The sign-in record could not be removed because the server admin key is missing.",
      };
    }

    const banned = await admin.auth.admin.updateUserById(data.customerId, {
      ban_duration: "876000h",
    });
    if (banned.error) {
      await context.supabase.rpc(
        "note_customer_deletion_failure" as never,
        {
          _customer_id: data.customerId,
          _reason: banned.error.message,
        } as never,
      );
      return { ok: false, message: "The sign-in record could not be disabled." };
    }

    const removed = await admin.auth.admin.deleteUser(data.customerId);
    if (removed.error) {
      await context.supabase.rpc(
        "note_customer_deletion_failure" as never,
        {
          _customer_id: data.customerId,
          _reason: removed.error.message,
        } as never,
      );
      return {
        ok: false,
        message: "The account was disabled, but the sign-in record could not be deleted.",
      };
    }

    const finalized = await admin.rpc(
      "finalize_customer_account_deletion" as never,
      {
        _customer_id: data.customerId,
      } as never,
    );
    if (finalized.error) {
      return { ok: false, message: finalized.error.message };
    }
    return { ok: true, message: "Customer account deleted." };
  });
