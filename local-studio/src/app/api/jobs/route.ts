import { NextRequest, NextResponse } from "next/server";
import { randomUUID } from "crypto";
import {
  getProvider,
  getSettings,
  insertJob,
  listJobs,
  type JobRow,
} from "@/lib/db";
import { checkBudget } from "@/lib/budget";
import { ensureServerReady } from "@/lib/server-init";
import type { JobMode } from "@/lib/providers/types";

export const runtime = "nodejs";
export const dynamic = "force-dynamic";

export async function GET() {
  ensureServerReady();
  const jobs = listJobs(100);
  return NextResponse.json({ jobs });
}

export async function POST(req: NextRequest) {
  ensureServerReady();
  const body = await req.json();
  const providerId = String(body.providerId || "");
  const provider = getProvider(providerId);
  if (!provider) {
    return NextResponse.json({ error: "Provider not found" }, { status: 404 });
  }
  if (!provider.apiKey) {
    return NextResponse.json(
      { error: "Provider has no API key. Add it in Providers (stored server-side only)." },
      { status: 400 }
    );
  }

  const settings = getSettings();
  const prompt = String(body.prompt || "").trim();
  if (!prompt) {
    return NextResponse.json({ error: "Prompt required" }, { status: 400 });
  }

  const mode: JobMode = body.mode === "i2v" ? "i2v" : "t2v";
  const modelId = String(body.modelId || provider.defaultModelId || "happywan");
  const resolution = String(body.resolution || settings.default_resolution);
  const durationSec = Number(body.durationSec || settings.default_duration_sec);
  const ratio = String(body.ratio || "16:9");
  const imagePath = body.imagePath ? String(body.imagePath) : null;

  if (mode === "i2v" && !imagePath) {
    return NextResponse.json(
      { error: "Image upload required for I2V" },
      { status: 400 }
    );
  }

  const budget = checkBudget({
    adapter: provider.adapter,
    resolution,
    durationSec,
    modelId,
  });

  const now = new Date().toISOString();
  const id = randomUUID();

  if (!budget.ok) {
    const job: JobRow = {
      id,
      provider_id: providerId,
      model_id: modelId,
      mode,
      prompt,
      image_path: imagePath,
      resolution,
      duration_sec: durationSec,
      ratio,
      status: "blocked",
      external_task_id: null,
      local_video_path: null,
      result_url: null,
      error_message: budget.blockedReason || "Budget blocked",
      estimated_cost_usd: budget.estimatedCostUsd,
      created_at: now,
      updated_at: now,
      completed_at: now,
    };
    insertJob(job);
    return NextResponse.json(
      { job, budget, error: budget.blockedReason },
      { status: 402 }
    );
  }

  const job: JobRow = {
    id,
    provider_id: providerId,
    model_id: modelId,
    mode,
    prompt,
    image_path: imagePath,
    resolution,
    duration_sec: durationSec,
    ratio,
    status: "queued",
    external_task_id: null,
    local_video_path: null,
    result_url: null,
    error_message: null,
    estimated_cost_usd: budget.estimatedCostUsd,
    created_at: now,
    updated_at: now,
    completed_at: null,
  };
  insertJob(job);

  return NextResponse.json({ job, budget, warning: budget.warning });
}
