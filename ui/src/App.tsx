import React, { useEffect, useMemo, useRef } from "react";
import { AlertCircle, CheckCircle2 } from "lucide-react";
import { SystemTrayView, WindowHeader } from "./components/chrome/WindowHeader";
import { DomainSidebar } from "./components/sidebar/DomainSidebar";
import { TrafficTable } from "./components/traffic/TrafficTable";
import { SplitInspector } from "./components/inspector/SplitInspector";
import { ConnectCertModal } from "./components/modals/ConnectCertModal";
import { MapLocalModal } from "./components/modals/MapLocalModal";
import { useOSPlatform } from "./hooks/useOSPlatform";
import { useKeyboardShortcuts } from "./hooks/useKeyboardShortcuts";
import { filterFlows, useProxyStore } from "./store/useProxyStore";

export const App: React.FC = () => {
  const searchInputRef = useRef<HTMLInputElement | null>(null);
  const { isMac } = useOSPlatform();
  const {
    connectionState,
    flows,
    pinnedDomains,
    pinnedOnly,
    layoutMode,
    isMinimizedToTray,
    selectedDeviceId,
    selectedDomain,
    searchQuery,
    methodFilter,
    statusFilter,
    toast,
    connectWebSocket,
    reconnectWS,
    fetchSystemInfo,
  } = useProxyStore();

  useEffect(() => {
    void fetchSystemInfo();
    return connectWebSocket();
  }, [connectWebSocket, fetchSystemInfo]);

  useKeyboardShortcuts(searchInputRef);

  const filteredFlows = useMemo(() => {
    return filterFlows({
      flows,
      pinnedDomains,
      pinnedOnly,
      selectedDeviceId,
      selectedDomain,
      searchQuery,
      methodFilter,
      statusFilter,
    });
  }, [
    flows,
    pinnedDomains,
    pinnedOnly,
    selectedDeviceId,
    selectedDomain,
    searchQuery,
    methodFilter,
    statusFilter,
  ]);

  const isWin = !isMac;

  return (
    <>
      {isWin && isMinimizedToTray ? (
        <SystemTrayView />
      ) : (
        <div
          className={`flex h-screen w-screen flex-col overflow-hidden bg-slate-950 text-slate-200 ${
            isWin ? "ring-1 ring-sky-500/15 ring-inset" : ""
          }`}
        >
          <WindowHeader
            searchInputRef={searchInputRef}
            filteredCount={filteredFlows.length}
            totalCount={flows.length}
          />

          {connectionState === "disconnected" && (
            <div
              role="status"
              className="flex shrink-0 items-center justify-between border-b border-rose-500/30 bg-rose-500/10 px-3 py-1 text-xs text-rose-200"
            >
              <div className="flex items-center gap-2">
                <AlertCircle className="h-3.5 w-3.5 shrink-0 text-rose-400" />
                <span>WebSocket disconnected — Reconnecting...</span>
              </div>
              <button
                type="button"
                onClick={reconnectWS}
                className="rounded border border-rose-400/40 bg-rose-500/20 px-2 py-0.5 text-[11px] font-medium text-rose-100 transition-colors hover:bg-rose-500/30"
              >
                Reconnect
              </button>
            </div>
          )}

          <div className="flex min-h-0 flex-1 overflow-hidden">
            <DomainSidebar />
            <main
              className={`flex min-h-0 min-w-0 flex-1 overflow-hidden ${
                layoutMode === "horizontal" ? "flex-row" : "flex-col"
              }`}
            >
              <TrafficTable flows={filteredFlows} />
              <SplitInspector />
            </main>
          </div>

          <ConnectCertModal />
          <MapLocalModal />
        </div>
      )}

      {toast && (
        <div className="pointer-events-none fixed right-4 bottom-4 z-50 flex items-center gap-2 rounded-lg border border-slate-700 bg-slate-900 px-3.5 py-2 text-xs text-slate-100 shadow-2xl">
          {toast.type === "error" ? (
            <AlertCircle className="h-4 w-4 shrink-0 text-rose-400" />
          ) : (
            <CheckCircle2 className="h-4 w-4 shrink-0 text-cyan-400" />
          )}
          <span>{toast.message}</span>
        </div>
      )}
    </>
  );
};

export default App;
