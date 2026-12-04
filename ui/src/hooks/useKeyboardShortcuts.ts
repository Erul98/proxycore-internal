import { useEffect } from "react";
import type { RefObject } from "react";
import { filterFlows, useProxyStore } from "../store/useProxyStore";
import { generateCurlCommand } from "../utils/curlGenerator";
import { formatJiraBugReport } from "../utils/jiraFormatter";

function isEditableTarget(target: EventTarget | null): boolean {
  const el = target as HTMLElement | null;
  if (!el) return false;
  const tag = el.tagName?.toLowerCase();
  return tag === "input" || tag === "textarea" || tag === "select" || el.isContentEditable;
}

export function useKeyboardShortcuts(searchInputRef: RefObject<HTMLInputElement | null>) {
  useEffect(() => {
    const onKeyDown = (e: KeyboardEvent) => {
      const mod = e.metaKey || e.ctrlKey;
      const key = e.key.toLowerCase();
      const state = useProxyStore.getState();
      const anyModalOpen = state.isConnectModalOpen || state.isMapLocalModalOpen;

      if (key === "escape") {
        if (state.isConnectModalOpen) state.openConnectModal(false);
        if (state.isMapLocalModalOpen) state.openMapLocalModal(false);
        return;
      }

      // Cmd/Ctrl + F -> Focus search bar (allowed even inside inputs unless modal is open)
      if (mod && !e.shiftKey && !e.altKey && key === "f") {
        if (anyModalOpen) return;
        e.preventDefault();
        searchInputRef.current?.focus();
        searchInputRef.current?.select();
        return;
      }

      if (isEditableTarget(e.target) || anyModalOpen) {
        return;
      }

      // ArrowUp / ArrowDown -> Navigate visible flows
      if (!mod && !e.shiftKey && !e.altKey && (e.key === "ArrowUp" || e.key === "ArrowDown")) {
        const visibleFlows = filterFlows({
          flows: state.flows,
          pinnedDomains: state.pinnedDomains,
          pinnedOnly: state.pinnedOnly,
          selectedDeviceId: state.selectedDeviceId,
          selectedDomain: state.selectedDomain,
          searchQuery: state.searchQuery,
          methodFilter: state.methodFilter,
          statusFilter: state.statusFilter,
        });
        if (visibleFlows.length === 0) return;

        e.preventDefault();
        const currentIdx = visibleFlows.findIndex((f) => f.id === state.selectedFlowId);
        const nextIdx =
          e.key === "ArrowDown"
            ? currentIdx === -1
              ? 0
              : Math.min(currentIdx + 1, visibleFlows.length - 1)
            : currentIdx === -1
              ? 0
              : Math.max(currentIdx - 1, 0);

        state.selectFlow(visibleFlows[nextIdx].id);
        return;
      }

      if (!mod) return;

      // Cmd/Ctrl + K -> Clear flows (with confirmation)
      if (!e.shiftKey && !e.altKey && key === "k") {
        e.preventDefault();
        if (
          state.flows.length > 0 &&
          window.confirm(`Clear all ${state.flows.length} captured requests?`)
        ) {
          void state.clearFlows();
        }
        return;
      }

      // Cmd/Ctrl + Shift + M -> Toggle Map Local modal (keeps Cmd+M macOS Minimize intact)
      if (e.shiftKey && !e.altKey && key === "m") {
        e.preventDefault();
        state.openMapLocalModal(!state.isMapLocalModalOpen);
        return;
      }

      // Cmd/Ctrl + Shift + C -> Copy selected flow as cURL
      if (e.shiftKey && !e.altKey && key === "c") {
        e.preventDefault();
        const flow = state.flows.find((f) => f.id === state.selectedFlowId);
        if (flow) {
          void navigator.clipboard.writeText(generateCurlCommand(flow));
          state.showToast("Copied cURL command");
        }
        return;
      }

      // Cmd/Ctrl + Shift + J -> Copy selected flow as Jira Bug Report Markdown
      if (e.shiftKey && !e.altKey && key === "j") {
        e.preventDefault();
        const flow = state.flows.find((f) => f.id === state.selectedFlowId);
        if (flow) {
          void navigator.clipboard.writeText(formatJiraBugReport(flow));
          state.showToast("Copied Jira Bug Report Markdown (secrets redacted)");
        }
      }
    };

    window.addEventListener("keydown", onKeyDown);
    return () => window.removeEventListener("keydown", onKeyDown);
  }, [searchInputRef]);
}
