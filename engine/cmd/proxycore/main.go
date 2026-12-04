package main

import (
	"context"
	"errors"
	"flag"
	"fmt"
	"log"
	"net/http"
	"os"
	"os/signal"
	"path/filepath"
	"strconv"
	"strings"
	"syscall"
	"time"

	"github.com/company/proxycore-internal/engine/internal/discovery"
	"github.com/company/proxycore-internal/engine/internal/hub"
	"github.com/company/proxycore-internal/engine/internal/osadapter"
	"github.com/company/proxycore-internal/engine/internal/proxy"
	"github.com/company/proxycore-internal/engine/internal/rules"
	"github.com/company/proxycore-internal/engine/internal/store"
	"github.com/company/proxycore-internal/engine/internal/webui"
)

func main() {
	defaultHubPort := envInt("PROXYCORE_PORT", 8081)
	defaultProxyPort := envInt("PROXYCORE_PROXY_PORT", 8888)
	defaultMaxFlows := envInt("PROXYCORE_MAX_FLOWS", store.DefaultMaxFlows)
	defaultNoBrowser := os.Getenv("PROXYCORE_NO_BROWSER") == "true"
	defaultDataDir := os.Getenv("PROXYCORE_DATA_DIR")
	defaultAllowUnpaired := os.Getenv("PROXYCORE_ALLOW_UNPAIRED") == "true"

	hubPort := flag.Int("port", defaultHubPort, "HTTP/WS/UI Hub listen port (0.0.0.0:8081)")
	proxyPort := flag.Int("proxy-port", defaultProxyPort, "Fallback MITM HTTP/HTTPS proxy port (0.0.0.0:8888)")
	maxFlows := flag.Int("max-flows", defaultMaxFlows, "Maximum flows retained in RingBuffer")
	noBrowser := flag.Bool("no-browser", defaultNoBrowser, "Disable opening Desktop UI in browser on startup")
	dataDir := flag.String("data-dir", defaultDataDir, "Directory for ca.crt, ca.key, and rules.json (default ~/.proxycore)")
	allowUnpaired := flag.Bool("allow-unpaired", defaultAllowUnpaired, "Also accept SDKs without pairing support that skip the handshake (sends their traffic unauthenticated)")
	flag.Parse()

	adapter := osadapter.New()

	resolvedDataDir, err := resolveDataDir(*dataDir)
	if err != nil {
		log.Fatalf("[Boot] Failed to resolve data directory: %v", err)
	}

	// 1. Ensure Root CA exists in <resolvedDataDir>/ca.crt & ca.key.
	caCert, certPath, _, err := proxy.EnsureRootCAInDir(resolvedDataDir)
	if err != nil {
		log.Fatalf("[Boot] Failed to initialize Root CA: %v", err)
	}

	// 2. Initialize RingBuffer and Map Local RuleEngine.
	ring := store.NewRingBuffer(*maxFlows)
	rulesPath := filepath.Join(resolvedDataDir, "rules.json")
	ruleEngine, err := rules.NewEngine(rulesPath)
	if err != nil {
		log.Fatalf("[Boot] Failed to initialize Rules Engine: %v", err)
	}

	// 3. Initialize Dual WebSocket Hub + REST API + Embedded WebUI.
	wsHub := hub.NewWSHub(ring, ruleEngine)
	pairingKey, err := hub.LoadOrCreatePairingKey(resolvedDataDir)
	if err != nil {
		log.Fatalf("[Boot] Failed to initialize pairing key: %v", err)
	}
	wsHub.ConfigurePairing(pairingKey, *allowUnpaired)
	restServer := hub.NewRESTServer(wsHub, ring, ruleEngine, adapter, *hubPort, *proxyPort, certPath)

	mux := http.NewServeMux()
	restServer.RegisterRoutes(mux, webui.Handler())

	httpServer := &http.Server{
		Addr:    fmt.Sprintf("0.0.0.0:%d", *hubPort),
		Handler: hub.WithCORS(hub.LocalOnly(mux)),
	}

	// 4. Start Fallback MITM Proxy (0.0.0.0:8888).
	mitm := proxy.NewMITMServer(fmt.Sprintf("0.0.0.0:%d", *proxyPort), caCert, certPath, ruleEngine, wsHub)
	if err := mitm.Start(); err != nil {
		log.Fatalf("[Boot] Failed to start MITM proxy: %v", err)
	}

	// 5. Advertise _proxycore._tcp over LAN mDNS.
	mdnsAdv, err := discovery.StartMDNS(hub.EngineVersion, *hubPort, *proxyPort, adapter.OSName())
	if err != nil {
		log.Printf("[mDNS] Warning: %v (continuing without mDNS)", err)
	}

	// 6. Start HTTP/WS Hub server.
	go func() {
		if err := httpServer.ListenAndServe(); err != nil && !errors.Is(err, http.ErrServerClosed) {
			log.Fatalf("[Hub] HTTP server failed: %v", err)
		}
	}()

	lanIP := adapter.GetLocalLANIP()
	localUIURL := fmt.Sprintf("http://127.0.0.1:%d", *hubPort)
	log.Printf("====================================================")
	log.Printf(" ProxyCore Hybrid v%s (%s/%s)", hub.EngineVersion, adapter.OSName(), osadapter.Arch())
	log.Printf(" Desktop UI  : %s", localUIURL)
	log.Printf(" SDK WS URL  : ws://%s:%d/ws/sdk-ingest", lanIP, *hubPort)
	log.Printf(" SDK Pairing : scan the QR code in Connect & Certs (unpaired SDKs allowed: %v)", *allowUnpaired)
	log.Printf(" MITM Proxy  : %s:%d", lanIP, *proxyPort)
	log.Printf(" Data Dir    : %s", resolvedDataDir)
	log.Printf(" Sandboxed   : %v", adapter.IsSandboxed())
	log.Printf(" Root CA     : %s", certPath)
	log.Printf("====================================================")

	if !*noBrowser {
		if err := adapter.OpenBrowser(localUIURL); err != nil {
			log.Printf("[Boot] Could not open browser automatically: %v", err)
		}
	}

	// 7. Wait for SIGINT/SIGTERM and gracefully shut down.
	sigCh := make(chan os.Signal, 1)
	signal.Notify(sigCh, syscall.SIGINT, syscall.SIGTERM)
	<-sigCh
	log.Println("[Shutdown] Stopping ProxyCore Hub...")

	if !adapter.IsSandboxed() && adapter.IsSystemProxyEnabled("127.0.0.1", *proxyPort) {
		if err := adapter.DisableSystemProxy(); err != nil {
			log.Printf("[Shutdown] Warning disabling system proxy: %v", err)
		}
	}

	ctx, cancel := context.WithTimeout(context.Background(), 5*time.Second)
	defer cancel()

	if mdnsAdv != nil {
		mdnsAdv.Stop()
	}
	_ = mitm.Stop(ctx)
	_ = httpServer.Shutdown(ctx)
	log.Println("[Shutdown] Clean exit.")
}

func envInt(key string, fallback int) int {
	val := os.Getenv(key)
	if val == "" {
		return fallback
	}
	parsed, err := strconv.Atoi(val)
	if err != nil || parsed <= 0 {
		return fallback
	}
	return parsed
}

func resolveDataDir(raw string) (string, error) {
	trimmed := strings.TrimSpace(raw)
	if trimmed == "" {
		homeDir, err := os.UserHomeDir()
		if err != nil {
			return "", fmt.Errorf("resolve home directory: %w", err)
		}
		return filepath.Join(homeDir, ".proxycore"), nil
	}
	if trimmed == "~" || strings.HasPrefix(trimmed, "~/") {
		homeDir, err := os.UserHomeDir()
		if err != nil {
			return "", fmt.Errorf("resolve home directory: %w", err)
		}
		if trimmed == "~" {
			return homeDir, nil
		}
		return filepath.Join(homeDir, trimmed[2:]), nil
	}
	return filepath.Clean(trimmed), nil
}
