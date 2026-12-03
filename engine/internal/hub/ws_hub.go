package hub

import (
	"encoding/json"
	"log"
	"net/http"
	"sync"
	"time"

	"github.com/company/proxycore-internal/engine/internal/model"
	"github.com/company/proxycore-internal/engine/internal/rules"
	"github.com/company/proxycore-internal/engine/internal/store"
	"github.com/google/uuid"
	"github.com/gorilla/websocket"
)

const (
	writeWait  = 10 * time.Second
	pongWait   = 60 * time.Second
	pingPeriod = 25 * time.Second
)

var wsUpgrader = websocket.Upgrader{
	ReadBufferSize:  16 * 1024,
	WriteBufferSize: 16 * 1024,
	CheckOrigin: func(r *http.Request) bool {
		return true
	},
}

type wsClient struct {
	conn     *websocket.Conn
	send     chan []byte
	deviceID string
	isSDK    bool
}

// WSHub coordinates dual WebSocket channels (/ws/sdk-ingest & /ws/ui),
// device registry, RingBuffer flow ingestion, handoff events, and Map Local rule broadcasting.
type WSHub struct {
	ring       *store.RingBuffer
	ruleEngine *rules.Engine

	mu         sync.RWMutex
	uiClients  map[*wsClient]struct{}
	sdkClients map[*wsClient]struct{}
	devices    map[string]model.DeviceInfo
}

// NewWSHub creates a Dual WebSocket Hub backed by the given RingBuffer and RuleEngine.
func NewWSHub(ring *store.RingBuffer, ruleEngine *rules.Engine) *WSHub {
	return &WSHub{
		ring:       ring,
		ruleEngine: ruleEngine,
		uiClients:  make(map[*wsClient]struct{}),
		sdkClients: make(map[*wsClient]struct{}),
		devices:    make(map[string]model.DeviceInfo),
	}
}

// HandleSDKIngest upgrades mobile SDK connections at /ws/sdk-ingest.
func (h *WSHub) HandleSDKIngest(w http.ResponseWriter, r *http.Request) {
	conn, err := wsUpgrader.Upgrade(w, r, nil)
	if err != nil {
		log.Printf("[Hub] SDK upgrade error: %v", err)
		return
	}

	client := &wsClient{
		conn:  conn,
		send:  make(chan []byte, 256),
		isSDK: true,
	}

	h.mu.Lock()
	h.sdkClients[client] = struct{}{}
	h.mu.Unlock()

	go h.writePump(client)
	h.readSDKPump(client)
}

// HandleUI upgrades Desktop UI connections at /ws/ui and immediately sends initial state.
func (h *WSHub) HandleUI(w http.ResponseWriter, r *http.Request) {
	conn, err := wsUpgrader.Upgrade(w, r, nil)
	if err != nil {
		log.Printf("[Hub] UI upgrade error: %v", err)
		return
	}

	client := &wsClient{
		conn:  conn,
		send:  make(chan []byte, 512),
		isSDK: false,
	}

	h.mu.Lock()
	h.uiClients[client] = struct{}{}
	h.mu.Unlock()

	go h.writePump(client)

	snapshot := model.InitStatePayload{
		Devices: h.ListDevices(),
		Flows:   h.ring.GetAll(),
		Rules:   h.ruleEngine.GetAll(),
	}
	h.sendToClient(client, model.EventInitState, snapshot)

	h.readUIPump(client)
}

// PublishFlow stores a flow (from SDK or MITM) in the RingBuffer and broadcasts it to UI clients.
func (h *WSHub) PublishFlow(flow model.TrafficFlow) {
	flow = normalizeFlow(flow)
	h.ring.Add(flow)
	h.broadcastUI(model.EventFlowNew, flow)
}

// IngestFlow is an alias for PublishFlow.
func (h *WSHub) IngestFlow(flow model.TrafficFlow) {
	h.PublishFlow(flow)
}

// HandoffFlow upserts a handoff flow from a mobile device and highlights it on UI clients.
func (h *WSHub) HandoffFlow(flow model.TrafficFlow) {
	flow = normalizeFlow(flow)
	h.ring.Upsert(flow)
	h.broadcastUI(model.EventHandoffHighlight, flow)
}

// BroadcastRulesSync pushes updated rules to both connected mobile SDKs and Desktop UIs.
func (h *WSHub) BroadcastRulesSync() {
	payload := model.RulesPayload{Rules: h.ruleEngine.GetAll()}
	h.broadcastSDK(model.EventSyncRules, payload)
	h.broadcastUI(model.EventSyncRules, payload)
}

// BroadcastFlowsCleared notifies all UI clients that the RingBuffer was cleared.
func (h *WSHub) BroadcastFlowsCleared() {
	h.broadcastUI(model.EventFlowsCleared, map[string]any{})
}

// ListDevices returns all currently registered devices.
func (h *WSHub) ListDevices() []model.DeviceInfo {
	h.mu.RLock()
	defer h.mu.RUnlock()

	out := make([]model.DeviceInfo, 0, len(h.devices))
	for _, d := range h.devices {
		out = append(out, d)
	}
	return out
}

func normalizeFlow(flow model.TrafficFlow) model.TrafficFlow {
	if flow.ID == "" {
		flow.ID = uuid.NewString()
	}
	if flow.Timestamp == 0 {
		flow.Timestamp = time.Now().UnixMilli()
	}
	if flow.Request.Headers == nil {
		flow.Request.Headers = map[string]string{}
	}
	if flow.Response.Headers == nil {
		flow.Response.Headers = map[string]string{}
	}
	return flow
}

func (h *WSHub) readSDKPump(client *wsClient) {
	defer func() {
		h.unregisterSDKClient(client)
		_ = client.conn.Close()
	}()

	client.conn.SetReadLimit(8 * 1024 * 1024)
	_ = client.conn.SetReadDeadline(time.Now().Add(pongWait))
	client.conn.SetPongHandler(func(string) error {
		_ = client.conn.SetReadDeadline(time.Now().Add(pongWait))
		return nil
	})

	for {
		_, raw, err := client.conn.ReadMessage()
		if err != nil {
			return
		}
		_ = client.conn.SetReadDeadline(time.Now().Add(pongWait))

		var msg model.WSMessage
		if err := json.Unmarshal(raw, &msg); err != nil {
			continue
		}

		switch msg.Type {
		case model.EventDeviceHello, model.AliasDeviceHello:
			var dev model.DeviceInfo
			if err := json.Unmarshal(msg.Payload, &dev); err != nil {
				continue
			}
			if dev.ID == "" {
				dev.ID = uuid.NewString()
			}
			if dev.ConnectedAt == 0 {
				dev.ConnectedAt = time.Now().UnixMilli()
			}

			client.deviceID = dev.ID
			h.mu.Lock()
			h.devices[dev.ID] = dev
			h.mu.Unlock()

			h.broadcastUI(model.EventDeviceConnected, dev)

			rulesPayload := model.RulesPayload{Rules: h.ruleEngine.GetAll()}
			h.sendToClient(client, model.EventSyncRules, rulesPayload)
			h.sendToClient(client, model.EventAck, model.AckPayload{RefType: msg.Type, OK: true})

		case model.EventFlowCaptured, model.AliasFlowCaptured:
			var flow model.TrafficFlow
			if err := json.Unmarshal(msg.Payload, &flow); err != nil {
				continue
			}
			h.attachDeviceFallback(client, &flow)
			h.PublishFlow(flow)

		case model.EventHandoffFocus, model.AliasFlowHandoff:
			var flow model.TrafficFlow
			if err := json.Unmarshal(msg.Payload, &flow); err == nil && flow.URL != "" {
				h.attachDeviceFallback(client, &flow)
				h.HandoffFlow(flow)
				h.sendToClient(client, model.EventAck, model.AckPayload{RefType: msg.Type, OK: true})
				continue
			}
			var focus model.HandoffFocusPayload
			if err := json.Unmarshal(msg.Payload, &focus); err == nil && focus.FlowID != "" {
				if existing, ok := h.ring.GetByID(focus.FlowID); ok {
					h.HandoffFlow(existing)
					h.sendToClient(client, model.EventAck, model.AckPayload{RefType: msg.Type, OK: true})
				}
			}

		case model.EventHeartbeat, model.AliasHeartbeat:
			h.sendToClient(client, model.EventAck, model.AckPayload{RefType: msg.Type, OK: true})
		}
	}
}

func (h *WSHub) attachDeviceFallback(client *wsClient, flow *model.TrafficFlow) {
	if flow.Source == "" {
		flow.Source = "ios-sdk"
	}
	if flow.Device == nil && client.deviceID != "" {
		h.mu.RLock()
		if dev, ok := h.devices[client.deviceID]; ok {
			devCopy := dev
			flow.Device = &devCopy
		}
		h.mu.RUnlock()
	}
}

func (h *WSHub) readUIPump(client *wsClient) {
	defer func() {
		h.mu.Lock()
		delete(h.uiClients, client)
		h.mu.Unlock()
		close(client.send)
		_ = client.conn.Close()
	}()

	client.conn.SetReadLimit(1024 * 1024)
	_ = client.conn.SetReadDeadline(time.Now().Add(pongWait))
	client.conn.SetPongHandler(func(string) error {
		_ = client.conn.SetReadDeadline(time.Now().Add(pongWait))
		return nil
	})

	for {
		_, raw, err := client.conn.ReadMessage()
		if err != nil {
			return
		}
		_ = client.conn.SetReadDeadline(time.Now().Add(pongWait))
		var msg model.WSMessage
		if err := json.Unmarshal(raw, &msg); err != nil {
			continue
		}
		if msg.Type == model.EventPing || msg.Type == model.AliasPing {
			h.sendToClient(client, model.EventPong, map[string]any{})
		}
	}
}

func (h *WSHub) unregisterSDKClient(client *wsClient) {
	var disconnectedID string
	h.mu.Lock()
	delete(h.sdkClients, client)
	if client.deviceID != "" {
		stillConnected := false
		for c := range h.sdkClients {
			if c.deviceID == client.deviceID {
				stillConnected = true
				break
			}
		}
		if !stillConnected {
			delete(h.devices, client.deviceID)
			disconnectedID = client.deviceID
		}
	}
	h.mu.Unlock()
	close(client.send)

	if disconnectedID != "" {
		payload := model.DeviceDisconnectedPayload{DeviceID: disconnectedID}
		h.broadcastUI(model.EventDeviceDisconnected, payload)
	}
}

func (h *WSHub) writePump(client *wsClient) {
	ticker := time.NewTicker(pingPeriod)
	defer ticker.Stop()

	for {
		select {
		case msg, ok := <-client.send:
			_ = client.conn.SetWriteDeadline(time.Now().Add(writeWait))
			if !ok {
				_ = client.conn.WriteMessage(websocket.CloseMessage, []byte{})
				return
			}
			if err := client.conn.WriteMessage(websocket.TextMessage, msg); err != nil {
				return
			}
		case <-ticker.C:
			_ = client.conn.SetWriteDeadline(time.Now().Add(writeWait))
			if err := client.conn.WriteMessage(websocket.PingMessage, nil); err != nil {
				return
			}
		}
	}
}

func (h *WSHub) sendToClient(client *wsClient, msgType string, payload any) {
	data, err := marshalEnvelope(msgType, payload)
	if err != nil {
		return
	}
	select {
	case client.send <- data:
	default:
	}
}

func (h *WSHub) broadcastUI(msgType string, payload any) {
	data, err := marshalEnvelope(msgType, payload)
	if err != nil {
		return
	}
	h.mu.RLock()
	clients := make([]*wsClient, 0, len(h.uiClients))
	for c := range h.uiClients {
		clients = append(clients, c)
	}
	h.mu.RUnlock()

	for _, c := range clients {
		select {
		case c.send <- data:
		default:
		}
	}
}

func (h *WSHub) broadcastSDK(msgType string, payload any) {
	data, err := marshalEnvelope(msgType, payload)
	if err != nil {
		return
	}
	h.mu.RLock()
	clients := make([]*wsClient, 0, len(h.sdkClients))
	for c := range h.sdkClients {
		clients = append(clients, c)
	}
	h.mu.RUnlock()

	for _, c := range clients {
		select {
		case c.send <- data:
		default:
		}
	}
}

func marshalEnvelope(msgType string, payload any) ([]byte, error) {
	rawPayload, err := json.Marshal(payload)
	if err != nil {
		return nil, err
	}
	env := model.WSMessage{
		Type:      msgType,
		Timestamp: time.Now().UnixMilli(),
		Payload:   rawPayload,
	}
	return json.Marshal(env)
}
