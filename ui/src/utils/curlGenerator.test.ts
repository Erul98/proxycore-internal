import { describe, expect, it } from "vitest";
import { generateCurlCommand } from "./curlGenerator";
import type { TrafficFlow } from "../types/contract";

function makeFlow(overrides: Partial<TrafficFlow> = {}): TrafficFlow {
  return {
    id: "flow-1",
    source: "ios-sdk",
    device: null,
    timestamp: 1733123456789,
    method: "GET",
    url: "https://api-staging.company.com/v1/orders?page=1&limit=10",
    host: "api-staging.company.com",
    path: "/v1/orders?page=1&limit=10",
    status: 200,
    durationMs: 42,
    request: {
      headers: {
        Host: "api-staging.company.com",
        Accept: "application/json",
        "Content-Length": "0",
      },
      body: "",
      contentType: "application/json",
      sizeBytes: 0,
    },
    response: {
      headers: { "Content-Type": "application/json" },
      body: '{"ok":true}',
      contentType: "application/json",
      sizeBytes: 11,
    },
    isMocked: false,
    mockRuleId: null,
    ...overrides,
  };
}

describe("generateCurlCommand", () => {
  it("formats a GET request and strips Host and Content-Length headers", () => {
    const cmd = generateCurlCommand(makeFlow());

    expect(cmd).toContain("curl -X GET");
    expect(cmd).toContain("'https://api-staging.company.com/v1/orders?page=1&limit=10'");
    expect(cmd).toContain("-H 'Accept: application/json'");
    expect(cmd).not.toContain("Host:");
    expect(cmd).not.toContain("Content-Length:");
    expect(cmd).not.toContain("--data-raw");
  });

  it("formats a POST JSON request with --data-raw", () => {
    const flow = makeFlow({
      method: "POST",
      url: "https://api-staging.company.com/v1/cart/checkout",
      path: "/v1/cart/checkout",
      request: {
        headers: {
          "Content-Type": "application/json",
          Authorization: "Bearer token_123",
        },
        body: '{"cartId":"CRT-99","qty":2}',
        contentType: "application/json",
        sizeBytes: 26,
      },
    });

    const cmd = generateCurlCommand(flow);
    expect(cmd).toContain("curl -X POST");
    expect(cmd).toContain("'https://api-staging.company.com/v1/cart/checkout'");
    expect(cmd).toContain("-H 'Content-Type: application/json'");
    expect(cmd).toContain("-H 'Authorization: Bearer token_123'");
    expect(cmd).toContain(`--data-raw '{"cartId":"CRT-99","qty":2}'`);
  });

  it("escapes single quotes and special characters safely for POSIX shells", () => {
    const flow = makeFlow({
      method: "POST",
      url: "https://api-staging.company.com/v1/search?q=O'Reilly",
      request: {
        headers: {
          "X-Custom-Note": "QA's $HOME & \"test\"",
        },
        body: `{"note":"it's a 'quoted' $value"}`,
        contentType: "application/json",
        sizeBytes: 31,
      },
    });

    const cmd = generateCurlCommand(flow);
    expect(cmd).toContain(`'https://api-staging.company.com/v1/search?q=O'\\''Reilly'`);
    expect(cmd).toContain(`-H 'X-Custom-Note: QA'\\''s $HOME & "test"'`);
    expect(cmd).toContain(`--data-raw '{"note":"it'\\''s a '\\''quoted'\\'' $value"}'`);
  });
});
