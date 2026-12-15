import {
  claimNextQueuedJob,
  getJob,
  getProvider,
  getSettings,
  recordSpend,
  updateJob,
} from "../db";
import { getAdapter } from "../providers/registry";
import { localFileToDataUrl, downloadVideoToLocal } from "../storage";
import type { CreateJobInput } from "../providers/types";

let running = false;
let timer: ReturnType<typeof setInterval> | null = null;

export function ensureWorker() {
  if (timer) return;
  const settings = getSettings();
  const intervalMs = Math.max(3, settings.poll_interval_sec) * 1000;
  // Kick immediately, then on interval
  void tick();
  timer = setInterval(() => {
    void tick();
  }, Math.min(intervalMs, 5000));
}

async function tick() {
  if (running) return;
  running = true;
  try {
    await processOne();
    await pollActive();
  } finally {
    running = false;
  }
}

async function processOne() {
  const job = claimNextQueuedJob();
  if (!job) return;

  const provider = getProvider(job.provider_id);
  if (!provider || !provider.enabled) {
    updateJob(job.id, {
      status: "failed",
      error_message: "Provider missing or disabled",
      completed_at: new Date().toISOString(),
    });
    return;
  }
  if (!provider.apiKey) {
    updateJob(job.id, {
      status: "failed",
      error_message: "Provider has no API key configured (server-side only)",
      completed_at: new Date().toISOString(),
    });
    return;
  }

  try {
    const adapter = getAdapter(provider.adapter);
    let imageUrl: string | undefined;
    if (job.image_path) {
      // HappyWan/generic often need a reachable URL; for local MVP send data URL when possible
      imageUrl = localFileToDataUrl(job.image_path) || job.image_path;
    }

    const input: CreateJobInput = {
      modelId: job.model_id,
      prompt: job.prompt,
      mode: job.mode,
      imageUrl,
      resolution: job.resolution,
      durationSec: job.duration_sec,
      ratio: job.ratio,
    };

    const created = await adapter.createJob(provider, input);
    updateJob(job.id, {
      status: "polling",
      external_task_id: created.externalTaskId,
    });
  } catch (e) {
    updateJob(job.id, {
      status: "failed",
      error_message: e instanceof Error ? e.message : String(e),
      completed_at: new Date().toISOString(),
    });
  }
}

async function pollActive() {
  const { listJobs } = await import("../db");
  const active = listJobs(50).filter(
    (j) => j.status === "polling" || j.status === "downloading"
  );

  for (const job of active) {
    if (job.status === "downloading") continue;
    if (!job.external_task_id) continue;

    const provider = getProvider(job.provider_id);
    if (!provider) {
      updateJob(job.id, {
        status: "failed",
        error_message: "Provider deleted while job running",
        completed_at: new Date().toISOString(),
      });
      continue;
    }

    try {
      const adapter = getAdapter(provider.adapter);
      const poll = await adapter.pollJob(provider, job.external_task_id);

      if (poll.status === "pending" || poll.status === "running") {
        continue;
      }

      if (poll.status === "failed") {
        updateJob(job.id, {
          status: "failed",
          error_message: poll.errorMessage || "Remote task failed",
          completed_at: new Date().toISOString(),
        });
        continue;
      }

      if (poll.status === "succeeded") {
        const videoUrl = poll.videoUrl;
        if (!videoUrl) {
          updateJob(job.id, {
            status: "failed",
            error_message: "Succeeded but no video URL in poll response",
            completed_at: new Date().toISOString(),
          });
          continue;
        }

        updateJob(job.id, {
          status: "downloading",
          result_url: videoUrl,
        });

        try {
          const localPath = await downloadVideoToLocal(videoUrl, job.id);
          const fresh = getJob(job.id);
          updateJob(job.id, {
            status: "completed",
            local_video_path: localPath,
            result_url: videoUrl,
            completed_at: new Date().toISOString(),
          });
          if (fresh) {
            try {
              recordSpend(job.id, fresh.estimated_cost_usd);
            } catch {
              // ledger unique — ignore duplicate
            }
          }
        } catch (dlErr) {
          updateJob(job.id, {
            status: "failed",
            error_message:
              dlErr instanceof Error
                ? `Download error: ${dlErr.message}`
                : String(dlErr),
            completed_at: new Date().toISOString(),
          });
        }
      }
    } catch (e) {
      updateJob(job.id, {
        status: "failed",
        error_message: e instanceof Error ? e.message : String(e),
        completed_at: new Date().toISOString(),
      });
    }
  }
}
