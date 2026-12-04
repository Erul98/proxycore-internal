import React, { useEffect } from "react";
import { CheckCircle2, Copy, Download, QrCode, ShieldCheck, X } from "lucide-react";
import { QRCodeSVG } from "qrcode.react";
import { useOSPlatform } from "../../hooks/useOSPlatform";
import { useProxyStore } from "../../store/useProxyStore";

export const ConnectCertModal: React.FC = () => {
  const { isMac } = useOSPlatform();
  const {
    isConnectModalOpen,
    openConnectModal,
    systemInfo,
    installRootCert,
    toggleSystemProxy,
    showToast,
  } = useProxyStore();

  useEffect(() => {
    if (!isConnectModalOpen) return;
    const onKeyDown = (e: KeyboardEvent) => {
      if (e.key === "Escape") {
        openConnectModal(false);
      }
    };
    window.addEventListener("keydown", onKeyDown);
    return () => window.removeEventListener("keydown", onKeyDown);
  }, [isConnectModalOpen, openConnectModal]);

  if (!isConnectModalOpen) return null;

  const isWin = !isMac;
  const wsUrl = systemInfo?.wsUrl ?? "ws://127.0.0.1:8081/ws/sdk-ingest";
  // The QR / copied URL carries the pairing key (`?pk=`); the SDK stores it and only streams to this Hub.
  const pairingUrl = systemInfo?.pairingUrl || wsUrl;
  const pairingRequired = Boolean(systemInfo?.pairingRequired);
  const proxyPort = systemInfo?.proxyPort ?? 8888;
  const proxyActive = systemInfo?.systemProxyEnabled ?? false;
  const isSandboxed = Boolean(systemInfo?.sandboxed);
  const certPath = systemInfo?.certPath || "~/.proxycore/ca.crt";
  const escapedCertPath = certPath.replace(/(["\\$`])/g, "\\$1");

  const copyText = (text: string, label: string) => {
    void navigator.clipboard.writeText(text);
    showToast(`Copied ${label} to clipboard`, "success");
  };

  const macCommands = `networksetup -setwebproxy "Wi-Fi" 127.0.0.1 ${proxyPort}\nnetworksetup -setsecurewebproxy "Wi-Fi" 127.0.0.1 ${proxyPort}\nsudo security add-trusted-cert -d -r trustRoot -k /Library/Keychains/System.keychain "${escapedCertPath}"`;
  const winCertCmd = `certutil -addstore -user Root "%USERPROFILE%\\.proxycore\\ca.crt"`;

  return (
    <div
      role="dialog"
      aria-modal="true"
      aria-labelledby="connect-cert-modal-title"
      onClick={(e) => {
        if (e.target === e.currentTarget) openConnectModal(false);
      }}
      className="fixed inset-0 z-50 flex items-center justify-center bg-black/75 p-4 backdrop-blur-xs"
    >
      <div className="w-full max-w-xl overflow-hidden rounded-xl border border-slate-700 bg-slate-900 shadow-2xl">
        <div className="flex items-center justify-between border-b border-slate-800 px-4 py-3">
          <div className="flex items-center gap-2">
            {isWin ? (
              <QrCode className="h-4 w-4 text-sky-400" />
            ) : (
              <ShieldCheck className="h-4 w-4 text-emerald-400" />
            )}
            <h3 id="connect-cert-modal-title" className="text-sm font-semibold text-white">
              Connect &amp; Certs ({isWin ? "Windows 11" : "macOS"})
            </h3>
          </div>
          <button
            type="button"
            onClick={() => openConnectModal(false)}
            aria-label="Close Connect & Certs modal"
            className="rounded p-1.5 text-slate-400 hover:bg-slate-800 hover:text-white"
          >
            <X className="h-4 w-4" />
          </button>
        </div>

        <div className="max-h-[82vh] space-y-4 overflow-y-auto p-4 text-xs">
          {/* LAN IP + QR Code Fallback */}
          <div
            className={`flex flex-col items-center gap-4 rounded-xl border p-3.5 sm:flex-row ${isWin ? "border-sky-500/40 bg-sky-500/10" : "border-slate-800 bg-slate-950"
              }`}
          >
            <div className="shrink-0 rounded-lg bg-white p-2 shadow">
              <QRCodeSVG value={pairingUrl} size={96} />
            </div>

            <div className="min-w-0 space-y-1.5">
              <div className="flex flex-wrap items-center gap-2">
                <span className="font-semibold text-white">Pair Mobile SDK</span>
                {isWin && (
                  <span className="rounded border border-amber-500/40 bg-amber-500/20 px-1.5 py-0.5 font-mono text-[10px] text-amber-300">
                    Recommended on Windows 11
                  </span>
                )}
              </div>
              <p className="text-[11px] text-slate-300">
                {pairingRequired
                  ? "Scan this QR once per device (Shake Inspector → Scan QR). It pairs the app with this Hub; after that Bonjour auto-discovery reconnects on its own."
                  : isWin
                    ? "Corporate Wi-Fi or Windows Defender Firewall often blocks mDNS/Bonjour (UDP :5353). Scan this QR from Mobile SDK to connect directly:"
                    : "If Bonjour auto-discovery (_proxycore._tcp) is unavailable, scan or paste this URI in Mobile SDK:"}
              </p>
              <div className="flex items-center gap-2 rounded border border-slate-800 bg-slate-950 px-2.5 py-1.5 font-mono text-[11px] text-cyan-300">
                <span className="truncate">{wsUrl}</span>
                <button
                  type="button"
                  onClick={() => copyText(pairingUrl, "Pairing URL")}
                  className="shrink-0 text-slate-400 hover:text-white"
                  title="Copy pairing URL (includes the pairing key)"
                >
                  <Copy className="h-3.5 w-3.5" />
                </button>
              </div>
            </div>
          </div>

          {/* OS-Specific 1-Click MITM Fallback Controls */}
          {isWin ? (
            <div className="space-y-3">
              <div className="space-y-1.5">
                <div className="flex items-center justify-between gap-2">
                  <span className="flex items-center gap-2 font-semibold text-white">
                    1. Trust Root CA (Windows User Store)
                    <span className="rounded border border-emerald-500/30 bg-emerald-500/15 px-1.5 py-0.5 font-mono text-[10px] text-emerald-300">
                      No Admin / UAC Required
                    </span>
                  </span>
                  <div className="flex items-center gap-1.5">
                    <button
                      type="button"
                      onClick={() => void installRootCert()}
                      className="flex items-center gap-1 rounded bg-sky-600 px-2 py-0.5 text-[10.5px] font-medium text-white hover:bg-sky-500"
                    >
                      <CheckCircle2 className="h-3 w-3" />
                      {systemInfo?.certInstalled ? "Re-Install" : "Install Now"}
                    </button>
                    <button
                      type="button"
                      onClick={() => copyText(winCertCmd, "certutil command")}
                      className="flex items-center gap-1 rounded border border-slate-800 bg-slate-950 px-2 py-0.5 text-slate-300 hover:text-white"
                    >
                      <Copy className="h-3 w-3" /> Copy
                    </button>
                  </div>
                </div>
                <pre className="overflow-x-auto rounded-lg border border-slate-800 bg-slate-950 p-2.5 font-mono text-[11px] text-emerald-300">
                  {winCertCmd}
                </pre>
              </div>

              <div className="flex items-center justify-between rounded-lg border border-slate-800 bg-slate-950 p-3">
                <div>
                  <div className="font-semibold text-white">
                    2. WinINet Registry System Proxy (:{proxyPort})
                  </div>
                  <div className="font-mono text-[10.5px] text-slate-400">
                    HKCU\Software\Microsoft\Windows\CurrentVersion\Internet Settings
                  </div>
                </div>
                <button
                  type="button"
                  onClick={() => void toggleSystemProxy()}
                  className={`flex h-5.5 w-10 shrink-0 items-center rounded-full p-0.5 transition-colors ${proxyActive ? "justify-end bg-sky-500" : "justify-start bg-slate-700"
                    }`}
                >
                  <div className="h-4.5 w-4.5 rounded-full bg-white shadow" />
                </button>
              </div>
            </div>
          ) : (
            <div className="space-y-3">
              <div className="flex flex-wrap items-center justify-between gap-2">
                <div className="flex flex-wrap items-center gap-2">
                  <span className="font-semibold text-white">
                    macOS MITM Fallback (System Proxy + Keychain)
                  </span>
                  {isSandboxed && (
                    <span className="rounded border border-amber-500/40 bg-amber-500/20 px-1.5 py-0.5 font-mono text-[10px] text-amber-300">
                      App Sandbox (TestFlight)
                    </span>
                  )}
                </div>
                <div className="flex items-center gap-1.5">
                  {!isSandboxed && (
                    <button
                      type="button"
                      onClick={() => void installRootCert()}
                      className="flex items-center gap-1 rounded bg-emerald-600 px-2.5 py-1 text-[10.5px] font-medium text-white hover:bg-emerald-500"
                    >
                      <CheckCircle2 className="h-3 w-3" />
                      {systemInfo?.certInstalled ? "CA Trusted" : "Install Root CA"}
                    </button>
                  )}
                  <button
                    type="button"
                    onClick={() => copyText(macCommands, "macOS MITM commands")}
                    className="flex items-center gap-1 rounded border border-slate-800 bg-slate-950 px-2 py-1 text-slate-300 hover:text-white"
                  >
                    <Copy className="h-3 w-3" /> Copy
                  </button>
                </div>
              </div>
              {!isSandboxed && (
                <div className="flex items-center justify-between rounded-lg border border-slate-800 bg-slate-950 p-3">
                  <div>
                    <div className="font-semibold text-white">
                      System Proxy (:{proxyPort})
                    </div>
                    <div className="font-mono text-[10.5px] text-slate-400">
                      networksetup -setwebproxy / -setsecurewebproxy (&quot;Wi-Fi&quot;)
                    </div>
                  </div>
                  <button
                    type="button"
                    role="switch"
                    aria-checked={proxyActive}
                    aria-label="Toggle macOS System Proxy"
                    onClick={() => void toggleSystemProxy()}
                    className={`flex h-5.5 w-10 shrink-0 items-center rounded-full p-0.5 transition-colors ${
                      proxyActive ? "justify-end bg-emerald-500" : "justify-start bg-slate-700"
                    }`}
                  >
                    <div className="h-4.5 w-4.5 rounded-full bg-white shadow" />
                  </button>
                </div>
              )}
              {isSandboxed && (
                <p className="rounded-lg border border-amber-500/30 bg-amber-500/10 px-3 py-2 text-[11px] leading-relaxed text-amber-200">
                  Zero-Cert Mobile SDK works directly without MITM or Keychain changes. WebView MITM
                  requires trusting <span className="font-mono">ca.crt</span> once via Terminal
                  below or using the Direct <span className="font-mono">.dmg</span> build (macOS App
                  Sandbox blocks modifying System Keychain).
                </p>
              )}
              <pre className="overflow-x-auto rounded-lg border border-slate-800 bg-slate-950 p-2.5 font-mono text-[10.5px] leading-relaxed text-emerald-300">
                {macCommands}
              </pre>
            </div>
          )}

          <div className="flex items-center justify-between border-t border-slate-800 pt-3">
            <span className="font-mono text-[10.5px] text-slate-400">
              CA Status:{" "}
              <span className={systemInfo?.certInstalled ? "text-emerald-400" : "text-amber-400"}>
                {systemInfo?.certInstalled ? "Trusted" : "Not detected"}
              </span>
            </span>
            <a
              href="/api/cert"
              download="proxycore-ca.crt"
              className="flex items-center gap-1.5 rounded border border-slate-700 bg-slate-950 px-2.5 py-1 text-[11px] font-medium text-slate-200 hover:bg-slate-800"
            >
              <Download className="h-3 w-3" />
              Download ca.crt
            </a>
          </div>
        </div>
      </div>
    </div>
  );
};
