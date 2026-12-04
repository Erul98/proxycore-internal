package hub

import (
	"encoding/json"
	"net/http"
	"net/http/httptest"
	"os"
	"path/filepath"
	"runtime"
	"strings"
	"testing"
	"time"

	"github.com/company/proxycore-internal/engine/internal/model"
	"github.com/company/proxycore-internal/engine/internal/rules"
	"github.com/company/proxycore-internal/engine/internal/store"
	"github.com/gorilla/websocket"
)

// Shared with ProxyCoreKit (Swift) and proxycore-android tests.
func TestPairingProofVectors(t *testing.T) {
	key := "0123456789abcdef0123456789abcdef"
	if got := hubProof(key, "cnonce-1", "hnonce-1"); got != "8ffc9e33c868e8d298b7a638f0890aeeb0e5502a54a9ad59b11b9bd3572bfe07" {
		t.Fatalf("hub proof vector mismatch: %s", got)
	}
	if got := sdkProof(key, "cnonce-1", "hnonce-1"); got != "b1b3fa5379d5f6476fa6bbaa8a94c492f14805888436928a721a474c2f785d9d" {
		t.Fatalf("sdk proof vector mismatch: %s", got)
	}
}

func TestLoadOrCreatePairingKeyPersists(t *testing.T) {
	dir := t.TempDir()
	first, err := LoadOrCreatePairingKey(dir)
	if err != nil || len(first) != 32 {
		t.Fatalf("expected 32-char key, got %q (%v)", first, err)
	}
	info, err := os.Stat(filepath.Join(dir, pairingKeyFile))
	if err != nil {
		t.Fatalf("stat key file: %v", err)
	}
	// Windows has no Unix permission bits (Go reports 0666); the key relies on the user profile's ACLs there.
	if runtime.GOOS != "windows" && info.Mode().Perm() != 0o600 {
		t.Fatalf("expected 0600 key file, got %v", info.Mode().Perm())
	}
	second, err := LoadOrCreatePairingKey(dir)
	if err != nil || second != first {
		t.Fatalf("expected key to be reused, got %q vs %q (%v)", second, first, err)
	}
	if got := PairingURL("ws://10.0.0.2:8081/ws/sdk-ingest", first); got != "ws://10.0.0.2:8081/ws/sdk-ingest?pk="+first {
		t.Fatalf("unexpected pairing URL %s", got)
	}
}

func TestLocalOnlyGuardsUIAndAPI(t *testing.T) {
	ok := http.HandlerFunc(func(w http.ResponseWriter, _ *http.Request) { w.WriteHeader(http.StatusOK) })
	handler := WithCORS(LocalOnly(ok))

	cases := []struct {
		name, path, remote, origin string
		want                       int
	}{
		{"LAN host reads system info", "/api/system/info", "192.168.1.50:5555", "", http.StatusForbidden},
		{"LAN host opens UI socket", "/ws/ui", "192.168.1.50:5555", "", http.StatusForbidden},
		{"LAN host loads Desktop UI", "/", "192.168.1.50:5555", "", http.StatusForbidden},
		{"web page in local browser", "/api/system/info", "127.0.0.1:5555", "https://evil.example", http.StatusForbidden},
		{"embedded UI", "/api/system/info", "127.0.0.1:5555", "http://127.0.0.1:8081", http.StatusOK},
		{"Vite dev server", "/api/flows", "[::1]:5555", "http://localhost:5173", http.StatusOK},
		{"curl on this machine", "/api/flows", "127.0.0.1:5555", "", http.StatusOK},
		{"phone ingests flows", "/ws/sdk-ingest", "192.168.1.50:5555", "", http.StatusOK},
		{"phone downloads Root CA", "/api/cert", "192.168.1.50:5555", "", http.StatusOK},
	}
	for _, tc := range cases {
		req := httptest.NewRequest(http.MethodGet, tc.path, nil)
		req.RemoteAddr = tc.remote
		if tc.origin != "" {
			req.Header.Set("Origin", tc.origin)
		}
		rec := httptest.NewRecorder()
		handler.ServeHTTP(rec, req)
		if rec.Code != tc.want {
			t.Errorf("%s: expected %d, got %d", tc.name, tc.want, rec.Code)
		}
	}
}

func TestCORSOnlyEchoesLocalOrigins(t *testing.T) {
	ok := http.HandlerFunc(func(w http.ResponseWriter, _ *http.Request) { w.WriteHeader(http.StatusOK) })
	handler := WithCORS(ok)
	for origin, want := range map[string]string{
		"http://localhost:5173": "http://localhost:5173",
		"https://evil.example":  "",
	} {
		req := httptest.NewRequest(http.MethodGet, "/api/flows", nil)
		req.Header.Set("Origin", origin)
		rec := httptest.NewRecorder()
		handler.ServeHTTP(rec, req)
		if got := rec.Header().Get("Access-Control-Allow-Origin"); got != want {
			t.Errorf("origin %s: expected ACAO %q, got %q", origin, want, got)
		}
	}
}

func TestSystemInfoExposesPairingURL(t *testing.T) {
	wsHub, _ := newPairingTestHub(t, "k-123", false)
	srv := NewRESTServer(wsHub, store.NewRingBuffer(10), mustRules(t), &mockOSAdapter{}, 8081, 8888, "/tmp/x.crt")
	mux := http.NewServeMux()
	srv.RegisterRoutes(mux, nil)

	req := httptest.NewRequest(http.MethodGet, "/api/system/info", nil)
	rec := httptest.NewRecorder()
	mux.ServeHTTP(rec, req)
	var info model.SystemInfo
	if err := json.Unmarshal(rec.Body.Bytes(), &info); err != nil {
		t.Fatalf("decode: %v", err)
	}
	if info.PairingURL != "ws://192.168.1.42:8081/ws/sdk-ingest?pk=k-123" || !info.PairingRequired {
		t.Fatalf("unexpected pairing info: %+v", info)
	}
}

func TestSDKHandshakeAcceptsPairedSDK(t *testing.T) {
	const key = "paired-key"
	wsHub, url := newPairingTestHub(t, key, false)

	conn := dial(t, url+"?cnonce=c-1")
	challenge := readChallenge(t, conn)
	if !proofsMatch(challenge.HubProof, hubProof(key, "c-1", challenge.HubNonce)) {
		t.Fatalf("hub proof does not verify")
	}
	send(t, conn, model.EventAuthResponse, model.AuthResponsePayload{SDKProof: sdkProof(key, "c-1", challenge.HubNonce)})
	send(t, conn, model.EventDeviceHello, model.DeviceInfo{ID: "dev-1", Name: "iPhone"})

	waitFor(t, func() bool { return len(wsHub.ListDevices()) == 1 })
}

func TestSDKHandshakeRejectsWrongProof(t *testing.T) {
	wsHub, url := newPairingTestHub(t, "paired-key", false)

	conn := dial(t, url+"?cnonce=c-1")
	challenge := readChallenge(t, conn)
	send(t, conn, model.EventAuthResponse, model.AuthResponsePayload{SDKProof: sdkProof("wrong-key", "c-1", challenge.HubNonce)})
	send(t, conn, model.EventDeviceHello, model.DeviceInfo{ID: "dev-1"})

	expectPairingClose(t, conn, pairingRejectedReason)
	if n := len(wsHub.ListDevices()); n != 0 {
		t.Fatalf("expected no device registered, got %d", n)
	}
}

func TestSDKHandshakeRejectsTrafficBeforeProof(t *testing.T) {
	wsHub, url := newPairingTestHub(t, "paired-key", false)

	conn := dial(t, url+"?cnonce=c-1")
	readChallenge(t, conn)
	send(t, conn, model.EventDeviceHello, model.DeviceInfo{ID: "dev-1"})

	expectPairingClose(t, conn, pairingRejectedReason)
	if n := len(wsHub.ListDevices()); n != 0 {
		t.Fatalf("expected no device registered, got %d", n)
	}
}

func TestSDKWithoutHandshake(t *testing.T) {
	_, strictURL := newPairingTestHub(t, "paired-key", false)
	expectPairingClose(t, dial(t, strictURL), pairingRequiredReason)

	lenientHub, lenientURL := newPairingTestHub(t, "paired-key", true)
	conn := dial(t, lenientURL)
	send(t, conn, model.EventDeviceHello, model.DeviceInfo{ID: "legacy-dev"})
	waitFor(t, func() bool { return len(lenientHub.ListDevices()) == 1 })
}

// --- helpers ---

func mustRules(t *testing.T) *rules.Engine {
	t.Helper()
	engine, err := rules.NewEngine("")
	if err != nil {
		t.Fatalf("NewEngine: %v", err)
	}
	return engine
}

func newPairingTestHub(t *testing.T, key string, allowUnpaired bool) (*WSHub, string) {
	t.Helper()
	wsHub := NewWSHub(store.NewRingBuffer(10), mustRules(t))
	wsHub.ConfigurePairing(key, allowUnpaired)
	server := httptest.NewServer(http.HandlerFunc(wsHub.HandleSDKIngest))
	t.Cleanup(server.Close)
	return wsHub, "ws" + strings.TrimPrefix(server.URL, "http") + "/ws/sdk-ingest"
}

func dial(t *testing.T, url string) *websocket.Conn {
	t.Helper()
	conn, _, err := websocket.DefaultDialer.Dial(url, nil)
	if err != nil {
		t.Fatalf("dial %s: %v", url, err)
	}
	t.Cleanup(func() { _ = conn.Close() })
	_ = conn.SetReadDeadline(time.Now().Add(3 * time.Second))
	return conn
}

func readChallenge(t *testing.T, conn *websocket.Conn) model.AuthChallengePayload {
	t.Helper()
	var msg model.WSMessage
	if err := conn.ReadJSON(&msg); err != nil {
		t.Fatalf("read challenge: %v", err)
	}
	if msg.Type != model.EventAuthChallenge {
		t.Fatalf("expected AUTH_CHALLENGE first, got %s", msg.Type)
	}
	var challenge model.AuthChallengePayload
	if err := json.Unmarshal(msg.Payload, &challenge); err != nil || challenge.HubNonce == "" {
		t.Fatalf("bad challenge payload: %s (%v)", msg.Payload, err)
	}
	return challenge
}

func send(t *testing.T, conn *websocket.Conn, msgType string, payload any) {
	t.Helper()
	raw, err := marshalEnvelope(msgType, payload)
	if err != nil {
		t.Fatalf("marshal: %v", err)
	}
	if err := conn.WriteMessage(websocket.TextMessage, raw); err != nil {
		t.Fatalf("write %s: %v", msgType, err)
	}
}

func expectPairingClose(t *testing.T, conn *websocket.Conn, reason string) {
	t.Helper()
	for {
		_, _, err := conn.ReadMessage()
		if err == nil {
			continue
		}
		closeErr, ok := err.(*websocket.CloseError)
		if !ok || closeErr.Code != pairingCloseCode || closeErr.Text != reason {
			t.Fatalf("expected close %d %q, got %v", pairingCloseCode, reason, err)
		}
		return
	}
}

func waitFor(t *testing.T, cond func() bool) {
	t.Helper()
	deadline := time.Now().Add(3 * time.Second)
	for !cond() {
		if time.Now().After(deadline) {
			t.Fatalf("condition not met in time")
		}
		time.Sleep(10 * time.Millisecond)
	}
}
