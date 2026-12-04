import { describe, expect, it } from "vitest";
import { extractToken, isSensitiveHeader, redactHeaderValue } from "./sensitiveHeaders";

describe("isSensitiveHeader", () => {
  it.each([
    "Authorization",
    "proxy-authorization",
    "Cookie",
    "Set-Cookie",
    "X-API-Key",
    "X-Auth-Token",
    "x-access-token",
    "X-Refresh-Token",
    "X-CSRF-Token",
    "X-Session-Id",
    "X-Client-Secret",
    "X-Signature",
    "x-api_key",
  ])("treats %s as sensitive", (name) => {
    expect(isSensitiveHeader(name)).toBe(true);
  });

  it.each(["Content-Type", "Accept", "WWW-Authenticate", ":authority", "X-Request-Id", "Cache-Control"])(
    "treats %s as not sensitive",
    (name) => {
      expect(isSensitiveHeader(name)).toBe(false);
    }
  );
});

describe("extractToken / redactHeaderValue", () => {
  it("strips the auth scheme", () => {
    expect(extractToken("Bearer abc.def")).toBe("abc.def");
    expect(extractToken("basic dXNlcjpwYXNz")).toBe("dXNlcjpwYXNz");
    expect(extractToken("abc.def")).toBeNull();
  });

  it("keeps the scheme when redacting", () => {
    expect(redactHeaderValue("Bearer abc")).toBe("Bearer <redacted>");
    expect(redactHeaderValue("sid=1; uid=2")).toBe("<redacted>");
  });
});
