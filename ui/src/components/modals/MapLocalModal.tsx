import React, { useEffect, useState } from "react";
import { GitBranch, Plus, Trash2, X } from "lucide-react";
import { useProxyStore } from "../../store/useProxyStore";
import type { MapLocalMethod, MapLocalRule } from "../../types/contract";

const RULE_METHODS: MapLocalMethod[] = [
  "ANY",
  "GET",
  "POST",
  "PUT",
  "PATCH",
  "DELETE",
  "OPTIONS",
];

function formatBodyForEditor(rawBody?: string): string {
  if (!rawBody || !rawBody.trim()) {
    return '{\n  "success": true,\n  "mocked": true\n}';
  }
  try {
    return JSON.stringify(JSON.parse(rawBody), null, 2);
  } catch {
    return rawBody;
  }
}

export const MapLocalModal: React.FC = () => {
  const {
    isMapLocalModalOpen,
    mapLocalDraftFlow,
    rules,
    openMapLocalModal,
    createRule,
    updateRule,
    deleteRule,
  } = useProxyStore();

  const [editingId, setEditingId] = useState<string | null>(null);
  const [name, setName] = useState("");
  const [urlPattern, setUrlPattern] = useState("");
  const [method, setMethod] = useState<MapLocalMethod>("ANY");
  const [statusCode, setStatusCode] = useState(200);
  const [delayMs, setDelayMs] = useState(0);
  const [headersJson, setHeadersJson] = useState('{\n  "Content-Type": "application/json"\n}');
  const [responseBody, setResponseBody] = useState('{\n  "success": true,\n  "mocked": true\n}');
  const [enabled, setEnabled] = useState(true);
  const [errorMsg, setErrorMsg] = useState<string | null>(null);

  useEffect(() => {
    if (!isMapLocalModalOpen) return;
    const onKeyDown = (e: KeyboardEvent) => {
      if (e.key === "Escape") {
        openMapLocalModal(false);
      }
    };
    window.addEventListener("keydown", onKeyDown);
    return () => window.removeEventListener("keydown", onKeyDown);
  }, [isMapLocalModalOpen, openMapLocalModal]);

  useEffect(() => {
    if (!isMapLocalModalOpen) return;
    if (mapLocalDraftFlow) {
      const cleanPath = mapLocalDraftFlow.path.split("?")[0] || mapLocalDraftFlow.url;
      const initialStatus = mapLocalDraftFlow.status || 200;
      setEditingId(null);
      setName(`${mapLocalDraftFlow.method} ${cleanPath} -> ${initialStatus} Mock`);
      setUrlPattern(cleanPath);
      const upper = mapLocalDraftFlow.method.toUpperCase();
      setMethod(RULE_METHODS.includes(upper as MapLocalMethod) ? (upper as MapLocalMethod) : "ANY");
      setStatusCode(initialStatus);
      setDelayMs(0);
      const resHeaders = mapLocalDraftFlow.response?.headers;
      setHeadersJson(
        JSON.stringify(
          resHeaders && Object.keys(resHeaders).length > 0
            ? resHeaders
            : { "Content-Type": "application/json" },
          null,
          2
        )
      );
      setResponseBody(formatBodyForEditor(mapLocalDraftFlow.response?.body));
      setEnabled(true);
      setErrorMsg(null);
    }
  }, [isMapLocalModalOpen, mapLocalDraftFlow]);

  if (!isMapLocalModalOpen) return null;

  const resetForm = () => {
    setEditingId(null);
    setName("");
    setUrlPattern("");
    setMethod("ANY");
    setStatusCode(200);
    setDelayMs(0);
    setHeadersJson('{\n  "Content-Type": "application/json"\n}');
    setResponseBody('{\n  "success": true,\n  "mocked": true\n}');
    setEnabled(true);
    setErrorMsg(null);
  };

  const loadRuleIntoForm = (r: MapLocalRule) => {
    setEditingId(r.id);
    setName(r.name);
    setUrlPattern(r.urlPattern);
    setMethod(r.method || "ANY");
    setStatusCode(r.statusCode);
    setDelayMs(r.delayMs);
    setHeadersJson(JSON.stringify(r.responseHeaders ?? {}, null, 2));
    setResponseBody(r.responseBody);
    setEnabled(r.enabled);
    setErrorMsg(null);
  };

  const handleSubmit = async (e: React.FormEvent) => {
    e.preventDefault();
    setErrorMsg(null);
    const parsedHeaders: Record<string, string> = {};
    try {
      const obj = JSON.parse(headersJson || "{}");
      if (typeof obj !== "object" || obj === null || Array.isArray(obj)) {
        throw new Error("Headers must be a JSON object");
      }
      for (const [k, v] of Object.entries(obj)) {
        parsedHeaders[k] = String(v);
      }
    } catch (err) {
      setErrorMsg(err instanceof Error ? err.message : "Invalid headers JSON");
      return;
    }

    const payload = {
      name: name.trim() || "Untitled Rule",
      enabled,
      urlPattern: urlPattern.trim(),
      method,
      statusCode: Number(statusCode) || 200,
      responseHeaders: parsedHeaders,
      responseBody,
      delayMs: Number(delayMs) || 0,
    };

    try {
      if (editingId) {
        await updateRule(editingId, payload);
      } else {
        await createRule(payload);
      }
      resetForm();
    } catch (err) {
      setErrorMsg(err instanceof Error ? err.message : "Failed to save rule");
    }
  };

  const handleToggleRule = async (r: MapLocalRule) => {
    await updateRule(r.id, {
      name: r.name,
      enabled: !r.enabled,
      urlPattern: r.urlPattern,
      method: r.method,
      statusCode: r.statusCode,
      responseHeaders: r.responseHeaders,
      responseBody: r.responseBody,
      delayMs: r.delayMs,
    });
  };

  const handleDeleteRule = async (rule: MapLocalRule) => {
    if (!window.confirm(`Delete rule "${rule.name}"?`)) return;
    await deleteRule(rule.id);
    if (editingId === rule.id) {
      resetForm();
    }
  };

  return (
    <div
      role="dialog"
      aria-modal="true"
      aria-labelledby="map-local-modal-title"
      onClick={(e) => {
        if (e.target === e.currentTarget) openMapLocalModal(false);
      }}
      className="fixed inset-0 z-50 flex items-center justify-center bg-black/75 p-4 backdrop-blur-xs"
    >
      <div className="flex max-h-[88vh] w-full max-w-4xl flex-col overflow-hidden rounded-xl border border-slate-700 bg-slate-900 shadow-2xl">
        <div className="flex shrink-0 items-center justify-between border-b border-slate-800 px-4 py-3">
          <div>
            <div
              id="map-local-modal-title"
              className="flex items-center gap-2 text-sm font-semibold text-white"
            >
              <GitBranch className="h-4 w-4 text-purple-400" />
              Map Local Sync
            </div>
            <div className="font-mono text-[10.5px] text-emerald-400">
              Toggling broadcasts SYNC_RULES live to iOS &amp; Android SDKs
            </div>
          </div>
          <button
            type="button"
            onClick={() => openMapLocalModal(false)}
            aria-label="Close Map Local modal"
            className="rounded p-1.5 text-slate-400 hover:bg-slate-800 hover:text-white"
          >
            <X className="h-4 w-4" />
          </button>
        </div>

        <div className="grid min-h-0 flex-1 overflow-hidden md:grid-cols-[310px_1fr]">
          {/* Rules List */}
          <div className="flex min-h-0 flex-col overflow-hidden border-b border-slate-800 bg-slate-950/60 p-3 md:border-r md:border-b-0">
            <div className="mb-2 flex shrink-0 items-center justify-between">
              <span className="text-[10.5px] font-semibold tracking-wider text-slate-400 uppercase">
                Rules ({rules.length})
              </span>
              <button
                type="button"
                onClick={resetForm}
                className="flex items-center gap-1 rounded border border-purple-500/40 bg-purple-500/15 px-2 py-0.5 text-[11px] font-medium text-purple-200 hover:bg-purple-500/25"
              >
                <Plus className="h-3 w-3" />
                New Rule
              </button>
            </div>

            <div className="min-h-0 flex-1 space-y-2 overflow-y-auto pr-0.5">
              {rules.length === 0 ? (
                <p className="p-2 text-xs text-slate-400">No Map Local rules configured yet.</p>
              ) : (
                rules.map((r) => (
                  <div
                    key={r.id}
                    className={`rounded-xl border p-3 transition-colors ${
                      editingId === r.id
                        ? "border-cyan-500/50 bg-cyan-500/10"
                        : r.enabled
                          ? "border-purple-500/40 bg-purple-500/10"
                          : "border-slate-800 bg-slate-950"
                    }`}
                  >
                    <div className="flex items-center justify-between gap-2">
                      <button
                        type="button"
                        onClick={() => loadRuleIntoForm(r)}
                        className="min-w-0 flex-1 text-left"
                      >
                        <div className="truncate text-xs font-semibold text-white">{r.name}</div>
                        <div className="mt-0.5 truncate font-mono text-[10.5px] text-purple-300">
                          {r.method || "ANY"} {r.urlPattern} → HTTP {r.statusCode}
                        </div>
                      </button>

                      <div className="flex shrink-0 items-center gap-1.5">
                        <button
                          type="button"
                          onClick={() => void handleToggleRule(r)}
                          className={`flex h-5.5 w-10 items-center rounded-full p-0.5 transition-colors ${
                            r.enabled ? "justify-end bg-purple-500" : "justify-start bg-slate-700"
                          }`}
                          title="Toggle & Sync Rule"
                          aria-label={`Toggle rule ${r.name}`}
                        >
                          <div className="h-4.5 w-4.5 rounded-full bg-white shadow" />
                        </button>
                        <button
                          type="button"
                          onClick={() => void handleDeleteRule(r)}
                          className="rounded p-1 text-slate-400 hover:bg-slate-800 hover:text-rose-400"
                          title="Delete rule"
                          aria-label={`Delete rule ${r.name}`}
                        >
                          <Trash2 className="h-3.5 w-3.5" />
                        </button>
                      </div>
                    </div>
                  </div>
                ))
              )}
            </div>
          </div>

          {/* Rule Editor Form */}
          <form
            onSubmit={(e) => void handleSubmit(e)}
            className="flex min-h-0 flex-col overflow-hidden"
          >
            <div className="min-h-0 flex-1 space-y-3 overflow-y-auto p-4">
              {errorMsg && (
                <div className="rounded-md border border-rose-500/40 bg-rose-500/15 px-3 py-2 text-xs text-rose-300">
                  {errorMsg}
                </div>
              )}

              <div className="grid gap-3 sm:grid-cols-2">
                <label className="block text-xs">
                  <span className="mb-1 block text-slate-400">Rule Name</span>
                  <input
                    type="text"
                    required
                    value={name}
                    onChange={(e) => setName(e.target.value)}
                    placeholder="Bypass Checkout 500"
                    className="h-8 w-full rounded border border-slate-800 bg-slate-950 px-2.5 text-slate-100 outline-none focus:border-cyan-500"
                  />
                </label>

                <label className="block text-xs">
                  <span className="mb-1 block text-slate-400">URL Pattern (Regex or Substring)</span>
                  <input
                    type="text"
                    required
                    value={urlPattern}
                    onChange={(e) => setUrlPattern(e.target.value)}
                    placeholder="/v1/cart/checkout"
                    className="h-8 w-full rounded border border-slate-800 bg-slate-950 px-2.5 font-mono text-slate-100 outline-none focus:border-cyan-500"
                  />
                </label>
              </div>

              <div className="grid grid-cols-4 gap-3">
                <label className="block text-xs">
                  <span className="mb-1 block text-slate-400">Method</span>
                  <select
                    value={method}
                    onChange={(e) => setMethod(e.target.value as MapLocalMethod)}
                    className="h-8 w-full rounded border border-slate-800 bg-slate-950 px-2 text-slate-100"
                  >
                    {RULE_METHODS.map((m) => (
                      <option key={m} value={m}>
                        {m}
                      </option>
                    ))}
                  </select>
                </label>

                <label className="block text-xs">
                  <span className="mb-1 block text-slate-400">Status Code</span>
                  <input
                    type="number"
                    min={100}
                    max={599}
                    value={statusCode}
                    onChange={(e) => setStatusCode(Number(e.target.value))}
                    className="h-8 w-full rounded border border-slate-800 bg-slate-950 px-2.5 font-mono text-slate-100"
                  />
                </label>

                <label className="block text-xs">
                  <span className="mb-1 block text-slate-400">Delay (ms)</span>
                  <input
                    type="number"
                    min={0}
                    max={30000}
                    value={delayMs}
                    onChange={(e) => setDelayMs(Number(e.target.value))}
                    className="h-8 w-full rounded border border-slate-800 bg-slate-950 px-2.5 font-mono text-slate-100"
                  />
                </label>

                <label className="flex items-end pb-1.5 text-xs">
                  <span className="inline-flex cursor-pointer items-center gap-2 text-slate-300">
                    <input
                      type="checkbox"
                      checked={enabled}
                      onChange={(e) => setEnabled(e.target.checked)}
                      className="h-4 w-4 accent-purple-500"
                    />
                    <span>Enabled</span>
                  </span>
                </label>
              </div>

              <label className="block text-xs">
                <span className="mb-1 block text-slate-400">Response Headers (JSON)</span>
                <textarea
                  rows={3}
                  value={headersJson}
                  onChange={(e) => setHeadersJson(e.target.value)}
                  className="w-full rounded border border-slate-800 bg-slate-950 p-2.5 font-mono text-xs text-slate-200 outline-none focus:border-cyan-500"
                />
              </label>

              <label className="block text-xs">
                <span className="mb-1 block text-slate-400">Response Body</span>
                <textarea
                  rows={6}
                  value={responseBody}
                  onChange={(e) => setResponseBody(e.target.value)}
                  className="w-full rounded border border-slate-800 bg-slate-950 p-2.5 font-mono text-xs text-slate-200 outline-none focus:border-cyan-500"
                />
              </label>
            </div>

            <div className="flex shrink-0 items-center justify-end gap-2 border-t border-slate-800 bg-slate-900/95 px-4 py-3">
              <button
                type="button"
                onClick={editingId ? resetForm : () => openMapLocalModal(false)}
                className="rounded-md border border-slate-700 px-3 py-1.5 text-xs text-slate-300 hover:bg-slate-800"
              >
                {editingId ? "Cancel Edit" : "Cancel"}
              </button>
              <button
                type="submit"
                className="rounded-md bg-purple-600 px-4 py-1.5 text-xs font-medium text-white hover:bg-purple-500"
              >
                {editingId ? "Update & Sync Rule" : "Create & Sync Rule"}
              </button>
            </div>
          </form>
        </div>
      </div>
    </div>
  );
};
