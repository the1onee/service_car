"use client";

import { useEffect, useState } from "react";

type Snapshot = {
  yearMonth: string;
  monthlyBudgetUsd: number;
  maxJobsPerMonth: number;
  spentThisMonthUsd: number;
  remainingUsd: number;
  jobsThisMonth: number;
  warnAtPercent: number;
  defaultResolution: string;
  defaultDurationSec: number;
  pollIntervalSec: number;
  percentUsed: number;
};

export function BudgetSettings() {
  const [snap, setSnap] = useState<Snapshot | null>(null);
  const [monthlyBudgetUsd, setMonthlyBudgetUsd] = useState(10);
  const [maxJobsPerMonth, setMaxJobsPerMonth] = useState(40);
  const [defaultResolution, setDefaultResolution] = useState("720P");
  const [defaultDurationSec, setDefaultDurationSec] = useState(5);
  const [pollIntervalSec, setPollIntervalSec] = useState(15);
  const [warnAtPercent, setWarnAtPercent] = useState(80);
  const [msg, setMsg] = useState<string | null>(null);

  async function load() {
    const res = await fetch("/api/budget");
    const data = await res.json();
    setSnap(data.snapshot);
    const s = data.settings;
    if (s) {
      setMonthlyBudgetUsd(s.monthly_budget_usd);
      setMaxJobsPerMonth(s.max_jobs_per_month);
      setDefaultResolution(s.default_resolution);
      setDefaultDurationSec(s.default_duration_sec);
      setPollIntervalSec(s.poll_interval_sec);
      setWarnAtPercent(s.warn_at_percent);
    }
  }

  useEffect(() => {
    void load();
  }, []);

  async function save(e: React.FormEvent) {
    e.preventDefault();
    const res = await fetch("/api/budget", {
      method: "PATCH",
      headers: { "Content-Type": "application/json" },
      body: JSON.stringify({
        monthlyBudgetUsd,
        maxJobsPerMonth,
        defaultResolution,
        defaultDurationSec,
        pollIntervalSec,
        warnAtPercent,
      }),
    });
    const data = await res.json();
    setSnap(data.snapshot);
    setMsg("Saved");
  }

  return (
    <div className="mx-auto max-w-xl">
      <section className="panel p-5">
        <h2 className="mb-1 text-lg font-semibold">الميزانية / Budget guard</h2>
        <p className="mb-4 text-sm text-[var(--muted)]">
          تقدير شهري بسيط (قائمة أسعار HappyWan الدولية للـ T2V/I2V من بحث المشروع). للمزود العام يُستخدم تقدير احتياطي $0.10/ث.
        </p>

        {snap && (
          <div className="mb-5 rounded-lg border border-[var(--border)] bg-[var(--bg-elevated)] p-3 text-sm">
            <p>
              {snap.yearMonth}: ${snap.spentThisMonthUsd.toFixed(2)} / $
              {snap.monthlyBudgetUsd.toFixed(2)} · jobs {snap.jobsThisMonth}/
              {snap.maxJobsPerMonth}
            </p>
            <div
              className={
                snap.percentUsed >= 95
                  ? "meter danger mt-2"
                  : snap.percentUsed >= 80
                    ? "meter warn mt-2"
                    : "meter mt-2"
              }
            >
              <span style={{ width: `${Math.min(100, snap.percentUsed)}%` }} />
            </div>
          </div>
        )}

        <form className="flex flex-col gap-3" onSubmit={save}>
          <div className="grid gap-3 sm:grid-cols-2">
            <div className="field">
              <label>Monthly budget USD</label>
              <input
                type="number"
                step="0.01"
                min={0}
                value={monthlyBudgetUsd}
                onChange={(e) => setMonthlyBudgetUsd(Number(e.target.value))}
              />
            </div>
            <div className="field">
              <label>Max jobs / month</label>
              <input
                type="number"
                min={1}
                value={maxJobsPerMonth}
                onChange={(e) => setMaxJobsPerMonth(Number(e.target.value))}
              />
            </div>
            <div className="field">
              <label>Warn at % of budget</label>
              <input
                type="number"
                min={1}
                max={100}
                value={warnAtPercent}
                onChange={(e) => setWarnAtPercent(Number(e.target.value))}
              />
            </div>
            <div className="field">
              <label>Poll interval (sec)</label>
              <input
                type="number"
                min={5}
                value={pollIntervalSec}
                onChange={(e) => setPollIntervalSec(Number(e.target.value))}
              />
            </div>
            <div className="field">
              <label>Default resolution</label>
              <select
                value={defaultResolution}
                onChange={(e) => setDefaultResolution(e.target.value)}
              >
                <option value="480P">480P</option>
                <option value="720P">720P</option>
                <option value="1080P">1080P</option>
              </select>
            </div>
            <div className="field">
              <label>Default duration (sec)</label>
              <input
                type="number"
                min={2}
                max={45}
                value={defaultDurationSec}
                onChange={(e) => setDefaultDurationSec(Number(e.target.value))}
              />
            </div>
          </div>
          {msg && <p className="text-sm text-[var(--accent)]">{msg}</p>}
          <button className="btn btn-primary self-start" type="submit">
            Save settings
          </button>
        </form>
      </section>
    </div>
  );
}
