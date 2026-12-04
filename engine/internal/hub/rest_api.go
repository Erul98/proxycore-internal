package hub

import (
	"encoding/json"
	"errors"
	"fmt"
	"net/http"
	"os"
	"runtime"
	"strconv"

	"github.com/company/proxycore-internal/engine/internal/model"
	"github.com/company/proxycore-internal/engine/internal/osadapter"
	"github.com/company/proxycore-internal/engine/internal/rules"
	"github.com/company/proxycore-internal/engine/internal/store"
)

const EngineVersion = "3.2.1"

// RESTServer exposes the /api/* endpoints for the Desktop UI and automation.
type RESTServer struct {
	hub        *WSHub
	ring       *store.RingBuffer
	ruleEngine *rules.Engine
	adapter    osadapter.OSAdapter
	hubPort    int
	proxyPort  int
	caCertPath string
}

// NewRESTServer constructs the REST API handler.
func NewRESTServer(
	wsHub *WSHub,
	ring *store.RingBuffer,
	ruleEngine *rules.Engine,
	adapter osadapter.OSAdapter,
	hubPort int,
	proxyPort int,
	caCertPath string,
) *RESTServer {
	return &RESTServer{
		hub:        wsHub,
		ring:       ring,
		ruleEngine: ruleEngine,
		adapter:    adapter,
		hubPort:    hubPort,
		proxyPort:  proxyPort,
		caCertPath: caCertPath,
	}
}

// RegisterRoutes attaches all REST and WebSocket endpoints onto mux.
func (s *RESTServer) RegisterRoutes(mux *http.ServeMux, uiHandler http.Handler) {
	mux.HandleFunc("GET /ws/sdk-ingest", s.hub.HandleSDKIngest)
	mux.HandleFunc("GET /ws/ui", s.hub.HandleUI)

	mux.HandleFunc("GET /api/system/info", s.handleSystemInfo)
	mux.HandleFunc("POST /api/system/proxy", s.handleToggleProxy)
	mux.HandleFunc("POST /api/system/proxy/enable", s.handleEnableProxy)
	mux.HandleFunc("POST /api/system/proxy/disable", s.handleDisableProxy)

	mux.HandleFunc("GET /api/cert", s.handleDownloadCACert)
	mux.HandleFunc("GET /api/system/ca.crt", s.handleDownloadCACert)
	mux.HandleFunc("POST /api/cert/install", s.handleInstallCert)
	mux.HandleFunc("POST /api/system/cert/install", s.handleInstallCert)

	mux.HandleFunc("GET /api/devices", s.handleListDevices)

	mux.HandleFunc("GET /api/flows", s.handleListFlows)
	mux.HandleFunc("GET /api/flows/{id}", s.handleGetFlow)
	mux.HandleFunc("POST /api/flows/clear", s.handleClearFlows)
	mux.HandleFunc("DELETE /api/flows", s.handleClearFlows)

	mux.HandleFunc("GET /api/rules", s.handleListRules)
	mux.HandleFunc("POST /api/rules", s.handleCreateRule)
	mux.HandleFunc("PUT /api/rules/{id}", s.handleUpdateRule)
	mux.HandleFunc("DELETE /api/rules/{id}", s.handleDeleteRule)

	mux.HandleFunc("/api/", func(w http.ResponseWriter, _ *http.Request) {
		writeError(w, http.StatusNotFound, "API endpoint not found")
	})

	if uiHandler != nil {
		mux.Handle("/", uiHandler)
	}
}

// WithCORS adds CORS headers for local origins only (Vite dev server on localhost).
func WithCORS(next http.Handler) http.Handler {
	return http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {
		// Only pages served from this machine (Vite dev server, embedded UI) may read API responses.
		if origin := r.Header.Get("Origin"); origin != "" && isLocalOrigin(origin) {
			w.Header().Set("Access-Control-Allow-Origin", origin)
			w.Header().Add("Vary", "Origin")
		}
		w.Header().Set("Access-Control-Allow-Methods", "GET, POST, PUT, DELETE, OPTIONS")
		w.Header().Set("Access-Control-Allow-Headers", "Content-Type, Authorization")
		if r.Method == http.MethodOptions {
			w.WriteHeader(http.StatusNoContent)
			return
		}
		next.ServeHTTP(w, r)
	})
}

func (s *RESTServer) handleSystemInfo(w http.ResponseWriter, _ *http.Request) {
	lanIP := s.adapter.GetLocalLANIP()
	info := model.SystemInfo{
		OS:                 s.adapter.OSName(),
		Arch:               runtime.GOARCH,
		LANIP:              lanIP,
		WSURL:              fmt.Sprintf("ws://%s:%d/ws/sdk-ingest", lanIP, s.hubPort),
		ProxyPort:          s.proxyPort,
		SystemProxyEnabled: s.adapter.IsSystemProxyEnabled("127.0.0.1", s.proxyPort),
		CertInstalled:      s.adapter.IsRootCAInstalled(s.caCertPath),
		Sandboxed:          s.adapter.IsSandboxed(),
		CertPath:           s.caCertPath,
	}
	if key := s.hub.PairingKey(); key != "" {
		info.PairingURL = PairingURL(info.WSURL, key)
		info.PairingRequired = true
	} else {
		info.PairingURL = info.WSURL
	}
	writeJSON(w, http.StatusOK, info)
}

func (s *RESTServer) handleDownloadCACert(w http.ResponseWriter, _ *http.Request) {
	data, err := os.ReadFile(s.caCertPath)
	if err != nil {
		writeError(w, http.StatusNotFound, "Root CA certificate not found")
		return
	}
	w.Header().Set("Content-Type", "application/x-x509-ca-cert")
	w.Header().Set("Content-Disposition", `attachment; filename="proxycore-ca.crt"`)
	w.WriteHeader(http.StatusOK)
	_, _ = w.Write(data)
}

func (s *RESTServer) handleToggleProxy(w http.ResponseWriter, r *http.Request) {
	var body struct {
		Enabled bool `json:"enabled"`
	}
	if err := json.NewDecoder(r.Body).Decode(&body); err != nil {
		writeError(w, http.StatusBadRequest, "invalid JSON payload")
		return
	}
	if body.Enabled {
		s.handleEnableProxy(w, r)
		return
	}
	s.handleDisableProxy(w, r)
}

func (s *RESTServer) handleEnableProxy(w http.ResponseWriter, _ *http.Request) {
	if err := s.adapter.EnableSystemProxy("127.0.0.1", s.proxyPort); err != nil {
		writeError(w, http.StatusInternalServerError, err.Error())
		return
	}
	writeJSON(w, http.StatusOK, map[string]any{"systemProxyEnabled": true})
}

func (s *RESTServer) handleDisableProxy(w http.ResponseWriter, _ *http.Request) {
	if err := s.adapter.DisableSystemProxy(); err != nil {
		writeError(w, http.StatusInternalServerError, err.Error())
		return
	}
	writeJSON(w, http.StatusOK, map[string]any{"systemProxyEnabled": false})
}

func (s *RESTServer) handleInstallCert(w http.ResponseWriter, _ *http.Request) {
	if err := s.adapter.InstallRootCA(s.caCertPath); err != nil {
		writeError(w, http.StatusInternalServerError, err.Error())
		return
	}
	writeJSON(w, http.StatusOK, map[string]any{"certInstalled": true})
}

func (s *RESTServer) handleListDevices(w http.ResponseWriter, _ *http.Request) {
	writeJSON(w, http.StatusOK, s.hub.ListDevices())
}

func (s *RESTServer) handleListFlows(w http.ResponseWriter, r *http.Request) {
	q := r.URL.Query()
	limit := 0
	if rawLimit := q.Get("limit"); rawLimit != "" {
		if parsed, err := strconv.Atoi(rawLimit); err == nil && parsed > 0 {
			limit = parsed
		}
	}
	flows := s.ring.List(store.FlowFilter{
		DeviceID: q.Get("deviceId"),
		Host:     q.Get("host"),
		Search:   q.Get("search"),
		Limit:    limit,
	})
	writeJSON(w, http.StatusOK, flows)
}

func (s *RESTServer) handleGetFlow(w http.ResponseWriter, r *http.Request) {
	id := r.PathValue("id")
	flow, ok := s.ring.GetByID(id)
	if !ok {
		writeError(w, http.StatusNotFound, "flow not found")
		return
	}
	writeJSON(w, http.StatusOK, flow)
}

func (s *RESTServer) handleClearFlows(w http.ResponseWriter, _ *http.Request) {
	s.ring.Clear()
	s.hub.BroadcastFlowsCleared()
	writeJSON(w, http.StatusOK, map[string]any{"cleared": true})
}

func (s *RESTServer) handleListRules(w http.ResponseWriter, _ *http.Request) {
	writeJSON(w, http.StatusOK, s.ruleEngine.GetAll())
}

func (s *RESTServer) handleCreateRule(w http.ResponseWriter, r *http.Request) {
	var input model.MapLocalRule
	if err := json.NewDecoder(r.Body).Decode(&input); err != nil {
		writeError(w, http.StatusBadRequest, "invalid JSON payload")
		return
	}
	created, err := s.ruleEngine.Create(input)
	if err != nil {
		writeError(w, http.StatusBadRequest, err.Error())
		return
	}
	s.hub.BroadcastRulesSync()
	writeJSON(w, http.StatusCreated, created)
}

func (s *RESTServer) handleUpdateRule(w http.ResponseWriter, r *http.Request) {
	id := r.PathValue("id")
	var input model.MapLocalRule
	if err := json.NewDecoder(r.Body).Decode(&input); err != nil {
		writeError(w, http.StatusBadRequest, "invalid JSON payload")
		return
	}
	updated, err := s.ruleEngine.Update(id, input)
	if err != nil {
		if errors.Is(err, rules.ErrRuleNotFound) {
			writeError(w, http.StatusNotFound, err.Error())
			return
		}
		writeError(w, http.StatusBadRequest, err.Error())
		return
	}
	s.hub.BroadcastRulesSync()
	writeJSON(w, http.StatusOK, updated)
}

func (s *RESTServer) handleDeleteRule(w http.ResponseWriter, r *http.Request) {
	id := r.PathValue("id")
	if err := s.ruleEngine.Delete(id); err != nil {
		if errors.Is(err, rules.ErrRuleNotFound) {
			writeError(w, http.StatusNotFound, err.Error())
			return
		}
		writeError(w, http.StatusInternalServerError, err.Error())
		return
	}
	s.hub.BroadcastRulesSync()
	writeJSON(w, http.StatusOK, map[string]any{"deleted": true, "id": id})
}

func writeJSON(w http.ResponseWriter, status int, data any) {
	w.Header().Set("Content-Type", "application/json; charset=utf-8")
	w.WriteHeader(status)
	_ = json.NewEncoder(w).Encode(data)
}

func writeError(w http.ResponseWriter, status int, message string) {
	writeJSON(w, status, map[string]string{"error": message})
}
