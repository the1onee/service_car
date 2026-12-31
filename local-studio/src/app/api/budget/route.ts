import { NextRequest, NextResponse } from "next/server";
import { getBudgetSnapshot } from "@/lib/budget";
import { getSettings, updateSettings } from "@/lib/db";
import { ensureServerReady } from "@/lib/server-init";

export const runtime = "nodejs";
export const dynamic = "force-dynamic";

export async function GET() {
  ensureServerReady();
  return NextResponse.json({
    snapshot: getBudgetSnapshot(),
    settings: getSettings(),
  });
}

export async function PATCH(req: NextRequest) {
  ensureServerReady();
  const body = await req.json();
  const settings = updateSettings({
    monthly_budget_usd:
      body.monthlyBudgetUsd != null
        ? Number(body.monthlyBudgetUsd)
        : undefined,
    max_jobs_per_month:
      body.maxJobsPerMonth != null ? Number(body.maxJobsPerMonth) : undefined,
    default_resolution:
      body.defaultResolution != null
        ? String(body.defaultResolution)
        : undefined,
    default_duration_sec:
      body.defaultDurationSec != null
        ? Number(body.defaultDurationSec)
        : undefined,
    poll_interval_sec:
      body.pollIntervalSec != null ? Number(body.pollIntervalSec) : undefined,
    warn_at_percent:
      body.warnAtPercent != null ? Number(body.warnAtPercent) : undefined,
  });
  return NextResponse.json({
    settings,
    snapshot: getBudgetSnapshot(),
  });
}
