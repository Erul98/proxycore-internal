import { create } from "zustand";
import type {
  DeviceInfo,
  DeviceDisconnectedPayload,
  InitSnapshotPayload,
  MapLocalRule,
  RulesPayload,
  SystemInfo,
  TrafficFlow,
  WSMessage,
} from "../types/contract";

const MAX_FLOWS = 2000;
const PINNED_STORAGE_KEY = "proxycore:pinnedDomains";

function loadPinnedDomains(): string[] {
  try {
    const raw = localStorage.getItem(PINNED_STORAGE_KEY);
    if (!raw) return [];
    const parsed = JSON.parse(raw);
    return Array.isArray(parsed) ? parsed.filter((x): x is string => typeof x === "string") : [];
  } catch {
    return [];
  }
}

function savePinnedDomains(domains: string[]) {
  try {
    localStorage.setItem(PINNED_STORAGE_KEY, JSON.stringify(domains));
  } catch {
    // Ignore storage quota errors.
  }
}

export type ConnectionState = "connecting" | "connected" | "disconnected";
export type LayoutMode = "horizontal" | "vertical";
export type ToastKind = "success" | "error";
export type StatusFilter = "ALL" | "2xx" | "3xx" | "4xx5xx" | "MOCKED";

export interface ToastNotification {
  message: string;
  type: ToastKind;
}

export interface FlowFilterCriteria {
  flows: TrafficFlow[];
  pinnedDomains: string[];
  pinnedOnly: boolean;
  selectedDeviceId: string | null;
  selectedDomain: string | null;
  searchQuery: string;
  methodFilter: string;
  statusFilter: StatusFilter;
}

export function getDefaultWSUrl(): string {
  const protocol = window.location.protocol === "https:" ? "wss:" : "ws:";
  return `${protocol}//${window.location.host}/ws/ui`;
}

export function matchesStatusFilter(flow: TrafficFlow, statusFilter: StatusFilter): boolean {
  switch (statusFilter) {
    case "2xx":
      return flow.status >= 200 && flow.status < 300;
    case "3xx":
      return flow.status >= 300 && flow.status < 400;
    case "4xx5xx":
      return flow.status >= 400 || flow.status === 0;
    case "MOCKED":
      return Boolean(flow.isMocked);
    case "ALL":
    default:
      return true;
  }
}

export function hasActiveFlowFilters(
  criteria: Pick<
    FlowFilterCriteria,
    "pinnedOnly" | "selectedDeviceId" | "selectedDomain" | "searchQuery" | "methodFilter" | "statusFilter"
  >
): boolean {
  return (
    criteria.searchQuery.trim().length > 0 ||
    criteria.methodFilter !== "ALL" ||
    criteria.statusFilter !== "ALL" ||
    criteria.selectedDomain !== null ||
    criteria.selectedDeviceId !== null ||
    criteria.pinnedOnly
  );
}

export function filterFlows(criteria: FlowFilterCriteria): TrafficFlow[] {
  const q = criteria.searchQuery.trim().toLowerCase();
  const pinnedSet = new Set(criteria.pinnedDomains.map((d) => d.toLowerCase()));

  return criteria.flows.filter((f) => {
    if (criteria.selectedDeviceId === "__mitm__") {
      if (f.source !== "mitm") return false;
    } else if (criteria.selectedDeviceId) {
      if (f.device?.id !== criteria.selectedDeviceId) return false;
    }

    if (criteria.pinnedOnly && !pinnedSet.has(f.host.toLowerCase())) return false;
    if (criteria.selectedDomain && f.host.toLowerCase() !== criteria.selectedDomain.toLowerCase()) {
      return false;
    }
    if (criteria.methodFilter !== "ALL" && f.method.toUpperCase() !== criteria.methodFilter) {
      return false;
    }
    if (!matchesStatusFilter(f, criteria.statusFilter)) return false;

    if (q) {
      const hit =
        f.url.toLowerCase().includes(q) ||
        f.host.toLowerCase().includes(q) ||
        f.path.toLowerCase().includes(q) ||
        String(f.status).includes(q);
      if (!hit) return false;
    }
    return true;
  });
}

interface ProxyStoreState {
  connectionState: ConnectionState;
  systemInfo: SystemInfo | null;
  devices: DeviceInfo[];
  flows: TrafficFlow[];
  rules: MapLocalRule[];
  pinnedDomains: string[];
  pinnedOnly: boolean;

  sidebarOpen: boolean;
  layoutMode: LayoutMode;
  isMinimizedToTray: boolean;
  scrollLocked: boolean;
  unreadCount: number;
  highlightedFlowId: string | null;

  selectedFlowId: string | null;
  selectedDeviceId: string | null; // device.id or "__mitm__"
  selectedDomain: string | null;
  searchQuery: string;
  methodFilter: string;
  statusFilter: StatusFilter;

  isConnectModalOpen: boolean;
  isMapLocalModalOpen: boolean;
  mapLocalDraftFlow: TrafficFlow | null;

  toast: ToastNotification | null;
  toastMessage: string | null;

  connectWebSocket: () => () => void;
  reconnectWS: () => void;
  fetchSystemInfo: () => Promise<void>;
  toggleSystemProxy: () => Promise<void>;
  installRootCert: () => Promise<void>;
  clearFlows: () => Promise<void>;
  createRule: (rule: Omit<MapLocalRule, "id">) => Promise<void>;
  updateRule: (id: string, rule: Omit<MapLocalRule, "id">) => Promise<void>;
  deleteRule: (id: string) => Promise<void>;

  toggleSidebar: () => void;
  setLayoutMode: (mode: LayoutMode) => void;
  setMinimizedToTray: (minimized: boolean) => void;
  setScrollLocked: (locked: boolean) => void;
  resetUnread: () => void;

  selectFlow: (id: string | null) => void;
  selectDevice: (id: string | null) => void;
  selectDomain: (host: string | null) => void;
  togglePinDomain: (host: string) => void;
  togglePinnedOnly: () => void;
  setSearchQuery: (q: string) => void;
  setMethodFilter: (m: string) => void;
  setStatusFilter: (status: StatusFilter) => void;
  clearAllFilters: () => void;
  openConnectModal: (open: boolean) => void;
  openMapLocalModal: (open: boolean, draftFromFlow?: TrafficFlow | null) => void;
  showToast: (msg: string, type?: ToastKind) => void;
}

let highlightTimer: number | null = null;
let toastTimer: number | null = null;
let activeWSDisposer: (() => void) | null = null;

export const useProxyStore = create<ProxyStoreState>((set, get) => ({
  connectionState: "connecting",
  systemInfo: null,
  devices: [],
  flows: [],
  rules: [],
  pinnedDomains: loadPinnedDomains(),
  pinnedOnly: false,

  sidebarOpen: true,
  layoutMode: "horizontal",
  isMinimizedToTray: false,
  scrollLocked: false,
  unreadCount: 0,
  highlightedFlowId: null,

  selectedFlowId: null,
  selectedDeviceId: null,
  selectedDomain: null,
  searchQuery: "",
  methodFilter: "ALL",
  statusFilter: "ALL",

  isConnectModalOpen: false,
  isMapLocalModalOpen: false,
  mapLocalDraftFlow: null,

  toast: null,
  toastMessage: null,

  connectWebSocket: () => {
    activeWSDisposer?.();

    let ws: WebSocket | null = null;
    let reconnectTimer: number | null = null;
    let heartbeatTimer: number | null = null;
    let attempt = 0;
    let disposed = false;

    const scheduleReconnect = () => {
      if (disposed) return;
      // Exponential Backoff: 1s -> 2s -> 4s -> 8s -> max 10s
      const delayMs = Math.min(1000 * Math.pow(2, attempt), 10000);
      attempt += 1;
      reconnectTimer = window.setTimeout(connect, delayMs);
    };

    const connect = () => {
      if (disposed) return;
      set({ connectionState: "connecting" });

      try {
        ws = new WebSocket(getDefaultWSUrl());
      } catch {
        set({ connectionState: "disconnected" });
        scheduleReconnect();
        return;
      }

      ws.onopen = () => {
        attempt = 0;
        set({ connectionState: "connected" });
        void get().fetchSystemInfo();

        heartbeatTimer = window.setInterval(() => {
          if (ws && ws.readyState === WebSocket.OPEN) {
            ws.send(JSON.stringify({ type: "PING", timestamp: Date.now(), payload: {} }));
          }
        }, 25000);
      };

      ws.onmessage = (event) => {
        try {
          const msg = JSON.parse(event.data) as WSMessage<unknown>;
          switch (msg.type) {
            case "INIT_STATE":
            case "init.snapshot": {
              const snap = msg.payload as InitSnapshotPayload;
              const newestFirst = [...(snap.flows ?? [])].reverse().slice(0, MAX_FLOWS);
              set((state) => ({
                devices: snap.devices ?? [],
                flows: newestFirst,
                rules: snap.rules ?? [],
                selectedFlowId: state.selectedFlowId ?? newestFirst[0]?.id ?? null,
              }));
              break;
            }
            case "FLOW_NEW":
            case "flow.new": {
              const flow = msg.payload as TrafficFlow;
              set((state) => {
                if (state.flows.some((f) => f.id === flow.id)) {
                  return state;
                }
                const next = [flow, ...state.flows].slice(0, MAX_FLOWS);
                return {
                  flows: next,
                  unreadCount: state.scrollLocked ? state.unreadCount + 1 : state.unreadCount,
                  selectedFlowId:
                    !state.scrollLocked && !state.selectedFlowId ? flow.id : state.selectedFlowId,
                };
              });
              break;
            }
            case "HANDOFF_HIGHLIGHT":
            case "flow.handoff": {
              const flow = msg.payload as TrafficFlow;
              set((state) => {
                const filtered = state.flows.filter((f) => f.id !== flow.id);
                const next = [flow, ...filtered].slice(0, MAX_FLOWS);
                const visibleWithCurrentFilters =
                  filterFlows({
                    flows: [flow],
                    pinnedDomains: state.pinnedDomains,
                    pinnedOnly: state.pinnedOnly,
                    selectedDeviceId: state.selectedDeviceId,
                    selectedDomain: state.selectedDomain,
                    searchQuery: state.searchQuery,
                    methodFilter: state.methodFilter,
                    statusFilter: state.statusFilter,
                  }).length > 0;

                if (visibleWithCurrentFilters) {
                  return {
                    flows: next,
                    isMinimizedToTray: false,
                    selectedFlowId: flow.id,
                    highlightedFlowId: flow.id,
                  };
                }

                const deviceMatches =
                  state.selectedDeviceId === null ||
                  (state.selectedDeviceId === "__mitm__"
                    ? flow.source === "mitm"
                    : flow.device?.id === state.selectedDeviceId);

                return {
                  flows: next,
                  isMinimizedToTray: false,
                  selectedFlowId: flow.id,
                  highlightedFlowId: flow.id,
                  searchQuery: "",
                  statusFilter: "ALL",
                  methodFilter: "ALL",
                  selectedDomain: null,
                  pinnedOnly: false,
                  selectedDeviceId: deviceMatches
                    ? state.selectedDeviceId
                    : (flow.device?.id ?? null),
                };
              });
              if (highlightTimer !== null) window.clearTimeout(highlightTimer);
              highlightTimer = window.setTimeout(() => {
                set({ highlightedFlowId: null });
              }, 4000);
              const fromName = flow.device?.name ?? flow.source;
              get().showToast(`Focused from ${fromName}`, "success");
              break;
            }
            case "FLOWS_CLEARED":
            case "flows.cleared": {
              set({
                flows: [],
                highlightedFlowId: null,
                selectedFlowId: null,
                unreadCount: 0,
              });
              break;
            }
            case "DEVICE_CONNECTED":
            case "device.connected": {
              const device = msg.payload as DeviceInfo;
              set((state) => {
                const idx = state.devices.findIndex((d) => d.id === device.id);
                if (idx === -1) return { devices: [...state.devices, device] };
                const copy = [...state.devices];
                copy[idx] = device;
                return { devices: copy };
              });
              break;
            }
            case "DEVICE_DISCONNECTED":
            case "device.disconnected": {
              const { deviceId } = msg.payload as DeviceDisconnectedPayload;
              set((state) => ({
                devices: state.devices.filter((d) => d.id !== deviceId),
                selectedDeviceId:
                  state.selectedDeviceId === deviceId ? null : state.selectedDeviceId,
              }));
              break;
            }
            case "SYNC_RULES":
            case "rules.updated": {
              const payload = msg.payload as RulesPayload;
              set({ rules: payload.rules ?? [] });
              break;
            }
          }
        } catch {
          // Ignore malformed frame.
        }
      };

      ws.onclose = () => {
        if (heartbeatTimer !== null) {
          window.clearInterval(heartbeatTimer);
          heartbeatTimer = null;
        }
        set({ connectionState: "disconnected" });
        scheduleReconnect();
      };

      ws.onerror = () => {
        ws?.close();
      };
    };

    const dispose = () => {
      disposed = true;
      if (reconnectTimer !== null) window.clearTimeout(reconnectTimer);
      if (heartbeatTimer !== null) window.clearInterval(heartbeatTimer);
      ws?.close();
      if (activeWSDisposer === dispose) {
        activeWSDisposer = null;
      }
    };

    activeWSDisposer = dispose;
    connect();

    return () => {
      activeWSDisposer?.();
    };
  },

  reconnectWS: () => {
    get().connectWebSocket();
  },

  fetchSystemInfo: async () => {
    try {
      const res = await fetch("/api/system/info");
      if (!res.ok) return;
      const info = (await res.json()) as SystemInfo;
      set({ systemInfo: info });
    } catch {
      // Hub may be starting.
    }
  },

  toggleSystemProxy: async () => {
    const enabled = get().systemInfo?.systemProxyEnabled ?? false;
    const res = await fetch("/api/system/proxy", {
      method: "POST",
      headers: { "Content-Type": "application/json" },
      body: JSON.stringify({ enabled: !enabled }),
    });
    if (!res.ok) {
      const err = (await res.json().catch(() => ({}))) as { error?: string };
      get().showToast(err.error ?? "Failed to toggle system proxy", "error");
      return;
    }
    await get().fetchSystemInfo();
    const port = get().systemInfo?.proxyPort ?? 8888;
    get().showToast(
      enabled
        ? "Disabled OS System Proxy"
        : `Enabled System Proxy (127.0.0.1:${port})`,
      "success"
    );
  },

  installRootCert: async () => {
    const res = await fetch("/api/cert/install", { method: "POST" });
    if (!res.ok) {
      const err = (await res.json().catch(() => ({}))) as { error?: string };
      get().showToast(err.error ?? "Failed to install Root CA", "error");
      return;
    }
    await get().fetchSystemInfo();
    get().showToast("Root CA installed into OS trust store", "success");
  },

  clearFlows: async () => {
    await fetch("/api/flows/clear", { method: "POST" });
    set({ flows: [], highlightedFlowId: null, selectedFlowId: null, unreadCount: 0 });
    get().showToast("Cleared all captured traffic", "success");
  },

  createRule: async (rule) => {
    const res = await fetch("/api/rules", {
      method: "POST",
      headers: { "Content-Type": "application/json" },
      body: JSON.stringify(rule),
    });
    if (!res.ok) {
      const err = (await res.json().catch(() => ({}))) as { error?: string };
      throw new Error(err.error ?? "Failed to create rule");
    }
    get().showToast(`Created & synced Map Local rule "${rule.name}"`, "success");
  },

  updateRule: async (id, rule) => {
    const res = await fetch(`/api/rules/${encodeURIComponent(id)}`, {
      method: "PUT",
      headers: { "Content-Type": "application/json" },
      body: JSON.stringify(rule),
    });
    if (!res.ok) {
      const err = (await res.json().catch(() => ({}))) as { error?: string };
      throw new Error(err.error ?? "Failed to update rule");
    }
    get().showToast(`Broadcasted SYNC_RULES (${rule.name})`, "success");
  },

  deleteRule: async (id) => {
    const res = await fetch(`/api/rules/${encodeURIComponent(id)}`, {
      method: "DELETE",
    });
    if (!res.ok) {
      throw new Error("Failed to delete rule");
    }
    get().showToast("Deleted Map Local rule & synced SDKs", "success");
  },

  toggleSidebar: () => set((s) => ({ sidebarOpen: !s.sidebarOpen })),
  setLayoutMode: (mode) => set({ layoutMode: mode }),
  setMinimizedToTray: (minimized) => set({ isMinimizedToTray: minimized }),
  setScrollLocked: (locked) => set({ scrollLocked: locked }),
  resetUnread: () => set({ unreadCount: 0 }),

  selectFlow: (id) => set({ selectedFlowId: id }),
  selectDevice: (id) =>
    set((state) => ({ selectedDeviceId: state.selectedDeviceId === id ? null : id })),
  selectDomain: (host) =>
    set((state) => ({ selectedDomain: state.selectedDomain === host ? null : host })),

  togglePinDomain: (host) =>
    set((state) => {
      const exists = state.pinnedDomains.includes(host);
      const next = exists
        ? state.pinnedDomains.filter((d) => d !== host)
        : [host, ...state.pinnedDomains];
      savePinnedDomains(next);
      return { pinnedDomains: next };
    }),

  togglePinnedOnly: () => set((state) => ({ pinnedOnly: !state.pinnedOnly })),

  setSearchQuery: (q) => set({ searchQuery: q }),
  setMethodFilter: (m) => set({ methodFilter: m }),
  setStatusFilter: (statusFilter) => set({ statusFilter }),
  clearAllFilters: () =>
    set({
      searchQuery: "",
      methodFilter: "ALL",
      statusFilter: "ALL",
      selectedDomain: null,
      selectedDeviceId: null,
      pinnedOnly: false,
    }),

  openConnectModal: (open) => set({ isConnectModalOpen: open }),
  openMapLocalModal: (open, draftFromFlow = null) =>
    set({
      isMapLocalModalOpen: open,
      mapLocalDraftFlow: open ? draftFromFlow : null,
    }),

  showToast: (msg, type = "success") => {
    if (toastTimer !== null) window.clearTimeout(toastTimer);
    set({ toast: { message: msg, type }, toastMessage: msg });
    toastTimer = window.setTimeout(() => {
      set({ toast: null, toastMessage: null });
    }, 2800);
  },
}));
