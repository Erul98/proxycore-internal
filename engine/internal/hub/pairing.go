package hub

import (
	"crypto/hmac"
	"crypto/rand"
	"crypto/sha256"
	"encoding/hex"
	"errors"
	"fmt"
	"net"
	"net/http"
	"net/url"
	"os"
	"path/filepath"
	"strings"
)

// Pairing between the Hub and mobile SDKs (specs/02-api-contract.md, "SDK pairing handshake").
//
// The Hub keeps one pairing key in <dataDir>/pairing.key and shows it only to the local Desktop UI,
// inside the QR / pairing URL (`?pk=<key>`). The key itself never crosses the network: on every
// /ws/sdk-ingest connection the Hub proves it holds the key first (HMAC over both nonces), so an SDK
// sends nothing to a host that merely advertises `_proxycore._tcp`; then the SDK proves it too.

const (
	pairingKeyFile        = "pairing.key"
	pairingKeyQueryName   = "pk"
	clientNonceQueryName  = "cnonce"
	hubProofLabel         = "proxycore-hub"
	sdkProofLabel         = "proxycore-sdk"
	pairingCloseCode      = 4401
	pairingRequiredReason = "pairing required"
	pairingRejectedReason = "pairing rejected"
)

// LoadOrCreatePairingKey returns the pairing key stored in dataDir, creating a random one (0600) if missing.
func LoadOrCreatePairingKey(dataDir string) (string, error) {
	path := filepath.Join(dataDir, pairingKeyFile)
	if raw, err := os.ReadFile(path); err == nil {
		if key := strings.TrimSpace(string(raw)); key != "" {
			return key, nil
		}
	} else if !errors.Is(err, os.ErrNotExist) {
		return "", fmt.Errorf("read %s: %w", path, err)
	}

	key, err := randomHex(16)
	if err != nil {
		return "", err
	}
	if err := os.MkdirAll(dataDir, 0o700); err != nil {
		return "", fmt.Errorf("create %s: %w", dataDir, err)
	}
	if err := os.WriteFile(path, []byte(key+"\n"), 0o600); err != nil {
		return "", fmt.Errorf("write %s: %w", path, err)
	}
	return key, nil
}

// PairingURL appends the pairing key to the SDK WebSocket URL shown in the Desktop QR code.
func PairingURL(wsURL, key string) string {
	if key == "" {
		return wsURL
	}
	return wsURL + "?" + pairingKeyQueryName + "=" + url.QueryEscape(key)
}

func hubProof(key, clientNonce, hubNonce string) string {
	return pairingProof(hubProofLabel, key, clientNonce, hubNonce)
}

func sdkProof(key, clientNonce, hubNonce string) string {
	return pairingProof(sdkProofLabel, key, clientNonce, hubNonce)
}

func pairingProof(label, key, clientNonce, hubNonce string) string {
	mac := hmac.New(sha256.New, []byte(key))
	mac.Write([]byte(label + "|" + clientNonce + "|" + hubNonce))
	return hex.EncodeToString(mac.Sum(nil))
}

func proofsMatch(a, b string) bool {
	return hmac.Equal([]byte(a), []byte(b))
}

func randomHex(n int) (string, error) {
	buf := make([]byte, n)
	if _, err := rand.Read(buf); err != nil {
		return "", fmt.Errorf("generate random bytes: %w", err)
	}
	return hex.EncodeToString(buf), nil
}

// isLoopbackRequest reports whether r comes from this machine.
func isLoopbackRequest(r *http.Request) bool {
	host, _, err := net.SplitHostPort(r.RemoteAddr)
	if err != nil {
		host = r.RemoteAddr
	}
	ip := net.ParseIP(host)
	return ip != nil && ip.IsLoopback()
}

// isLocalOrigin reports whether a browser Origin header is a page served from this machine.
// An empty Origin (non-browser client) is accepted; callers combine this with isLoopbackRequest.
func isLocalOrigin(origin string) bool {
	if origin == "" {
		return true
	}
	u, err := url.Parse(origin)
	if err != nil {
		return false
	}
	switch strings.ToLower(u.Hostname()) {
	case "127.0.0.1", "localhost", "::1":
		return true
	}
	return false
}

// publicPaths are the only routes reachable from other machines on the LAN: the SDK ingest socket
// (protected by the pairing handshake) and the MITM Root CA download for phones.
var publicPaths = map[string]bool{
	"/ws/sdk-ingest":     true,
	"/api/cert":          true,
	"/api/system/ca.crt": true,
}

// LocalOnly keeps the Desktop UI, its /ws/ui socket and the REST API (which exposes the pairing key,
// captured flows and proxy controls) to requests from this machine and from pages served by it.
// Without it any host on the LAN, or any web page open in the user's browser, could read them.
func LocalOnly(next http.Handler) http.Handler {
	return http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {
		if publicPaths[r.URL.Path] {
			next.ServeHTTP(w, r)
			return
		}
		if !isLoopbackRequest(r) || !isLocalOrigin(r.Header.Get("Origin")) {
			writeError(w, http.StatusForbidden, "ProxyCore Desktop UI and API are only available from this machine")
			return
		}
		next.ServeHTTP(w, r)
	})
}
