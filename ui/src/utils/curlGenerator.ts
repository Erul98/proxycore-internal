import type { TrafficFlow } from "../types/contract";
import { isSensitiveHeader, redactHeaderValue } from "./sensitiveHeaders";

export interface CurlOptions {
  /** Replace sensitive header values with "<redacted>" (for reports that get shared). */
  redactSecrets?: boolean;
}

function shellEscape(value: string): string {
  return `'${value.replace(/'/g, `'\\''`)}'`;
}

export function generateCurlCommand(flow: TrafficFlow, options: CurlOptions = {}): string {
  const parts: string[] = [`curl -X ${flow.method}`];
  parts.push(shellEscape(flow.url));

  const skipHeaders = new Set(["content-length", "host"]);
  const entries = Object.entries(flow.request?.headers ?? {});
  for (const [k, v] of entries) {
    if (skipHeaders.has(k.toLowerCase())) continue;
    const value = options.redactSecrets && isSensitiveHeader(k) ? redactHeaderValue(v) : v;
    parts.push(`-H ${shellEscape(`${k}: ${value}`)}`);
  }

  if (flow.request?.body && flow.request.body.length > 0) {
    parts.push(`--data-raw ${shellEscape(flow.request.body)}`);
  }

  return parts.join(" \\\n  ");
}
