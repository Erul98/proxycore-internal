//go:build windows

package osadapter

import (
	"fmt"
	"os/exec"
	"strings"
	"syscall"

	"golang.org/x/sys/windows/registry"
)

const (
	winInternetSettingsPath = `Software\Microsoft\Windows\CurrentVersion\Internet Settings`
	internetOptionRefresh   = 37
	internetOptionChanged   = 39
)

var (
	wininetDLL            = syscall.NewLazyDLL("wininet.dll")
	procInternetSetOption = wininetDLL.NewProc("InternetSetOptionW")
)

type windowsAdapter struct{}

func newPlatformAdapter() OSAdapter {
	return &windowsAdapter{}
}

func (a *windowsAdapter) OSName() string {
	return "windows"
}

func (a *windowsAdapter) IsSandboxed() bool {
	return false
}

func (a *windowsAdapter) EnableSystemProxy(host string, port int) error {
	key, err := registry.OpenKey(registry.CURRENT_USER, winInternetSettingsPath, registry.SET_VALUE)
	if err != nil {
		return fmt.Errorf("open Internet Settings registry key: %w", err)
	}
	defer key.Close()

	server := fmt.Sprintf("%s:%d", host, port)
	if err := key.SetDWordValue("ProxyEnable", 1); err != nil {
		return fmt.Errorf("set ProxyEnable: %w", err)
	}
	if err := key.SetStringValue("ProxyServer", server); err != nil {
		return fmt.Errorf("set ProxyServer: %w", err)
	}
	if err := key.SetStringValue("ProxyOverride", "<local>"); err != nil {
		return fmt.Errorf("set ProxyOverride: %w", err)
	}

	notifyWinINetRefresh()
	return nil
}

func (a *windowsAdapter) DisableSystemProxy() error {
	key, err := registry.OpenKey(registry.CURRENT_USER, winInternetSettingsPath, registry.SET_VALUE)
	if err != nil {
		return fmt.Errorf("open Internet Settings registry key: %w", err)
	}
	defer key.Close()

	if err := key.SetDWordValue("ProxyEnable", 0); err != nil {
		return fmt.Errorf("disable ProxyEnable: %w", err)
	}

	notifyWinINetRefresh()
	return nil
}

func (a *windowsAdapter) IsSystemProxyEnabled(host string, port int) bool {
	key, err := registry.OpenKey(registry.CURRENT_USER, winInternetSettingsPath, registry.QUERY_VALUE)
	if err != nil {
		return false
	}
	defer key.Close()

	enabled, _, err := key.GetIntegerValue("ProxyEnable")
	if err != nil || enabled != 1 {
		return false
	}
	server, _, err := key.GetStringValue("ProxyServer")
	if err != nil {
		return false
	}
	return strings.Contains(server, fmt.Sprintf("%s:%d", host, port))
}

func (a *windowsAdapter) InstallRootCA(certPath string) error {
	out, err := exec.Command("certutil", "-addstore", "-user", "Root", certPath).CombinedOutput()
	if err != nil {
		return fmt.Errorf("certutil failed: %w (%s)", err, strings.TrimSpace(string(out)))
	}
	return nil
}

func (a *windowsAdapter) IsRootCAInstalled(_ string) bool {
	out, err := exec.Command("certutil", "-user", "-store", "Root", "ProxyCore Internal Root CA").CombinedOutput()
	if err != nil {
		return false
	}
	return strings.Contains(string(out), "ProxyCore Internal Root CA")
}

func (a *windowsAdapter) GetLocalLANIP() string {
	return DetectLANIP()
}

func (a *windowsAdapter) OpenBrowser(url string) error {
	return exec.Command("rundll32", "url.dll,FileProtocolHandler", url).Start()
}

func notifyWinINetRefresh() {
	_, _, _ = procInternetSetOption.Call(0, internetOptionChanged, 0, 0)
	_, _, _ = procInternetSetOption.Call(0, internetOptionRefresh, 0, 0)
}
