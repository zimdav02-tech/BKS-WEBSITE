import { createClient } from "@supabase/supabase-js";
import { getRequest } from "@tanstack/react-start/server";
import { clientIp } from "@/lib/security-input";

export function requestIp(): string {
  const request = getRequest();
  return clientIp(request?.headers ?? new Headers());
}

export async function adminClient() {
  const { supabaseAdmin } = await import("@/integrations/supabase/client.server");
  // The generated client is lazy. Surface missing server configuration here.
  if (!process.env.SUPABASE_SERVICE_ROLE_KEY) throw new Error("Registration is not configured.");
  return supabaseAdmin;
}

export function passwordSetupUrl() {
  // Never let a submitted return URL choose where an Auth recovery session goes.
  return new URL(
    "/reset-password?setup=finance",
    process.env.BKS_SITE_URL || "https://bks-website.lovable.app",
  ).href;
}

export function publicAuthClient() {
  const url = process.env.SUPABASE_URL;
  const key = process.env.SUPABASE_PUBLISHABLE_KEY;
  if (!url || !key) throw new Error("Supabase is not configured on the server.");
  return createClient(url, key, {
    auth: { persistSession: false, autoRefreshToken: false },
  });
}

function authAdminHeaders(serviceKey: string, withBearer: boolean): HeadersInit {
  const headers: Record<string, string> = {
    apikey: serviceKey,
    "Content-Type": "application/json",
  };
  if (withBearer) headers.Authorization = `Bearer ${serviceKey}`;
  return headers;
}

async function authAdminRequest(
  path: string,
  init: { method: string; body?: string },
): Promise<{ ok: boolean; status: number; payload: Record<string, unknown> }> {
  const url = process.env.SUPABASE_URL;
  const serviceKey = process.env.SUPABASE_SERVICE_ROLE_KEY;
  if (!url || !serviceKey) throw new Error("Supabase admin is not configured on the server.");

  const send = async (withBearer: boolean) => {
    const response = await fetch(`${url}${path}`, {
      method: init.method,
      headers: authAdminHeaders(serviceKey, withBearer),
      body: init.body,
    });
    const payload = (await response.json().catch(() => ({}))) as Record<string, unknown>;
    return { ok: response.ok, status: response.status, payload };
  };

  const first = await send(!serviceKey.startsWith("sb_secret_"));
  if (first.ok || first.status === 404) return first;
  const second = await send(serviceKey.startsWith("sb_secret_"));
  return second.ok || second.status === 404 ? second : first;
}

export async function findAuthUserId(userId: string, email: string): Promise<string | null> {
  const byId = await authAdminRequest(`/auth/v1/admin/users/${userId}`, { method: "GET" });
  const directId = typeof byId.payload.id === "string" ? byId.payload.id : null;
  if (byId.ok && directId) return directId;
  if (!byId.ok && byId.status !== 404) {
    throw new Error("The sign-in record could not be read.");
  }

  const needle = email.trim().toLowerCase();
  if (!needle) return null;
  for (let page = 1; page <= 20; page += 1) {
    const listed = await authAdminRequest(`/auth/v1/admin/users?page=${page}&per_page=200`, {
      method: "GET",
    });
    if (!listed.ok) throw new Error("The sign-in record could not be read.");
    const users = Array.isArray(listed.payload.users) ? listed.payload.users : [];
    for (const user of users) {
      if (!user || typeof user !== "object") continue;
      const row = user as { id?: unknown; email?: unknown };
      if (
        typeof row.email === "string" &&
        row.email.toLowerCase() === needle &&
        typeof row.id === "string"
      ) {
        return row.id;
      }
    }
    if (users.length < 200) break;
  }
  return null;
}

export async function deleteAuthUser(userId: string): Promise<{ ok: boolean; message: string }> {
  const removed = await authAdminRequest(`/auth/v1/admin/users/${userId}`, { method: "DELETE" });
  if (removed.ok || removed.status === 404) return { ok: true, message: "Sign-in record deleted." };
  const message =
    (typeof removed.payload.msg === "string" && removed.payload.msg) ||
    (typeof removed.payload.message === "string" && removed.payload.message) ||
    (typeof removed.payload.error_description === "string" && removed.payload.error_description) ||
    "The sign-in record could not be deleted.";
  return { ok: false, message };
}

export async function passwordGrant(email: string, password: string) {
  const url = process.env.SUPABASE_URL;
  const key = process.env.SUPABASE_PUBLISHABLE_KEY;
  if (!url || !key) throw new Error("Supabase is not configured on the server.");
  const response = await fetch(`${url}/auth/v1/token?grant_type=password`, {
    method: "POST",
    headers: {
      apikey: key,
      "Content-Type": "application/json",
    },
    body: JSON.stringify({ email, password }),
  });
  const payload = (await response.json()) as {
    access_token?: string;
    refresh_token?: string;
    error?: string;
    error_code?: string;
    msg?: string;
    error_description?: string;
  };
  return { ok: response.ok, status: response.status, payload };
}
