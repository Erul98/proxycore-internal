import type { TrafficFlow } from "../types/contract";
import { generateCurlCommand } from "./curlGenerator";

function formatBodyPreview(body: string, maxLen = 4000): string {
  if (!body) return "_(empty)_";
  try {
    const parsed = JSON.parse(body);
    const pretty = JSON.stringify(parsed, null, 2);
    return pretty.length > maxLen ? `${pretty.slice(0, maxLen)}\n... (truncated)` : pretty;
  } catch {
    return body.length > maxLen ? `${body.slice(0, maxLen)}\n... (truncated)` : body;
  }
}

export interface JiraReportOptions {
  /** Jira tickets are widely shared and long-lived: secrets are redacted unless explicitly requested. */
  includeSecrets?: boolean;
}

export function formatJiraBugReport(flow: TrafficFlow, options: JiraReportOptions = {}): string {
  const ts = new Date(flow.timestamp).toISOString();
  const device = flow.device;
  const deviceLabel = device
    ? `${device.name} (${device.platform.toUpperCase()} ${device.osVersion}) — ${device.appName} ${device.appVersion}`
    : flow.source.toUpperCase();

  const lines = [
    `### API Failure Report: \`${flow.method} ${flow.path}\``,
    "",
    "| Field | Value |",
    "| :--- | :--- |",
    `| **URL** | \`${flow.url}\` |`,
    `| **Status** | \`${flow.status}\` (${flow.durationMs} ms) |`,
    `| **Source** | \`${flow.source}\`${flow.isMocked ? " (Map Local Mock)" : ""} |`,
    `| **Device** | ${deviceLabel} |`,
    `| **Timestamp** | \`${ts}\` |`,
    "",
    "#### Reproduce via cURL",
    "```bash",
    generateCurlCommand(flow, { redactSecrets: !options.includeSecrets }),
    "```",
    "",
    "#### Request Body",
    "```json",
    formatBodyPreview(flow.request?.body ?? ""),
    "```",
    "",
    "#### Response Body",
    "```json",
    formatBodyPreview(flow.response?.body ?? ""),
    "```",
  ];

  return lines.join("\n");
}
