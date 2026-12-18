"use client";

import { useCallback, useEffect, useState } from "react";

type PublicProvider = {
  id: string;
  name: string;
  adapter: string;
  defaultModelId: string;
  hasApiKey: boolean;
  enabled: boolean;
};

type Job = {
  id: string;
  provider_id: string;
  model_id: string;
  mode: string;
  prompt: string;
  resolution: string;
  duration_sec: number;
  status: string;
  estimated_cost_usd: number;
  error_message: string | null;
  local_video_path: string | null;
  created_at: string;
};

type BudgetSnapshot = {
  spentThisMonthUsd: number;
  remainingUsd: number;
  monthlyBudgetUsd: number;
  jobsThisMonth: number;
  maxJobsPerMonth: number;
  percentUsed: number;
  defaultResolution: string;
  defaultDurationSec: number;
  yearMonth: string;
};

export function GenerateForm() {
  const [providers, setProviders] = useState<PublicProvider[]>([]);
  const [jobs, setJobs] = useState<Job[]>([]);
  const [budget, setBudget] = useState<BudgetSnapshot | null>(null);
  const [providerId, setProviderId] = useState("");
  const [modelId, setModelId] = useState("");
  const [prompt, setPrompt] = useState("");
  const [mode, setMode] = useState<"t2v" | "i2v">("t2v");
  const [resolution, setResolution] = useState("720P");
  const [durationSec, setDurationSec] = useState(5);
  const [ratio, setRatio] = useState("16:9");
  const [imagePath, setImagePath] = useState<string | null>(null);
  const [imageName, setImageName] = useState<string | null>(null);
  const [busy, setBusy] = useState(false);
  const [message, setMessage] = useState<string | null>(null);

  const refresh = useCallback(async () => {
    const [pRes, jRes, bRes] = await Promise.all([
      fetch("/api/providers"),
      fetch("/api/jobs"),
      fetch("/api/budget"),
    ]);
    const pData = await pRes.json();
    const jData = await jRes.json();
    const bData = await bRes.json();
    const list = (pData.providers || []).filter(
      (p: PublicProvider) => p.enabled
    );
    setProviders(list);
    setJobs(jData.jobs || []);
    setBudget(bData.snapshot);
    if (!providerId && list[0]) {
      setProviderId(list[0].id);
      setModelId(list[0].defaultModelId || "");
    }
    if (bData.snapshot) {
      setResolution((r) => r || bData.snapshot.defaultResolution);
      setDurationSec((d) => d || bData.snapshot.defaultDurationSec);
    }
  }, [providerId]);

  useEffect(() => {
    void refresh();
    const t = setInterval(() => void refresh(), 4000);
    return () => clearInterval(t);
  }, [refresh]);

  useEffect(() => {
    const p = providers.find((x) => x.id === providerId);
    if (p && !modelId) setModelId(p.defaultModelId);
  }, [providerId, providers, modelId]);

  async function onUpload(file: File | null) {
    if (!file) {
      setImagePath(null);
      setImageName(null);
      return;
    }
    const fd = new FormData();
    fd.append("file", file);
    const res = await fetch("/api/upload", { method: "POST", body: fd });
    const data = await res.json();
    if (!res.ok) {
      setMessage(data.error || "Upload failed");
      return;
    }
    setImagePath(data.path);
    setImageName(file.name);
  }

  async function onSubmit(e: React.FormEvent) {
    e.preventDefault();
    setBusy(true);
    setMessage(null);
    try {
      const res = await fetch("/api/jobs", {
        method: "POST",
        headers: { "Content-Type": "application/json" },
        body: JSON.stringify({
          providerId,
          modelId,
          prompt,
          mode,
          resolution,
          durationSec,
          ratio,
          imagePath,
        }),
      });
      const data = await res.json();
      if (!res.ok) {
        setMessage(data.error || "Failed to enqueue");
      } else if (data.warning) {
        setMessage(data.warning);
      } else {
        setMessage(`Queued · تقدير التكلفة / est. $${data.job.estimated_cost_usd}`);
      }
      await refresh();
    } finally {
      setBusy(false);
    }
  }

  const meterClass =
    (budget?.percentUsed || 0) >= 95
      ? "meter danger"
      : (budget?.percentUsed || 0) >= 80
        ? "meter warn"
        : "meter";

  return (
    <div className="grid gap-6 lg:grid-cols-[1.1fr_0.9fr]">
      <section className="panel p-5">
        <h2 className="mb-1 text-lg font-semibold">إنشاء فيديو / New job</h2>
        <p className="mb-4 text-sm text-[var(--muted)]">
          اختر مزودًا، الصق المفتاح في صفحة المزودين، ثم أرسل البرومبت. المفاتيح تبقى على السيرفر فقط.
        </p>

        {budget && (
          <div className="mb-5 rounded-lg border border-[var(--border)] bg-[var(--bg-elevated)] p-3">
            <div className="mb-2 flex flex-wrap justify-between gap-2 text-sm">
              <span>
                ميزانية {budget.yearMonth}: ${budget.spentThisMonthUsd.toFixed(2)} / $
                {budget.monthlyBudgetUsd.toFixed(2)}
              </span>
              <span className="text-[var(--muted)]">
                Jobs {budget.jobsThisMonth}/{budget.maxJobsPerMonth} · متبقي $
                {budget.remainingUsd.toFixed(2)}
              </span>
            </div>
            <div className={meterClass}>
              <span style={{ width: `${Math.min(100, budget.percentUsed)}%` }} />
            </div>
          </div>
        )}

        <form className="flex flex-col gap-4" onSubmit={onSubmit}>
          <div className="grid gap-4 sm:grid-cols-2">
            <div className="field">
              <label>المزود / Provider</label>
              <select
                value={providerId}
                onChange={(e) => {
                  setProviderId(e.target.value);
                  const p = providers.find((x) => x.id === e.target.value);
                  if (p) setModelId(p.defaultModelId);
                }}
                required
              >
                <option value="">— اختر —</option>
                {providers.map((p) => (
                  <option key={p.id} value={p.id}>
                    {p.name} ({p.adapter})
                    {!p.hasApiKey ? " · no key" : ""}
                  </option>
                ))}
              </select>
            </div>
            <div className="field">
              <label>Model ID</label>
              <input
                value={modelId}
                onChange={(e) => setModelId(e.target.value)}
                placeholder="happywan"
                required
              />
            </div>
          </div>

          <div className="field">
            <label>Prompt</label>
            <textarea
              value={prompt}
              onChange={(e) => setPrompt(e.target.value)}
              placeholder="A calm desert road at dusk…"
              required
              dir="auto"
            />
          </div>

          <div className="grid gap-4 sm:grid-cols-3">
            <div className="field">
              <label>Mode</label>
              <select
                value={mode}
                onChange={(e) => setMode(e.target.value as "t2v" | "i2v")}
              >
                <option value="t2v">Text → Video</option>
                <option value="i2v">Image → Video</option>
              </select>
            </div>
            <div className="field">
              <label>Resolution</label>
              <select
                value={resolution}
                onChange={(e) => setResolution(e.target.value)}
              >
                <option value="480P">480P</option>
                <option value="720P">720P</option>
                <option value="1080P">1080P</option>
              </select>
            </div>
            <div className="field">
              <label>Duration (sec)</label>
              <input
                type="number"
                min={2}
                max={45}
                value={durationSec}
                onChange={(e) => setDurationSec(Number(e.target.value))}
              />
            </div>
          </div>

          <div className="grid gap-4 sm:grid-cols-2">
            <div className="field">
              <label>Ratio</label>
              <select value={ratio} onChange={(e) => setRatio(e.target.value)}>
                <option value="16:9">16:9</option>
                <option value="9:16">9:16</option>
                <option value="1:1">1:1</option>
                <option value="4:3">4:3</option>
                <option value="adaptive">adaptive</option>
              </select>
            </div>
            {mode === "i2v" && (
              <div className="field">
                <label>First-frame image</label>
                <input
                  type="file"
                  accept="image/*"
                  onChange={(e) => void onUpload(e.target.files?.[0] || null)}
                />
                {imageName && (
                  <span className="text-xs text-[var(--muted)]">{imageName}</span>
                )}
              </div>
            )}
          </div>

          {message && (
            <p className="text-sm text-[var(--warn)]" dir="auto">
              {message}
            </p>
          )}

          <button className="btn btn-primary self-start" disabled={busy || !providerId}>
            {busy ? "…" : "Enqueue / إضافة للطابور"}
          </button>
        </form>
      </section>

      <section className="panel p-5">
        <div className="mb-4 flex items-center justify-between gap-2">
          <h2 className="text-lg font-semibold">الطابور / Jobs</h2>
          <button type="button" className="btn btn-ghost text-xs" onClick={() => void refresh()}>
            Refresh
          </button>
        </div>
        <ul className="flex max-h-[70vh] flex-col gap-3 overflow-auto">
          {jobs.length === 0 && (
            <li className="text-sm text-[var(--muted)]">لا مهام بعد / No jobs yet</li>
          )}
          {jobs.map((j) => (
            <li
              key={j.id}
              className="rounded-lg border border-[var(--border)] bg-[var(--bg-elevated)] p-3"
            >
              <div className="mb-1 flex flex-wrap items-center gap-2">
                <span className={`status-pill status-${j.status}`}>{j.status}</span>
                <span className="text-xs text-[var(--muted)]">
                  {j.model_id} · {j.resolution} · {j.duration_sec}s · ~$
                  {j.estimated_cost_usd.toFixed(2)}
                </span>
              </div>
              <p className="line-clamp-2 text-sm" dir="auto">
                {j.prompt}
              </p>
              {j.error_message && (
                <p className="mt-1 text-xs text-[var(--danger)]" dir="auto">
                  {j.error_message}
                </p>
              )}
              {j.status === "completed" && (
                <a
                  className="btn btn-ghost mt-2 text-xs"
                  href={`/api/jobs/${j.id}/file`}
                  target="_blank"
                  rel="noreferrer"
                >
                  Open / Download MP4
                </a>
              )}
            </li>
          ))}
        </ul>
      </section>
    </div>
  );
}
