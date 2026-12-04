export type DevicePlatform = "ios" | "android" | "macos" | "windows";
export type FlowSource = "ios-sdk" | "android-sdk" | "mitm";
export type MapLocalMethod = "ANY" | "GET" | "POST" | "PUT" | "PATCH" | "DELETE" | "OPTIONS";
export type SystemOS = "darwin" | "windows";

export interface DeviceInfo {
  id: string;
  name: string;
  platform: DevicePlatform;
  osVersion: string;
  appName: string;
  appVersion: string;
  connectedAt: number;
}

export interface FlowPayload {
  headers: Record<string, string>;
  body: string;
  contentType: string;
  sizeBytes: number;
}

export interface TrafficFlow {
  id: string;
  source: FlowSource;
  device: DeviceInfo | null;
  timestamp: number;
  method: string;
  url: string;
  host: string;
  path: string;
  status: number;
  durationMs: number;
  request: FlowPayload;
  response: FlowPayload;
  isMocked: boolean;
  mockRuleId: string | null;
}

export interface MapLocalRule {
  id: string;
  name: string;
  enabled: boolean;
  method: MapLocalMethod;
  urlPattern: string;
  statusCode: number;
  responseHeaders: Record<string, string>;
  responseBody: string;
  delayMs: number;
}

export interface SystemInfo {
  os: SystemOS;
  arch: "arm64" | "amd64";
  lanIp: string;
  wsUrl: string;
  proxyPort: number;
  systemProxyEnabled: boolean;
  certInstalled: boolean;
  sandboxed?: boolean;
  certPath?: string;
  /** `wsUrl?pk=<pairing key>`; encoded in the Desktop QR code. */
  pairingUrl?: string;
  pairingRequired?: boolean;
}

export type UIInboundEventType =
  | "INIT_STATE"
  | "DEVICE_CONNECTED"
  | "DEVICE_DISCONNECTED"
  | "FLOW_NEW"
  | "FLOWS_CLEARED"
  | "HANDOFF_HIGHLIGHT"
  | "SYNC_RULES"
  | "PONG"
  | "init.snapshot"
  | "flow.new"
  | "flow.handoff"
  | "flows.cleared"
  | "device.connected"
  | "device.disconnected"
  | "rules.updated"
  | "pong";

export interface InitSnapshotPayload {
  devices: DeviceInfo[];
  flows: TrafficFlow[];
  rules: MapLocalRule[];
}

export interface RulesPayload {
  rules: MapLocalRule[];
}

export interface DeviceDisconnectedPayload {
  deviceId: string;
}

export interface WSMessage<T = unknown> {
  type: UIInboundEventType | "PING" | "ping";
  timestamp: number;
  payload: T;
}
