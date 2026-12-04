package model

import "encoding/json"

// WebSocket event types (canonical uppercase + dotted contract aliases).
const (
	// SDK -> Hub
	EventDeviceHello  = "DEVICE_HELLO"
	EventFlowCaptured = "FLOW_CAPTURED"
	EventHandoffFocus = "HANDOFF_FOCUS"
	EventHeartbeat    = "HEARTBEAT"

	// Hub -> SDK
	EventSyncRules = "SYNC_RULES"
	EventAck       = "ACK"

	// SDK pairing handshake on /ws/sdk-ingest (Hub -> SDK challenge, SDK -> Hub response).
	EventAuthChallenge = "AUTH_CHALLENGE"
	EventAuthResponse  = "AUTH_RESPONSE"

	// Hub -> UI
	EventInitState          = "INIT_STATE"
	EventDeviceConnected    = "DEVICE_CONNECTED"
	EventDeviceDisconnected = "DEVICE_DISCONNECTED"
	EventFlowNew            = "FLOW_NEW"
	EventFlowsCleared       = "FLOWS_CLEARED"
	EventHandoffHighlight   = "HANDOFF_HIGHLIGHT"
	EventPing               = "PING"
	EventPong               = "PONG"

	// Dotted contract aliases accepted/supported seamlessly
	AliasDeviceHello        = "device.hello"
	AliasFlowCaptured       = "flow.captured"
	AliasFlowHandoff        = "flow.handoff"
	AliasHeartbeat          = "heartbeat"
	AliasInitSnapshot       = "init.snapshot"
	AliasFlowNew            = "flow.new"
	AliasFlowsCleared       = "flows.cleared"
	AliasDeviceConnected    = "device.connected"
	AliasDeviceDisconnected = "device.disconnected"
	AliasRulesUpdated       = "rules.updated"
	AliasRulesSync          = "rules.sync"
	AliasPing               = "ping"
	AliasPong               = "pong"
)

// DeviceInfo describes a connected mobile or desktop client.
type DeviceInfo struct {
	ID          string `json:"id"`
	Name        string `json:"name"`
	Platform    string `json:"platform"` // "ios" | "android" | "macos" | "windows"
	OSVersion   string `json:"osVersion"`
	AppName     string `json:"appName"`
	AppVersion  string `json:"appVersion"`
	ConnectedAt int64  `json:"connectedAt"`
}

// FlowPayload represents request or response payload metadata and UTF-8 body (max 1MB).
type FlowPayload struct {
	Headers     map[string]string `json:"headers"`
	Body        string            `json:"body"`
	ContentType string            `json:"contentType"`
	SizeBytes   int               `json:"sizeBytes"`
}

// TrafficFlow represents one captured HTTP/HTTPS request-response transaction.
type TrafficFlow struct {
	ID         string      `json:"id"`
	Source     string      `json:"source"` // "ios-sdk" | "android-sdk" | "mitm"
	Device     *DeviceInfo `json:"device"` // nullable when source == "mitm"
	Timestamp  int64       `json:"timestamp"`
	Method     string      `json:"method"`
	URL        string      `json:"url"`
	Host       string      `json:"host"`
	Path       string      `json:"path"`
	Status     int         `json:"status"`
	DurationMs int64       `json:"durationMs"`
	Request    FlowPayload `json:"request"`
	Response   FlowPayload `json:"response"`
	IsMocked   bool        `json:"isMocked"`
	MockRuleID *string     `json:"mockRuleId"`
}

// MapLocalRule defines a regex/substring mock response rule evaluated in RAM.
type MapLocalRule struct {
	ID              string            `json:"id"`
	Name            string            `json:"name"`
	Enabled         bool              `json:"enabled"`
	Method          string            `json:"method"` // "ANY" | "GET" | "POST" | "PUT" | "DELETE"
	URLPattern      string            `json:"urlPattern"`
	StatusCode      int               `json:"statusCode"`
	ResponseHeaders map[string]string `json:"responseHeaders"`
	ResponseBody    string            `json:"responseBody"`
	DelayMs         int               `json:"delayMs"`
}

// SystemInfo exposes host OS, network, proxy, and certificate status.
type SystemInfo struct {
	OS                 string `json:"os"`   // "darwin" | "windows"
	Arch               string `json:"arch"` // "arm64" | "amd64"
	LANIP              string `json:"lanIp"`
	WSURL              string `json:"wsUrl"`
	ProxyPort          int    `json:"proxyPort"`
	SystemProxyEnabled bool   `json:"systemProxyEnabled"`
	CertInstalled      bool   `json:"certInstalled"`
	Sandboxed          bool   `json:"sandboxed"`
	CertPath           string `json:"certPath"`
	// PairingURL is WSURL plus `?pk=<pairing key>`; it is what the Desktop QR code encodes.
	// Served to this machine only (see hub.LocalOnly).
	PairingURL      string `json:"pairingUrl"`
	PairingRequired bool   `json:"pairingRequired"`
}

// AuthChallengePayload is the first frame the Hub sends on /ws/sdk-ingest.
type AuthChallengePayload struct {
	HubNonce string `json:"hubNonce"`
	HubProof string `json:"hubProof"`
}

// AuthResponsePayload is the SDK's proof, sent only after it verified HubProof.
type AuthResponsePayload struct {
	SDKProof string `json:"sdkProof"`
}

// WSMessage is the canonical WebSocket envelope.
type WSMessage struct {
	Type      string          `json:"type"`
	Timestamp int64           `json:"timestamp"`
	Payload   json.RawMessage `json:"payload"`
}

// InitStatePayload is pushed to UI clients upon connecting to /ws/ui.
type InitStatePayload struct {
	Devices []DeviceInfo   `json:"devices"`
	Flows   []TrafficFlow  `json:"flows"`
	Rules   []MapLocalRule `json:"rules"`
}

// RulesPayload is used by SYNC_RULES and rules.updated events.
type RulesPayload struct {
	Rules []MapLocalRule `json:"rules"`
}

// HeartbeatPayload is sent periodically by SDK clients.
type HeartbeatPayload struct {
	DeviceID string `json:"deviceId"`
}

// DeviceDisconnectedPayload notifies the UI when an SDK client disconnects.
type DeviceDisconnectedPayload struct {
	DeviceID string `json:"deviceId"`
}

// AckPayload confirms message processing back to SDK clients.
type AckPayload struct {
	RefType string `json:"refType"`
	OK      bool   `json:"ok"`
}

// HandoffFocusPayload handles HANDOFF_FOCUS payloads containing either a flowId or full TrafficFlow.
type HandoffFocusPayload struct {
	FlowID string `json:"flowId"`
}
