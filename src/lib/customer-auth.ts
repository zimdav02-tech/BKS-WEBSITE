/** Helpers for the customer registration, verification and recovery screens. */

export function normalizeEmail(value: string): string {
  return value.trim().toLowerCase();
}

export function isEmailNotConfirmed(error: { message?: string; code?: string } | null): boolean {
  if (!error) return false;
  if (error.code === "email_not_confirmed") return true;
  return (error.message ?? "").toLowerCase().includes("email not confirmed");
}

export function isInvalidCredentials(error: { message?: string; code?: string } | null): boolean {
  if (!error) return false;
  if (error.code === "invalid_credentials") return true;
  return (error.message ?? "").toLowerCase().includes("invalid login credentials");
}

/** Read an auth error returned in the query string or hash after an email link. */
export function readAuthCallbackError(href = window.location.href): string | null {
  const url = new URL(href);
  const hash = new URLSearchParams(url.hash.startsWith("#") ? url.hash.slice(1) : url.hash);
  const description =
    url.searchParams.get("error_description") ||
    hash.get("error_description") ||
    url.searchParams.get("error") ||
    hash.get("error");
  return description ? description.replace(/\+/g, " ") : null;
}

export function recoveryLinkPresent(href = window.location.href): boolean {
  const url = new URL(href);
  const hash = new URLSearchParams(url.hash.startsWith("#") ? url.hash.slice(1) : url.hash);
  return (
    url.searchParams.has("code") ||
    hash.get("type") === "recovery" ||
    hash.has("access_token") ||
    url.searchParams.get("type") === "recovery"
  );
}
