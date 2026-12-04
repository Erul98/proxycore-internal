import React, { useMemo } from "react";
import { Globe, Layers, Star } from "lucide-react";
import { useOSPlatform } from "../../hooks/useOSPlatform";
import { useProxyStore } from "../../store/useProxyStore";

export const DomainSidebar: React.FC = () => {
  const { isMac } = useOSPlatform();
  const {
    sidebarOpen,
    systemInfo,
    devices,
    flows,
    pinnedDomains,
    pinnedOnly,
    selectedDeviceId,
    selectedDomain,
    selectDevice,
    selectDomain,
    togglePinDomain,
    togglePinnedOnly,
  } = useProxyStore();

  const { deviceFlowCounts, mitmCount } = useMemo(() => {
    const counts: Record<string, number> = {};
    let mitm = 0;
    for (const f of flows) {
      if (f.source === "mitm") {
        mitm += 1;
      } else if (f.device?.id) {
        counts[f.device.id] = (counts[f.device.id] ?? 0) + 1;
      }
    }
    return { deviceFlowCounts: counts, mitmCount: mitm };
  }, [flows]);

  const domainStats = useMemo(() => {
    const map = new Map<string, { host: string; count: number; hasError: boolean }>();
    for (const f of flows) {
      if (selectedDeviceId === "__mitm__") {
        if (f.source !== "mitm") continue;
      } else if (selectedDeviceId) {
        if (f.device?.id !== selectedDeviceId) continue;
      }
      if (!f.host) continue;
      const existing = map.get(f.host);
      if (!existing) {
        map.set(f.host, {
          host: f.host,
          count: 1,
          hasError: f.status >= 400 || f.status === 0,
        });
      } else {
        existing.count += 1;
        if (f.status >= 400 || f.status === 0) existing.hasError = true;
      }
    }
    for (const pinned of pinnedDomains) {
      if (!map.has(pinned)) {
        map.set(pinned, { host: pinned, count: 0, hasError: false });
      }
    }
    return Array.from(map.values()).sort((a, b) => {
      const ap = pinnedDomains.includes(a.host) ? 1 : 0;
      const bp = pinnedDomains.includes(b.host) ? 1 : 0;
      return bp - ap || b.count - a.count || a.host.localeCompare(b.host);
    });
  }, [flows, pinnedDomains, selectedDeviceId]);

  if (!sidebarOpen) return null;

  const techLabel = (platform: string) => {
    if (platform === "ios") return "URLProtocol • runtime opt-in";
    if (platform === "android") return "OkHttp • debugImpl";
    return platform.toUpperCase();
  };

  const proxyPort = systemInfo?.proxyPort ?? 8888;

  return (
    <aside className="flex w-56 shrink-0 flex-col overflow-y-auto border-r border-slate-800 bg-slate-900/60 select-none">
      {/* Connected Devices */}
      <div className="border-b border-slate-800 p-2">
        <div className="flex items-center justify-between px-1.5 py-1 text-[10px] font-semibold tracking-wider text-slate-400 uppercase">
          <span>Connected Devices</span>
          <span className="font-mono text-[10px] text-emerald-400">
            {isMac ? "mDNS" : "QR/LAN"}
          </span>
        </div>

        <div className="mt-1 space-y-0.5">
          <button
            type="button"
            onClick={() => {
              if (selectedDeviceId !== null) selectDevice(selectedDeviceId);
            }}
            className={`flex w-full items-center justify-between rounded px-2 py-1.5 text-[11px] ${
              selectedDeviceId === null
                ? "bg-cyan-500/15 font-medium text-cyan-300"
                : "text-slate-300 hover:bg-slate-800/70"
            }`}
          >
            <span className="flex items-center gap-1.5">
              <Layers className="h-3.5 w-3.5" /> All Sources
            </span>
            <span className="font-mono text-[11px] tabular-nums text-slate-400">
              {flows.length}
            </span>
          </button>

          {devices.map((dev) => {
            const active = selectedDeviceId === dev.id;
            return (
              <button
                key={dev.id}
                type="button"
                onClick={() => selectDevice(dev.id)}
                className={`w-full rounded px-2 py-1.5 text-left transition-colors ${
                  active ? "bg-cyan-500/15 text-white" : "text-slate-300 hover:bg-slate-800/70"
                }`}
              >
                <div className="flex items-center justify-between gap-1">
                  <span className="flex min-w-0 items-center gap-1.5">
                    <span className="h-1.5 w-1.5 shrink-0 rounded-full bg-emerald-400" />
                    <span className="truncate text-[11px] font-medium">{dev.name}</span>
                  </span>
                  <span className="shrink-0 font-mono text-[11px] tabular-nums text-slate-400">
                    {deviceFlowCounts[dev.id] ?? 0}
                  </span>
                </div>
                <div className="truncate pl-3 font-mono text-[10px] text-slate-400">
                  {techLabel(dev.platform)} • {dev.appVersion}
                </div>
              </button>
            );
          })}

          <button
            type="button"
            onClick={() => selectDevice("__mitm__")}
            className={`w-full rounded px-2 py-1.5 text-left transition-colors ${
              selectedDeviceId === "__mitm__"
                ? "bg-cyan-500/15 text-white"
                : "text-slate-300 hover:bg-slate-800/70"
            }`}
          >
            <div className="flex items-center justify-between gap-1">
              <span className="flex min-w-0 items-center gap-1.5">
                <span className="h-1.5 w-1.5 shrink-0 rounded-full bg-amber-400" />
                <span className="truncate text-[11px] font-medium">
                  MITM Proxy (:{proxyPort})
                </span>
              </span>
              <span className="shrink-0 font-mono text-[11px] tabular-nums text-slate-400">
                {mitmCount}
              </span>
            </div>
            <div className="truncate pl-3 font-mono text-[10px] text-slate-400">
              Fallback • WebView
            </div>
          </button>
        </div>
      </div>

      {/* Domains Section with Pin/Unpin Star & Pinned Only */}
      <div className="flex-1 p-2">
        <div className="flex items-center justify-between px-1.5 py-1">
          <span className="text-[10px] font-semibold tracking-wider text-slate-400 uppercase">
            Domains
          </span>
          <button
            type="button"
            onClick={togglePinnedOnly}
            className={`flex items-center gap-1 rounded border px-1.5 py-0.5 text-[10px] font-medium transition-colors ${
              pinnedOnly
                ? "border-amber-500/40 bg-amber-500/15 text-amber-300"
                : "border-slate-800 bg-slate-950 text-slate-400 hover:text-slate-200"
            }`}
          >
            <Star className="h-2.5 w-2.5" fill={pinnedOnly ? "currentColor" : "none"} />
            Pinned Only
          </button>
        </div>

        <div className="mt-1 space-y-0.5">
          <button
            type="button"
            onClick={() => {
              if (selectedDomain !== null) selectDomain(selectedDomain);
            }}
            className={`flex w-full items-center justify-between rounded px-2 py-1 text-[11px] ${
              selectedDomain === null
                ? "bg-indigo-500/15 text-indigo-300"
                : "text-slate-300 hover:bg-slate-800/70"
            }`}
          >
            <span className="flex items-center gap-1.5">
              <Globe className="h-3 w-3" /> All Hosts
            </span>
          </button>

          {domainStats.map((d) => {
            const isPinned = pinnedDomains.includes(d.host);
            if (pinnedOnly && !isPinned) return null;
            return (
              <div
                key={d.host}
                onClick={() => selectDomain(d.host)}
                className={`flex cursor-pointer items-center justify-between rounded px-1.5 py-1 text-[11px] ${
                  selectedDomain === d.host
                    ? "bg-indigo-500/15 text-indigo-300"
                    : "text-slate-300 hover:bg-slate-800/70 hover:text-slate-100"
                }`}
              >
                <div className="flex min-w-0 items-center gap-1.5">
                  <button
                    type="button"
                    onClick={(e) => {
                      e.stopPropagation();
                      togglePinDomain(d.host);
                    }}
                    className={`p-0.5 ${
                      isPinned ? "text-amber-400" : "text-slate-500 hover:text-slate-300"
                    }`}
                    title={isPinned ? "Unpin domain" : "Pin internal domain"}
                  >
                    <Star className="h-3 w-3" fill={isPinned ? "currentColor" : "none"} />
                  </button>
                  <span className="truncate font-mono text-[11px]">{d.host}</span>
                </div>
                <div className="flex shrink-0 items-center gap-1">
                  {d.hasError && <span className="h-1.5 w-1.5 rounded-full bg-rose-500" />}
                  <span className="font-mono text-[11px] tabular-nums text-slate-400">
                    {d.count}
                  </span>
                </div>
              </div>
            );
          })}
        </div>
      </div>
    </aside>
  );
};
