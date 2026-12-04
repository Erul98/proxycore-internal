import { describe, expect, it } from "vitest";
import { formatJiraBugReport } from "./jiraFormatter";
import type { TrafficFlow } from "../types/contract";

describe("formatJiraBugReport", () => {
  it("generates complete Jira Markdown report including Device Info, Status, Response, and cURL", () => {
    const flow: TrafficFlow = {
      id: "flow-500",
      source: "ios-sdk",
      device: {
        id: "ios-uuid-1",
        name: "iPhone 16 Pro - QA Lan",
        platform: "ios",
        osVersion: "iOS 18.2",
        appName: "Co.op Online Staging",
        appVersion: "3.4.1 (204)",
        connectedAt: 1733123456789,
      },
      timestamp: 1733123456789,
      method: "POST",
      url: "https://api-staging.company.com/v1/cart/checkout",
      host: "api-staging.company.com",
      path: "/v1/cart/checkout",
      status: 500,
      durationMs: 312,
      request: {
        headers: {
          "Content-Type": "application/json",
          "X-QA-Tag": "lan's-run",
        },
        body: '{"cartId":"CRT-99"}',
        contentType: "application/json",
        sizeBytes: 19,
      },
      response: {
        headers: { "Content-Type": "application/json" },
        body: '{"error":"PAYMENT_TIMEOUT","retryable":true}',
        contentType: "application/json",
        sizeBytes: 42,
      },
      isMocked: false,
      mockRuleId: null,
    };

    const md = formatJiraBugReport(flow);

    expect(md).toContain("### API Failure Report: `POST /v1/cart/checkout`");
    expect(md).toContain("| **URL** | `https://api-staging.company.com/v1/cart/checkout` |");
    expect(md).toContain("| **Status** | `500` (312 ms) |");
    expect(md).toContain(
      "| **Device** | iPhone 16 Pro - QA Lan (IOS iOS 18.2) — Co.op Online Staging 3.4.1 (204) |"
    );
    expect(md).toContain("#### Reproduce via cURL");
    expect(md).toContain("curl -X POST");
    expect(md).toContain("'https://api-staging.company.com/v1/cart/checkout'");
    expect(md).toContain(`-H 'X-QA-Tag: lan'\\''s-run'`);
    expect(md).toContain('"error": "PAYMENT_TIMEOUT"');
  });

  it("handles MITM flows with null device, mocked badge, and empty bodies", () => {
    const flow: TrafficFlow = {
      id: "flow-mitm",
      source: "mitm",
      device: null,
      timestamp: 1733123456789,
      method: "GET",
      url: "https://api-staging.company.com/v1/feature-flags",
      host: "api-staging.company.com",
      path: "/v1/feature-flags",
      status: 200,
      durationMs: 4,
      request: {
        headers: {},
        body: "",
        contentType: "",
        sizeBytes: 0,
      },
      response: {
        headers: { "Content-Type": "application/json" },
        body: "",
        contentType: "application/json",
        sizeBytes: 0,
      },
      isMocked: true,
      mockRuleId: "rule-flags",
    };

    const md = formatJiraBugReport(flow);
    expect(md).toContain("| **Source** | `mitm` (Map Local Mock) |");
    expect(md).toContain("| **Device** | MITM |");
    expect(md).toContain("_(empty)_");
  });

  it("redacts secrets in the cURL block by default and keeps them when asked", () => {
    const flow: TrafficFlow = {
      id: "flow-auth",
      source: "android-sdk",
      device: null,
      timestamp: 1733123456789,
      method: "GET",
      url: "https://api-staging.company.com/v1/me",
      host: "api-staging.company.com",
      path: "/v1/me",
      status: 401,
      durationMs: 20,
      request: {
        headers: {
          Authorization: "Bearer eyJ.secret.sig",
          Cookie: "sid=abc",
          "X-Access-Token": "tok-123",
          Accept: "application/json",
        },
        body: "",
        contentType: "",
        sizeBytes: 0,
      },
      response: { headers: {}, body: "", contentType: "", sizeBytes: 0 },
      isMocked: false,
      mockRuleId: null,
    };

    const redacted = formatJiraBugReport(flow);
    expect(redacted).toContain("-H 'Authorization: Bearer [REDACTED]'");
    expect(redacted).toContain("-H 'Cookie: [REDACTED]'");
    expect(redacted).toContain("-H 'X-Access-Token: [REDACTED]'");
    expect(redacted).toContain("-H 'Accept: application/json'");
    expect(redacted).not.toContain("eyJ.secret.sig");

    const raw = formatJiraBugReport(flow, { includeSecrets: true });
    expect(raw).toContain("-H 'Authorization: Bearer eyJ.secret.sig'");
    expect(raw).toContain("-H 'Cookie: sid=abc'");
  });
});
