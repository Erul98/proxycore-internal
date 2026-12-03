import React, { useEffect, useRef } from "react";
import { useVirtualizer } from "@tanstack/react-virtual";
import { ArrowUp, Lock, Unlock } from "lucide-react";
import { getDefaultWSUrl, useProxyStore } from "../../store/useProxyStore";
import type { TrafficFlow } from "../../types/contract";
import {
  formatStatusLabel,
  getMethodClass,
  getStatusBadgeClass,
} from "../../utils/flowStyles";

interface TrafficTableProps {
  flows: TrafficFlow[];
}

function getSourceBadge(source: string): { label: string; cls: string } {
  if (source === "ios-sdk") {
    return { label: "iOS SDK", cls: "bg-sky-500/15 text-sky-300 border-sky-500/30" };
  }
  if (source === "android-sdk") {
    return { label: "Android SDK", cls: "bg-emerald-500/15 text-emerald-300 border-emerald-500/30" };
  }
  return { label: "MITM", cls: "bg-slate-500/15 text-slate-300 border-slate-500/30" };
}

const GRID_TEMPLATE = "grid-cols-[58px_52px_86px_1fr_64px]";

export const TrafficTable: React.FC<TrafficTableProps> = ({ flows }) => {
  const parentRef = useRef<HTMLDivElement>(null);
  const flowsRef = useRef(flows);
  flowsRef.current = flows;

  const {
    flows: allFlows,
    systemInfo,
    selectedFlowId,
    highlightedFlowId,
    scrollLocked,
    unreadCount,
    selectFlow,
    setScrollLocked,
    resetUnread,
    clearAllFilters,
  } = useProxyStore();

  const rowVirtualizer = useVirtualizer({
    count: flows.length,
    getScrollElement: () => parentRef.current,
    estimateSize: () => 44,
    overscan: 16,
  });

  // When unlocked and new flows arrive at index 0, stay pinned to the top.
  useEffect(() => {
    if (!scrollLocked && flows.length > 0) {
      rowVirtualizer.scrollToIndex(0, { align: "start" });
    }
  }, [flows.length, scrollLocked, rowVirtualizer]);

  // Keep keyboard-selected or handed-off flow scrolled into view.
  useEffect(() => {
    if (!selectedFlowId) return;
    const idx = flowsRef.current.findIndex((f) => f.id === selectedFlowId);
    if (idx !== -1) {
      rowVirtualizer.scrollToIndex(idx, { align: "auto" });
    }
  }, [selectedFlowId, rowVirtualizer]);

  // When a handoff flow is triggered, jump straight to its row.
  useEffect(() => {
    if (!highlightedFlowId) return;
    const idx = flows.findIndex((f) => f.id === highlightedFlowId);
    if (idx !== -1) {
      rowVirtualizer.scrollToIndex(idx, { align: "center" });
    }
  }, [highlightedFlowId, flows, rowVirtualizer]);

  const handleScroll = (e: React.UIEvent<HTMLDivElement>) => {
    const top = e.currentTarget.scrollTop;
    if (top > 24 && !scrollLocked) {
      setScrollLocked(true);
    } else if (top <= 8 && scrollLocked && unreadCount === 0) {
      setScrollLocked(false);
    }
  };

  const jumpToNewest = () => {
    if (parentRef.current) {
      parentRef.current.scrollTo({ top: 0, behavior: "smooth" });
    }
    setScrollLocked(false);
    resetUnread();
  };

  const wsIngestUrl = systemInfo?.wsUrl ?? getDefaultWSUrl().replace(/\/ws\/ui$/, "/ws/ingest");
  const proxyPort = systemInfo?.proxyPort ?? 8888;
  const isEmptySession = allFlows.length === 0;

  return (
    <section className="relative flex min-h-0 min-w-[260px] flex-1 flex-col bg-slate-950">
      {/* Table Header — exact same grid columns as virtualized rows */}
      <div
        className={`grid shrink-0 ${GRID_TEMPLATE} items-center gap-2 border-b border-slate-800 bg-slate-900/90 px-2.5 py-1.5 text-[10px] font-semibold tracking-wider text-slate-400 uppercase select-none`}
      >
        <span>Method</span>
        <span>Status</span>
        <span>Source</span>
        <span>Path</span>
        <span className="text-right">Time</span>
      </div>

      {/* Scroll Area + Floating Top Pill */}
      <div className="relative min-h-0 flex-1">
        {scrollLocked && unreadCount > 0 && (
          <button
            type="button"
            onClick={jumpToNewest}
            className="absolute top-2 left-1/2 z-20 flex -translate-x-1/2 items-center gap-1.5 rounded-full bg-cyan-600 px-3 py-1 text-xs font-medium text-white shadow-xl hover:bg-cyan-500"
          >
            <ArrowUp className="h-3.5 w-3.5" />
            New requests ({unreadCount})
          </button>
        )}

        <div ref={parentRef} onScroll={handleScroll} className="h-full overflow-y-auto">
          {flows.length === 0 ? (
            isEmptySession ? (
              <div className="flex h-full flex-col items-center justify-center gap-2 p-6 text-center text-slate-400">
                <p className="text-sm font-medium text-slate-300">No requests captured yet</p>
                <p className="max-w-md text-xs text-slate-400">
                  Launch your iOS/Android debug build on the same Wi-Fi (auto-discovers{" "}
                  <code className="rounded bg-slate-900 px-1.5 py-0.5 text-cyan-300">
                    _proxycore._tcp
                  </code>{" "}
                  via{" "}
                  <code className="rounded bg-slate-900 px-1.5 py-0.5 text-emerald-300">
                    {wsIngestUrl}
                  </code>
                  ) or enable <strong className="text-slate-200">MITM Proxy (:{proxyPort})</strong>.
                </p>
              </div>
            ) : (
              <div className="flex h-full flex-col items-center justify-center gap-3 p-6 text-center text-slate-400">
                <div className="space-y-1">
                  <p className="text-sm font-medium text-slate-200">No matching requests</p>
                  <p className="text-xs text-slate-400">
                    Current filters hid all{" "}
                    <span className="font-mono tabular-nums text-slate-300">
                      {allFlows.length}
                    </span>{" "}
                    captured requests.
                  </p>
                </div>
                <button
                  type="button"
                  onClick={clearAllFilters}
                  className="rounded border border-cyan-500/40 bg-cyan-500/15 px-3 py-1.5 text-xs font-medium text-cyan-200 transition-colors hover:bg-cyan-500/25"
                >
                  Clear Filters
                </button>
              </div>
            )
          ) : (
            <div
              style={{
                height: `${rowVirtualizer.getTotalSize()}px`,
                width: "100%",
                position: "relative",
              }}
            >
              {rowVirtualizer.getVirtualItems().map((vRow) => {
                const flow = flows[vRow.index];
                const isSelected = selectedFlowId === flow.id;
                const isHandoff = highlightedFlowId === flow.id;
                const src = getSourceBadge(flow.source);

                return (
                  <div
                    key={flow.id}
                    onClick={() => selectFlow(flow.id)}
                    style={{
                      position: "absolute",
                      top: 0,
                      left: 0,
                      width: "100%",
                      height: `${vRow.size}px`,
                      transform: `translateY(${vRow.start}px)`,
                    }}
                    className={`grid cursor-pointer ${GRID_TEMPLATE} items-center gap-2 border-b border-slate-800/60 px-2.5 text-xs transition-all ${
                      isHandoff
                        ? "bg-cyan-500/20 shadow-[0_0_20px_rgba(34,211,238,0.3)] ring-2 ring-cyan-400 ring-inset"
                        : isSelected
                          ? "border-l-2 border-l-indigo-400 bg-indigo-500/15"
                          : "border-l-2 border-l-transparent hover:bg-slate-900"
                    }`}
                  >
                    <div>
                      <span
                        className={`inline-block rounded px-1.5 py-0.5 text-[10px] font-bold ${getMethodClass(
                          flow.method
                        )}`}
                      >
                        {flow.method}
                      </span>
                    </div>

                    <div>
                      <span
                        className={`inline-block rounded border px-1.5 py-0.5 font-mono text-[10px] font-semibold tabular-nums ${getStatusBadgeClass(
                          flow.status
                        )}`}
                      >
                        {formatStatusLabel(flow.status)}
                      </span>
                    </div>

                    <div>
                      <span
                        className={`inline-block max-w-full truncate rounded border px-1.5 py-0.5 font-mono text-[10px] font-medium ${src.cls}`}
                      >
                        {src.label}
                      </span>
                    </div>

                    <div className="min-w-0">
                      <div className="flex items-center gap-1.5">
                        <span className="truncate font-mono text-[11px] text-slate-200">
                          {flow.path}
                        </span>
                        {flow.isMocked && (
                          <span className="shrink-0 rounded border border-purple-400/40 bg-purple-500/25 px-1 font-mono text-[10px] font-bold text-purple-200">
                            MOCK
                          </span>
                        )}
                      </div>
                      <div className="truncate font-mono text-[10px] text-slate-400">
                        {flow.host}
                      </div>
                    </div>

                    <div className="text-right font-mono text-[11px] tabular-nums text-slate-400">
                      {flow.durationMs}ms
                    </div>
                  </div>
                );
              })}
            </div>
          )}
        </div>
      </div>

      {/* Slim Bottom Status Strip with Auto-Scroll Lock Toggle */}
      <div className="flex h-7 shrink-0 items-center justify-between border-t border-slate-800 bg-slate-900/70 px-2.5 text-[10px] text-slate-400 select-none">
        <div className="flex items-center gap-2 font-mono tabular-nums">
          <span>
            {flows.length} {flows.length === 1 ? "flow" : "flows"}
          </span>
          <span className="text-slate-600">•</span>
          <span>↑↓ Navigate</span>
        </div>

        <button
          type="button"
          onClick={() => {
            const nextLocked = !scrollLocked;
            setScrollLocked(nextLocked);
            if (!nextLocked) resetUnread();
          }}
          className={`flex items-center gap-1 rounded border px-1.5 py-0.5 text-[10px] font-medium transition-colors ${
            scrollLocked
              ? "border-amber-500/40 bg-amber-500/15 text-amber-300"
              : "border-slate-800 bg-slate-950 text-slate-300 hover:text-white"
          }`}
          title="Toggle Auto-Scroll Lock"
        >
          {scrollLocked ? <Lock className="h-2.5 w-2.5" /> : <Unlock className="h-2.5 w-2.5" />}
          {scrollLocked ? "Locked" : "Auto"}
        </button>
      </div>
    </section>
  );
};
