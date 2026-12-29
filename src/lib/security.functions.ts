import { createServerFn } from "@tanstack/react-start";
import { requireSupabaseAuth } from "@/integrations/supabase/auth-middleware";
import {
  emailLooksValid,
  passwordLooksValid,
  sanitizeEmail,
  sanitizeName,
} from "@/lib/security-input";
import { FINANCE_EMAIL } from "@/lib/finance";

type AuthMessage = { ok: boolean; message: string };

async function claimFinancePassword(
  admin: Awaited<ReturnType<typeof import("@/lib/security.server").adminClient>>,
  server: typeof import("@/lib/security.server"),
  input: { email: string; name: string; password: string; redirectTo: string; ip: string },
): Promise<AuthMessage & { email?: string }> {
  const started = await admin.rpc(
    "begin_finance_password_claim" as never,
    {
      _email: input.email,
      _ip: input.ip,
    } as never,
  );
  if (started.error) {
    return { ok: false, message: started.error.message };
  }

  const claim = started.data as { profile_id?: string; auth_user_id?: string | null } | null;
  const profileId = claim?.profile_id;
  if (!profileId) {
    return { ok: false, message: "The Finance account is not ready for password creation." };
  }

  let authUserId = claim.auth_user_id ?? null;
  if (!authUserId) {
    const existing = await server.readAuthUser(profileId);
    authUserId = existing?.id ?? null;
  }

  if (authUserId) {
    const current = await server.readAuthUser(authUserId);
    if (current?.confirmed) {
      return {
        ok: false,
        message: "This Finance account is already registered. Sign in with your password.",
      };
    }
    const saved = await server.updateAuthUserPassword(authUserId, input.password);
    if (!saved.ok) return { ok: false, message: saved.message };
  } else {
    const created = await server.createAuthUser({
      id: profileId,
      email: input.email,
      password: input.password,
      fullName: input.name,
    });
    if (!created.ok) {
      const already = created.message.toLowerCase().includes("already");
      return {
        ok: false,
        message: already
          ? "This Finance account is already registered. Sign in with your password."
          : created.message,
      };
    }
    authUserId = profileId;
  }

  const completed = await admin.rpc(
    "complete_finance_password_claim" as never,
    {
      _user_id: authUserId,
    } as never,
  );
  if (completed.error) {
    return { ok: false, message: completed.error.message };
  }

  const auth = server.publicAuthClient();
  await auth.auth.resend({
    type: "signup",
    email: input.email,
    options: { emailRedirectTo: input.redirectTo },
  });

  return {
    ok: true,
    email: input.email,
    message:
      "Account created successfully! Please check your email and verify your email address before signing in.",
  };
}

export const registerCustomer = createServerFn({ method: "POST" })
  .validator(
    (input: { name: string; email: string; password: string; redirectTo: string }) => input,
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

    if (email === FINANCE_EMAIL) {
      return claimFinancePassword(admin, server, {
        email,
        name,
        password: data.password,
        redirectTo: data.redirectTo,
        ip,
      });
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
    // Finance sign-in still requires a verified email before portal access.
    // Customer and employee sign-in still use the rate-limit checks below.
    if (email === "zimdav02@gmail.com" || email === FINANCE_EMAIL) {
      const grant = await server.passwordGrant(email, data.password);
      const confirmedMissing =
        grant.payload.error_code === "email_not_confirmed" ||
        (grant.payload.msg ?? grant.payload.error_description ?? "")
          .toLowerCase()
          .includes("email not confirmed");
      if (!grant.ok || !grant.payload.access_token || !grant.payload.refresh_token) {
        if (email === FINANCE_EMAIL && confirmedMissing) {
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
  .validator((input: { customerId: string }) => input)
  .handler(async ({ data, context }) => {
    const server = await import("@/lib/security.server");
    const { data: roles } = await context.supabase
      .from("user_roles")
      .select("role")
      .eq("user_id", context.userId);
    const isSuperAdmin = (roles ?? []).some((row) => row.role === "super_admin");
    if (!isSuperAdmin) {
      return {
        ok: false,
        message: "Only the Super Administrator can permanently delete a customer.",
      };
    }

    const existing = await context.supabase
      .from("profiles")
      .select("email, full_name")
      .eq("id", data.customerId)
      .maybeSingle();
    if (!existing.data?.email) {
      return { ok: false, message: "That customer account was not found." };
    }
    const originalEmail = existing.data.email;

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

    let authUserId: string | null = null;
    try {
      authUserId = await server.findAuthUserId(data.customerId, originalEmail);
    } catch (error) {
      const reason = error instanceof Error ? error.message : "auth lookup failed";
      await context.supabase.rpc(
        "note_customer_deletion_failure" as never,
        {
          _customer_id: data.customerId,
          _reason: reason,
        } as never,
      );
      return { ok: false, message: "The sign-in record could not be found for deletion." };
    }

    if (authUserId) {
      const removed = await server.deleteAuthUser(authUserId);
      if (!removed.ok) {
        await context.supabase.rpc(
          "note_customer_deletion_failure" as never,
          {
            _customer_id: data.customerId,
            _reason: removed.message,
          } as never,
        );
        return {
          ok: false,
          message: `The sign-in record could not be deleted. ${removed.message}`,
        };
      }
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
