import React, { useCallback, useEffect, useRef, useState } from "react";
import { Bug, Check, Eye, EyeOff, GitBranch, Rows, Terminal, X } from "lucide-react";
import { useOSPlatform } from "../../hooks/useOSPlatform";
import { useProxyStore } from "../../store/useProxyStore";
import { generateCurlCommand } from "../../utils/curlGenerator";
import { formatStatusLabel, getMethodClass, getStatusBadgeClass } from "../../utils/flowStyles";
import { formatJiraBugReport } from "../../utils/jiraFormatter";
import { extractToken, isSensitiveHeader, MASK } from "../../utils/sensitiveHeaders";
import { JsonTreeViewer } from "./JsonTreeViewer";

type InspectorTab = "request" | "response" | "headers";
type PaneTab = "body" | "headers";

const STORAGE_KEYS = {
  layoutMode: "proxycore.inspector.layoutMode",
  widthPercent: "proxycore.inspector.widthPercent",
  heightPx: "proxycore.inspector.heightPx",
  splitReqRes: "proxycore.inspector.splitReqRes",
} as const;

const MIN_TABLE_WIDTH = 240;
const MIN_INSPECTOR_WIDTH = 260;
const MIN_TABLE_HEIGHT = 180;
const MIN_INSPECTOR_HEIGHT = 180;

function readStoredNumber(key: string, fallback: number): number {
  try {
    const raw = localStorage.getItem(key);
    if (raw === null) return fallback;
    const parsed = Number(raw);
    return Number.isFinite(parsed) ? parsed : fallback;
  } catch {
    return fallback;
  }
}

function readStoredBoolean(key: string, fallback: boolean): boolean {
  try {
    const raw = localStorage.getItem(key);
    if (raw === "true") return true;
    if (raw === "false") return false;
    return fallback;
  } catch {
    return fallback;
  }
}

function writeStorage(key: string, value: string): void {
  try {
    localStorage.setItem(key, value);
  } catch {
    // Ignore storage quota or sandbox restrictions
  }
}

function clampWidthPercent(pct: number, containerWidth: number): number {
  if (containerWidth <= 0) return Math.max(25, Math.min(72, pct));
  const minPct = Math.min(70, (MIN_INSPECTOR_WIDTH / containerWidth) * 100);
  const maxPct = Math.max(minPct, ((containerWidth - MIN_TABLE_WIDTH) / containerWidth) * 100);
  return Math.max(minPct, Math.min(maxPct, pct));
}

function clampHeightPx(px: number, containerHeight: number): number {
  if (containerHeight <= 0) return Math.max(MIN_INSPECTOR_HEIGHT, px);
  const maxH = Math.max(MIN_INSPECTOR_HEIGHT, containerHeight - MIN_TABLE_HEIGHT);
  return Math.max(MIN_INSPECTOR_HEIGHT, Math.min(maxH, px));
}

function formatTimestamp(ts: number): string {
  if (!Number.isFinite(ts) || ts <= 0) return "--:--:--.---";
  const ms = ts < 1e12 ? ts * 1000 : ts;
  const d = new Date(ms);
  const hh = String(d.getHours()).padStart(2, "0");
  const mm = String(d.getMinutes()).padStart(2, "0");
  const ss = String(d.getSeconds()).padStart(2, "0");
  const millis = String(d.getMilliseconds()).padStart(3, "0");
  return `${hh}:${mm}:${ss}.${millis}`;
}

interface HeadersTableProps {
  title: string;
  headers: [string, string][];
  onCopy: (text: string, label: string) => Promise<void> | void;
  /** Shared by every headers table so one click reveals request + response secrets. */
  revealed: boolean;
  onToggleReveal: () => void;
  compactHeader?: boolean;
}

const HeadersTable: React.FC<HeadersTableProps> = ({
  title,
  headers,
  onCopy,
  revealed,
  onToggleReveal,
  compactHeader = false,
}) => {
  const [copiedKey, setCopiedKey] = useState<string | null>(null);
  const timerRef = useRef<number | null>(null);

  useEffect(() => {
    return () => {
      if (timerRef.current !== null) {
        window.clearTimeout(timerRef.current);
      }
    };
  }, []);

  const hasSensitive = headers.some(([k]) => isSensitiveHeader(k));

  // Copying always yields the raw value: masking only guards the screen, not the clipboard.
  const copyWithFeedback = async (feedbackKey: string, text: string, label: string) => {
    await onCopy(text, label);
    setCopiedKey(feedbackKey);
    if (timerRef.current !== null) {
      window.clearTimeout(timerRef.current);
    }
    timerRef.current = window.setTimeout(() => {
      setCopiedKey((curr) => (curr === feedbackKey ? null : curr));
      timerRef.current = null;
    }, 1800);
  };

  return (
    <div className="font-mono text-xs">
      <div className={`mb-1 flex items-center justify-between gap-2 ${compactHeader ? "" : ""}`}>
        <span className="text-[10px] font-semibold tracking-wider text-slate-400 uppercase">
          {title} ({headers.length})
        </span>
        {hasSensitive && (
          <button
            type="button"
            onClick={onToggleReveal}
            className="flex items-center gap-1 rounded border border-slate-800 bg-slate-950 px-1.5 py-0.5 font-sans text-[10px] text-slate-300 hover:border-slate-700 hover:text-white"
            aria-label={revealed ? "Hide sensitive headers" : "Reveal sensitive headers"}
            aria-pressed={revealed}
          >
            {revealed ? (
              <>
                <EyeOff className="h-3 w-3 text-slate-400" />
                <span>Hide</span>
              </>
            ) : (
              <>
                <Eye className="h-3 w-3 text-amber-400" />
                <span>Reveal</span>
              </>
            )}
          </button>
        )}
      </div>

      <div className="divide-y divide-slate-800/60 rounded border border-slate-800 bg-slate-900/40 px-1">
        {headers.length === 0 ? (
          <div className="px-1.5 py-2 text-slate-400">No headers</div>
        ) : (
          headers.map(([k, v]) => {
            const isMasked = isSensitiveHeader(k) && !revealed;
            const token = isSensitiveHeader(k) ? extractToken(v) : null;
            const valueKey = `${k}:value`;
            const tokenKey = `${k}:token`;
            return (
              <div
                key={k}
                className="group grid w-full grid-cols-[minmax(100px,38%)_1fr_auto] items-start gap-2 rounded px-1.5 py-1 transition-colors hover:bg-slate-800/50"
              >
                <span className="truncate text-sky-300">{k}</span>
                <button
                  type="button"
                  onClick={() => void copyWithFeedback(valueKey, v, `header "${k}"`)}
                  title={`Click to copy ${k} value`}
                  className="min-w-0 text-left"
                >
                  <span
                    className={`block min-w-0 break-all whitespace-pre-wrap ${
                      isMasked ? "text-slate-400" : "text-slate-300"
                    }`}
                  >
                    {isMasked ? MASK : v}
                  </span>
                </button>
                <span className="flex shrink-0 items-start gap-1.5 font-sans text-[10px]">
                  {token !== null && (
                    <button
                      type="button"
                      onClick={() => void copyWithFeedback(tokenKey, token, `${k} token`)}
                      title={`Copy ${k} token without its scheme`}
                      className={
                        copiedKey === tokenKey
                          ? "text-emerald-400"
                          : "text-amber-300/80 opacity-0 transition-opacity group-hover:opacity-100 hover:text-amber-200 focus:opacity-100"
                      }
                    >
                      {copiedKey === tokenKey ? "Copied!" : "Token"}
                    </button>
                  )}
                  <span
                    className={
                      copiedKey === valueKey
                        ? "text-emerald-400"
                        : "text-slate-400 opacity-0 transition-opacity group-hover:opacity-100"
                    }
                  >
                    {copiedKey === valueKey ? "Copied!" : "Copy"}
                  </span>
                </span>
              </div>
            );
          })
        )}
      </div>
    </div>
  );
};

export const SplitInspector: React.FC = () => {
  const { isMac } = useOSPlatform();
  const { flows, selectedFlowId, layoutMode, selectFlow, openMapLocalModal, showToast } =
    useProxyStore();
  const flow = flows.find((f) => f.id === selectedFlowId);

  const [splitReqRes, setSplitReqRes] = useState<boolean>(() =>
    readStoredBoolean(STORAGE_KEYS.splitReqRes, true)
  );
  const [inspectorTab, setInspectorTab] = useState<InspectorTab>("response");
  const [reqPaneTab, setReqPaneTab] = useState<PaneTab>("body");
  const [resPaneTab, setResPaneTab] = useState<PaneTab>("body");
  const [widthPercent, setWidthPercent] = useState<number>(() =>
    readStoredNumber(STORAGE_KEYS.widthPercent, 46)
  );
  const [heightPx, setHeightPx] = useState<number>(() =>
    readStoredNumber(STORAGE_KEYS.heightPx, 340)
  );
  const [copiedAction, setCopiedAction] = useState<string | null>(null);
  // Session-scoped (not persisted): secrets start masked on every app launch.
  const [revealSecrets, setRevealSecrets] = useState(false);
  const [jiraIncludeSecrets, setJiraIncludeSecrets] = useState(false);
  const toggleRevealSecrets = useCallback(() => setRevealSecrets((v) => !v), []);

  const sectionRef = useRef<HTMLElement | null>(null);
  const [containerSize, setContainerSize] = useState<{ width: number; height: number }>(() => ({
    width: typeof window !== "undefined" ? window.innerWidth : 960,
    height: typeof window !== "undefined" ? window.innerHeight : 640,
  }));

  const dragCleanupRef = useRef<(() => void) | null>(null);
  const copyTimerRef = useRef<number | null>(null);
  const prevFlowIdRef = useRef<string | null>(null);

  useEffect(() => {
    writeStorage(STORAGE_KEYS.layoutMode, layoutMode);
  }, [layoutMode]);

  useEffect(() => {
    writeStorage(STORAGE_KEYS.splitReqRes, String(splitReqRes));
  }, [splitReqRes]);

  useEffect(() => {
    writeStorage(STORAGE_KEYS.widthPercent, String(Math.round(widthPercent * 100) / 100));
  }, [widthPercent]);

  useEffect(() => {
    writeStorage(STORAGE_KEYS.heightPx, String(Math.round(heightPx)));
  }, [heightPx]);

  useEffect(() => {
    const parent = sectionRef.current?.parentElement;
    if (!parent) return;

    const updateSize = () => {
      const rect = parent.getBoundingClientRect();
      if (rect.width > 0 && rect.height > 0) {
        setContainerSize({ width: rect.width, height: rect.height });
      }
    };

    updateSize();
    if (typeof ResizeObserver === "undefined") return;
    const ro = new ResizeObserver((entries) => {
      for (const entry of entries) {
        const { width, height } = entry.contentRect;
        if (width > 0 && height > 0) {
          setContainerSize({ width, height });
        }
      }
    });
    ro.observe(parent);
    return () => ro.disconnect();
  }, []);

  useEffect(() => {
    const currentId = flow?.id ?? null;
    if (currentId !== prevFlowIdRef.current) {
      prevFlowIdRef.current = currentId;
      if (flow) {
        const methodUpper = flow.method.toUpperCase();
        const hasReqBody = Boolean(flow.request?.body && flow.request.body.trim().length > 0);
        setReqPaneTab((methodUpper === "GET" || methodUpper === "HEAD") && !hasReqBody ? "headers" : "body");
        setResPaneTab("body");
      }
    }
  }, [flow]);

  useEffect(() => {
    return () => {
      dragCleanupRef.current?.();
      if (copyTimerRef.current !== null) {
        window.clearTimeout(copyTimerRef.current);
      }
    };
  }, []);

  const scCurl = isMac ? "⌘⇧C" : "Ctrl+Shift+C";
  const scJira = isMac ? "⌘⇧J" : "Ctrl+Shift+J";

  const copyContent = useCallback(
    async (text: string, label: string, buttonKey?: string) => {
      try {
        await navigator.clipboard.writeText(text);
        showToast(`Copied ${label} to clipboard`, "success");
        if (buttonKey) {
          setCopiedAction(buttonKey);
          if (copyTimerRef.current !== null) {
            window.clearTimeout(copyTimerRef.current);
          }
          copyTimerRef.current = window.setTimeout(() => {
            setCopiedAction((curr) => (curr === buttonKey ? null : curr));
            copyTimerRef.current = null;
          }, 2000);
        }
      } catch (err) {
        const message = err instanceof Error ? err.message : "Clipboard access denied";
        showToast(`Failed to copy ${label}: ${message}`, "error");
      }
    },
    [showToast]
  );

  const startResize = (e: React.MouseEvent) => {
    e.preventDefault();
    dragCleanupRef.current?.();

    const prevUserSelect = document.body.style.userSelect;
    document.body.style.userSelect = "none";

    const parentRect = sectionRef.current?.parentElement?.getBoundingClientRect();
    const measuredWidth = parentRect && parentRect.width > 0 ? parentRect.width : containerSize.width;
    const measuredHeight =
      parentRect && parentRect.height > 0 ? parentRect.height : containerSize.height;

    if (layoutMode === "horizontal") {
      const startX = e.clientX;
      const startPct = clampWidthPercent(widthPercent, measuredWidth);

      const onMove = (ev: MouseEvent) => {
        const activeWidth =
          sectionRef.current?.parentElement?.getBoundingClientRect().width || measuredWidth;
        const deltaX = startX - ev.clientX;
        const deltaPct = (deltaX / Math.max(activeWidth, 1)) * 100;
        setWidthPercent(clampWidthPercent(startPct + deltaPct, activeWidth));
      };

      const cleanup = () => {
        document.body.style.userSelect = prevUserSelect;
        window.removeEventListener("mousemove", onMove);
        window.removeEventListener("mouseup", cleanup);
        dragCleanupRef.current = null;
      };

      dragCleanupRef.current = cleanup;
      window.addEventListener("mousemove", onMove);
      window.addEventListener("mouseup", cleanup);
    } else {
      const startY = e.clientY;
      const startH = clampHeightPx(heightPx, measuredHeight);

      const onMove = (ev: MouseEvent) => {
        const activeHeight =
          sectionRef.current?.parentElement?.getBoundingClientRect().height || measuredHeight;
        const deltaY = startY - ev.clientY;
        setHeightPx(clampHeightPx(startH + deltaY, activeHeight));
      };

      const cleanup = () => {
        document.body.style.userSelect = prevUserSelect;
        window.removeEventListener("mousemove", onMove);
        window.removeEventListener("mouseup", cleanup);
        dragCleanupRef.current = null;
      };

      dragCleanupRef.current = cleanup;
      window.addEventListener("mousemove", onMove);
      window.addEventListener("mouseup", cleanup);
    }
  };

  const effectiveWidthPct = clampWidthPercent(widthPercent, containerSize.width);
  const effectiveHeightPx = clampHeightPx(heightPx, containerSize.height);
  const emptyHeightPx = clampHeightPx(220, containerSize.height);

  if (!flow) {
    return (
      <section
        ref={sectionRef}
        style={
          layoutMode === "horizontal"
            ? { width: `${effectiveWidthPct}%` }
            : { height: `${emptyHeightPx}px` }
        }
        className={`flex shrink-0 items-center justify-center bg-slate-950 text-xs text-slate-400 ${
          layoutMode === "horizontal"
            ? "min-w-[260px] border-l border-slate-800"
            : "min-h-[180px] border-t border-slate-800"
        }`}
      >
        Select a request to inspect
      </section>
    );
  }

  const reqHeaders = Object.entries(flow.request?.headers ?? {});
  const resHeaders = Object.entries(flow.response?.headers ?? {});
  const sourceLabel = flow.device?.name || flow.source;
  const sourceTitle = flow.device
    ? `${flow.device.name} (${flow.device.platform} ${flow.device.osVersion} • ${flow.device.appName} ${flow.device.appVersion})`
    : flow.source;

  return (
    <section
      ref={sectionRef}
      style={
        layoutMode === "horizontal"
          ? { width: `${effectiveWidthPct}%` }
          : { height: `${effectiveHeightPx}px` }
      }
      className={`relative flex min-h-0 shrink-0 bg-slate-950 ${
        layoutMode === "horizontal"
          ? "min-w-[260px] flex-row border-l border-slate-800"
          : "min-h-[180px] flex-col border-t border-slate-800"
      }`}
    >
      {/* Resizable Drag Handle */}
      <div
        onMouseDown={startResize}
        title="Drag to resize inspector"
        className={
          layoutMode === "horizontal"
            ? "h-full w-1 shrink-0 cursor-col-resize bg-slate-900 transition-colors hover:bg-cyan-500/60"
            : "h-1.5 w-full shrink-0 cursor-row-resize bg-slate-900 transition-colors hover:bg-cyan-500/60"
        }
      />

      <div className="flex min-h-0 min-w-0 flex-1 flex-col">
        {/* Inspector Header */}
        <div className="shrink-0 space-y-2 border-b border-slate-800 bg-slate-900/90 p-2.5">
          <div className="flex flex-wrap items-center gap-1.5">
            <span
              className={`rounded px-1.5 py-0.5 font-mono text-[10px] font-bold ${getMethodClass(
                flow.method
              )}`}
            >
              {flow.method}
            </span>
            <span
              className={`rounded border px-1.5 py-0.5 font-mono text-[10px] font-semibold ${getStatusBadgeClass(
                flow.status
              )}`}
            >
              {formatStatusLabel(flow.status)}
            </span>
            {flow.isMocked && (
              <span className="rounded border border-purple-500/40 bg-purple-500/20 px-1.5 py-0.5 font-mono text-[10px] font-semibold text-purple-200">
                MOCK
              </span>
            )}
            <span className="flex-1 truncate font-mono text-[11px] text-slate-200 select-text" title={flow.url}>
              {flow.url}
            </span>
            <button
              type="button"
              onClick={() => selectFlow(null)}
              className="rounded p-1 text-slate-400 hover:bg-slate-800 hover:text-white"
              title="Close selection"
              aria-label="Close selection"
            >
              <X className="h-3.5 w-3.5" />
            </button>
          </div>

          <div className="flex flex-wrap items-center gap-2 font-mono text-[10px] text-slate-400">
            <span className="tabular-nums text-slate-300">
              {Math.round(flow.durationMs)}ms
            </span>
            <span className="text-slate-600">•</span>
            <span className="tabular-nums">{formatTimestamp(flow.timestamp)}</span>
            <span className="text-slate-600">•</span>
            <span
              title={sourceTitle}
              className="max-w-[180px] truncate rounded border border-slate-800 bg-slate-950 px-1.5 py-0.5 text-slate-300"
            >
              {sourceLabel}
            </span>
          </div>

          <div className="flex flex-wrap items-center justify-between gap-1.5">
            <div className="flex flex-wrap items-center gap-1">
              <button
                type="button"
                onClick={() => void copyContent(generateCurlCommand(flow), "cURL", "curl")}
                className={`flex items-center gap-1 rounded border px-2 py-1 text-[10.5px] transition-colors ${
                  copiedAction === "curl"
                    ? "border-emerald-500/40 bg-emerald-500/15 text-emerald-300"
                    : "border-slate-800 bg-slate-950 text-slate-200 hover:bg-slate-800"
                }`}
              >
                {copiedAction === "curl" ? (
                  <>
                    <Check className="h-3 w-3 text-emerald-400" />
                    <span>✓ Copied</span>
                  </>
                ) : (
                  <>
                    <Terminal className="h-3 w-3 text-sky-400" />
                    <span>Copy cURL</span>
                    <kbd className="ml-0.5 font-mono text-[9px] text-slate-400">{scCurl}</kbd>
                  </>
                )}
              </button>

              <button
                type="button"
                onClick={() =>
                  void copyContent(
                    formatJiraBugReport(flow, { includeSecrets: jiraIncludeSecrets }),
                    jiraIncludeSecrets ? "Jira Log (with secrets)" : "Jira Log",
                    "jira"
                  )
                }
                className={`flex items-center gap-1 rounded border px-2 py-1 text-[10.5px] transition-colors ${
                  copiedAction === "jira"
                    ? "border-emerald-500/40 bg-emerald-500/15 text-emerald-300"
                    : "border-slate-800 bg-slate-950 text-slate-200 hover:bg-slate-800"
                }`}
              >
                {copiedAction === "jira" ? (
                  <>
                    <Check className="h-3 w-3 text-emerald-400" />
                    <span>✓ Copied</span>
                  </>
                ) : (
                  <>
                    <Bug className="h-3 w-3 text-amber-400" />
                    <span>Copy Jira Log</span>
                    <kbd className="ml-0.5 font-mono text-[9px] text-slate-400">{scJira}</kbd>
                  </>
                )}
              </button>

              <button
                type="button"
                onClick={() => setJiraIncludeSecrets((v) => !v)}
                aria-pressed={jiraIncludeSecrets}
                title={
                  jiraIncludeSecrets
                    ? "Jira Log includes raw tokens/cookies. Click to redact them."
                    : "Jira Log redacts tokens/cookies. Click to include them."
                }
                className={`flex items-center gap-1 rounded border px-1.5 py-1 text-[10.5px] transition-colors ${
                  jiraIncludeSecrets
                    ? "border-amber-500/50 bg-amber-500/15 text-amber-200"
                    : "border-slate-800 bg-slate-950 text-slate-400 hover:bg-slate-800"
                }`}
              >
                {jiraIncludeSecrets ? <Eye className="h-3 w-3" /> : <EyeOff className="h-3 w-3" />}
                <span>{jiraIncludeSecrets ? "Secrets in Jira" : "Secrets hidden"}</span>
              </button>

              <button
                type="button"
                onClick={() => openMapLocalModal(true, flow)}
                className="flex items-center gap-1 rounded border border-purple-500/30 bg-purple-500/15 px-2 py-1 text-[10.5px] text-purple-200 hover:bg-purple-500/25"
              >
                <GitBranch className="h-3 w-3" /> Mock This
              </button>
            </div>

            <button
              type="button"
              onClick={() => setSplitReqRes((v) => !v)}
              className={`flex items-center gap-1 rounded border px-2 py-1 text-[10px] ${
                splitReqRes
                  ? "border-cyan-500/40 bg-cyan-500/15 text-cyan-300"
                  : "border-slate-800 bg-slate-950 text-slate-400 hover:text-slate-200"
              }`}
            >
              <Rows className="h-3 w-3" /> Split {splitReqRes ? "ON" : "OFF"}
            </button>
          </div>
        </div>

        {/* Body Content */}
        {splitReqRes ? (
          <div className="flex min-h-0 flex-1 flex-col divide-y divide-slate-800">
            {/* Request Pane */}
            <div className="flex min-h-0 flex-1 flex-col">
              <div className="flex shrink-0 items-center justify-between border-b border-slate-800 bg-slate-900/70 px-2.5 py-1">
                <span className="text-[10px] font-semibold tracking-wider text-slate-300 uppercase">
                  Request
                </span>
                <div className="inline-flex rounded border border-slate-800 bg-slate-950 p-0.5">
                  <button
                    type="button"
                    onClick={() => setReqPaneTab("body")}
                    className={`rounded px-2 py-0.5 text-[10px] font-medium transition-colors ${
                      reqPaneTab === "body"
                        ? "bg-cyan-500/20 text-cyan-300"
                        : "text-slate-400 hover:text-slate-200"
                    }`}
                  >
                    Body
                  </button>
                  <button
                    type="button"
                    onClick={() => setReqPaneTab("headers")}
                    className={`rounded px-2 py-0.5 text-[10px] font-medium transition-colors ${
                      reqPaneTab === "headers"
                        ? "bg-cyan-500/20 text-cyan-300"
                        : "text-slate-400 hover:text-slate-200"
                    }`}
                  >
                    Headers ({reqHeaders.length})
                  </button>
                </div>
              </div>
              <div className="min-h-0 flex-1 overflow-auto">
                {reqPaneTab === "body" ? (
                  <JsonTreeViewer
                    title={`Request Body (${flow.request?.sizeBytes ?? 0} B)`}
                    rawBody={flow.request?.body ?? ""}
                    onCopy={(text, label) => void copyContent(text, label)}
                  />
                ) : (
                  <div className="p-2.5">
                    <HeadersTable
                      title="Request Headers"
                      headers={reqHeaders}
                      onCopy={(text, label) => copyContent(text, label)}
                      revealed={revealSecrets}
                      onToggleReveal={toggleRevealSecrets}
                      compactHeader
                    />
                  </div>
                )}
              </div>
            </div>

            {/* Response Pane */}
            <div className="flex min-h-0 flex-1 flex-col">
              <div className="flex shrink-0 items-center justify-between border-b border-slate-800 bg-slate-900/70 px-2.5 py-1">
                <span className="text-[10px] font-semibold tracking-wider text-slate-300 uppercase">
                  Response
                </span>
                <div className="inline-flex rounded border border-slate-800 bg-slate-950 p-0.5">
                  <button
                    type="button"
                    onClick={() => setResPaneTab("body")}
                    className={`rounded px-2 py-0.5 text-[10px] font-medium transition-colors ${
                      resPaneTab === "body"
                        ? "bg-cyan-500/20 text-cyan-300"
                        : "text-slate-400 hover:text-slate-200"
                    }`}
                  >
                    Body
                  </button>
                  <button
                    type="button"
                    onClick={() => setResPaneTab("headers")}
                    className={`rounded px-2 py-0.5 text-[10px] font-medium transition-colors ${
                      resPaneTab === "headers"
                        ? "bg-cyan-500/20 text-cyan-300"
                        : "text-slate-400 hover:text-slate-200"
                    }`}
                  >
                    Headers ({resHeaders.length})
                  </button>
                </div>
              </div>
              <div className="min-h-0 flex-1 overflow-auto">
                {resPaneTab === "body" ? (
                  <JsonTreeViewer
                    title={`Response Body (${flow.response?.sizeBytes ?? 0} B)`}
                    rawBody={flow.response?.body ?? ""}
                    onCopy={(text, label) => void copyContent(text, label)}
                  />
                ) : (
                  <div className="p-2.5">
                    <HeadersTable
                      title="Response Headers"
                      headers={resHeaders}
                      onCopy={(text, label) => copyContent(text, label)}
                      revealed={revealSecrets}
                      onToggleReveal={toggleRevealSecrets}
                      compactHeader
                    />
                  </div>
                )}
              </div>
            </div>
          </div>
        ) : (
          <div className="flex min-h-0 flex-1 flex-col">
            <div className="flex shrink-0 border-b border-slate-800 bg-slate-900 px-2">
              {(["request", "response", "headers"] as const).map((t) => (
                <button
                  key={t}
                  type="button"
                  onClick={() => setInspectorTab(t)}
                  className={`border-b-2 px-3 py-1.5 text-[11px] font-medium capitalize ${
                    inspectorTab === t
                      ? "border-cyan-400 text-cyan-300"
                      : "border-transparent text-slate-400 hover:text-slate-200"
                  }`}
                >
                  {t === "headers"
                    ? `Headers (${reqHeaders.length + resHeaders.length})`
                    : `${t} Body`}
                </button>
              ))}
            </div>

            <div className="min-h-0 flex-1 overflow-auto">
              {inspectorTab === "request" && (
                <JsonTreeViewer
                  title={`Request Body (${flow.request?.sizeBytes ?? 0} B)`}
                  rawBody={flow.request?.body ?? ""}
                  onCopy={(text, label) => void copyContent(text, label)}
                />
              )}
              {inspectorTab === "response" && (
                <JsonTreeViewer
                  title={`Response Body (${flow.response?.sizeBytes ?? 0} B)`}
                  rawBody={flow.response?.body ?? ""}
                  onCopy={(text, label) => void copyContent(text, label)}
                />
              )}
              {inspectorTab === "headers" && (
                <div className="space-y-4 p-3">
                  <HeadersTable
                    title="Request Headers"
                    headers={reqHeaders}
                    onCopy={(text, label) => copyContent(text, label)}
                    revealed={revealSecrets}
                    onToggleReveal={toggleRevealSecrets}
                  />
                  <HeadersTable
                    title="Response Headers"
                    headers={resHeaders}
                    onCopy={(text, label) => copyContent(text, label)}
                    revealed={revealSecrets}
                    onToggleReveal={toggleRevealSecrets}
                  />
                </div>
              )}
            </div>
          </div>
        )}
      </div>
    </section>
  );
};
