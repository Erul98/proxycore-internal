import React, { useEffect, useMemo, useRef, useState } from "react";
import {
  Check,
  ChevronDown,
  ChevronRight,
  ChevronsDownUp,
  ChevronsUpDown,
  Copy,
  Search,
  X,
} from "lucide-react";

interface JsonTreeViewerProps {
  title?: string;
  rawBody: string;
  onCopy?: (content: string, label: string) => void;
  compact?: boolean;
}

interface ExpandSignal {
  version: number;
  expanded: boolean;
}

function tryParseJSON(raw: string): { ok: true; data: unknown } | { ok: false } {
  if (!raw || !raw.trim()) return { ok: false };
  try {
    return { ok: true, data: JSON.parse(raw) };
  } catch {
    return { ok: false };
  }
}

function formatPrimitive(value: unknown): string {
  if (typeof value === "string") return `"${value}"`;
  if (value === null) return "null";
  return String(value);
}

function countJsonMatches(value: unknown, queryLower: string, label?: string): number {
  if (!queryLower) return 0;
  let count = 0;
  if (label !== undefined && label.toLowerCase().includes(queryLower)) {
    count += 1;
  }
  if (value !== null && typeof value === "object") {
    const isArray = Array.isArray(value);
    const entries = Object.entries(value as Record<string, unknown>);
    for (const [k, v] of entries) {
      count += countJsonMatches(v, queryLower, isArray ? `[${k}]` : k);
    }
    return count;
  }
  if (formatPrimitive(value).toLowerCase().includes(queryLower)) {
    count += 1;
  }
  return count;
}

function subtreeHasMatch(value: unknown, queryLower: string): boolean {
  if (!queryLower) return false;
  if (value !== null && typeof value === "object") {
    const isArray = Array.isArray(value);
    for (const [k, v] of Object.entries(value as Record<string, unknown>)) {
      const keyLabel = isArray ? `[${k}]` : k;
      if (keyLabel.toLowerCase().includes(queryLower)) return true;
      if (subtreeHasMatch(v, queryLower)) return true;
    }
    return false;
  }
  return formatPrimitive(value).toLowerCase().includes(queryLower);
}

export const JsonTreeViewer: React.FC<JsonTreeViewerProps> = ({
  title = "Payload",
  rawBody,
  onCopy,
  compact = false,
}) => {
  const [searchQuery, setSearchQuery] = useState("");
  const [expandSignal, setExpandSignal] = useState<ExpandSignal>({
    version: 0,
    expanded: true,
  });
  const [copied, setCopied] = useState(false);
  const copyTimerRef = useRef<number | null>(null);

  useEffect(() => {
    return () => {
      if (copyTimerRef.current !== null) {
        window.clearTimeout(copyTimerRef.current);
      }
    };
  }, []);

  const parsed = useMemo(() => tryParseJSON(rawBody), [rawBody]);
  const normalizedQuery = searchQuery.trim().toLowerCase();

  const matchCount = useMemo(() => {
    if (!parsed.ok || !normalizedQuery) return 0;
    return countJsonMatches(parsed.data, normalizedQuery);
  }, [parsed, normalizedQuery]);

  const hasBody = Boolean(rawBody && rawBody.trim());

  const handleCopyBody = async () => {
    if (!hasBody) return;
    const label = parsed.ok ? `${title} JSON` : title;
    if (onCopy) {
      onCopy(rawBody, label);
    } else {
      try {
        await navigator.clipboard.writeText(rawBody);
      } catch {
        return;
      }
    }
    setCopied(true);
    if (copyTimerRef.current !== null) {
      window.clearTimeout(copyTimerRef.current);
    }
    copyTimerRef.current = window.setTimeout(() => {
      setCopied(false);
      copyTimerRef.current = null;
    }, 2000);
  };

  return (
    <div className="flex h-full min-h-0 flex-col bg-slate-950">
      <div className="flex shrink-0 flex-wrap items-center justify-between gap-2 border-b border-slate-800 bg-slate-900/90 px-2.5 py-1.5">
        <span className="text-[10px] font-semibold tracking-wider text-slate-400 uppercase">
          {title}
        </span>

        <div className="flex flex-wrap items-center gap-1.5">
          {parsed.ok && (
            <>
              {!compact && (
                <div className="flex items-center gap-1.5">
                  <div className="relative">
                    <Search className="pointer-events-none absolute top-1/2 left-2 h-3 w-3 -translate-y-1/2 text-slate-400" />
                    <input
                      type="text"
                      value={searchQuery}
                      onChange={(e) => setSearchQuery(e.target.value)}
                      placeholder="Search JSON..."
                      aria-label="Search JSON"
                      className="w-28 rounded border border-slate-800 bg-slate-950 py-0.5 pr-5 pl-6 font-mono text-[10px] text-slate-200 placeholder-slate-400 outline-none focus:border-cyan-500"
                    />
                    {searchQuery && (
                      <button
                        type="button"
                        onClick={() => setSearchQuery("")}
                        className="absolute top-1/2 right-1 -translate-y-1/2 rounded p-0.5 text-slate-400 hover:text-white"
                        title="Clear search"
                        aria-label="Clear search"
                      >
                        <X className="h-2.5 w-2.5" />
                      </button>
                    )}
                  </div>
                  {normalizedQuery && (
                    <span
                      className={`rounded border px-1.5 py-0.5 font-mono text-[10px] tabular-nums ${
                        matchCount > 0
                          ? "border-amber-500/30 bg-amber-500/15 text-amber-300"
                          : "border-slate-700 bg-slate-800/80 text-slate-400"
                      }`}
                    >
                      {matchCount} {matchCount === 1 ? "match" : "matches"}
                    </span>
                  )}
                </div>
              )}
              <button
                type="button"
                onClick={() =>
                  setExpandSignal((s) => ({ version: s.version + 1, expanded: true }))
                }
                className="rounded border border-slate-800 bg-slate-950 p-1 text-slate-400 hover:text-white"
                title="Expand All"
                aria-label="Expand All"
              >
                <ChevronsUpDown className="h-3 w-3" />
              </button>
              <button
                type="button"
                onClick={() =>
                  setExpandSignal((s) => ({ version: s.version + 1, expanded: false }))
                }
                className="rounded border border-slate-800 bg-slate-950 p-1 text-slate-400 hover:text-white"
                title="Collapse All"
                aria-label="Collapse All"
              >
                <ChevronsDownUp className="h-3 w-3" />
              </button>
            </>
          )}

          <button
            type="button"
            disabled={!hasBody}
            onClick={() => void handleCopyBody()}
            className={`flex items-center gap-1 rounded border px-1.5 py-0.5 text-[10px] transition-colors ${
              !hasBody
                ? "cursor-not-allowed border-slate-800/60 bg-slate-950/40 text-slate-600"
                : copied
                  ? "border-emerald-500/40 bg-emerald-500/15 text-emerald-300"
                  : "border-slate-800 bg-slate-950 text-slate-300 hover:text-white"
            }`}
            title={parsed.ok ? "Copy JSON" : "Copy Body"}
          >
            {copied ? (
              <>
                <Check className="h-2.5 w-2.5" />
                <span>✓ Copied</span>
              </>
            ) : (
              <>
                <Copy className="h-2.5 w-2.5" />
                <span>Copy</span>
              </>
            )}
          </button>
        </div>
      </div>

      <div className="flex-1 overflow-auto p-2">
        {!hasBody ? (
          <div className="flex h-full items-center justify-center py-4 font-mono text-[11px] text-slate-400">
            (empty body)
          </div>
        ) : parsed.ok ? (
          <JsonTreeNode
            value={parsed.data}
            searchQuery={searchQuery}
            expandSignal={expandSignal}
            compact={compact}
          />
        ) : (
          <pre className="font-mono text-xs whitespace-pre-wrap break-words text-slate-300 select-text">
            {rawBody}
          </pre>
        )}
      </div>
    </div>
  );
};

interface JsonTreeNodeProps {
  label?: string;
  value: unknown;
  depth?: number;
  searchQuery: string;
  expandSignal: ExpandSignal;
  compact?: boolean;
}

const JsonTreeNode: React.FC<JsonTreeNodeProps> = ({
  label,
  value,
  depth = 0,
  searchQuery,
  expandSignal,
  compact = false,
}) => {
  const isObject = value !== null && typeof value === "object";
  const isArray = Array.isArray(value);
  const [expanded, setExpanded] = useState(depth < 2);

  useEffect(() => {
    if (expandSignal.version > 0) setExpanded(expandSignal.expanded);
  }, [expandSignal]);

  const normalizedQuery = searchQuery.trim().toLowerCase();
  const hasMatchingBranch = useMemo(() => {
    if (!isObject || !normalizedQuery) return false;
    return subtreeHasMatch(value, normalizedQuery);
  }, [isObject, value, normalizedQuery]);

  const isExpanded = normalizedQuery ? expanded || hasMatchingBranch : expanded;

  const highlight = (txt: unknown): React.ReactNode => {
    const str = String(txt);
    const q = searchQuery.trim();
    if (!q) return str;
    const idx = str.toLowerCase().indexOf(q.toLowerCase());
    if (idx === -1) return str;
    return (
      <>
        {str.slice(0, idx)}
        <mark className="rounded bg-amber-400/35 px-0.5 text-amber-200">
          {str.slice(idx, idx + q.length)}
        </mark>
        {str.slice(idx + q.length)}
      </>
    );
  };

  if (!isObject) {
    let cls = "text-amber-300";
    const formatted = formatPrimitive(value);
    if (typeof value === "string") {
      cls = "text-emerald-300";
    } else if (typeof value === "boolean") {
      cls = "text-purple-400";
    } else if (value === null) {
      cls = "text-rose-400";
    }
    return (
      <div
        className={`flex items-start gap-1.5 py-0.5 font-mono ${
          compact ? "text-[10.5px]" : "text-xs"
        }`}
        style={{ paddingLeft: `${depth * (compact ? 10 : 14) + 4}px` }}
      >
        {label !== undefined && (
          <span className="shrink-0 text-sky-300">
            {highlight(label)}
            <span className="text-slate-400">:</span>
          </span>
        )}
        <span className={`${cls} break-all select-text`}>{highlight(formatted)}</span>
      </div>
    );
  }

  const entries = Object.entries(value as Record<string, unknown>);
  return (
    <div>
      <button
        type="button"
        onClick={() => setExpanded((v) => !v)}
        className={`flex w-full items-center gap-1 rounded py-0.5 text-left font-mono hover:bg-white/5 ${
          compact ? "text-[10.5px]" : "text-xs"
        }`}
        style={{ paddingLeft: `${depth * (compact ? 10 : 14)}px` }}
      >
        {isExpanded ? (
          <ChevronDown className="h-3 w-3 shrink-0 text-slate-400" />
        ) : (
          <ChevronRight className="h-3 w-3 shrink-0 text-slate-400" />
        )}
        {label !== undefined && (
          <span className="text-sky-300">
            {highlight(label)}
            <span className="text-slate-400">: </span>
          </span>
        )}
        <span className="text-[10px] text-slate-400">
          {isArray ? `Array(${entries.length})` : `{ ${entries.length} keys }`}
        </span>
      </button>
      {isExpanded &&
        entries.map(([k, v]) => (
          <JsonTreeNode
            key={k}
            label={isArray ? `[${k}]` : k}
            value={v}
            depth={depth + 1}
            searchQuery={searchQuery}
            expandSignal={expandSignal}
            compact={compact}
          />
        ))}
    </div>
  );
};
