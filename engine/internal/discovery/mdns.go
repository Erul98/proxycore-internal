package discovery

import (
	"fmt"
	"log"
	"os"

	"github.com/grandcat/zeroconf"
)

const ServiceType = "_proxycore._tcp"

// Advertiser publishes the ProxyCore Hub on LAN via mDNS/Bonjour.
type Advertiser struct {
	server *zeroconf.Server
}

// StartMDNS registers `_proxycore._tcp` on `local.` with canonical TXT records.
func StartMDNS(version string, hubPort, proxyPort int, osName string) (*Advertiser, error) {
	hostname, err := os.Hostname()
	if err != nil || hostname == "" {
		hostname = "proxycore-hub"
	}

	instanceName := fmt.Sprintf("ProxyCore (%s)", hostname)
	txtRecords := []string{
		fmt.Sprintf("version=%s", version),
		fmt.Sprintf("ws_port=%d", hubPort),
		fmt.Sprintf("proxy_port=%d", proxyPort),
		fmt.Sprintf("os=%s", osName),
	}

	server, err := zeroconf.Register(
		instanceName,
		ServiceType,
		"local.",
		hubPort,
		txtRecords,
		nil,
	)
	if err != nil {
		return nil, fmt.Errorf("failed to advertise mDNS service %s: %w", ServiceType, err)
	}

	log.Printf("[mDNS] Advertising %s as %q on port %d (%v)", ServiceType, instanceName, hubPort, txtRecords)
	return &Advertiser{server: server}, nil
}

// Stop shuts down the mDNS responder.
func (a *Advertiser) Stop() {
	if a != nil && a.server != nil {
		a.server.Shutdown()
	}
}
