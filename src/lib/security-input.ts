/** Shared sanitising for registration and sign-in. The server repeats these checks. */

const EMAIL_PATTERN = /^[^\s@]+@[^\s@]+\.[^\s@]+$/;

export function sanitizeEmail(value: string): string {
  return value.trim().toLowerCase().slice(0, 254);
}

export function sanitizeName(value: string): string {
  return value
    .replace(/[^ -\u007e\u00a0-\uffff]/g, "")
    .replace(/\s+/g, " ")
    .trim()
    .slice(0, 80);
}

export function emailLooksValid(value: string): boolean {
  return EMAIL_PATTERN.test(value) && value.length <= 254;
}

export function passwordLooksValid(value: string): boolean {
  return value.length >= 8 && value.length <= 72;
}

/** Verify a CAPTCHA token only when protection is switched on and the provider keys exist. */
export function captchaVerificationRequired(
  captchaEnabled: boolean,
  providerConfigured: boolean,
): boolean {
  return captchaEnabled && providerConfigured;
}

export function clientIp(headers: Headers): string {
  const forwarded = headers.get("cf-connecting-ip") || headers.get("x-forwarded-for") || "";
  const first = forwarded.split(",")[0]?.trim() ?? "";
  return first.slice(0, 64) || "unknown";
}
