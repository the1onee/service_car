"use client";

import { useCallback, useEffect, useState } from "react";

type AdapterMeta = {
  id: "generic" | "happywan";
  label: string;
  description: string;
  defaultCreatePath: string;
  defaultPollPath: string;
  defaultAuth: string;
  defaultModel: string;
};

type PublicProvider = {
  id: string;
  name: string;
  adapter: "generic" | "happywan";
  baseUrl: string;
  authHeaderStyle: string;
  apiKeyMasked: string;
  hasApiKey: boolean;
  defaultModelId: string;
  createPath?: string;
  pollPathTemplate?: string;
  extraHeadersJson?: string;
  workspaceId?: string;
  region?: string;
  enabled: boolean;
};

const emptyForm = {
  id: "",
  name: "",
  adapter: "generic" as "generic" | "happywan",
  baseUrl: "",
  authHeaderStyle: "bearer",
  apiKey: "",
  defaultModelId: "",
  createPath: "",
  pollPathTemplate: "",
  extraHeadersJson: "",
  workspaceId: "",
  region: "ap-southeast-1",
  enabled: true,
};

export function ProvidersPanel() {
  const [providers, setProviders] = useState<PublicProvider[]>([]);
  const [adapters, setAdapters] = useState<AdapterMeta[]>([]);
  const [form, setForm] = useState({ ...emptyForm });
  const [message, setMessage] = useState<string | null>(null);

  const refresh = useCallback(async () => {
    const res = await fetch("/api/providers");
    const data = await res.json();
    setProviders(data.providers || []);
    setAdapters(data.adapters || []);
  }, []);

  useEffect(() => {
    void refresh();
  }, [refresh]);

  function applyAdapterDefaults(adapterId: "generic" | "happywan") {
    const meta = adapters.find((a) => a.id === adapterId);
    if (!meta) return;
    setForm((f) => ({
      ...f,
      adapter: adapterId,
      name: f.name || meta.label,
      authHeaderStyle: meta.defaultAuth,
      defaultModelId: f.defaultModelId || meta.defaultModel,
      createPath: meta.defaultCreatePath,
      pollPathTemplate: meta.defaultPollPath,
    }));
  }

  function edit(p: PublicProvider) {
    setForm({
      id: p.id,
      name: p.name,
      adapter: p.adapter,
      baseUrl: p.baseUrl,
      authHeaderStyle: p.authHeaderStyle,
      apiKey: "",
      defaultModelId: p.defaultModelId,
      createPath: p.createPath || "",
      pollPathTemplate: p.pollPathTemplate || "",
      extraHeadersJson: p.extraHeadersJson || "",
      workspaceId: p.workspaceId || "",
      region: p.region || "ap-southeast-1",
      enabled: p.enabled,
    });
    setMessage(
      p.hasApiKey
        ? `Editing ${p.name} (key ${p.apiKeyMasked}). Leave API key blank to keep.`
        : `Editing ${p.name}`
    );
  }

  async function save(e: React.FormEvent) {
    e.preventDefault();
    setMessage(null);
    const res = await fetch("/api/providers", {
      method: "POST",
      headers: { "Content-Type": "application/json" },
      body: JSON.stringify({
        ...form,
        id: form.id || undefined,
        apiKey: form.apiKey || undefined,
      }),
    });
    const data = await res.json();
    if (!res.ok) {
      setMessage(data.error || "Save failed");
      return;
    }
    setMessage("Saved. API key stored server-side only.");
    setForm({ ...emptyForm });
    await refresh();
  }

  async function remove(id: string) {
    if (!confirm("Delete this provider?")) return;
    await fetch(`/api/providers?id=${encodeURIComponent(id)}`, {
      method: "DELETE",
    });
    await refresh();
  }

  return (
    <div className="grid gap-6 lg:grid-cols-2">
      <section className="panel p-5">
        <h2 className="mb-1 text-lg font-semibold">
          {form.id ? "تعديل مزود / Edit" : "إضافة مزود / Add provider"}
        </h2>
        <p className="mb-4 text-sm text-[var(--muted)]">
          المفتاح يُحفظ في SQLite على الجهاز فقط ولا يُعاد كاملاً للمتصفح.
        </p>

        <div className="mb-4 flex flex-wrap gap-2">
          {adapters.map((a) => (
            <button
              key={a.id}
              type="button"
              className="btn btn-ghost text-xs"
              onClick={() => applyAdapterDefaults(a.id)}
            >
              Template: {a.label}
            </button>
          ))}
        </div>

        <form className="flex flex-col gap-3" onSubmit={save}>
          <div className="field">
            <label>Name</label>
            <input
              value={form.name}
              onChange={(e) => setForm({ ...form, name: e.target.value })}
              required
            />
          </div>
          <div className="grid gap-3 sm:grid-cols-2">
            <div className="field">
              <label>Adapter</label>
              <select
                value={form.adapter}
                onChange={(e) =>
                  applyAdapterDefaults(e.target.value as "generic" | "happywan")
                }
              >
                <option value="generic">generic</option>
                <option value="happywan">happywan</option>
              </select>
            </div>
            <div className="field">
              <label>Auth header</label>
              <select
                value={form.authHeaderStyle}
                onChange={(e) =>
                  setForm({ ...form, authHeaderStyle: e.target.value })
                }
              >
                <option value="bearer">Bearer</option>
                <option value="dashscope-bearer">DashScope Bearer</option>
                <option value="api-key">Api-Key</option>
                <option value="x-api-key">X-API-Key</option>
              </select>
            </div>
          </div>
          <div className="field">
            <label>Base URL</label>
            <input
              value={form.baseUrl}
              onChange={(e) => setForm({ ...form, baseUrl: e.target.value })}
              placeholder="https://{WorkspaceId}.ap-southeast-1.maas.aliyuncs.com"
              dir="ltr"
            />
          </div>
          {form.adapter === "happywan" && (
            <div className="grid gap-3 sm:grid-cols-2">
              <div className="field">
                <label>Workspace ID (if no full base URL)</label>
                <input
                  value={form.workspaceId}
                  onChange={(e) =>
                    setForm({ ...form, workspaceId: e.target.value })
                  }
                  dir="ltr"
                />
              </div>
              <div className="field">
                <label>Region</label>
                <input
                  value={form.region}
                  onChange={(e) => setForm({ ...form, region: e.target.value })}
                  placeholder="ap-southeast-1"
                  dir="ltr"
                />
              </div>
            </div>
          )}
          <div className="field">
            <label>API key (server-only)</label>
            <input
              type="password"
              value={form.apiKey}
              onChange={(e) => setForm({ ...form, apiKey: e.target.value })}
              placeholder={form.id ? "leave blank to keep" : "paste key"}
              autoComplete="off"
              dir="ltr"
            />
          </div>
          <div className="field">
            <label>Default model id</label>
            <input
              value={form.defaultModelId}
              onChange={(e) =>
                setForm({ ...form, defaultModelId: e.target.value })
              }
              dir="ltr"
            />
          </div>
          <div className="field">
            <label>Create path</label>
            <input
              value={form.createPath}
              onChange={(e) => setForm({ ...form, createPath: e.target.value })}
              dir="ltr"
            />
          </div>
          <div className="field">
            <label>Poll path template ({"{task_id}"})</label>
            <input
              value={form.pollPathTemplate}
              onChange={(e) =>
                setForm({ ...form, pollPathTemplate: e.target.value })
              }
              dir="ltr"
            />
          </div>
          {form.adapter === "generic" && (
            <div className="field">
              <label>Extra headers JSON (optional)</label>
              <input
                value={form.extraHeadersJson}
                onChange={(e) =>
                  setForm({ ...form, extraHeadersJson: e.target.value })
                }
                placeholder='{"X-Custom":"value"}'
                dir="ltr"
              />
            </div>
          )}
          <label className="flex items-center gap-2 text-sm text-[var(--muted)]">
            <input
              type="checkbox"
              checked={form.enabled}
              onChange={(e) => setForm({ ...form, enabled: e.target.checked })}
            />
            Enabled
          </label>
          {message && <p className="text-sm text-[var(--warn)]">{message}</p>}
          <div className="flex flex-wrap gap-2">
            <button className="btn btn-primary" type="submit">
              Save
            </button>
            {form.id && (
              <button
                type="button"
                className="btn btn-ghost"
                onClick={() => {
                  setForm({ ...emptyForm });
                  setMessage(null);
                }}
              >
                Cancel edit
              </button>
            )}
          </div>
        </form>
      </section>

      <section className="panel p-5">
        <h2 className="mb-4 text-lg font-semibold">Configured providers</h2>
        <ul className="flex flex-col gap-3">
          {providers.length === 0 && (
            <li className="text-sm text-[var(--muted)]">
              None yet — use a template on the left.
            </li>
          )}
          {providers.map((p) => (
            <li
              key={p.id}
              className="rounded-lg border border-[var(--border)] bg-[var(--bg-elevated)] p-3"
            >
              <div className="mb-1 flex flex-wrap items-center justify-between gap-2">
                <strong>{p.name}</strong>
                <span className="text-xs text-[var(--muted)]">{p.adapter}</span>
              </div>
              <p className="break-all text-xs text-[var(--muted)]" dir="ltr">
                {p.baseUrl ||
                  (p.workspaceId
                    ? `https://${p.workspaceId}.${p.region}.maas.aliyuncs.com`
                    : "(no base URL)")}
              </p>
              <p className="mt-1 text-xs">
                Model: {p.defaultModelId || "—"} · Key:{" "}
                {p.hasApiKey ? p.apiKeyMasked : "missing"} ·{" "}
                {p.enabled ? "on" : "off"}
              </p>
              <div className="mt-2 flex gap-2">
                <button type="button" className="btn btn-ghost text-xs" onClick={() => edit(p)}>
                  Edit
                </button>
                <button
                  type="button"
                  className="btn btn-danger text-xs"
                  onClick={() => void remove(p.id)}
                >
                  Delete
                </button>
              </div>
            </li>
          ))}
        </ul>

        <div className="mt-6 space-y-2 text-sm text-[var(--muted)]">
          {adapters.map((a) => (
            <p key={a.id}>
              <strong className="text-[var(--text)]">{a.label}:</strong>{" "}
              {a.description}
            </p>
          ))}
        </div>
      </section>
    </div>
  );
}
