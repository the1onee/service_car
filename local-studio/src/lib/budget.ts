import {
  getSettings,
  monthJobCount,
  monthSpendUsd,
  currentYearMonth,
} from "./db";

/** List rates from research (International happywan, output-only T2V/I2V). Do not invent. */
const HAPPYWAN_INTL_PER_SEC: Record<string, number> = {
  "480P": 0.05,
  "720P": 0.1,
  "1080P": 0.2,
};

/** Fallback generic estimate when provider rates unknown */
const GENERIC_FALLBACK_PER_SEC = 0.1;

export function normalizeResKey(resolution: string): string {
  const u = resolution.toUpperCase();
  if (u.includes("480")) return "480P";
  if (u.includes("720")) return "720P";
  if (u.includes("1080")) return "1080P";
  return "720P";
}

export function estimateJobCostUsd(opts: {
  adapter: string;
  resolution: string;
  durationSec: number;
  modelId?: string;
}): number {
  const res = normalizeResKey(opts.resolution);
  const secs = Math.max(1, opts.durationSec);

  if (opts.adapter === "happywan") {
    const model = (opts.modelId || "happywan").toLowerCase();
    // Prime is higher; research International prime ~0.068/0.14/0.28 — warn via higher estimate
    if (model.includes("prime")) {
      const prime: Record<string, number> = {
        "480P": 0.068,
        "720P": 0.14,
        "1080P": 0.28,
      };
      return round2(secs * (prime[res] ?? 0.14));
    }
    return round2(secs * (HAPPYWAN_INTL_PER_SEC[res] ?? 0.1));
  }

  return round2(secs * GENERIC_FALLBACK_PER_SEC);
}

function round2(n: number): number {
  return Math.round(n * 10000) / 10000;
}

export interface BudgetCheck {
  ok: boolean;
  warning?: string;
  blockedReason?: string;
  estimatedCostUsd: number;
  spentThisMonthUsd: number;
  remainingUsd: number;
  jobsThisMonth: number;
  maxJobs: number;
  monthlyBudgetUsd: number;
  yearMonth: string;
}

export function checkBudget(opts: {
  adapter: string;
  resolution: string;
  durationSec: number;
  modelId?: string;
}): BudgetCheck {
  const settings = getSettings();
  const estimatedCostUsd = estimateJobCostUsd(opts);
  const yearMonth = currentYearMonth();
  const spentThisMonthUsd = monthSpendUsd(yearMonth);
  const remainingUsd = Math.max(0, settings.monthly_budget_usd - spentThisMonthUsd);
  const jobsThisMonth = monthJobCount(yearMonth);

  const base: BudgetCheck = {
    ok: true,
    estimatedCostUsd,
    spentThisMonthUsd,
    remainingUsd,
    jobsThisMonth,
    maxJobs: settings.max_jobs_per_month,
    monthlyBudgetUsd: settings.monthly_budget_usd,
    yearMonth,
  };

  if (jobsThisMonth >= settings.max_jobs_per_month) {
    return {
      ...base,
      ok: false,
      blockedReason: `Monthly max jobs reached (${settings.max_jobs_per_month}). Raise the limit in Settings if needed.`,
    };
  }

  if (estimatedCostUsd > remainingUsd) {
    return {
      ...base,
      ok: false,
      blockedReason: `Estimated $${estimatedCostUsd.toFixed(2)} exceeds remaining budget $${remainingUsd.toFixed(2)} this month.`,
    };
  }

  const res = normalizeResKey(opts.resolution);
  if (res === "1080P" && estimatedCostUsd * 1.2 > remainingUsd) {
    return {
      ...base,
      ok: false,
      blockedReason:
        "1080P blocked: need remaining budget ≥ estimate × 1.2 (budget guard).",
    };
  }

  const warnThreshold =
    (settings.warn_at_percent / 100) * settings.monthly_budget_usd;
  if (spentThisMonthUsd + estimatedCostUsd >= warnThreshold) {
    return {
      ...base,
      warning: `Approaching monthly budget (${settings.warn_at_percent}%): spent $${spentThisMonthUsd.toFixed(2)} + est $${estimatedCostUsd.toFixed(2)} of $${settings.monthly_budget_usd}.`,
    };
  }

  return base;
}

export function getBudgetSnapshot() {
  const settings = getSettings();
  const yearMonth = currentYearMonth();
  const spentThisMonthUsd = monthSpendUsd(yearMonth);
  const jobsThisMonth = monthJobCount(yearMonth);
  return {
    yearMonth,
    monthlyBudgetUsd: settings.monthly_budget_usd,
    maxJobsPerMonth: settings.max_jobs_per_month,
    spentThisMonthUsd,
    remainingUsd: Math.max(0, settings.monthly_budget_usd - spentThisMonthUsd),
    jobsThisMonth,
    warnAtPercent: settings.warn_at_percent,
    defaultResolution: settings.default_resolution,
    defaultDurationSec: settings.default_duration_sec,
    pollIntervalSec: settings.poll_interval_sec,
    percentUsed:
      settings.monthly_budget_usd > 0
        ? Math.min(
            100,
            (spentThisMonthUsd / settings.monthly_budget_usd) * 100
          )
        : 0,
  };
}
