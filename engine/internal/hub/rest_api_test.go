package hub

import (
	"bytes"
	"encoding/json"
	"net/http"
	"net/http/httptest"
	"testing"

	"github.com/company/proxycore-internal/engine/internal/model"
	"github.com/company/proxycore-internal/engine/internal/rules"
	"github.com/company/proxycore-internal/engine/internal/store"
)

type mockOSAdapter struct {
	proxyEnabled bool
	certTrusted  bool
	sandboxed    bool
}

func (m *mockOSAdapter) OSName() string                             { return "darwin" }
func (m *mockOSAdapter) IsSandboxed() bool                          { return m.sandboxed }
func (m *mockOSAdapter) EnableSystemProxy(_ string, _ int) error    { m.proxyEnabled = true; return nil }
func (m *mockOSAdapter) DisableSystemProxy() error                  { m.proxyEnabled = false; return nil }
func (m *mockOSAdapter) IsSystemProxyEnabled(_ string, _ int) bool  { return m.proxyEnabled }
func (m *mockOSAdapter) InstallRootCA(_ string) error               { m.certTrusted = true; return nil }
func (m *mockOSAdapter) IsRootCAInstalled(_ string) bool            { return m.certTrusted }
func (m *mockOSAdapter) GetLocalLANIP() string                      { return "192.168.1.42" }
func (m *mockOSAdapter) OpenBrowser(_ string) error                 { return nil }

func TestRESTServer_SystemInfoFlowsAndRules(t *testing.T) {
	ring := store.NewRingBuffer(store.DefaultMaxFlows)
	ruleEngine, err := rules.NewEngine("")
	if err != nil {
		t.Fatalf("NewEngine failed: %v", err)
	}
	wsHub := NewWSHub(ring, ruleEngine)
	adapter := &mockOSAdapter{}

	srv := NewRESTServer(wsHub, ring, ruleEngine, adapter, 8081, 8888, "/tmp/nonexistent.crt")
	mux := http.NewServeMux()
	srv.RegisterRoutes(mux, nil)
	handler := WithCORS(mux)

	// 1. GET /api/system/info
	req := httptest.NewRequest(http.MethodGet, "/api/system/info", nil)
	rec := httptest.NewRecorder()
	handler.ServeHTTP(rec, req)
	if rec.Code != http.StatusOK {
		t.Fatalf("expected 200 on /api/system/info, got %d", rec.Code)
	}
	var sysInfo model.SystemInfo
	if err := json.Unmarshal(rec.Body.Bytes(), &sysInfo); err != nil {
		t.Fatalf("decode SystemInfo failed: %v", err)
	}
	if sysInfo.OS != "darwin" || sysInfo.LANIP != "192.168.1.42" || sysInfo.WSURL != "ws://192.168.1.42:8081/ws/sdk-ingest" {
		t.Fatalf("unexpected SystemInfo: %+v", sysInfo)
	}
	if sysInfo.Sandboxed != false || sysInfo.CertPath != "/tmp/nonexistent.crt" {
		t.Fatalf("unexpected sandbox/certPath in SystemInfo: sandboxed=%v certPath=%q", sysInfo.Sandboxed, sysInfo.CertPath)
	}

	// 2. POST /api/system/proxy
	proxyBody := bytes.NewBufferString(`{"enabled":true}`)
	req = httptest.NewRequest(http.MethodPost, "/api/system/proxy", proxyBody)
	rec = httptest.NewRecorder()
	handler.ServeHTTP(rec, req)
	if rec.Code != http.StatusOK || !adapter.proxyEnabled {
		t.Fatalf("expected proxy enabled via POST /api/system/proxy, code=%d enabled=%v", rec.Code, adapter.proxyEnabled)
	}

	// 3. POST /api/rules -> GET /api/rules -> DELETE /api/rules/{id}
	rulePayload := bytes.NewBufferString(`{"name":"Mock Checkout","enabled":true,"method":"POST","urlPattern":"/v1/cart/checkout","statusCode":200,"responseHeaders":{"Content-Type":"application/json"},"responseBody":"{\"ok\":true}"}`)
	req = httptest.NewRequest(http.MethodPost, "/api/rules", rulePayload)
	rec = httptest.NewRecorder()
	handler.ServeHTTP(rec, req)
	if rec.Code != http.StatusCreated {
		t.Fatalf("expected 201 on POST /api/rules, got %d (%s)", rec.Code, rec.Body.String())
	}
	var createdRule model.MapLocalRule
	_ = json.Unmarshal(rec.Body.Bytes(), &createdRule)

	req = httptest.NewRequest(http.MethodDelete, "/api/rules/"+createdRule.ID, nil)
	rec = httptest.NewRecorder()
	handler.ServeHTTP(rec, req)
	if rec.Code != http.StatusOK {
		t.Fatalf("expected 200 on DELETE /api/rules/%s, got %d", createdRule.ID, rec.Code)
	}

	// 4. Publish flow + POST /api/flows/clear
	wsHub.PublishFlow(model.TrafficFlow{ID: "f1", Method: "GET", URL: "https://api.company.com/health", Status: 200})
	if ring.Len() != 1 {
		t.Fatalf("expected 1 flow after PublishFlow, got %d", ring.Len())
	}
	req = httptest.NewRequest(http.MethodPost, "/api/flows/clear", nil)
	rec = httptest.NewRecorder()
	handler.ServeHTTP(rec, req)
	if rec.Code != http.StatusOK || ring.Len() != 0 {
		t.Fatalf("expected flows cleared, code=%d len=%d", rec.Code, ring.Len())
	}

	// 5. GET /api/system/info when sandboxed=true
	adapter.sandboxed = true
	req = httptest.NewRequest(http.MethodGet, "/api/system/info", nil)
	rec = httptest.NewRecorder()
	handler.ServeHTTP(rec, req)
	if rec.Code != http.StatusOK {
		t.Fatalf("expected 200 on sandboxed /api/system/info, got %d", rec.Code)
	}
	var sandboxedInfo model.SystemInfo
	if err := json.Unmarshal(rec.Body.Bytes(), &sandboxedInfo); err != nil {
		t.Fatalf("decode sandboxed SystemInfo failed: %v", err)
	}
	if !sandboxedInfo.Sandboxed || sandboxedInfo.CertPath != "/tmp/nonexistent.crt" {
		t.Fatalf("expected sandboxed=true and certPath=/tmp/nonexistent.crt, got %+v", sandboxedInfo)
	}
}
