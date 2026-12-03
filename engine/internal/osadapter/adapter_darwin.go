//go:build darwin

package osadapter

import (
	"errors"
	"fmt"
	"os"
	"os/exec"
	"strconv"
	"strings"
)

var errDarwinSandboxed = errors.New("disabled inside App Sandbox: run Terminal command shown in Connect & Certs instead")

type darwinAdapter struct{}

func newPlatformAdapter() OSAdapter {
	return &darwinAdapter{}
}

func (a *darwinAdapter) OSName() string {
	return "darwin"
}

func (a *darwinAdapter) IsSandboxed() bool {
	return os.Getenv("APP_SANDBOX_CONTAINER_ID") != "" ||
		strings.EqualFold(os.Getenv("PROXYCORE_SANDBOXED"), "true")
}

func (a *darwinAdapter) EnableSystemProxy(host string, port int) error {
	if a.IsSandboxed() {
		return errDarwinSandboxed
	}
	service := a.activeNetworkService()
	portStr := strconv.Itoa(port)

	commands := [][]string{
		{"networksetup", "-setwebproxy", service, host, portStr},
		{"networksetup", "-setsecurewebproxy", service, host, portStr},
		{"networksetup", "-setwebproxystate", service, "on"},
		{"networksetup", "-setsecurewebproxystate", service, "on"},
	}
	for _, args := range commands {
		if out, err := exec.Command(args[0], args[1:]...).CombinedOutput(); err != nil {
			return fmt.Errorf("%s failed: %w (%s)", strings.Join(args, " "), err, strings.TrimSpace(string(out)))
		}
	}
	return nil
}

func (a *darwinAdapter) DisableSystemProxy() error {
	if a.IsSandboxed() {
		return errDarwinSandboxed
	}
	service := a.activeNetworkService()
	commands := [][]string{
		{"networksetup", "-setwebproxystate", service, "off"},
		{"networksetup", "-setsecurewebproxystate", service, "off"},
	}
	for _, args := range commands {
		if out, err := exec.Command(args[0], args[1:]...).CombinedOutput(); err != nil {
			return fmt.Errorf("%s failed: %w (%s)", strings.Join(args, " "), err, strings.TrimSpace(string(out)))
		}
	}
	return nil
}

func (a *darwinAdapter) IsSystemProxyEnabled(host string, port int) bool {
	if a.IsSandboxed() {
		return false
	}
	service := a.activeNetworkService()
	out, err := exec.Command("networksetup", "-getwebproxy", service).CombinedOutput()
	if err != nil {
		return false
	}
	text := string(out)
	return strings.Contains(text, "Enabled: Yes") &&
		strings.Contains(text, fmt.Sprintf("Server: %s", host)) &&
		strings.Contains(text, fmt.Sprintf("Port: %d", port))
}

func (a *darwinAdapter) InstallRootCA(certPath string) error {
	if a.IsSandboxed() {
		return errDarwinSandboxed
	}
	cmd := exec.Command("security", "add-trusted-cert", "-r", "trustRoot", "-k", "login.keychain-db", certPath)
	if out, err := cmd.CombinedOutput(); err != nil {
		return fmt.Errorf("security add-trusted-cert failed: %w (%s)", err, strings.TrimSpace(string(out)))
	}
	return nil
}

func (a *darwinAdapter) IsRootCAInstalled(_ string) bool {
	if a.IsSandboxed() {
		return false
	}
	out, err := exec.Command("security", "find-certificate", "-c", "ProxyCore Internal Root CA").CombinedOutput()
	if err != nil {
		return false
	}
	return strings.Contains(string(out), "ProxyCore Internal Root CA")
}

func (a *darwinAdapter) GetLocalLANIP() string {
	return DetectLANIP()
}

func (a *darwinAdapter) OpenBrowser(url string) error {
	return exec.Command("open", url).Start()
}

func (a *darwinAdapter) activeNetworkService() string {
	out, err := exec.Command("networksetup", "-listallnetworkservices").CombinedOutput()
	if err == nil {
		lines := strings.Split(string(out), "\n")
		candidates := []string{}
		for _, line := range lines {
			line = strings.TrimSpace(line)
			if line == "" || strings.HasPrefix(line, "An asterisk") || strings.HasPrefix(line, "*") {
				continue
			}
			candidates = append(candidates, line)
		}
		for _, preferred := range []string{"Wi-Fi", "Ethernet", "USB 10/100/1000 LAN"} {
			for _, c := range candidates {
				if strings.EqualFold(c, preferred) {
					return c
				}
			}
		}
		if len(candidates) > 0 {
			return candidates[0]
		}
	}
	return "Wi-Fi"
}
