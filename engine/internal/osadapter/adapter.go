package osadapter

import (
	"net"
	"runtime"
)

// OSAdapter abstracts OS-specific system proxy, Root CA trust, and browser launching.
type OSAdapter interface {
	OSName() string
	IsSandboxed() bool
	EnableSystemProxy(host string, port int) error
	DisableSystemProxy() error
	IsSystemProxyEnabled(host string, port int) bool
	InstallRootCA(certPath string) error
	IsRootCAInstalled(certPath string) bool
	GetLocalLANIP() string
	OpenBrowser(url string) error
}

// New returns the platform-specific OSAdapter implementation.
func New() OSAdapter {
	return newPlatformAdapter()
}

// DetectLANIP returns the preferred non-loopback IPv4 LAN address.
func DetectLANIP() string {
	// Dial UDP to determine the default outbound interface without sending packets.
	if conn, err := net.Dial("udp4", "8.8.8.8:80"); err == nil {
		defer conn.Close()
		if addr, ok := conn.LocalAddr().(*net.UDPAddr); ok && addr.IP != nil {
			if ip4 := addr.IP.To4(); ip4 != nil && !ip4.IsLoopback() {
				return ip4.String()
			}
		}
	}

	ifaces, err := net.Interfaces()
	if err != nil {
		return "127.0.0.1"
	}
	for _, iface := range ifaces {
		if iface.Flags&net.FlagUp == 0 || iface.Flags&net.FlagLoopback != 0 {
			continue
		}
		addrs, err := iface.Addrs()
		if err != nil {
			continue
		}
		for _, a := range addrs {
			var ip net.IP
			switch v := a.(type) {
			case *net.IPNet:
				ip = v.IP
			case *net.IPAddr:
				ip = v.IP
			}
			if ip == nil || ip.IsLoopback() {
				continue
			}
			if ip4 := ip.To4(); ip4 != nil {
				return ip4.String()
			}
		}
	}
	return "127.0.0.1"
}

// Arch returns the normalized Go CPU architecture string.
func Arch() string {
	return runtime.GOARCH
}
