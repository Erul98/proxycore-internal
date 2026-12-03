import React from "react";
import type { RefObject } from "react";
import {
  Activity,
  Columns,
  GitBranch,
  Lock,
  Maximize2,
  Minus,
  PanelLeftClose,
  PanelLeftOpen,
  QrCode,
  Rows,
  Search,
  Shield,
  ShieldCheck,
  ShieldOff,
  Square,
  Trash2,
  X,
} from "lucide-react";
import { useOSPlatform } from "../../hooks/useOSPlatform";
import { useProxyStore } from "../../store/useProxyStore";
import type { StatusFilter } from "../../store/useProxyStore";

interface WindowHeaderProps {
  searchInputRef: RefObject<HTMLInputElement | null>;
  filteredCount: number;
  totalCount: number;
}

const METHODS = ["ALL", "GET", "POST", "PUT", "PATCH", "DELETE", "OPTIONS"];
const STATUS_FILTERS: Array<{ value: StatusFilter; label: string }> = [
  { value: "ALL", label: "All Status" },
  { value: "2xx", label: "2xx" },
  { value: "3xx", label: "3xx" },
  { value: "4xx5xx", label: "4xx/5xx" },
  { value: "MOCKED", label: "Mocked" },
];

export const WindowHeader: React.FC<WindowHeaderProps> = ({
  searchInputRef,
  filteredCount,
  totalCount,
}) => {
  const { isMac } = useOSPlatform();
  const {
    connectionState,
    systemInfo,
    rules,
    sidebarOpen,
    layoutMode,
    searchQuery,
    methodFilter,
    statusFilter,
    toggleSidebar,
    setLayoutMode,
    setMinimizedToTray,
    setSearchQuery,
    setMethodFilter,
    setStatusFilter,
    clearFlows,
    toggleSystemProxy,
    openConnectModal,
    openMapLocalModal,
    showToast,
  } = useProxyStore();

  const isMacNativeShell = Boolean(
    (window as unknown as { __PROXYCORE_MAC_APP__?: boolean }).__PROXYCORE_MAC_APP__
  );
  const isWin = !isMac;
  const activeRulesCount = rules.filter((r) => r.enabled).length;
  const proxyActive = systemInfo?.systemProxyEnabled ?? false;
  const isSandboxed = Boolean(systemInfo?.sandboxed);
  const hubPort = window.location.port || "8081";
  const proxyPort = systemInfo?.proxyPort ?? 8888;

  const scFind = isWin ? "Ctrl+F" : "⌘F";
  const scClear = isWin ? "Ctrl+K" : "⌘K";
  const scMapLocal = isWin ? "Ctrl+Shift+M" : "⌘⇧M";

  const statusDot =
    connectionState === "connected"
      ? "bg-emerald-400 animate-pulse"
      : connectionState === "connecting"
        ? "bg-amber-400 animate-pulse"
        : "bg-rose-500";

  return (
    <>
      {/* ================================================================ */}
      {/* OS-ADAPTIVE TITLEBAR (hidden inside native macOS WKWebView shell) */}
      {/* ================================================================ */}
      {!isMacNativeShell && (
        <div
          className={`flex h-9 shrink-0 items-center justify-between border-b px-3 select-none ${
            isWin ? "border-white/10 bg-[#1f242e]" : "border-slate-800 bg-slate-900"
          }`}
        >
          {isWin ? (
            <>
              <div className="flex items-center gap-2">
                <div className="flex h-4 w-4 items-center justify-center rounded bg-gradient-to-br from-sky-400 to-indigo-500">
                  <Activity className="h-2.5 w-2.5 text-white" />
                </div>
                <span className="text-xs font-medium text-slate-200">
                  ProxyCore Hybrid — Windows 11
                </span>
                <span className="hidden rounded border border-sky-500/30 bg-sky-500/15 px-1.5 py-0.5 font-mono text-[10px] text-sky-300 sm:inline">
                  Fluent Dark
                </span>
                <span className="hidden items-center gap-1.5 font-mono text-[10px] text-emerald-400 md:inline-flex">
                  <span className={`h-1.5 w-1.5 rounded-full ${statusDot}`} />
                  :{hubPort} ({connectionState})
                </span>
              </div>

              <div className="-mr-3 flex h-full items-center">
                <button
                  type="button"
                  onClick={() => {
                    setMinimizedToTray(true);
                    showToast("Minimized to Windows 11 System Tray");
                  }}
                  className="flex h-full w-10 items-center justify-center text-slate-300 transition-colors hover:bg-white/10"
                  title="Minimize"
                >
                  <Minus className="h-3.5 w-3.5" />
                </button>
                <button
                  type="button"
                  onClick={() => showToast("Window maximized")}
                  className="flex h-full w-10 items-center justify-center text-slate-300 transition-colors hover:bg-white/10"
                  title="Maximize"
                >
                  <Square className="h-3 w-3" />
                </button>
                <button
                  type="button"
                  onClick={() => {
                    setMinimizedToTray(true);
                    showToast(
                      `Minimized to System Tray — SDK Hub still listening on :${hubPort}`
                    );
                  }}
                  className="flex h-full w-10 items-center justify-center text-slate-300 transition-colors hover:bg-rose-600 hover:text-white"
                  title="Close to System Tray"
                >
                  <X className="h-3.5 w-3.5" />
                </button>
              </div>
            </>
          ) : (
            <>
              <div className="flex items-center gap-2">
                <div className="flex items-center gap-1.5">
                  <span className="h-3 w-3 rounded-full border border-black/20 bg-[#FF5F56]" />
                  <span className="h-3 w-3 rounded-full border border-black/20 bg-[#FFBD2E]" />
                  <span className="h-3 w-3 rounded-full border border-black/20 bg-[#27C93F]" />
                </div>
                <span className="ml-2 text-xs font-medium text-slate-300">
                  ProxyCore Hybrid — macOS
                </span>
              </div>
              <div className="flex items-center gap-1.5 font-mono text-[10px] text-emerald-400">
                <span className={`h-1.5 w-1.5 rounded-full ${statusDot}`} />
                <span>mDNS _proxycore._tcp (:{hubPort})</span>
                <span className="text-slate-400">•</span>
                <span className="capitalize text-slate-400">{connectionState}</span>
              </div>
            </>
          )}
        </div>
      )}

      {/* ================================================================ */}
      {/* DESKTOP TOOLBAR                                                  */}
      {/* ================================================================ */}
      <div className="flex h-10 shrink-0 items-center justify-between gap-2 overflow-x-auto border-b border-slate-800 bg-slate-900/70 px-2.5 select-none">
        <div className="flex shrink-0 items-center gap-1.5">
          {isMacNativeShell && (
            <span
              className="flex items-center gap-1.5 rounded border border-slate-800 bg-slate-950 px-2 py-1 font-mono text-[10px] text-slate-300"
              title={`WebSocket :${hubPort} (${connectionState})`}
            >
              <span className={`h-1.5 w-1.5 rounded-full ${statusDot}`} />
              <span>:{hubPort}</span>
              <span className="capitalize text-slate-400">{connectionState}</span>
            </span>
          )}

          <button
            type="button"
            onClick={toggleSidebar}
            className="rounded border border-slate-800 bg-slate-950 p-1.5 text-slate-300 hover:text-white"
            title="Toggle Sidebar"
          >
            {sidebarOpen ? (
              <PanelLeftClose className="h-3.5 w-3.5" />
            ) : (
              <PanelLeftOpen className="h-3.5 w-3.5" />
            )}
          </button>

          <div className="flex w-48 items-center gap-1 rounded border border-slate-800 bg-slate-950 px-2 py-1 focus-within:border-cyan-500 lg:w-64">
            <Search className="h-3 w-3 shrink-0 text-slate-400" />
            <input
              ref={searchInputRef}
              type="text"
              value={searchQuery}
              onChange={(e) => setSearchQuery(e.target.value)}
              placeholder={`Filter URL... (${scFind})`}
              className="min-w-0 flex-1 bg-transparent font-mono text-[11px] text-slate-200 placeholder-slate-400 outline-none"
            />
            {searchQuery && (
              <button
                type="button"
                onClick={() => {
                  setSearchQuery("");
                  searchInputRef.current?.focus();
                }}
                aria-label="Clear search"
                title="Clear search"
                className="shrink-0 rounded p-0.5 text-slate-400 transition-colors hover:bg-slate-800 hover:text-slate-200"
              >
                <X className="h-3 w-3" />
              </button>
            )}
            <span className="shrink-0 rounded bg-slate-900 px-1.5 py-0.5 font-mono text-[10px] tabular-nums text-slate-400">
              {filteredCount}/{totalCount}
            </span>
          </div>

          <select
            value={methodFilter}
            onChange={(e) => setMethodFilter(e.target.value)}
            aria-label="Filter by HTTP Method"
            className={`rounded border bg-slate-950 px-2 py-1 font-mono text-[11px] outline-none focus:border-cyan-500 ${
              methodFilter !== "ALL"
                ? "border-cyan-500/60 text-cyan-200"
                : "border-slate-800 text-slate-300"
            }`}
          >
            {METHODS.map((m) => (
              <option key={m} value={m}>
                {m}
              </option>
            ))}
          </select>

          <select
            value={statusFilter}
            onChange={(e) => setStatusFilter(e.target.value as StatusFilter)}
            aria-label="Filter by Status"
            className={`rounded border bg-slate-950 px-2 py-1 font-mono text-[11px] outline-none focus:border-cyan-500 ${
              statusFilter !== "ALL"
                ? "border-cyan-500/60 text-cyan-200"
                : "border-slate-800 text-slate-300"
            }`}
          >
            {STATUS_FILTERS.map((opt) => (
              <option key={opt.value} value={opt.value}>
                {opt.label}
              </option>
            ))}
          </select>

          <button
            type="button"
            disabled={totalCount === 0}
            onClick={() => {
              if (totalCount === 0) return;
              if (window.confirm(`Clear all ${totalCount} captured requests?`)) {
                void clearFlows();
              }
            }}
            className="flex items-center gap-1 rounded border border-slate-800 bg-slate-950 px-2 py-1 text-[11px] text-slate-300 transition-colors enabled:hover:border-rose-500/40 enabled:hover:bg-rose-500/15 enabled:hover:text-rose-300 disabled:cursor-not-allowed disabled:opacity-40"
            title={`Clear Logs (${scClear}) • Navigate flows (↑↓)`}
          >
            <Trash2 className="h-3 w-3" />
            <span className="hidden md:inline">Clear</span>
            <kbd className="font-mono text-[10px] text-slate-400">{scClear}</kbd>
          </button>
        </div>

        <div className="flex shrink-0 items-center gap-1.5">
          {/* Horizontal / Vertical Split Layout Toggle */}
          <div className="flex rounded border border-slate-800 bg-slate-950 p-0.5">
            <button
              type="button"
              onClick={() => setLayoutMode("horizontal")}
              className={`rounded p-1 ${
                layoutMode === "horizontal"
                  ? "bg-slate-800 text-white"
                  : "text-slate-400 hover:text-slate-200"
              }`}
              title="Left / Right Split"
            >
              <Columns className="h-3.5 w-3.5" />
            </button>
            <button
              type="button"
              onClick={() => setLayoutMode("vertical")}
              className={`rounded p-1 ${
                layoutMode === "vertical"
                  ? "bg-slate-800 text-white"
                  : "text-slate-400 hover:text-slate-200"
              }`}
              title="Top / Bottom Split"
            >
              <Rows className="h-3.5 w-3.5" />
            </button>
          </div>

          <button
            type="button"
            onClick={() => {
              if (isSandboxed) {
                openConnectModal(true);
              } else {
                void toggleSystemProxy();
              }
            }}
            title={
              isSandboxed
                ? "App Sandbox restricts 1-click OS proxy — click for Terminal setup"
                : `Toggle OS System Proxy (:${proxyPort})`
            }
            className={`flex items-center gap-1 rounded border px-2 py-1 text-[11px] font-medium transition-colors ${
              isSandboxed
                ? "border-amber-500/30 bg-amber-500/10 text-amber-300 hover:bg-amber-500/20"
                : proxyActive
                  ? "border-emerald-500/40 bg-emerald-500/15 text-emerald-300"
                  : "border-slate-800 bg-slate-950 text-slate-300 hover:bg-slate-800"
            }`}
          >
            {isSandboxed ? (
              <Lock className="h-3 w-3" />
            ) : proxyActive ? (
              <Shield className="h-3 w-3" />
            ) : (
              <ShieldOff className="h-3 w-3" />
            )}
            <span>{isSandboxed ? "MITM (Sandbox)" : `MITM ${proxyActive ? "ON" : "OFF"}`}</span>
          </button>

          <button
            type="button"
            onClick={() => openMapLocalModal(true)}
            title={`Map Local Sync (${scMapLocal}) • Navigate flows (↑↓)`}
            className="flex items-center gap-1.5 rounded border border-purple-500/40 bg-purple-500/15 px-2.5 py-1 text-[11px] font-medium text-purple-200 transition-colors hover:bg-purple-500/25"
          >
            <GitBranch className="h-3.5 w-3.5 text-purple-400" />
            <span>Map Local Sync</span>
            <span className="rounded-full bg-purple-500/30 px-1.5 font-mono text-[10px] tabular-nums text-white">
              {activeRulesCount}
            </span>
          </button>

          <button
            type="button"
            onClick={() => openConnectModal(true)}
            className={`flex items-center gap-1.5 rounded border px-2.5 py-1 text-[11px] font-medium transition-colors ${isWin
                ? "border-sky-500/40 bg-sky-500/15 text-sky-200 hover:bg-sky-500/25"
                : "border-slate-800 bg-slate-950 text-slate-200 hover:bg-slate-800"
              }`}
          >
            {isWin ? (
              <QrCode className="h-3.5 w-3.5 text-sky-400" />
            ) : (
              <ShieldCheck className="h-3.5 w-3.5 text-emerald-400" />
            )}
            <span>Connect &amp; Certs</span>
            {systemInfo?.lanIp && (
              <span className="hidden font-mono text-[10px] text-slate-400 xl:inline">
                {systemInfo.lanIp}
              </span>
            )}
          </button>
        </div>
      </div>
    </>
  );
};

export const SystemTrayView: React.FC = () => {
  const { flows, systemInfo, setMinimizedToTray } = useProxyStore();
  const hubPort = window.location.port || "8081";
  const proxyPort = systemInfo?.proxyPort ?? 8888;

  return (
    <div className="relative flex h-screen w-screen flex-col justify-between overflow-hidden bg-gradient-to-br from-slate-950 via-[#0d1424] to-slate-950">
      <div className="flex flex-1 flex-col items-center justify-center space-y-4 p-6 text-center">
        <div className="flex h-16 w-16 items-center justify-center rounded-2xl border border-sky-500/30 bg-sky-500/15 shadow-lg shadow-sky-500/10">
          <Activity className="h-8 w-8 text-sky-400" />
        </div>
        <div className="space-y-1.5">
          <h3 className="text-base font-semibold text-white">
            ProxyCore is running in Windows 11 System Tray
          </h3>
          <p className="max-w-md text-xs text-slate-400">
            Closing the window keeps the SDK WebSocket Hub (
            <code className="text-emerald-400">:{hubPort}</code>) and MITM Proxy (
            <code className="text-sky-400">:{proxyPort}</code>) active in the
            background so QA mobile devices never disconnect.
          </p>
        </div>
        <button
          type="button"
          onClick={() => setMinimizedToTray(false)}
          className="flex items-center gap-2 rounded-md bg-sky-600 px-4 py-2 text-xs font-semibold text-white shadow-lg transition-colors hover:bg-sky-500"
        >
          <Maximize2 className="h-3.5 w-3.5" /> Restore Window
        </button>
      </div>

      <div className="flex h-11 items-center justify-between gap-3 border-t border-white/10 bg-[#1c212b]/95 px-4 backdrop-blur-md">
        <div className="flex min-w-0 items-center gap-2.5">
          <span className="h-2 w-2 shrink-0 animate-pulse rounded-full bg-emerald-400" />
          <span className="truncate text-xs text-slate-200">
            ProxyCore minimized to System Tray — SDK Hub still listening on{" "}
            <strong className="font-mono text-emerald-400">:{hubPort}</strong> (
            <span className="tabular-nums">{flows.length}</span> flows captured)
          </span>
        </div>
        <button
          type="button"
          onClick={() => setMinimizedToTray(false)}
          className="shrink-0 rounded bg-white/10 px-3 py-1 text-xs font-medium text-white transition-colors hover:bg-white/20"
        >
          Restore Window
        </button>
      </div>
    </div>
  );
};
