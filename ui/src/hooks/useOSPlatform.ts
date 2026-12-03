import { useMemo } from "react";
import { useProxyStore } from "../store/useProxyStore";

export interface OSPlatformMeta {
  isMac: boolean;
  osName: "macOS" | "Windows 11" | "Linux";
  modKey: string;
}

export function useOSPlatform(): OSPlatformMeta {
  const systemOS = useProxyStore((s) => s.systemInfo?.os);

  return useMemo(() => {
    const detected =
      systemOS ??
      (typeof navigator !== "undefined" && /Mac|iPhone|iPad/i.test(navigator.platform)
        ? "darwin"
        : typeof navigator !== "undefined" && /Win/i.test(navigator.platform)
          ? "windows"
          : "linux");

    if (detected === "darwin") {
      return { isMac: true, osName: "macOS", modKey: "⌘" };
    }
    if (detected === "windows") {
      return { isMac: false, osName: "Windows 11", modKey: "Ctrl" };
    }
    return { isMac: false, osName: "Linux", modKey: "Ctrl" };
  }, [systemOS]);
}
