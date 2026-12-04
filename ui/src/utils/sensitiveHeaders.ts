// Single source of truth for which headers the UI treats as secrets.
// Keep in sync with specs/02-api-contract.md §"Sensitive headers"
// (iOS: SensitiveHeaders.swift).

const SENSITIVE_HEADER_NAMES = new Set([
  "authorization",
  "proxy-authorization",
  "cookie",
  "set-cookie",
  "x-api-key",
  "x-auth-token",
  "x-access-token",
  "x-refresh-token",
  "x-csrf-token",
  "x-xsrf-token",
]);

const SENSITIVE_HEADER_PATTERN = /(auth|token|cookie|session|secret|api[-_]?key|signature|csrf|xsrf)/i;

// Matched by the pattern but carry no secret (challenges, pseudo-headers).
const NON_SENSITIVE_HEADER_NAMES = new Set([
  "www-authenticate",
  "proxy-authenticate",
  ":authority",
]);

export const MASK = "••••••••";
// Matches the iOS SDK RedactionPolicy.placeholder.
export const REDACTED = "<redacted>";

export function isSensitiveHeader(name: string): boolean {
  const lower = name.trim().toLowerCase();
  if (NON_SENSITIVE_HEADER_NAMES.has(lower)) return false;
  return SENSITIVE_HEADER_NAMES.has(lower) || SENSITIVE_HEADER_PATTERN.test(lower);
}

const AUTH_SCHEME = /^(Bearer|Basic|Token|Digest|JWT)\s+(\S[\s\S]*)$/i;

/** Returns the credential without its scheme ("Bearer abc" -> "abc"), or null if there is no scheme. */
export function extractToken(value: string): string | null {
  const match = AUTH_SCHEME.exec(value.trim());
  return match ? match[2] : null;
}

/** Masks a sensitive value but keeps the auth scheme so reports stay readable ("Bearer <redacted>"). */
export function redactHeaderValue(value: string, placeholder: string = REDACTED): string {
  const match = AUTH_SCHEME.exec(value.trim());
  return match ? `${match[1]} ${placeholder}` : placeholder;
}
