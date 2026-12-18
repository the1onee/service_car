import {
  buildAuthHeaders,
  CreateJobInput,
  CreateJobResult,
  PollJobResult,
  ProviderConfig,
  VideoProvider,
} from "./types";

/**
 * Generic HTTP / OpenAI-compatible-ish stub template.
 *
 * Expected create response shapes (any of):
 *   { id } | { task_id } | { data: { id } } | { output: { task_id } }
 *
 * Expected poll response shapes:
 *   status: queued|pending|processing|running|succeeded|completed|failed|error
 *   video url in: video_url | output.url | output.video_url | data.url | result_url
 */
export const genericProvider: VideoProvider = {
  name: "Generic HTTP",
  adapterId: "generic",

  async createJob(
    config: ProviderConfig,
    input: CreateJobInput
  ): Promise<CreateJobResult> {
    const path = config.createPath || "/v1/videos/generations";
    const url = joinUrl(config.baseUrl, path);
    const headers: Record<string, string> = {
      "Content-Type": "application/json",
      ...buildAuthHeaders(config.authHeaderStyle, config.apiKey),
      ...parseExtraHeaders(config.extraHeadersJson),
    };

    const body: Record<string, unknown> = {
      model: input.modelId,
      prompt: input.prompt,
      size: input.resolution,
      duration: input.durationSec,
      ...(input.ratio ? { aspect_ratio: input.ratio } : {}),
      ...(input.imageUrl ? { image: input.imageUrl, input_image: input.imageUrl } : {}),
      ...input.extra,
    };

    const res = await fetch(url, {
      method: "POST",
      headers,
      body: JSON.stringify(body),
    });
    const raw = await safeJson(res);
    if (!res.ok) {
      throw new Error(
        `Generic create failed (${res.status}): ${summarizeError(raw)}`
      );
    }

    const externalTaskId =
      pickString(raw, ["id", "task_id", "taskId"]) ||
      pickNested(raw, ["data", "id"]) ||
      pickNested(raw, ["output", "task_id"]) ||
      pickNested(raw, ["output", "taskId"]);

    if (!externalTaskId) {
      throw new Error(
        "Generic provider: could not find task id in create response"
      );
    }
    return { externalTaskId, raw };
  },

  async pollJob(
    config: ProviderConfig,
    externalTaskId: string
  ): Promise<PollJobResult> {
    const template =
      config.pollPathTemplate || "/v1/videos/generations/{task_id}";
    const path = template.replace("{task_id}", encodeURIComponent(externalTaskId));
    const url = joinUrl(config.baseUrl, path);
    const headers: Record<string, string> = {
      ...buildAuthHeaders(config.authHeaderStyle, config.apiKey),
      ...parseExtraHeaders(config.extraHeadersJson),
    };

    const res = await fetch(url, { method: "GET", headers });
    const raw = await safeJson(res);
    if (!res.ok) {
      return {
        status: "failed",
        errorMessage: `Poll failed (${res.status}): ${summarizeError(raw)}`,
        raw,
      };
    }

    const statusRaw = String(
      pickString(raw, ["status", "task_status", "state"]) ||
        pickNested(raw, ["data", "status"]) ||
        pickNested(raw, ["output", "task_status"]) ||
        "unknown"
    ).toLowerCase();

    const status = mapStatus(statusRaw);
    const videoUrl =
      pickString(raw, ["video_url", "result_url", "url"]) ||
      pickNested(raw, ["output", "video_url"]) ||
      pickNested(raw, ["output", "url"]) ||
      pickNested(raw, ["data", "url"]) ||
      pickNested(raw, ["data", "video_url"]);

    const errorMessage =
      pickString(raw, ["error", "message", "error_message"]) ||
      pickNested(raw, ["output", "message"]);

    return {
      status,
      videoUrl: videoUrl || undefined,
      errorMessage: errorMessage || undefined,
      raw,
    };
  },
};

function mapStatus(s: string): PollJobResult["status"] {
  if (["queued", "pending", "created", "submitted"].includes(s)) return "pending";
  if (["processing", "running", "in_progress", "in-progress"].includes(s))
    return "running";
  if (["succeeded", "completed", "success", "done"].includes(s))
    return "succeeded";
  if (["failed", "error", "canceled", "cancelled"].includes(s)) return "failed";
  return "unknown";
}

function joinUrl(base: string, path: string): string {
  const b = base.replace(/\/+$/, "");
  const p = path.startsWith("/") ? path : `/${path}`;
  return `${b}${p}`;
}

function parseExtraHeaders(json?: string): Record<string, string> {
  if (!json?.trim()) return {};
  try {
    const obj = JSON.parse(json) as Record<string, unknown>;
    const out: Record<string, string> = {};
    for (const [k, v] of Object.entries(obj)) {
      if (typeof v === "string") out[k] = v;
    }
    return out;
  } catch {
    return {};
  }
}

async function safeJson(res: Response): Promise<unknown> {
  const text = await res.text();
  try {
    return JSON.parse(text);
  } catch {
    return { raw: text };
  }
}

function summarizeError(raw: unknown): string {
  if (typeof raw === "string") return raw.slice(0, 400);
  if (raw && typeof raw === "object") {
    const o = raw as Record<string, unknown>;
    if (typeof o.message === "string") return o.message;
    if (typeof o.error === "string") return o.error;
    return JSON.stringify(raw).slice(0, 400);
  }
  return "unknown error";
}

function pickString(raw: unknown, keys: string[]): string | undefined {
  if (!raw || typeof raw !== "object") return undefined;
  const o = raw as Record<string, unknown>;
  for (const k of keys) {
    const v = o[k];
    if (typeof v === "string" && v) return v;
    if (typeof v === "number") return String(v);
  }
  return undefined;
}

function pickNested(raw: unknown, path: string[]): string | undefined {
  let cur: unknown = raw;
  for (const p of path) {
    if (!cur || typeof cur !== "object") return undefined;
    cur = (cur as Record<string, unknown>)[p];
  }
  if (typeof cur === "string" && cur) return cur;
  if (typeof cur === "number") return String(cur);
  return undefined;
}
